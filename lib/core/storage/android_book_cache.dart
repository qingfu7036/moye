import 'dart:io';

import 'package:path/path.dart' as p;

/// Only the temporary copy returned for this picker/VIEW request can be
/// consumed. Desktop file paths and arbitrary document-provider paths never
/// become movable files. Unknown plugin layouts fall back to reading a stream.
class AndroidBookCache {
  AndroidBookCache._(this._file, this._picker);

  final File _file;
  final bool _picker;
  bool _consumed = false;

  static Future<AndroidBookCache?> forPicker(Directory root, String path) =>
      _check(root, path, picker: true);

  static Future<AndroidBookCache?> forOpen(Directory root, String path) =>
      _check(root, path, picker: false);

  static Future<AndroidBookCache?> _check(
    Directory root,
    String path, {
    required bool picker,
  }) async {
    if (!p.isAbsolute(path) ||
        p.normalize(path) != path ||
        !p.isWithin(root.path, path)) {
      return null;
    }
    final parts = p.split(p.relative(path, from: root.path));
    if (picker) {
      if (parts.length != 3 ||
          parts[0] != 'file_picker' ||
          !RegExp(r'^\d{13}$').hasMatch(parts[1])) {
        return null;
      }
    } else if (parts.length != 1 ||
        !RegExp(r'^open-book-\d+\.tmp$').hasMatch(parts.single)) {
      return null;
    }

    try {
      final file = File(path);
      final actual = await file.resolveSymbolicLinks();
      final expected = p.joinAll([await root.resolveSymbolicLinks(), ...parts]);
      if (!p.equals(actual, expected) ||
          await FileSystemEntity.type(path, followLinks: false) !=
              FileSystemEntityType.file) {
        return null;
      }
      return AndroidBookCache._(file, picker);
    } on FileSystemException {
      return null;
    }
  }

  /// A same-volume rename reuses the cached bytes. Android may put the
  /// cache and app files on different volumes, so copying is still supported.
  Future<bool> take(File staging) async {
    if (_consumed || await staging.exists()) return false;
    try {
      await _file.rename(staging.path);
      _consumed = true;
      return true;
    } on FileSystemException {
      return false;
    }
  }

  Future<void> release() async {
    try {
      if (!_consumed && await _file.exists()) {
        await _file.delete();
        _consumed = true;
      }
      // Only remove the empty timestamp folder. Never clear the shared
      // picker directory, which may also contain an in-flight backup.
      if (_picker) await _file.parent.delete();
    } on FileSystemException {
      // Busy files, nonempty directories and OS-evicted entries are harmless.
    }
  }
}
