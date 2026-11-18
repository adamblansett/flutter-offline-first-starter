import 'dart:math';
import 'dart:typed_data';

/// Cryptographic key manager for SQLite database-at-rest encryption (SQLCipher).
class DatabaseKeyManager {
  const DatabaseKeyManager();

  /// Generates a cryptographically strong 256-bit passphrase (encoded as hex).
  static String generateSecurePassphrase({int byteLength = 32}) {
    final random = Random.secure();
    final bytes = Uint8List(byteLength);
    for (int i = 0; i < byteLength; i++) {
      bytes[i] = random.nextInt(256);
    }
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Formats the SQLCipher PRAGMA statements required to unlock an encrypted database.
  static List<String> buildSqlCipherPragmas(String passphrase) {
    final escapedPassphrase = passphrase.replaceAll("'", "''");
    return [
      "PRAGMA key = '$escapedPassphrase';",
      'PRAGMA cipher_memory_security = ON;',
    ];
  }

  /// Verifies that a given passphrase meets minimum entropy requirements (>= 16 characters).
  static bool validatePassphraseEntropy(String passphrase) {
    return passphrase.length >= 16;
  }
}
