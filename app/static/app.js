const CAMERAS = ["cam1", "cam2"];
const ACCOUNTS = {
  cam1: { username: "camera1", password: "12345678" },
  cam2: { username: "camera2", password: "12345678" },
};
const STORAGE_KEY = "rats-detector-v1";
const STATUS_TEXT = {
  idle: "بانتظار التشغيل",
  connecting: "عم يتصل",
  live: "مباشر",
  reconnecting: "عم يعيد الاتصال",
  error: "ما اتصل",
};

const running = { cam1: false, cam2: false };
const pending = { cam1: false, cam2: false };
const alarmTimers = {};
let audioContext = null;
let soundOn = true;
let confidenceTimer = 0;

const boot = document.querySelector("#boot");
const bootText = document.querySelector("#boot-text");
const app = document.querySelector("#app");
const banner = document.querySelector("#banner");
const defaultHint = banner.textContent;
const modelPill = document.querySelector("#model-pill");
const modelText = document.querySelector("#model-text");
const confidence = document.querySelector("#confidence");
const confidenceValue = document.querySelector("#confidence-value");
const sound = document.querySelector("#sound");
const log = document.querySelector("#log");
const logEmpty = document.querySelector("#log-empty");
const viewer = document.querySelector("#viewer");
const viewerImage = document.querySelector("#viewer-image");

bind();
try {
  restore();
} catch (error) {
  console.error(error);
}
refresh().catch(() => showBanner("ما قدرنا نوصل للسيرفر المحلي.", true));
loadHistory();
listen();
setInterval(() => refresh().catch(() => {}), 1500);

function bind() {
  document.querySelectorAll("form.connect").forEach((form) => {
    form.addEventListener("submit", (event) => {
      event.preventDefault();
      startCamera(form.dataset.camera, form);
    });
  });
  document.querySelectorAll("form.esp").forEach((form) => {
    form.addEventListener("submit", (event) => {
      event.preventDefault();
      saveEspIp(form.dataset.camera, form);
    });
    form.elements.ip.addEventListener("input", () => {
      form.dataset.edited = "true";
    });
  });
  CAMERAS.forEach((id) => {
    document.querySelector(`#stop-${id}`).addEventListener("click", () => stopCamera(id));
  });
  confidence.addEventListener("input", () => {
    confidenceValue.textContent = `${confidence.value}%`;
    save();
    pushConfidence();
  });
  sound.addEventListener("change", () => {
    soundOn = sound.checked;
    save();
  });
  document.querySelectorAll("form.connect input").forEach((field) => {
    field.addEventListener("change", save);
  });
  log.addEventListener("click", (event) => {
    const shot = event.target.closest("button.shot");
    if (!shot) return;
    openShot(shot.querySelector("img").src);
  });
  viewer.addEventListener("click", (event) => {
    if (event.target === viewer || event.target.closest("#viewer-close")) closeShot();
  });
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && !viewer.hidden) closeShot();
  });
}

async function startCamera(id, form) {
  const body = {
    ip: form.elements.ip.value.trim(),
    port: 554,
    username: ACCOUNTS[id].username,
    password: ACCOUNTS[id].password,
    stream: "stream2",
  };
  const startButton = document.querySelector(`#start-${id}`);
  pending[id] = true;
  startButton.disabled = true;
  setNote(id, "");
  try {
    const response = await fetch(`/api/cameras/${id}/start`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
    });
    const payload = await response.json().catch(() => ({}));
    if (!response.ok) {
      throw new Error(messageFrom(payload));
    }
    running[id] = true;
    const feed = document.querySelector(`#feed-${id}`);
    feed.hidden = false;
    feed.src = `/api/cameras/${id}/stream?ts=${Date.now()}`;
    document.querySelector(`#empty-${id}`).hidden = true;
    document.querySelector(`#stop-${id}`).disabled = false;
    save();
    unlockAudio();
  } catch (error) {
    setNote(id, error.message || "ما قدرنا نبدأ البث");
  } finally {
    pending[id] = false;
    startButton.disabled = running[id];
  }
}

async function stopCamera(id) {
  running[id] = false;
  hideFeed(id);
  document.querySelector(`#stop-${id}`).disabled = true;
  document.querySelector(`#start-${id}`).disabled = false;
  setNote(id, "");
  await fetch(`/api/cameras/${id}/stop`, { method: "POST" }).catch(() => {});
}

async function saveEspIp(id, form) {
  const button = form.querySelector("button");
  const note = document.querySelector(`#esp-note-${id}`);
  button.disabled = true;
  try {
    const response = await fetch(`/api/repellers/${id}/ip`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ ip: form.elements.ip.value.trim() }),
    });
    const payload = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(payload.detail || "ما قدرنا نحفظ العنوان");
    delete form.dataset.edited;
    renderEsp(id, payload);
    note.dataset.kind = "";
    note.textContent = "انحفظ العنوان";
  } catch (error) {
    note.dataset.kind = "bad";
    note.textContent = error.message;
  } finally {
    button.disabled = false;
  }
}

function renderEsp(id, device) {
  if (!device) return;
  const form = document.querySelector(`form.esp[data-camera="${id}"]`);
  if (!form.dataset.edited) form.elements.ip.value = device.ip;
  const state = document.querySelector(`#esp-state-${id}`);
  state.dataset.online = device.online;
  state.textContent = device.online ? "متصل" : "غير متصل";
}

function hideFeed(id) {
  const feed = document.querySelector(`#feed-${id}`);
  feed.removeAttribute("src");
  feed.hidden = true;
  document.querySelector(`#empty-${id}`).hidden = false;
  document.querySelector(`#flag-${id}`).hidden = true;
  document.querySelector(`#stage-${id}`).classList.remove("alarm");
}

async function refresh() {
  const response = await fetch("/api/status");
  if (!response.ok) throw new Error("status");
  const payload = await response.json();
  renderModel(payload.model);
  if (!payload.model.error && banner.dataset.kind === "bad") {
    banner.dataset.kind = "";
    banner.textContent = defaultHint;
  }
  CAMERAS.forEach((id) => {
    renderCamera(id, payload.cameras[id], payload.model);
    renderEsp(id, payload.repellers?.[id]);
  });
}

function renderModel(model) {
  if (model.ready) {
    boot.hidden = true;
    app.hidden = false;
    modelPill.dataset.state = "ready";
    modelText.textContent = "النموذج جاهز";
    return;
  }
  boot.hidden = false;
  app.hidden = true;
  if (model.error) {
    modelPill.dataset.state = "error";
    modelText.textContent = "النموذج ما تحمّل";
    bootText.textContent = model.error;
    return;
  }
  modelPill.dataset.state = "loading";
  modelText.textContent = "جاري تحميل المودل";
  bootText.textContent = "جاري تحميل المودل";
}

function renderCamera(id, camera, model) {
  const state = document.querySelector(`#state-${id}`);
  const serverStatus = camera?.status || "idle";
  if (serverStatus === "idle" && running[id]) {
    running[id] = false;
    hideFeed(id);
    document.querySelector(`#stop-${id}`).disabled = true;
    document.querySelector(`#start-${id}`).disabled = false;
  }
  state.dataset.status = serverStatus;
  state.textContent = STATUS_TEXT[serverStatus] || serverStatus;
  const meta = document.querySelector(`#meta-${id}`);
  const feed = document.querySelector(`#feed-${id}`);
  const empty = document.querySelector(`#empty-${id}`);
  if (serverStatus === "live") {
    if (!feed.getAttribute("src")) {
      feed.src = `/api/cameras/${id}/stream?ts=${Date.now()}`;
      running[id] = true;
      document.querySelector(`#stop-${id}`).disabled = false;
      document.querySelector(`#start-${id}`).disabled = true;
    }
    feed.hidden = false;
    empty.hidden = true;
    const active = (camera.active || [])
      .map((item) => `${item.label} ${Math.round(item.confidence * 100)}%`)
      .join(" · ");
    const detection = model.ready ? `الكشف ${camera.detectFps || 0}/ث` : "الكشف بينتظر النموذج";
    meta.textContent = active
      ? `ظاهر هلق: ${active} · البث ${camera.fps || 0}/ث`
      : `البث ${camera.fps || 0}/ث · ${detection}`;
    document.querySelector(`#flag-${id}`).hidden = !active;
    setNote(id, "");
  } else if (serverStatus === "error" || serverStatus === "reconnecting") {
    meta.textContent = serverStatus === "reconnecting" ? "عم يعيد المحاولة" : "ما في صورة";
    setNote(id, camera.message || "");
    if (!camera.fps) {
      feed.hidden = true;
      empty.hidden = false;
    }
    document.querySelector(`#flag-${id}`).hidden = true;
  } else if (serverStatus === "connecting") {
    meta.textContent = "عم يفتح البث...";
    document.querySelector(`#flag-${id}`).hidden = true;
  } else {
    meta.textContent = "ما في إطار بعد";
    document.querySelector(`#flag-${id}`).hidden = true;
  }
  document.querySelector(`#start-${id}`).disabled = running[id] || pending[id];
}

function listen() {
  const source = new EventSource("/api/events");
  source.onmessage = (message) => {
    const event = JSON.parse(message.data);
    addEvent(event, true);
  };
  source.onerror = () => {};
}

async function loadHistory() {
  const response = await fetch("/api/events/recent");
  if (!response.ok) return;
  const events = await response.json();
  events.forEach((event) => addEvent(event, false));
}

function addEvent(event, alertUser) {
  logEmpty.hidden = true;
  const item = document.createElement("li");
  const when = new Date(event.time);
  const stamp = Number.isNaN(when.getTime())
    ? event.time
    : when.toLocaleString("ar", { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit", second: "2-digit" });
  const image = document.createElement("img");
  image.alt = "لقطة الرصد";
  image.src = event.snapshot;
  const shot = document.createElement("button");
  shot.type = "button";
  shot.className = "shot";
  shot.setAttribute("aria-label", "عرض اللقطة كاملة");
  shot.append(image);
  const copy = document.createElement("div");
  copy.innerHTML = `<strong>${escapeHtml(event.cameraName)}</strong><span>${escapeHtml(event.label)} · ${Math.round(event.confidence * 100)}%</span><br><time>${escapeHtml(stamp)}</time>`;
  item.append(shot, copy);
  log.prepend(item);
  if (!alertUser) return;
  const stage = document.querySelector(`#stage-${event.camera}`);
  const flag = document.querySelector(`#flag-${event.camera}`);
  if (stage) {
    stage.classList.add("alarm");
    clearTimeout(alarmTimers[event.camera]);
    alarmTimers[event.camera] = setTimeout(() => stage.classList.remove("alarm"), 4000);
  }
  if (flag) flag.hidden = false;
  beep();
}

function openShot(src) {
  viewerImage.src = src;
  viewerImage.alt = "اللقطة كاملة";
  viewer.hidden = false;
}

function closeShot() {
  viewer.hidden = true;
  viewerImage.removeAttribute("src");
}

function pushConfidence() {
  clearTimeout(confidenceTimer);
  confidenceTimer = setTimeout(() => {
    fetch("/api/settings", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ confidence: Number(confidence.value) / 100 }),
    }).catch(() => {});
  }, 180);
}

function save() {
  const payload = {
    confidence: Number(confidence.value),
    sound: sound.checked,
  };
  CAMERAS.forEach((id) => {
    const form = document.querySelector(`form[data-camera="${id}"]`);
    payload[id] = Object.fromEntries(new FormData(form).entries());
  });
  localStorage.setItem(STORAGE_KEY, JSON.stringify(payload));
}

function restore() {
  let saved = null;
  try {
    saved = JSON.parse(localStorage.getItem(STORAGE_KEY) || "null");
  } catch {
    saved = null;
  }
  if (!saved) return;
  if (saved.confidence) {
    const level = Number(saved.confidence) === 28 ? 24 : saved.confidence;
    confidence.value = level;
    confidenceValue.textContent = `${level}%`;
  }
  if (typeof saved.sound === "boolean") {
    sound.checked = saved.sound;
    soundOn = saved.sound;
  }
  CAMERAS.forEach((id) => {
    const values = saved[id];
    if (!values) return;
    const form = document.querySelector(`form[data-camera="${id}"]`);
    Object.entries(values).forEach(([key, value]) => {
      const field = form.elements[key];
      if (field && value !== undefined) field.value = value;
    });
  });
  pushConfidence();
}

function setNote(id, text) {
  document.querySelector(`#note-${id}`).textContent = text || "";
}

function showBanner(text, bad) {
  banner.hidden = false;
  banner.dataset.kind = bad ? "bad" : "";
  banner.textContent = text;
}

function messageFrom(payload) {
  if (payload && typeof payload.detail === "string") return payload.detail;
  return "تأكد من الـ IP والحساب وحاول مرة ثانية";
}

function unlockAudio() {
  audioContext = audioContext || new AudioContext();
  if (audioContext.state === "suspended") audioContext.resume();
}

function beep() {
  if (!soundOn) return;
  unlockAudio();
  const now = audioContext.currentTime;
  const oscillator = audioContext.createOscillator();
  const gain = audioContext.createGain();
  oscillator.type = "sine";
  oscillator.frequency.setValueAtTime(880, now);
  oscillator.frequency.setValueAtTime(660, now + 0.12);
  gain.gain.setValueAtTime(0.04, now);
  gain.gain.exponentialRampToValueAtTime(0.001, now + 0.28);
  oscillator.connect(gain);
  gain.connect(audioContext.destination);
  oscillator.start(now);
  oscillator.stop(now + 0.3);
}

function escapeHtml(value) {
  return String(value)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}
