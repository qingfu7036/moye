import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/models/bookmark.dart';

/// Same identity as LibraryRepository.createBookmark: one per PDF page or
/// EPUB chapter/block. Scrolling only changes the lookup, never queries SQLite.
typedef BookmarkPosition = (int?, int?, int?);

final readerBookmarks = FutureProvider.autoDispose
    .family<Map<BookmarkPosition, Bookmark>, String>((ref, bookId) async {
      final rows = await ref
          .watch(libraryRepositoryProvider)
          .listBookmarks(bookId);
      return {
        for (final b in rows) (b.pageNumber, b.chapterIndex, b.blockIndex): b,
      };
    });

void _feedback(
  ScaffoldMessengerState messenger,
  String message, {
  VoidCallback? undo,
}) {
  if (!messenger.mounted) return;
  messenger
    ..removeCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: Duration(seconds: undo == null ? 2 : 5),
        persist: false,
        behavior: SnackBarBehavior.floating,
        action: undo == null
            ? null
            : SnackBarAction(label: '撤销', onPressed: undo),
      ),
    );
}

/// The saved object, not the current viewport, determines delete and undo.
Future<void> removeReaderBookmark(WidgetRef ref, Bookmark bookmark) async {
  final repo = ref.read(libraryRepositoryProvider);
  final messenger = ScaffoldMessenger.of(ref.context);
  final provider = readerBookmarks(bookmark.bookId);
  try {
    await repo.deleteBookmark(bookmark.id);
    if (!ref.context.mounted) return;
    ref.invalidate(provider);
    _feedback(
      messenger,
      '已删除书签 · ${bookmark.locationLabel}',
      undo: () async {
        try {
          final restored = await repo.restoreBookmark(bookmark);
          if (ref.context.mounted) ref.invalidate(provider);
          if (!restored) _feedback(messenger, '原书已移除或该位置已有书签');
        } catch (_) {
          _feedback(messenger, '未能恢复书签，请重试');
        }
      },
    );
  } catch (_) {
    _feedback(messenger, '删除书签失败，请重试');
  }
}

class CurrentBookmarkButton extends ConsumerWidget {
  const CurrentBookmarkButton({
    super.key,
    required this.bookId,
    required this.position,
    required this.onAdd,
    required this.enabled,
  });

  final String bookId;
  final BookmarkPosition position;
  final Future<void> Function() onAdd;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = readerBookmarks(bookId);
    final state = ref.watch(provider);
    final bookmark = state.value?[position];
    final selected = bookmark != null;
    final active = enabled && !state.isLoading;
    return IconButton(
      key: const Key('current-bookmark-toggle'),
      tooltip: state.hasError
          ? '重新读取书签'
          : selected
          ? '删除当前书签'
          : '添加当前书签',
      isSelected: selected,
      icon: Icon(
        state.hasError ? Icons.refresh_rounded : Icons.bookmark_border_rounded,
      ),
      selectedIcon: const Icon(
        Icons.bookmark_rounded,
        color: Color(0xFFE47944),
      ),
      onPressed: !active
          ? null
          : () async {
              if (state.hasError) {
                ref.invalidate(provider);
              } else if (bookmark != null) {
                await removeReaderBookmark(ref, bookmark);
              } else {
                final messenger = ScaffoldMessenger.of(context);
                messenger.removeCurrentSnackBar();
                try {
                  await onAdd();
                  if (context.mounted) ref.invalidate(provider);
                } catch (_) {
                  _feedback(messenger, '添加书签失败，请重试');
                }
              }
            },
    );
  }
}

/// A visible mark is actionable even when another paragraph or PDF page
/// happens to be at the top of the viewport.
class BookmarkRibbon extends StatelessWidget {
  const BookmarkRibbon({
    super.key,
    required this.bookmark,
    required this.onRemove,
  });
  final Bookmark bookmark;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: '删除书签 · ${bookmark.locationLabel}',
    child: GestureDetector(
      key: ValueKey('bookmark-ribbon-${bookmark.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: onRemove,
      child: const Align(
        alignment: Alignment.topCenter,
        child: Icon(
          Icons.bookmark_rounded,
          color: Color(0xFFE47944),
          size: 21,
          shadows: [Shadow(color: Color(0x50000000), blurRadius: 2)],
        ),
      ),
    ),
  );
}
