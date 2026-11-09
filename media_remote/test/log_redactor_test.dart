import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/logger/app_logger.dart';
import 'package:media_remote/core/logger/log_redactor.dart';

void main() {
  test('rahasia disamarkan sebelum masuk log', () {
    expect(LogRedactor.redact('Bearer abc.def'), 'Bearer ***');
    expect(LogRedactor.redact('pin=1234'), 'pin=***');
    final log = AppLogger()..warn(LogSource.signaling, 'hello pin=9876');
    expect(log.entries.single.message, 'hello pin=***');
  });
}
