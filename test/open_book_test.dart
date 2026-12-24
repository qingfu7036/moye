import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moye/app/providers.dart';
import 'package:moye/core/app_services.dart';
import 'package:moye/core/database/library_database.dart';
import 'package:moye/core/models/book.dart';
import 'package:moye/core/storage/app_paths.dart';
import 'package:moye/core/storage/book_file_store.dart';
import 'package:moye/features/library/data/book_picker.dart';
import 'package:moye/features/library/data/library_repository.dart';
import 'package:moye/features/library/presentation/book_imports.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late LibraryRepository library;
  late ProviderContainer container;
  late BookImports imports;

  Future<File> incoming(String fixture, String name) =>
      File(p.join('test', 'fixtures', fixture)).copy(p.join(temp.path, name));

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('moye_open_book_test_');
    final paths = await AppPaths.forRoot(
      Directory(p.join(temp.path, 'library')),
    );
    final database = LibraryDatabase.open(paths.databaseFile);
    library = LibraryRepository(
      database: database,
      paths: paths,
      files: BookFileStore(paths),
    );
    final services = AppServices(
      paths: paths,
      database: database,
      library: library,
    );
    container = ProviderContainer(
      overrides: [appServicesProvider.overrideWithValue(services)],
    );
    imports = container.read(bookImportsProvider.notifier);
    addTearDown(() async {
      container.dispose();
      services.dispose();
      if (await temp.exists()) await temp.delete(recursive: true);
    });
  });

  test(
    'opening a renamed PDF resumes the original book without a second import',
    () async {
      // Android can supply a display name separately from its cache filename.
      final first = await incoming('sample.pdf', 'incoming-1');
      final second = await incoming('sample.pdf', 'incoming-2');
      expect(await container.read(libraryBooksProvider.future), isEmpty);
      expect((await container.read(storageStatsProvider.future)).bookCount, 0);
      final book = await imports.openFile(path: first.path, name: '第一本书.PDF');
      expect(book, isNotNull);
      expect(book!.format, BookFormat.pdf);
      expect(book.originalFileName, '第一本书.PDF');
      expect(container.read(bookImportsProvider).summary, isNull);
      expect(
        (await container.read(libraryBooksProvider.future)).single.id,
        book.id,
      );
      expect((await container.read(storageStatsProvider.future)).bookCount, 1);
      await library.saveProgress(
        book.id,
        pageNumber: 2,
        totalPages: 3,
        pageOffset: 0.375,
      );
      final bookmark = await library.createBookmark(
        bookId: book.id,
        pageNumber: 2,
      );

      final reopened = await imports.openFile(
        path: second.path,
        name: '改过书名.pdf',
      );
      expect(reopened?.id, book.id);
      expect(reopened?.relativePath, book.relativePath);
      expect((await library.listBooks()).single.id, book.id);
      expect(await library.paths.booksDir.list().toList(), hasLength(1));
      final progress = await library.getProgress(reopened!.id);
      expect(progress!.pageNumber, 2);
      expect(progress.pageOffset, 0.375);
      expect((await library.listBookmarks(reopened.id)).single.id, bookmark.id);
      expect(container.read(bookImportsProvider).summary, isNull);
      expect(container.read(bookImportsProvider).progress, isNull);
    },
  );

  test(
    'a failed open does not block concurrent picker and EPUB open requests',
    () async {
      final first = await incoming('sample.epub', 'one.epub');
      final second = await incoming('sample.epub', 'two.epub');
      final missing = imports.openFile(
        path: p.join(temp.path, 'gone.pdf'),
        name: 'gone.pdf',
      );
      final picked = imports.addPicked([
        PickedBookSource(
          name: '选中的书.epub',
          openStream: () =>
              File(p.join('test', 'fixtures', 'sample.epub')).openRead(),
        ),
      ]);
      final open = imports.openFile(path: first.path, name: 'one.epub');
      final again = imports.openFile(path: second.path, name: 'two.epub');
      expect(await missing, isNull);
      await picked;
      final book = await open;
      final duplicate = await again;
      expect(book?.format, BookFormat.epub);
      expect(duplicate?.id, book!.id);
      expect((await library.listBooks()).single.id, book.id);
      expect(await library.paths.booksDir.list().toList(), hasLength(1));
      expect(container.read(bookImportsProvider).progress, isNull);
      expect(container.read(bookImportsProvider).summary, isNull);
    },
  );
}
