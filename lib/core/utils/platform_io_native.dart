import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class PlatformIo {
  static Directory? _cacheDir;

  static Future<Directory> _getCacheDirectory() async {
    if (_cacheDir != null) return _cacheDir!;

    try {
      if (!kIsWeb) {
        final docsDir = await getApplicationDocumentsDirectory();
        final dir = Directory('${docsDir.path}/luxpryme_offline_cache');
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        _cacheDir = dir;
        return _cacheDir!;
      }
    } catch (e) {
      debugPrint('Aviso: path_provider indisponível, usando fallback de diretório local: $e');
    }

    final fallback = Directory('.luxpryme_cache');
    if (!fallback.existsSync()) {
      fallback.createSync(recursive: true);
    }
    _cacheDir = fallback;
    return _cacheDir!;
  }

  static Future<void> writeCacheString(String filename, String content) async {
    final dir = await _getCacheDirectory();
    final file = File('${dir.path}/$filename');
    await file.writeAsString(content);
  }

  static Future<String?> readCacheString(String filename) async {
    final dir = await _getCacheDirectory();
    final file = File('${dir.path}/$filename');
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  static String? readLocalFileSync(String path) {
    try {
      final file = File(path);
      if (file.existsSync()) {
        return file.readAsStringSync();
      }
    } catch (_) {}
    return null;
  }

  static void writeLocalFileSync(String path, String content) {
    try {
      final file = File(path);
      file.writeAsStringSync(content);
    } catch (_) {}
  }

  static Future<String?> saveBinaryToDocuments(String fileName, Uint8List bytes) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final file = File('${docs.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> saveTextToDocuments(String fileName, String content) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final file = File('${docs.path}/$fileName');
      await file.writeAsString(content);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> savePdfWithWindowsDialog({
    required Uint8List pdfBytes,
    required String fileName,
  }) async {
    if (!Platform.isWindows) return null;

    String defaultDirPath;
    try {
      final downloadsDir = await getDownloadsDirectory();
      if (downloadsDir != null && await downloadsDir.exists()) {
        defaultDirPath = downloadsDir.path;
      } else {
        final docsDir = await getApplicationDocumentsDirectory();
        defaultDirPath = docsDir.path;
      }
    } catch (_) {
      final docsDir = await getApplicationDocumentsDirectory();
      defaultDirPath = docsDir.path;
    }

    String? targetPath;
    try {
      final safeFileName = fileName.replaceAll("'", '');
      final safeDir = defaultDirPath.replaceAll("'", "''");
      final psScript = '''
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Windows.Forms
\$dlg = New-Object System.Windows.Forms.SaveFileDialog
\$dlg.Title = 'Exportar Relatorio como PDF'
\$dlg.Filter = 'Arquivo PDF (*.pdf)|*.pdf'
\$dlg.DefaultExt = 'pdf'
\$dlg.AddExtension = \$true
\$dlg.FileName = '$safeFileName'
\$dlg.InitialDirectory = '$safeDir'
\$owner = New-Object System.Windows.Forms.Form -Property @{TopMost = \$true; ShowInTaskbar = \$false}
\$res = \$dlg.ShowDialog(\$owner)
\$owner.Dispose()
if (\$res -eq [System.Windows.Forms.DialogResult]::OK) {
  Write-Output \$dlg.FileName
} else {
  Write-Output '__CANCELLED__'
}
''';
      final result = await Process.run(
        'powershell',
        ['-NoProfile', '-Sta', '-Command', psScript],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );

      final output = result.stdout.toString().trim();
      if (output == '__CANCELLED__') {
        return null;
      }
      if (result.exitCode == 0 && output.isNotEmpty) {
        targetPath = output.split(RegExp(r'[\r\n]+')).last.trim();
      }
    } catch (_) {}

    targetPath ??= '$defaultDirPath${Platform.pathSeparator}$fileName';
    if (!targetPath.toLowerCase().endsWith('.pdf')) {
      targetPath = '$targetPath.pdf';
    }

    final file = File(targetPath);
    await file.writeAsBytes(pdfBytes, flush: true);

    try {
      await Process.run('cmd', ['/c', 'start', '', targetPath]);
    } catch (_) {}

    return targetPath;
  }
}
