import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/core/backup/encrypted_backup_envelope.dart';

void main() {
  const payload = '{"format":"ledgerpulse.backup","financialData":"private"}';
  const password = 'correct horse battery staple';

  test('encrypted local backup round-trips without exposing plaintext', () async {
    final encrypted = await EncryptedBackupEnvelope.encrypt(
      payload: payload,
      payloadType: 'ledger-backup',
      password: password,
      payloadLimitBytes: 1024,
    );

    expect(utf8.decode(encrypted), isNot(contains('financialData')));
    final restored = await EncryptedBackupEnvelope.decrypt(
      encryptedBytes: encrypted,
      expectedPayloadType: 'ledger-backup',
      password: password,
      payloadLimitBytes: 1024,
    );
    expect(restored, payload);
  });

  test('rejects a wrong password and a different export purpose', () async {
    final encrypted = await EncryptedBackupEnvelope.encrypt(
      payload: payload,
      payloadType: 'ledger-backup',
      password: password,
      payloadLimitBytes: 1024,
    );

    await expectLater(
      EncryptedBackupEnvelope.decrypt(
        encryptedBytes: encrypted,
        expectedPayloadType: 'ledger-backup',
        password: 'a different password value',
        payloadLimitBytes: 1024,
      ),
      throwsA(isA<FormatException>()),
    );
    await expectLater(
      EncryptedBackupEnvelope.decrypt(
        encryptedBytes: encrypted,
        expectedPayloadType: 'cloud-event-archive',
        password: password,
        payloadLimitBytes: 1024,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects tampered authenticated content and unsupported KDF parameters', () async {
    final encrypted = await EncryptedBackupEnvelope.encrypt(
      payload: payload,
      payloadType: 'ledger-backup',
      password: password,
      payloadLimitBytes: 1024,
    );
    final decoded = jsonDecode(utf8.decode(encrypted)) as Map<String, dynamic>;

    final changedCipherText = Map<String, dynamic>.from(decoded);
    final cipherText = changedCipherText['cipherText'] as String;
    changedCipherText['cipherText'] =
        '${cipherText.substring(0, cipherText.length - 1)}${cipherText.endsWith('A') ? 'B' : 'A'}';
    await expectLater(
      EncryptedBackupEnvelope.decrypt(
        encryptedBytes: utf8.encode(jsonEncode(changedCipherText)),
        expectedPayloadType: 'ledger-backup',
        password: password,
        payloadLimitBytes: 1024,
      ),
      throwsA(isA<FormatException>()),
    );

    final changedKdf = Map<String, dynamic>.from(decoded)
      ..['memoryKiB'] = 1;
    await expectLater(
      EncryptedBackupEnvelope.decrypt(
        encryptedBytes: utf8.encode(jsonEncode(changedKdf)),
        expectedPayloadType: 'ledger-backup',
        password: password,
        payloadLimitBytes: 1024,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects passwords shorter than twelve characters', () async {
    await expectLater(
      EncryptedBackupEnvelope.encrypt(
        payload: payload,
        payloadType: 'ledger-backup',
        password: 'short',
        payloadLimitBytes: 1024,
      ),
      throwsA(isA<FormatException>()),
    );
  });
}
