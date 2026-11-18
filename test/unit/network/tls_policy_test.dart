import 'package:flutter_offline_first_starter/core/network/tls_security_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TLS Certificate & Fingerprint Pinning', () {
    test('validates pinned SHA-256 fingerprints correctly ignoring colon formatting', () {
      const policy = FingerprintPinningPolicy(
        pinnedFingerprints: {
          'api.example.com': 'AA:BB:CC:DD:EE:FF:11:22:33:44:55:66:77:88:99:00',
        },
      );

      // Matches with identical colons
      expect(
        policy.isCertificateValid(
          'api.example.com',
          'AA:BB:CC:DD:EE:FF:11:22:33:44:55:66:77:88:99:00',
        ),
        isTrue,
      );

      // Matches without colons
      expect(
        policy.isCertificateValid(
          'api.example.com',
          'aabbccddeeff11223344556677889900',
        ),
        isTrue,
      );

      // Rejects mismatched fingerprint
      expect(
        policy.isCertificateValid('api.example.com', 'wrong-fingerprint'),
        isFalse,
      );

      // Unpinned hosts pass through to platform trust store
      expect(
        policy.isCertificateValid('unpinned.com', 'any-fingerprint'),
        isTrue,
      );
    });
  });
}
