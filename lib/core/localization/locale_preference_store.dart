import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Stores only the user's language choice. No financial or account data is
/// written to this file. Values are strictly allow-listed on read and write.
class LocalePreferenceStore {
  static const _fileName = 'ledgerpulse_locale.pref';
  static const _supported = <String>{'en', 'ar'};

  Future<String?> read() async {
    try {
      final directory = await getApplicationSupportDirectory();
      final file = File('${directory.path}/$_fileName');
      if (!await file.exists()) return null;
      final value = (await file.readAsString()).trim();
      return _supported.contains(value) ? value : null;
    } on FileSystemException {
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String languageCode) async {
    if (!_supported.contains(languageCode)) return;
    try {
      final directory = await getApplicationSupportDirectory();
      await directory.create(recursive: true);
      final file = File('${directory.path}/$_fileName');
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(languageCode, flush: true);
      if (await file.exists()) await file.delete();
      await temporary.rename(file.path);
    } catch (_) {
      // Language persistence is best-effort and must never block the ledger.
    }
  }
}
