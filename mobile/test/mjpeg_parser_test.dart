import 'dart:typed_data';

import 'package:app/api.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> part(List<int> jpeg) => [
      ...'--frame\r\nContent-Type: image/jpeg\r\n\r\n'.codeUnits,
      ...jpeg,
      ...'\r\n'.codeUnits,
    ];

void main() {
  final a = [0xFF, 0xD8, 1, 2, 3, 0xFF, 0xD9];
  final b = [0xFF, 0xD8, 9, 0xFF, 0x00, 8, 0xFF, 0xD9];

  test('splits frames that arrive in one chunk', () {
    final frames = MjpegParser().add([...part(a), ...part(b)]);
    expect(frames, [a, b]);
  });

  test('handles markers split across chunks byte by byte', () {
    final parser = MjpegParser();
    final out = <Uint8List>[];
    for (final byte in [...part(a), ...part(b), ...part(a)]) {
      out.addAll(parser.add([byte]));
    }
    expect(out, [a, b, a]);
  });

  test('parses server base urls', () {
    expect(Api.parseBase('abc.ngrok-free.dev/')!.toString(), 'https://abc.ngrok-free.dev');
    expect(Api.parseBase('http://10.0.2.2:8000/x?y')!.toString(), 'http://10.0.2.2:8000');
    expect(Api.parseBase('  '), isNull);
    expect(Api.parseBase('ftp://x'), isNull);
  });

  test('explains ngrok errors', () {
    expect(Api.describe(404, 'ERR_NGROK_3200', {}), contains('ngrok'));
    expect(Api.describe(502, '', {'ngrok-error-code': 'ERR_NGROK_8012'}), contains('run.bat'));
    expect(Api.describe(400, '{"detail":"خطأ"}', {}), 'خطأ');
  });
}
