import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/app_router.dart';
import '../../../app/providers.dart';
import '../../../core/models/book.dart';
import 'book_imports.dart';

/// Bridges Windows file drops and Android Open with to one import queue.
class BookImportHost extends ConsumerStatefulWidget {
  const BookImportHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<BookImportHost> createState() => _BookImportHostState();
}

class _BookImportHostState extends ConsumerState<BookImportHost> {
  static const _channel = MethodChannel('app.moye/book_drop');
  static const _openChannel = MethodChannel('app.moye/open_book');
  bool _hovering = false;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) _channel.setMethodCallHandler(_onDrag);
    if (Platform.isAndroid) {
      _openChannel.setMethodCallHandler(_onOpen);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openChannel.invokeMethod<void>('ready'));
      });
    }
  }

  @override
  void dispose() {
    if (Platform.isWindows) _channel.setMethodCallHandler(null);
    if (Platform.isAndroid) _openChannel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _onOpen(MethodCall call) async {
    if (call.method != 'open') throw MissingPluginException();
    if (!mounted) return;
    final args = call.arguments;
    if (args is! Map || args['path'] is! String || args['name'] is! String) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法打开，请检查文件是否可读，以及是否为 PDF 或 EPUB。')),
      );
      return;
    }
    final book = await ref
        .read(bookImportsProvider.notifier)
        .openFile(path: args['path'] as String, name: args['name'] as String);
    if (!mounted || book == null) return;
    final path = switch (book.format) {
      BookFormat.pdf => '/reader/${book.id}',
      BookFormat.epub => '/reader/epub/${book.id}',
      _ => null,
    };
    if (path == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final router = ref.read(appRouterProvider);
    final current = router.state.uri.path;
    if (current == path) return;
    final opened = current.startsWith('/reader/')
        ? router.pushReplacement<void>(path)
        : router.push<void>(path);
    // Do not tie Android's temporary file lifetime to the reading session.
    unawaited(
      opened.then((_) {
        if (!mounted) return;
        ref.invalidate(libraryBooksProvider);
        ref.invalidate(storageStatsProvider);
      }),
    );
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
