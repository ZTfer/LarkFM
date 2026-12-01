import 'package:flutter_test/flutter_test.dart';
import 'package:larkfm/core/utils/app_exception.dart';
import 'package:larkfm/core/utils/outbound_url_policy.dart';

void main() {
  test('allows public https hosts', () {
    final uri = OutboundURLPolicy.require('https://cdn.example.com/ep.mp3');
    expect(uri.host, 'cdn.example.com');
  });

  test('rejects private, loopback, and link-local targets', () {
    const blocked = [
      'http://127.0.0.1/feed',
      'http://10.1.2.3/feed',
      'http://192.168.1.9/a.mp3',
      'http://169.254.169.254/latest',
      'http://localhost/feed',
      'https://printer.local/feed',
      'file:///etc/passwd',
    ];
    for (final raw in blocked) {
      expect(
        () => OutboundURLPolicy.require(raw),
        throwsA(isA<AppException>()),
        reason: raw,
      );
    }
  });

  test('rejects a redirect onto a private host', () {
    final base = Uri.parse('https://feeds.example.com/show');
    expect(
      () => OutboundURLPolicy.requireResolved(base, 'http://127.0.0.1/secret'),
      throwsA(isA<AppException>()),
    );
  });
}
