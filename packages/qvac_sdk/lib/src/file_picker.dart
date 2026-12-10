import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:qvac/qvac.dart';
import 'package:qvac_sdk_platform_interface/qvac_sdk_platform_interface.dart';

import 'file_read_stub.dart' if (dart.library.io) 'file_read_io.dart';

/// A file the user chose with [QvacFilePicker], open for reading by this
/// app and by the QVAC worker until it is released or the app quits.
class QvacPickedFile {
  const QvacPickedFile({required this.path, required this.name, this.size, this.bookmark, String? originalPath})
    : originalPath = originalPath ?? path;

  factory QvacPickedFile.fromMap(Map<Object?, Object?> m) => QvacPickedFile(
    path: m['path'] as String? ?? '',
    originalPath: m['originalPath'] as String?,
    name: m['name'] as String? ?? '',
    size: (m['size'] as num?)?.toInt(),
    bookmark: m['bookmark'] as String?,
  );

  /// The path to read the file by and what `loadModel(modelSrc: ...)`
  /// takes. On macOS and iOS it is a link to the picked file in a folder of
  /// the app's own: QVAC checks a model by listing its folder, and the
  /// sandbox grants the picked file, not the folder it is in.
  final String path;

  /// Where the file the user picked really is, to show them.
  final String originalPath;

  /// Its name, such as `qwen3-4b-instruct-2507-q4_k_m.gguf`.
  final String name;

  /// Its size in bytes, when the system says.
  final int? size;

  /// Saved access to this file, for [QvacFilePicker.reopen] on a later
  /// launch: keep it with the app's settings. It names the file but grants
  /// nothing to another app. Null when the app lacks the entitlement for it
  /// (macOS: `com.apple.security.files.bookmarks.app-scope`).
  final String? bookmark;

  @override
  String toString() => 'QvacPickedFile($name)';
}

/// The system's file picker, for a model or any other file anywhere the user
/// chooses, in a sandboxed app: the Open panel on macOS, the Files picker on
/// iOS. What the user picks stays readable by the app and by the QVAC worker
/// (on macOS a Bare process in the app's sandbox, on iOS inside the app)
/// until [release] or the app quits; [reopen] opens it again on a later
/// launch, with no picker, from its [QvacPickedFile.bookmark].
///
/// A sandboxed macOS app needs two entitlements:
/// `com.apple.security.files.user-selected.read-only` and
/// `com.apple.security.files.bookmarks.app-scope`. On Android, Windows,
/// Linux and the web [isSupported] is false: Windows and Linux apps are not
/// sandboxed and take a path, and a browser cannot run the worker.
abstract final class QvacFilePicker {
  /// Model files QVAC loads: `gguf` and Whisper's `bin`.
  static const modelExtensions = ['gguf', 'bin'];

  /// Images the image, OCR and classification models read.
  static const imageExtensions = ['png', 'jpg', 'jpeg'];

  /// True on macOS and iOS.
  static bool get isSupported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.iOS);

  /// Shows the picker for one file with one of [extensions] (all files when
  /// empty), with [title] as its prompt. Null when the user cancels.
  static Future<QvacPickedFile?> pick({List<String> extensions = const [], String? title}) async {
    final reply = await _invoke(() => QvacSdkPlatform.instance.pickFile(extensions: extensions, title: title));
    return reply == null ? null : QvacPickedFile.fromMap(reply);
  }

  /// Opens a file chosen on an earlier launch from its [bookmark], with no
  /// picker. The returned file may carry a new bookmark: keep that one.
  /// Throws a [QvacException] with code `FILE_ACCESS_LOST` when the file was
  /// moved or deleted since.
  static Future<QvacPickedFile> reopen(String bookmark) async =>
      QvacPickedFile.fromMap(await _invoke(() => QvacSdkPlatform.instance.reopenFile(bookmark)));

  /// Gives up access to [file]: neither the app nor the worker can read it
  /// after this, until it is picked or reopened again.
  static Future<void> release(QvacPickedFile file) => _invoke(() => QvacSdkPlatform.instance.releaseFile(file.path));

  /// Picks one file and reads it whole, then releases it: for images and
  /// recordings to send to a model. Null when the user cancels.
  static Future<Uint8List?> pickBytes({List<String> extensions = const [], String? title}) async {
    final file = await pick(extensions: extensions, title: title);
    if (file == null) return null;
    try {
      return await readPickedFile(file.path);
    } finally {
      await release(file);
    }
  }

  static Future<T> _invoke<T>(Future<T> Function() call) async {
    if (!isSupported) {
      throw const QvacException(
        'Choosing a file this way works on macOS and iOS. Here, enter the file\'s path instead.',
        code: 'PICKER_UNAVAILABLE',
      );
    }
    try {
      return await call();
    } on PlatformException catch (e) {
      if (e.code == 'FILE_ACCESS_LOST') {
        throw QvacException(
          'The file chosen before cannot be opened any more: it was moved, renamed or deleted. Choose it again.',
          code: 'FILE_ACCESS_LOST',
          details: {'reason': ?e.details},
        );
      }
      throw QvacException(
        'The file could not be opened. Choose it again.',
        code: e.code,
        details: {'reason': ?e.message, 'details': ?e.details},
      );
    } on MissingPluginException {
      throw const QvacException(
        'Choosing a file needs the qvac_sdk plugin in this app. Rebuild the app, then try again.',
        code: 'PICKER_UNAVAILABLE',
      );
    }
  }
}
