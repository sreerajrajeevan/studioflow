import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

/// Production error handling without a third-party crash service:
///
/// - Every uncaught Flutter/framework and async error is appended to a
///   small rotating log on the device (`logs/errors.log`, ≤ 256 KB, one
///   previous file kept), which the owner can share from Settings for
///   support. No data leaves the device unless they share it.
/// - In release builds a broken widget shows a calm "something went
///   wrong" card instead of the red debug screen, so one faulty panel
///   never takes the whole counter down.
abstract final class ErrorReporting {
  static File? _logFile;
  static const _maxBytes = 256 * 1024;

  static Future<void> install() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/logs');
      if (!await dir.exists()) await dir.create(recursive: true);
      _logFile = File('${dir.path}/errors.log');
    } catch (_) {
      _logFile = null; // Logging is best-effort.
    }

    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      record(details.exception, details.stack, context: 'flutter');
      if (kDebugMode) {
        previous?.call(details);
      }
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      record(error, stack, context: 'async');
      return true; // handled: keep the app running
    };
    if (kReleaseMode) {
      ErrorWidget.builder = (details) => const _FriendlyErrorCard();
    }
  }

  /// Appends one entry to the log. Never throws.
  static void record(Object error, StackTrace? stack, {String context = ''}) {
    final file = _logFile;
    if (file == null) return;
    final entry = StringBuffer()
      ..writeln('--- ${DateTime.now().toIso8601String()} [$context]')
      ..writeln(error)
      ..writeln(stack ?? '');
    unawaited(_append(file, entry.toString()));
  }

  static Future<void> _append(File file, String text) async {
    try {
      if (await file.exists() && await file.length() > _maxBytes) {
        final old = File('${file.path}.1');
        if (await old.exists()) await old.delete();
        await file.rename(old.path);
      }
      await file.writeAsString(text, mode: FileMode.append, flush: true);
    } catch (_) {
      // Best-effort.
    }
  }

  /// The current log file, if anything has been recorded.
  static Future<File?> logFile() async {
    final file = _logFile;
    if (file == null || !await file.exists()) return null;
    return file;
  }
}

class _FriendlyErrorCard extends StatelessWidget {
  const _FriendlyErrorCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF3F2),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFECDCA)),
      ),
      child: const Text(
        'Something went wrong showing this part of the screen. Your data is '
        'safe. Go back and try again — if it keeps happening, share the '
        'diagnostics from Settings → Data.',
        style: TextStyle(color: Color(0xFF7A271A), fontSize: 13),
        textDirection: TextDirection.ltr,
      ),
    );
  }
}
