/// Policy interface for validating TLS / HTTPS certificates and host fingerprints.
abstract class TlsSecurityPolicy {
  /// Validates whether the given [host] and optional [fingerprint] are trusted.
  bool isCertificateValid(String host, String? fingerprint);
}

/// Enforces explicit SHA-256 certificate fingerprint pinning for target hosts.
class FingerprintPinningPolicy implements TlsSecurityPolicy {
  const FingerprintPinningPolicy({required this.pinnedFingerprints});

  /// Map of hostname to expected SHA-256 fingerprint strings (case-insensitive hex).
  final Map<String, String> pinnedFingerprints;

  @override
  bool isCertificateValid(String host, String? fingerprint) {
    final expected = pinnedFingerprints[host.toLowerCase()];
    if (expected == null) {
      // Host is not pinned; defer to platform OS trust store
      return true;
    }
    if (fingerprint == null) return false;
    return expected
        .replaceAll(':', '')
        .equalsIgnoreCase(fingerprint.replaceAll(':', ''));
  }
}

extension on String {
  bool equalsIgnoreCase(String other) => toLowerCase() == other.toLowerCase();
}
