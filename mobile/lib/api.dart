import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class ApiException implements Exception {
  ApiException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Client for the detection server running on the laptop, reached through ngrok.
class Api {
  Api(this.base);

  final Uri base;
  final http.Client _client = http.Client();

  /// ngrok shows a warning page to browsers unless this header is present.
  static const headers = {'ngrok-skip-browser-warning': '1'};

  static Uri? parseBase(String input) {
    var text = input.trim();
    if (text.isEmpty) return null;
    if (!text.contains('://')) text = 'https://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    return Uri(scheme: uri.scheme, host: uri.host, port: uri.hasPort ? uri.port : null);
  }

  Uri url(String path, [Map<String, String>? query]) =>
      base.replace(path: path, queryParameters: query);

  Future<Map<String, dynamic>> getJson(String path) async {
    final response = await _guard(() => _client.get(url(path), headers: headers));
    return _decode(response) as Map<String, dynamic>;
  }

  Future<List<dynamic>> getList(String path) async {
    final response = await _guard(() => _client.get(url(path), headers: headers));
    return _decode(response) as List<dynamic>;
  }

  Future<Map<String, dynamic>> postJson(String path, [Object? body]) async {
    final response = await _guard(() => _client.post(
          url(path),
          headers: {...headers, 'Content-Type': 'application/json'},
          body: jsonEncode(body ?? {}),
        ));
    return _decode(response) as Map<String, dynamic>;
  }

  /// Server-sent events as decoded JSON objects. Ends with an error when the
  /// connection drops or stays silent for [idle].
  Stream<Map<String, dynamic>> events(String path, {required Duration idle}) async* {
    final client = http.Client();
    try {
      final request = http.Request('GET', url(path))
        ..headers.addAll({...headers, 'Accept': 'text/event-stream'});
      final response = await _guard(() => client.send(request));
      if (response.statusCode != 200) {
        final body = await response.stream.bytesToString();
        throw ApiException(describe(response.statusCode, body, response.headers));
      }
      final data = StringBuffer();
      final lines = response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(idle);
      await for (final line in lines) {
        if (line.isEmpty) {
          if (data.isNotEmpty) {
            yield jsonDecode(data.toString()) as Map<String, dynamic>;
            data.clear();
          }
        } else if (line.startsWith('data:')) {
          data.write(line.substring(5).trimLeft());
        }
      }
    } on TimeoutException {
      throw ApiException('انقطع الاتصال بالسيرفر');
    } on http.ClientException {
      throw ApiException('انقطع الاتصال بالسيرفر');
    } on SocketException {
      throw ApiException('انقطع الاتصال بالسيرفر');
    } finally {
      client.close();
    }
  }

  /// JPEG frames of a camera's MJPEG stream.
  Stream<Uint8List> frames(String cameraId, {required int fps}) async* {
    final client = http.Client();
    try {
      final request = http.Request(
        'GET',
        url('/api/cameras/$cameraId/stream', {
          'fps': '$fps',
          'ts': '${DateTime.now().millisecondsSinceEpoch}',
        }),
      )..headers.addAll(headers);
      final response = await _guard(() => client.send(request));
      if (response.statusCode != 200) {
        final body = await response.stream.bytesToString();
        throw ApiException(describe(response.statusCode, body, response.headers));
      }
      final parser = MjpegParser();
      await for (final chunk in response.stream.timeout(const Duration(seconds: 20))) {
        for (final frame in parser.add(chunk)) {
          yield frame;
        }
      }
    } on TimeoutException {
      throw ApiException('توقف البث');
    } on http.ClientException {
      throw ApiException('توقف البث');
    } on SocketException {
      throw ApiException('توقف البث');
    } finally {
      client.close();
    }
  }

  void close() => _client.close();

  static Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call().timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw ApiException('السيرفر لا يستجيب. تأكد من تشغيل اللابتوب وngrok.');
    } on SocketException {
      throw ApiException('تعذّر الوصول إلى السيرفر. تأكد من الإنترنت ومن الرابط.');
    } on http.ClientException {
      throw ApiException('تعذّر الوصول إلى السيرفر. تأكد من الإنترنت ومن الرابط.');
    } on HandshakeException {
      throw ApiException('تعذّر إنشاء اتصال آمن مع الرابط.');
    }
  }

  static Object _decode(http.Response response) {
    final body = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(describe(response.statusCode, body, response.headers));
    }
    try {
      return jsonDecode(body) as Object;
    } on FormatException {
      throw ApiException('الرابط لا يشير إلى سيرفر كاشف الجرذان.');
    }
  }

  static String describe(int status, String body, Map<String, String> headers) {
    final code = headers['ngrok-error-code'] ??
        RegExp(r'ERR_NGROK_\d+').firstMatch(body)?.group(0) ??
        '';
    if (code.contains('3200')) {
      return 'نفق ngrok متوقف. شغّل ngrok على اللابتوب أو تأكد من الرابط.';
    }
    if (code.contains('8012')) {
      return 'ngrok يعمل لكن سيرفر الكشف متوقف. شغّل run.bat على اللابتوب.';
    }
    if (code.contains('725') || code.contains('727')) {
      return 'انتهت حصة ngrok المجانية لهذا الشهر.';
    }
    if (code.isNotEmpty) return 'خطأ من ngrok ($code)';
    try {
      final detail = (jsonDecode(body) as Map<String, dynamic>)['detail'];
      if (detail is String) return detail;
    } catch (_) {}
    if (status == 404) return 'السيرفر قديم أو الرابط خاطئ. أعد تشغيل run.bat بعد التحديث.';
    return 'خطأ من السيرفر ($status)';
  }
}

/// Splits a multipart MJPEG byte stream into JPEG frames (SOI..EOI markers).
class MjpegParser {
  static const _maxBuffer = 8 * 1024 * 1024;

  Uint8List _buffer = Uint8List(0);
  int _scan = 0;
  int _start = -1;

  List<Uint8List> add(List<int> chunk) {
    final merged = Uint8List(_buffer.length + chunk.length)
      ..setAll(0, _buffer)
      ..setAll(_buffer.length, chunk);
    _buffer = merged;
    final frames = <Uint8List>[];
    var i = _scan;
    while (i < _buffer.length - 1) {
      if (_buffer[i] == 0xFF) {
        final marker = _buffer[i + 1];
        if (_start < 0 && marker == 0xD8) {
          _start = i;
          i += 2;
          continue;
        }
        if (_start >= 0 && marker == 0xD9) {
          frames.add(Uint8List.sublistView(_buffer, _start, i + 2));
          _start = -1;
          i += 2;
          continue;
        }
      }
      i++;
    }
    final keepFrom = _start >= 0 ? _start : max(0, _buffer.length - 1);
    _buffer = Uint8List.fromList(_buffer.sublist(min(keepFrom, _buffer.length)));
    _scan = max(0, i - keepFrom);
    if (_start >= 0) _start = 0;
    if (_buffer.length > _maxBuffer) {
      _buffer = Uint8List(0);
      _scan = 0;
      _start = -1;
    }
    return frames;
  }
}
