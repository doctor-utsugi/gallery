import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import '../sources/remote_config.dart';
import 'folder_screen.dart';
import 'recursive_screen.dart';
import 'remote_form.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  FolderRef? _current;
  bool _allFolders = false;
  static const _shownFolders = 6;

  @override
  void initState() {
    super.initState();
    _current = AppScope.read(context).launchFolder;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final app = AppScope.read(context);
      if (!app.localReady) app.reloadLocal();
    });
  }

  void _open(FolderRef f) {
    Navigator.of(context).pop();
    setState(() => _current = f);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final current = _current ?? app.recent;
    return FolderScreen(
      // Rebuilt once device folders are ready, so Recent loads with permission.
      key: ValueKey('${current.key}|${app.localReady}'),
      folder: current,
      openItem: identical(current, app.launchFolder) ? app.launchFile : null,
      drawer: _drawer(app, current),
    );
  }

  Widget _drawer(AppState app, FolderRef current) {
    final theme = Theme.of(context);
    final folders = [...app.localFolders, ...app.otherFolders];

    Widget tile(FolderRef f, IconData icon, {VoidCallback? onLongPress}) =>
        ListTile(
          leading: Icon(icon),
          title: Text(f.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: f.subtitle == null
              ? null
              : Text(f.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
          selected: f.key == current.key,
          onTap: () => _open(f),
          onLongPress: onLongPress ?? () => _folderMenu(f),
        );

    Widget header(String text, {Widget? trailing}) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );

    return NavigationDrawer(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.asset('assets/icon.png', width: 40, height: 40),
              ),
              const SizedBox(width: 12),
              Text('Gallery', style: theme.textTheme.titleLarge),
            ],
          ),
        ),
        tile(app.recent, Icons.schedule),
        if (app.favorites.isNotEmpty) ...[
          header('Favorites'),
          for (final f in app.favorites) tile(f, Icons.star_outline),
        ],
        header('Folders'),
        // The most important folders first; the rest open below a toggle that
        // stays put, so "View less" is where "View more" was.
        for (final f in folders.take(_shownFolders))
          tile(f, Icons.folder_outlined),
        if (folders.isEmpty)
          const ListTile(dense: true, title: Text('No media folders found')),
        if (folders.length > _shownFolders)
          ListTile(
            leading: Icon(_allFolders ? Icons.expand_less : Icons.expand_more),
            title: Text(
              _allFolders
                  ? 'View less'
                  : 'View more (${folders.length - _shownFolders})',
            ),
            onTap: () => setState(() => _allFolders = !_allFolders),
          ),
        if (_allFolders)
          for (final f in folders.skip(_shownFolders))
            tile(f, Icons.folder_outlined),
        header(
          'Remote folders',
          trailing: IconButton(
            tooltip: 'Add remote folder',
            icon: const Icon(Icons.add),
            onPressed: () => _editRemote(null),
          ),
        ),
        for (final r in app.remotes)
          tile(app.folderForRemote(r), switch (r.type) {
            RemoteType.sftp => Icons.terminal,
            RemoteType.webdav => Icons.cloud_outlined,
            RemoteType.seafile => Icons.cloud_sync_outlined,
          }, onLongPress: () => _remoteMenu(r)),
        if (app.remotes.isEmpty)
          ListTile(
            leading: const Icon(Icons.add_link),
            title: const Text('Add SFTP, WebDAV or Seafile'),
            onTap: () => _editRemote(null),
          ),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.settings_outlined),
          title: const Text('Settings'),
          onTap: () {
            Navigator.of(context).pop();
            Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
          },
        ),
      ],
    );
  }

  Future<void> _editRemote(RemoteConfig? existing) async {
    Navigator.of(context).pop();
    final saved = await Navigator.of(context).push<RemoteConfig>(
      MaterialPageRoute(builder: (_) => RemoteForm(existing: existing)),
    );
    if (saved != null && mounted) {
      setState(() => _current = AppScope.read(context).folderForRemote(saved));
    }
  }

  void _openRecursive(FolderRef f) =>
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => RecursiveScreen(folder: f)));

  /// Long-press on a device folder: close the drawer, then offer to open it
  /// or to show everything inside it.
  void _folderMenu(FolderRef f) {
    Navigator.of(context).pop();
    showFolderActions(context, f, onOpen: () => setState(() => _current = f));
  }

  Future<void> _remoteMenu(RemoteConfig r) async {
    final home = AppScope.read(context);
    final starred = home.isFavorite(home.folderForRemote(r));
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(r.name), subtitle: Text(r.type.label)),
            ListTile(
              leading: Icon(starred ? Icons.star : Icons.star_border),
              title: Text(
                starred ? 'Remove from favorites' : 'Add to favorites',
              ),
              onTap: () => Navigator.pop(context, 'fav'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Show everything inside'),
              subtitle: const Text('Photos and videos from all subfolders'),
              onTap: () => Navigator.pop(context, 'all'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit'),
              onTap: () => Navigator.pop(context, 'edit'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Remove'),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    final app = AppScope.read(context);
    if (action == 'fav') {
      app.toggleFavorite(app.folderForRemote(r));
    } else if (action == 'all') {
      Navigator.of(context).pop();
      _openRecursive(app.folderForRemote(r));
    } else if (action == 'edit') {
      await _editRemote(r);
    } else if (action == 'delete') {
      Navigator.of(context).pop();
      if (_current?.sourceId == r.id) setState(() => _current = null);
      await app.deleteRemote(r.id);
    }
  }
}
