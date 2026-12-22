import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../app/providers.dart';
import '../data/book_picker.dart';
import '../data/library_repository.dart';

final bookImportsProvider = NotifierProvider<BookImports, BookImportState>(
  BookImports.new,
);

class BookImportState {
  const BookImportState({this.progress, this.summary, this.selectedId});

  final String? progress;
  final String? summary;
  final String? selectedId;
}

/// A single queue for Explorer and the file picker. A batch can finish even
/// if the user leaves the library, and two drops can't race on the same hash.
class BookImports extends Notifier<BookImportState> {
  Future<void> _tail = Future.value();

  @override
  BookImportState build() => const BookImportState();

  Future<void> drop(List<String> paths) => _enqueue(paths, (repo, path) async {
    if (!p.isAbsolute(path) || await FileSystemEntity.isDirectory(path)) {
      return ImportOutcome(
        kind: ImportOutcomeKind.unsupported,
        sourceName: p.basename(path),
      );
    }
    return repo.importFile(path);
  });

  Future<void> addPicked(List<PickedBookSource> files) => _enqueue(
    files,
    (repo, file) =>
        repo.importStream(sourceName: file.name, source: file.openStream()),
  );

  Future<void> _enqueue<T>(
    List<T> files,
    Future<ImportOutcome> Function(LibraryRepository, T) importOne,
  ) {
    if (files.isEmpty) return Future.value();
    return _tail = _tail.then((_) async {
      if (!ref.mounted) return;
      final repo = ref.read(libraryRepositoryProvider);
      var imported = 0;
      var duplicates = 0;
      var unsupported = 0;
      var failed = 0;
      String? selectedId;
      for (var i = 0; i < files.length; i++) {
        if (!ref.mounted) return;
        state = BookImportState(progress: '${i + 1} / ${files.length}');
        try {
          final result = await importOne(repo, files[i]);
          switch (result.kind) {
            case ImportOutcomeKind.imported:
              imported++;
              selectedId = result.book?.id;
            case ImportOutcomeKind.duplicate:
              duplicates++;
            case ImportOutcomeKind.unsupported:
              unsupported++;
            case ImportOutcomeKind.failed:
              failed++;
          }
        } catch (_) {
          // A file may have disappeared or been locked since the drop.
          failed++;
        }
      }
      if (!ref.mounted) return;
      if (imported > 0) {
        ref.invalidate(libraryBooksProvider);
        ref.invalidate(storageStatsProvider);
      }
      final parts = [
        if (imported > 0) '已导入 $imported 本',
        if (duplicates > 0) '$duplicates 本重复',
        if (unsupported > 0) '$unsupported 个格式不支持',
        if (failed > 0) '$failed 个失败，请检查文件是否可读及磁盘空间',
      ];
      state = BookImportState(
        selectedId: imported == 1 ? selectedId : null,
        summary: parts.join(' · '),
      );
    });
  }
}
