import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'book_imports.dart';

/// Sits above the router so dropping a book never changes the current page.
class BookImportHost extends ConsumerStatefulWidget {
  const BookImportHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<BookImportHost> createState() => _BookImportHostState();
}

class _BookImportHostState extends ConsumerState<BookImportHost> {
  static const _channel = MethodChannel('app.moye/book_drop');
  bool _hovering = false;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) _channel.setMethodCallHandler(_onDrag);
  }

  @override
  void dispose() {
    if (Platform.isWindows) _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _onDrag(MethodCall call) async {
    if (!mounted) return;
    switch (call.method) {
      case 'enter':
        setState(() => _hovering = true);
      case 'leave':
        setState(() => _hovering = false);
      case 'drop':
        setState(() => _hovering = false);
        final paths = call.arguments;
        if (paths is List) {
          await ref
              .read(bookImportsProvider.notifier)
              .drop(paths.whereType<String>().toList());
        }
      default:
        throw MissingPluginException();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(bookImportsProvider, (_, next) {
      final summary = next.summary;
      if (summary == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(summary, key: const Key('library-import-summary')),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 5),
        ),
      );
    });
    if (!Platform.isWindows) return widget.child;
    final importing = ref.watch(
      bookImportsProvider.select((s) => s.progress != null),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (importing)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(minHeight: 3),
          ),
        if (_hovering)
          const Positioned.fill(
            child: IgnorePointer(
              child: _DropOverlay(key: Key('book-drop-overlay')),
            ),
          ),
      ],
    );
  }
}

class _DropOverlay extends StatelessWidget {
  const _DropOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ColoredBox(
      color: colors.scrim.withValues(alpha: .24),
      child: Container(
        margin: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: colors.primary, width: 3),
          borderRadius: BorderRadius.circular(16),
          color: colors.primary.withValues(alpha: .08),
        ),
        alignment: Alignment.center,
        child: Card(
          color: colors.surface,
          elevation: 8,
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.library_add_outlined,
                  size: 38,
                  color: colors.primary,
                ),
                const SizedBox(height: 12),
                Text('松开即可导入书库', style: theme.textTheme.titleLarge),
                const SizedBox(height: 6),
                Text(
                  '可同时拖入多本 PDF、EPUB 等书籍，原文件会保留',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
