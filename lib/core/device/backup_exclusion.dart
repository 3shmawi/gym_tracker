import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gym_tracker/core/monitoring/monitoring.dart';

/// Keeps a folder out of the phone's cloud backup. iOS: the folder gets
/// `isExcludedFromBackup` (AppDelegate.swift, channel `azm/backup_exclusion`).
/// Android needs no call: `data_extraction_rules.xml` and `backup_rules.xml`
/// leave `body_photos/` and `private/` out. Used for the progress photos
/// (docs/designs/body_progress.md §3.4) and the private database
/// (docs/designs/private_phone_data.md).
abstract final class BackupExclusion {
  static const channel = MethodChannel('azm/backup_exclusion');

  /// Never throws and never logs the path: a failure is reported without it
  /// and the folder just stays in the backup. True when the folder is
  /// excluded (or needs no call).
  static Future<bool> exclude(Directory dir) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return true;
    try {
      return await channel.invokeMethod<bool>('exclude', dir.path) ?? false;
    } on Object catch (error, stack) {
      // Only the kind of error is reported, never the message (it may quote
      // the path).
      unawaited(
        Monitoring.captureException(
          StateError('backup exclusion failed: ${error.runtimeType}'),
          stack,
        ),
      );
      return false;
    }
  }
}
