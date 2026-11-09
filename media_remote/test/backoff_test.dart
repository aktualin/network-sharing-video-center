import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/features/signaling/signaling_client.dart';

void main() {
  test('backoff reconnect 1, 2, 5, lalu 10 detik terus', () {
    expect([for (var i = 1; i <= 6; i++) SignalingClient.backoffFor(i)], [1, 2, 5, 10, 10, 10]);
    expect(SignalingClient.backoffFor(0), 1);
  });
}
