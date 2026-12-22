import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_state.dart';
import '../core/models.dart';
import '../sources/source.dart';
import 'selection.dart';
import 'thumbnail.dart';
import 'viewer.dart';

void openViewer(
  BuildContext context,
  MediaSource source,
  List<MediaItem> items,
  int index, {
  Listenable? updates,
}) {
  Navigator.of(context).push(
    PageRouteBuilder(
      opaque: false,
      pageBuilder: (_, _, _) => ViewerScreen(
        source: source,
        items: items,
        initialIndex: index,
        updates: updates,
      ),
      transitionsBuilder: (_, anim, _, child) =>
          FadeTransition(opacity: anim, child: child),
    ),
  );
}

const _thumbSizes = [96, 128, 192, 256, 384, 512, 768, 1024];

/// Rounds a cell's pixel width up to a fixed size, so changing the column
/// count only re-decodes thumbnails when it crosses a step.
int _thumbBucket(double px) =>
    _thumbSizes.firstWhere((s) => s >= px, orElse: () => _thumbSizes.last);

/// The thumbnail grid, as a sliver so screens can put folders above it.
class MediaGridSliver extends StatelessWidget {
  const MediaGridSliver({
    super.key,
    required this.source,
    required this.items,
    this.onNearEnd,
    this.updates,
    this.actions,
  });

  final MediaSource source;
  final List<MediaItem> items;

  /// Called while the last rows are being built, to fetch the next page.
  final VoidCallback? onNearEnd;

  /// Passed to the viewer when [items] keeps growing after it opens.
  final Listenable? updates;

  /// Long-press selection and the right-click menu; off when null.
  final MediaActions? actions;

  @override
  Widget build(BuildContext context) {
    final columns = AppScope.of(context).columns;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final thumbPx = _thumbBucket(width / columns * dpr);

    final actions = this.actions;
    if (actions == null) return _grid(context, columns, thumbPx, null);
    return ListenableBuilder(
      listenable: actions.selection,
      builder: (_, _) => _grid(context, columns, thumbPx, actions),
    );
  }

  Widget _grid(
    BuildContext context,
    int columns,
    int thumbPx,
    MediaActions? actions,
  ) {
    final sel = actions?.selection;
    return SliverPadding(
      padding: const EdgeInsets.all(2),
      sliver: SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: 2,
          crossAxisSpacing: 2,
        ),
        itemCount: items.length,
        itemBuilder: (context, i) {
          if (onNearEnd != null && i > items.length - 90) {
            WidgetsBinding.instance.addPostFrameCallback((_) => onNearEnd!());
          }
          final item = items[i];
          final thumb = Hero(
            tag: '${source.id}|${item.path}',
            child: MediaThumb(source: source, item: item, size: thumbPx),
          );
          return GestureDetector(
            onTap: () {
              if (sel != null &&
                  (sel.active || HardwareKeyboard.instance.isControlPressed)) {
                sel.toggle(item);
              } else {
                openViewer(context, source, items, i, updates: updates);
              }
            },
            onLongPress: sel == null ? null : () => sel.toggle(item),
            onSecondaryTapUp: actions == null || !actions.enabled
                ? null
                : (d) => actions.showMenuFor(context, item, d.globalPosition),
            child: sel == null
                ? thumb
                : _Selectable(selected: sel.contains(item), child: thumb),
          );
        },
      ),
    );
  }
}

/// Tints a picked thumbnail and marks it with a check.
class _Selectable extends StatelessWidget {
  const _Selectable({required this.selected, required this.child});
  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!selected) return child;
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(padding: const EdgeInsets.all(6), child: child),
        DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.18),
            border: Border.all(color: scheme.primary, width: 3),
          ),
        ),
        Positioned(
          left: 6,
          top: 6,
          child: Icon(Icons.check_circle, color: scheme.primary, size: 24),
        ),
      ],
    );
  }
}
