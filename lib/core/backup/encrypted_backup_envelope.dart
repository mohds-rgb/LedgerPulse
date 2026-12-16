import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Authenticated, password-protected container for portable LedgerPulse files.
///
/// The inner LedgerBackup and CloudEventArchive JSON formats remain unchanged.
class EncryptedBackupEnvelope {
  EncryptedBackupEnvelope._();

  static const String formatName = 'ledgerpulse.encrypted-export';
  static const int formatVersion = 1;
  static const String cipherName = 'AES-256-GCM';
  static const String kdfName = 'Argon2id';
  static const int memoryKiB = 19 * 1024;
  static const int iterations = 2;
  static const int parallelism = 1;
  static const int keyLengthBytes = 32;
  static const int saltLengthBytes = 16;
  static const int nonceLengthBytes = 12;
  static const int macLengthBytes = 16;
  static const int maxPayloadBytes = 50 * 1024 * 1024;
  static const int maxEnvelopeBytes = 70 * 1024 * 1024;

  static final _cipher = AesGcm.with256bits();

  static Future<List<int>> encrypt({
    required String payload,
    required String payloadType,
    required String password,
    int payloadLimitBytes = maxPayloadBytes,
  }) async {
    _validatePassword(password);
    _validatePayloadType(payloadType);

    final clearBytes = utf8.encode(payload);
    if (clearBytes.isEmpty || clearBytes.length > payloadLimitBytes ||
        clearBytes.length > maxPayloadBytes) {
      throw const FormatException('The export payload is empty or too large.');
    }

    final random = Random.secure();
    final salt = List<int>.generate(saltLengthBytes, (_) => random.nextInt(256));
    final nonce = List<int>.generate(nonceLengthBytes, (_) => random.nextInt(256));
    final header = _header(payloadType: payloadType, salt: salt, nonce: nonce);
    final aad = utf8.encode(jsonEncode(header));

    final key = await _deriveKey(password, salt);
    final secretBox = await _cipher.encrypt(
      clearBytes,
      secretKey: key,
      nonce: nonce,
      aad: aad,
    );

    final envelope = <String, Object>{
      ...header,
      'cipherText': base64Encode(secretBox.cipherText),
      'mac': base64Encode(secretBox.mac.bytes),
    };
    final encoded = utf8.encode(jsonEncode(envelope));
    if (encoded.length > maxEnvelopeBytes) {
      throw const FormatException('The encrypted export exceeds the safe file size limit.');
    }
    return encoded;
  }

  static Future<String> decrypt({
    required List<int> encryptedBytes,
    required String expectedPayloadType,
    required String password,
    int payloadLimitBytes = maxPayloadBytes,
  }) async {
    _validatePassword(password);
    _validatePayloadType(expectedPayloadType);
    if (encryptedBytes.isEmpty || encryptedBytes.length > maxEnvelopeBytes) {
      throw const FormatException('The encrypted export is empty or too large.');
    }

    late final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(encryptedBytes, allowMalformed: false));
    } on FormatException {
      throw const FormatException('The encrypted export is invalid or unsupported.');
    }
    if (decoded is! Map) {
      throw const FormatException('The encrypted export is invalid or unsupported.');
    }
    final map = Map<String, dynamic>.from(decoded);
    const expectedFields = <String>{
      'format', 'formatVersion', 'payloadType', 'cipher', 'kdf',
      'memoryKiB', 'iterations', 'parallelism', 'salt', 'nonce',
      'cipherText', 'mac',
    };
    if (map.keys.toSet().length != expectedFields.length ||
        !map.keys.toSet().containsAll(expectedFields)) {
      throw const FormatException('The encrypted export is invalid or unsupported.');
    }

    if (map['format'] != formatName ||
        map['formatVersion'] != formatVersion ||
        map['cipher'] != cipherName ||
        map['kdf'] != kdfName ||
        map['payloadType'] != expectedPayloadType ||
        map['memoryKiB'] != memoryKiB ||
        map['iterations'] != iterations ||
        map['parallelism'] != parallelism) {
      throw const FormatException('The encrypted export is invalid or unsupported.');
    }

    try {
      final salt = base64Decode(_requiredString(map, 'salt'));
      final nonce = base64Decode(_requiredString(map, 'nonce'));
      final cipherText = base64Decode(_requiredString(map, 'cipherText'));
      final macBytes = base64Decode(_requiredString(map, 'mac'));
      if (salt.length != saltLengthBytes ||
          nonce.length != nonceLengthBytes ||
          macBytes.length != macLengthBytes ||
          cipherText.isEmpty ||
          cipherText.length > payloadLimitBytes ||
          cipherText.length > maxPayloadBytes) {
        throw const FormatException('The encrypted export is invalid or unsupported.');
      }

      final header = _header(payloadType: expectedPayloadType, salt: salt, nonce: nonce);
      final aad = utf8.encode(jsonEncode(header));
      final key = await _deriveKey(password, salt);
      final clearBytes = await _cipher.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
        secretKey: key,
        aad: aad,
      );
      if (clearBytes.isEmpty || clearBytes.length > payloadLimitBytes) {
        throw const FormatException('The decrypted export exceeds the safe size limit.');
      }
      return utf8.decode(clearBytes, allowMalformed: false);
    } on FormatException {
      rethrow;
    } catch (_) {
      // Do not distinguish a wrong password from modified or damaged content.
      throw const FormatException('The password is incorrect or the encrypted export is damaged.');
    }
  }

  static Map<String, Object> _header({
    required String payloadType,
    required List<int> salt,
    required List<int> nonce,
  }) =>
      <String, Object>{
        'format': formatName,
        'formatVersion': formatVersion,
        'payloadType': payloadType,
        'cipher': cipherName,
        'kdf': kdfName,
        'memoryKiB': memoryKiB,
        'iterations': iterations,
        'parallelism': parallelism,
        'salt': base64Encode(salt),
        'nonce': base64Encode(nonce),
      };

  static Future<SecretKey> _deriveKey(String password, List<int> salt) {
    return Argon2id(
      memory: memoryKiB,
      iterations: iterations,
      parallelism: parallelism,
      hashLength: keyLengthBytes,
    ).deriveKeyFromPassword(password: password, nonce: salt);
  }

  static void _validatePassword(String password) {
    if (password.length < 12 || password.length > 1024) {
      throw const FormatException('The backup password must contain 12 to 1024 characters.');
    }
  }

  static void _validatePayloadType(String payloadType) {
    if (payloadType != 'ledger-backup' && payloadType != 'cloud-event-archive') {
      throw const FormatException('Unsupported encrypted export type.');
    }
  }

  static String _requiredString(Map<String, dynamic> map, String key) {
    final value = map[key];
    if (value is! String || value.isEmpty || value.length > maxEnvelopeBytes * 2) {
      throw const FormatException('The encrypted export is invalid or unsupported.');
    }
    return value;
  }
}
