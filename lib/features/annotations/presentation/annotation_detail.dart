import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../app/providers.dart';
import '../../../core/models/annotation.dart';
import '../../../core/models/book.dart';

String annotationLocation(RegionAnnotation mark) {
  if (mark.pageNumber != null) return '第 ${mark.pageNumber} 页';
  if (mark.chapterIndex != null) {
    return '第 ${mark.chapterIndex! + 1} 章 · 第 ${(mark.blockIndex ?? 0) + 1} 段';
  }
  return '区域标记';
}

Future<void> showAnnotationDetail(
  BuildContext context,
  WidgetRef ref,
  RegionAnnotation mark,
  String title,
) async {
  final id = mark.bookId;
  final paths = ref.read(appServicesProvider).paths;
  final image = mark.imagePath == null
      ? null
      : paths.resolveRelative(mark.imagePath!);
  final hasImage = image != null && image.existsSync();
  final jump = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${annotationLocation(mark)} · ${DateFormat('yyyy-MM-dd HH:mm').format(mark.createdAt.toLocal())}',
              style: Theme.of(dialog).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (hasImage)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  image,
                  width: 420,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Text('截图无法显示'),
                ),
              )
            else if (image != null)
              const Text('找不到原截图，备注仍可查看。'),
            if (image != null) const SizedBox(height: 12),
            SelectableText(mark.note.isEmpty ? '（无备注）' : mark.note),
            if (mark.quote.isNotEmpty) ...[
              const SizedBox(height: 10),
              SelectableText(
                mark.quote,
                style: Theme.of(dialog).textTheme.bodySmall,
              ),
            ],
            if (id == null || mark.anchor == null) ...[
              const SizedBox(height: 12),
              Text(
                id == null ? '原书已删除，无法跳转。' : '旧版标记只记录了大致位置，可跳转到原页或段落。',
                style: Theme.of(dialog).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('关闭'),
        ),
        if (id != null)
          FilledButton.icon(
            key: const Key('annotation-go-to-source'),
            onPressed: () => Navigator.pop(dialog, true),
            icon: const Icon(Icons.menu_book_outlined, size: 18),
            label: const Text('回到原文'),
          ),
      ],
    ),
  );
  if (jump != true || id == null || !context.mounted) return;
  try {
    final book = await ref.read(libraryRepositoryProvider).findById(id);
    if (!context.mounted) return;
    final path = switch (book?.format) {
      BookFormat.pdf => '/reader/$id',
      BookFormat.epub => '/reader/epub/$id',
      _ => null,
    };
    if (path == null ||
        !paths.resolveRelative(book!.relativePath).existsSync()) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('原书不可用，请检查书库文件。')));
      return;
    }
    await context.push<void>(path, extra: mark);
    if (!context.mounted) return;
    ref.invalidate(libraryBooksProvider);
    ref.invalidate(storageStatsProvider);
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('打开原文失败：$error')));
    }
  }
}
