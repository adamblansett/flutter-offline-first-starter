import 'package:flutter_offline_first_starter/core/security/database_key_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DatabaseKeyManager (SQLCipher Encryption at Rest)', () {
    test('generates cryptographically secure 256-bit passphrases', () {
      final key1 = DatabaseKeyManager.generateSecurePassphrase();
      final key2 = DatabaseKeyManager.generateSecurePassphrase();

      expect(key1.length, 64); // 32 bytes hex encoded = 64 characters
      expect(key2.length, 64);
      expect(key1, isNot(equals(key2)));
      expect(DatabaseKeyManager.validatePassphraseEntropy(key1), isTrue);
    });

    test('builds compliant SQLCipher pragmas with proper escaping', () {
      const pass = "secret'key";
      final pragmas = DatabaseKeyManager.buildSqlCipherPragmas(pass);

      expect(pragmas.length, 2);
      expect(pragmas[0], "PRAGMA key = 'secret''key';");
      expect(pragmas[1], 'PRAGMA cipher_memory_security = ON;');
    });
  });
}
