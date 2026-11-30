import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';

class PlatformIo {
  static const String _prefix = 'luxpryme_cache_';

  static Future<void> writeCacheString(String filename, String content) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_prefix$filename', content);
    } catch (_) {}
  }

  static Future<String?> readCacheString(String filename) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('$_prefix$filename');
    } catch (_) {
      return null;
    }
  }

  static String? readLocalFileSync(String path) => null;

  static void writeLocalFileSync(String path, String content) {}

  static Future<String?> saveBinaryToDocuments(String fileName, Uint8List bytes) async => null;

  static Future<String?> saveTextToDocuments(String fileName, String content) async => null;

  static Future<String?> savePdfWithWindowsDialog({
    required Uint8List pdfBytes,
    required String fileName,
  }) async =>
      null;
}
