import asyncio
import threading
from collections import deque


class EventHub:
    def __init__(self):
        self.recent = deque(maxlen=40)
        self._subscribers = []
        self._lock = threading.Lock()

    def publish(self, event):
        with self._lock:
            self.recent.append(event)
            subscribers = list(self._subscribers)
        for loop, queue in subscribers:
            try:
                loop.call_soon_threadsafe(self._put, queue, event)
            except RuntimeError:
                self._drop(queue)

    def subscribe(self, loop, queue):
        with self._lock:
            self._subscribers.append((loop, queue))

    def unsubscribe(self, queue):
        self._drop(queue)

    def snapshot(self):
        with self._lock:
            return list(self.recent)

    def _drop(self, queue):
        with self._lock:
            self._subscribers = [item for item in self._subscribers if item[1] is not queue]

    @staticmethod
    def _put(queue, event):
        if queue.full():
            try:
                queue.get_nowait()
            except asyncio.QueueEmpty:
                pass
        try:
            queue.put_nowait(event)
        except asyncio.QueueFull:
            pass


hub = EventHub()
