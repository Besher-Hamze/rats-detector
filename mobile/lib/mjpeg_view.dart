import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'api.dart';

/// Shows a camera's live MJPEG stream while [active] is true.
class MjpegView extends StatefulWidget {
  const MjpegView({
    super.key,
    required this.api,
    required this.cameraId,
    required this.fps,
    required this.active,
    this.fit = BoxFit.contain,
  });

  final Api api;
  final String cameraId;
  final int fps;
  final bool active;
  final BoxFit fit;

  @override
  State<MjpegView> createState() => _MjpegViewState();
}

class _MjpegViewState extends State<MjpegView> {
  StreamSubscription<Uint8List>? _sub;
  Timer? _retry;
  ui.Image? _image;
  Uint8List? _pending;
  bool _decoding = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(MjpegView old) {
    super.didUpdateWidget(old);
    final changed = old.api != widget.api ||
        old.cameraId != widget.cameraId ||
        old.fps != widget.fps;
    if (changed) _close();
    _sync();
  }

  void _sync() {
    if (widget.active && _sub == null && _retry == null) {
      _open();
    } else if (!widget.active) {
      _close();
    }
  }

  void _open() {
    _retry = null;
    _sub = widget.api.frames(widget.cameraId, fps: widget.fps).listen(
      _onFrame,
      onError: (Object error) {
        if (!mounted) return;
        setState(() => _error = error is ApiException ? error.message : 'توقف البث');
        _scheduleRetry();
      },
      onDone: _scheduleRetry,
      cancelOnError: true,
    );
  }

  void _scheduleRetry() {
    _sub = null;
    if (!mounted || !widget.active) return;
    _retry = Timer(const Duration(seconds: 3), _open);
  }

  void _close() {
    _retry?.cancel();
    _retry = null;
    _sub?.cancel();
    _sub = null;
  }

  void _onFrame(Uint8List bytes) {
    _pending = bytes;
    if (!_decoding) _decodeNext();
  }

  Future<void> _decodeNext() async {
    final bytes = _pending;
    if (bytes == null) return;
    _pending = null;
    _decoding = true;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      final old = _image;
      setState(() {
        _image = frame.image;
        _error = null;
      });
      old?.dispose();
    } catch (_) {
      // A damaged frame; the next one replaces it.
    } finally {
      _decoding = false;
    }
    if (_pending != null && mounted) _decodeNext();
  }

  @override
  void dispose() {
    _close();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) {
      return Center(
        child: _error == null
            ? const CircularProgressIndicator(strokeWidth: 2)
            : Text(_error!, textAlign: TextAlign.center),
      );
    }
    return RawImage(image: image, fit: widget.fit, filterQuality: FilterQuality.medium);
  }
}
