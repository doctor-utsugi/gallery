import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../sources/local_fs.dart';
import '../sources/source.dart';

/// File operations backed by the Linux runner's "gallery/desktop" channel.
class Desktop {
  static const _channel = MethodChannel('gallery/desktop');

  /// Copy, move, trash and "show in folder" only work on local files on Linux.
  static bool canManage(MediaSource source) =>
      Platform.isLinux && source is LocalFsSource;

  /// Puts the files on the system clipboard, ready to paste in a file manager.
  static Future<bool> copyFiles(List<String> paths) async =>
      await _channel.invokeMethod<bool>('copyFiles', {'paths': paths}) ?? false;

  /// Opens the file's folder in the file manager with the file selected.
  static Future<bool> showInFileManager(String path) async =>
      await _channel.invokeMethod<bool>('showInFileManager', {'path': path}) ??
      false;

  /// Moves the files to the desktop trash. Returns the paths that failed.
  static Future<List<String>> trash(List<String> paths) async =>
      (await _channel.invokeListMethod<String>('trash', {'paths': paths})) ??
      const [];

  /// The system folder picker; null when cancelled.
  static Future<String?> pickFolder({
    String? start,
    String title = 'Move to',
    String accept = 'Move here',
  }) => _channel.invokeMethod<String>('pickFolder', {
    'start': ?start,
    'title': title,
    'accept': accept,
  });

  /// Moves the files into [dir], renaming on name clashes. Returns the old
  /// paths that were moved.
  static Future<List<String>> move(List<String> paths, String dir) async {
    final moved = <String>[];
    for (final path in paths) {
      if (p.equals(p.dirname(path), dir)) continue;
      try {
        final target = _freeName(dir, p.basename(path));
        try {
          await File(path).rename(target);
        } on FileSystemException {
          // Another filesystem: rename can't cross it, so copy and delete.
          await File(path).copy(target);
          await File(path).delete();
        }
        moved.add(path);
      } on FileSystemException {
        continue;
      }
    }
    return moved;
  }

  static String _freeName(String dir, String name) {
    var target = p.join(dir, name);
    final stem = p.basenameWithoutExtension(name);
    final ext = p.extension(name);
    for (var n = 1; File(target).existsSync(); n++) {
      target = p.join(dir, '$stem ($n)$ext');
    }
    return target;
  }
}
