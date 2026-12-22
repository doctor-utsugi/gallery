import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/desktop.dart';
import '../core/models.dart';
import '../sources/source.dart';

/// Media picked with a long press; while any is picked, taps toggle items.
class Selection extends ChangeNotifier {
  final _items = <String, MediaItem>{};

  bool get active => _items.isNotEmpty;
  int get length => _items.length;
  List<MediaItem> get items => _items.values.toList();
  bool contains(MediaItem item) => _items.containsKey(item.path);

  void toggle(MediaItem item) {
    if (_items.remove(item.path) == null) _items[item.path] = item;
    notifyListeners();
  }

  void selectAll(List<MediaItem> items) {
    for (final i in items) {
      _items[i.path] = i;
    }
    notifyListeners();
  }

  void clear() {
    if (_items.isEmpty) return;
    _items.clear();
    notifyListeners();
  }

  void forget(Iterable<String> paths) {
    paths.forEach(_items.remove);
    notifyListeners();
  }
}

/// Runs the file actions on media and tells the screen what left its folder.
class MediaActions {
  MediaActions({
    required this.source,
    required this.selection,
    required this.onRemoved,
  });

  final MediaSource source;
  final Selection selection;

  /// Paths deleted or moved out, for the screen to drop from its grid.
  final void Function(Set<String> paths) onRemoved;

  bool get enabled => Desktop.canManage(source);

  List<String> _paths(List<MediaItem> items) => [
    for (final i in items) i.localPath ?? i.path,
  ];

  void _toast(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  String _count(int n) => n == 1 ? '1 item' : '$n items';

  Future<void> copy(BuildContext context, List<MediaItem> items) async {
    final ok = await Desktop.copyFiles(_paths(items));
    if (context.mounted) {
      _toast(context, ok ? 'Copied ${_count(items.length)}' : "Couldn't copy");
    }
  }

  Future<void> move(BuildContext context, List<MediaItem> items) async {
    final paths = _paths(items);
    final dir = await Desktop.pickFolder(start: p.dirname(paths.first));
    if (dir == null) return;
    final moved = await Desktop.move(paths, dir);
    _removed(moved);
    if (!context.mounted) return;
    final missed = paths.length - moved.length;
    _toast(
      context,
      'Moved ${_count(moved.length)} to ${p.basename(dir)}'
      '${missed > 0 ? ' · $missed not moved' : ''}',
    );
  }

  Future<void> delete(BuildContext context, List<MediaItem> items) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          items.length == 1
              ? 'Move "${items.first.name}" to the trash?'
              : 'Move ${items.length} items to the trash?',
        ),
        content: const Text('You can restore them from the trash.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Move to trash'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    final paths = _paths(items);
    final failed = (await Desktop.trash(paths)).toSet();
    _removed(paths.where((x) => !failed.contains(x)));
    if (!context.mounted) return;
    final done = paths.length - failed.length;
    _toast(
      context,
      'Moved ${_count(done)} to the trash'
      '${failed.isNotEmpty ? ' · ${failed.length} failed' : ''}',
    );
  }

  Future<void> showInFolder(BuildContext context, MediaItem item) async {
    final ok = await Desktop.showInFileManager(item.localPath ?? item.path);
    if (!ok && context.mounted) _toast(context, "Couldn't open the folder");
  }

  void _removed(Iterable<String> paths) {
    final set = paths.toSet();
    if (set.isEmpty) return;
    selection.forget(set);
    onRemoved(set);
  }

  /// Right-click menu. Acts on the selection when [item] is part of it.
  Future<void> showMenuFor(
    BuildContext context,
    MediaItem item,
    Offset position,
  ) async {
    final targets = selection.contains(item) ? selection.items : [item];
    final many = targets.length > 1 ? ' ${_count(targets.length)}' : '';
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        position & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        const PopupMenuItem(
          value: 'show',
          child: ListTile(
            leading: Icon(Icons.folder_open_outlined),
            title: Text('Show in file manager'),
          ),
        ),
        if (!selection.contains(item))
          const PopupMenuItem(
            value: 'select',
            child: ListTile(
              leading: Icon(Icons.check_circle_outline),
              title: Text('Select'),
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'copy',
          child: ListTile(
            leading: const Icon(Icons.copy),
            title: Text('Copy$many'),
          ),
        ),
        PopupMenuItem(
          value: 'move',
          child: ListTile(
            leading: const Icon(Icons.drive_file_move_outline),
            title: Text('Move$many to…'),
          ),
        ),
        PopupMenuItem(
          value: 'delete',
          child: ListTile(
            leading: const Icon(Icons.delete_outline),
            title: Text('Delete$many'),
          ),
        ),
      ],
    );
    if (!context.mounted) return;
    switch (choice) {
      case 'show':
        await showInFolder(context, item);
      case 'select':
        selection.toggle(item);
      case 'copy':
        await copy(context, targets);
      case 'move':
        await move(context, targets);
      case 'delete':
        await delete(context, targets);
    }
  }
}

/// App bar shown instead of the normal one while items are selected.
AppBar selectionAppBar(
  BuildContext context,
  MediaActions actions,
  List<MediaItem> shown,
) {
  final sel = actions.selection;
  return AppBar(
    leading: IconButton(
      tooltip: 'Clear selection',
      icon: const Icon(Icons.close),
      onPressed: sel.clear,
    ),
    title: Text('${sel.length} selected'),
    actions: [
      IconButton(
        tooltip: 'Select all',
        icon: const Icon(Icons.select_all),
        onPressed: () => sel.selectAll(shown),
      ),
      if (actions.enabled) ...[
        IconButton(
          tooltip: 'Copy',
          icon: const Icon(Icons.copy),
          onPressed: () => actions.copy(context, sel.items),
        ),
        IconButton(
          tooltip: 'Move to…',
          icon: const Icon(Icons.drive_file_move_outline),
          onPressed: () => actions.move(context, sel.items),
        ),
        IconButton(
          tooltip: 'Delete',
          icon: const Icon(Icons.delete_outline),
          onPressed: () => actions.delete(context, sel.items),
        ),
      ],
    ],
  );
}

/// Esc, Ctrl+A, Ctrl+C and Delete for the grid's selection on desktop.
class SelectionShortcuts extends StatelessWidget {
  const SelectionShortcuts({
    super.key,
    required this.actions,
    required this.shown,
    required this.child,
  });

  final MediaActions actions;
  final List<MediaItem> shown;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (Platform.isAndroid || Platform.isIOS) return child;
    final sel = actions.selection;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): sel.clear,
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): () =>
            sel.selectAll(shown),
        if (actions.enabled) ...{
          const SingleActivator(LogicalKeyboardKey.keyC, control: true): () {
            if (sel.active) actions.copy(context, sel.items);
          },
          const SingleActivator(LogicalKeyboardKey.delete): () {
            if (sel.active) actions.delete(context, sel.items);
          },
        },
      },
      child: Focus(autofocus: true, child: child),
    );
  }
}
