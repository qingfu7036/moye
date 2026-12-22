import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moye/app/providers.dart';
import 'package:moye/core/app_services.dart';
import 'package:moye/core/database/library_database.dart';
import 'package:moye/core/storage/app_paths.dart';
import 'package:moye/core/storage/book_file_store.dart';
import 'package:moye/features/library/data/book_picker.dart';
import 'package:moye/features/library/data/library_repository.dart';
import 'package:moye/features/library/presentation/book_imports.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late AppServices services;
  late ProviderContainer container;

  Future<File> sample(String name, [String? copyAs]) =>
      File(p.join('test', 'fixtures', name))
          .copy(p.join(temp.path, copyAs ?? name));

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('moye_import_test_');
    final paths = await AppPaths.forRoot(
      Directory(p.join(temp.path, 'library')),
    );
    final database = LibraryDatabase.open(paths.databaseFile);
    services = AppServices(
      paths: paths,
      database: database,
      library: LibraryRepository(
        database: database,
        paths: paths,
        files: BookFileStore(paths),
      ),
    );
    container = ProviderContainer(
      overrides: [appServicesProvider.overrideWithValue(services)],
    );
    // Cache both views first so stale data is observable after an import.
    expect(await container.read(libraryBooksProvider.future), isEmpty);
    expect((await container.read(storageStatsProvider.future)).bookCount, 0);
  });

  tearDown(() async {
    container.dispose();
    services.dispose();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('overlapping drops and picker imports keep one copy per content', () async {
    final text = await sample('sample.txt');
    final renamed = await sample('sample.txt', '同内容另一个文件.TXT');
    final markdown = await sample('sample.md');
    final epub = await sample('sample.epub');
    final imports = container.read(bookImportsProvider.notifier);
    final updates = <String>[];
    final summaries = <String>[];
    container.listen(bookImportsProvider, (_, next) {
      if (next.progress != null) updates.add(next.progress!);
      if (next.summary != null) summaries.add(next.summary!);
    });

    // Submit all three batches without waiting for the preceding job to finish.
    await Future.wait([
      imports.drop([text.path]),
      imports.drop([renamed.path, markdown.path]),
      imports.addPicked([
        PickedBookSource(name: '同一本书.txt', openStream: () => text.openRead()),
        PickedBookSource(name: '选取.epub', openStream: () => epub.openRead()),
      ]),
    ]);
    expect(updates, ['1 / 1', '1 / 2', '2 / 2', '1 / 2', '2 / 2']);
    expect(summaries, ['已导入 1 本', '已导入 1 本 · 1 本重复', '已导入 1 本 · 1 本重复']);
    final books = await container.read(libraryBooksProvider.future);
    expect(books, hasLength(3));
    expect(books.map((book) => book.fileHash).toSet(), hasLength(3));
    final stats = await container.read(storageStatsProvider.future);
    expect(stats.bookCount, 3);
    expect(
      stats.totalBookBytes,
      text.lengthSync() + markdown.lengthSync() + epub.lengthSync(),
    );
    expect(container.read(bookImportsProvider).progress, isNull);

    await imports.drop([renamed.path, epub.path]);
    expect(container.read(bookImportsProvider).summary, '2 本重复');
    expect(await services.library.listBooks(), hasLength(3));
    expect(await services.paths.booksDir.list().toList(), hasLength(3));
    expect(await renamed.readAsBytes(), await text.readAsBytes());
  });

  test('bad drops do not block valid files or modify originals', () async {
    final backup = await sample('sample.txt', '书库备份.moye');
    final folder = await Directory(p.join(temp.path, '文件夹')).create();
    await sample('sample.md', p.join('文件夹', '未选择.md'));
    final missing = p.join(temp.path, '不存在.epub');
    final pdf = await sample('sample.pdf', '中文 书名.PDF');
    final original = await pdf.readAsBytes();
    final modified = await pdf.lastModified();
    final backupBytes = await backup.readAsBytes();
    await container.read(bookImportsProvider.notifier).drop([
      backup.path,
      folder.path,
      missing,
      pdf.path,
    ]);

    final book = (await container.read(libraryBooksProvider.future)).single;
    final state = container.read(bookImportsProvider);
    expect(state.progress, isNull);
    expect(state.summary, contains('已导入 1 本'));
    expect(state.summary, contains('2 个格式不支持'));
    expect(state.summary, contains('1 个失败'));
    expect(state.selectedId, book.id);
    expect((await container.read(storageStatsProvider.future)).bookCount, 1);
    expect(book.originalFileName, p.basename(pdf.path));
    final stored = services.paths.resolveRelative(book.relativePath);
    expect(stored.path, isNot(pdf.path));
    expect(await stored.readAsBytes(), original);
    expect(await pdf.readAsBytes(), original);
    expect(await pdf.lastModified(), modified);
    expect(await backup.readAsBytes(), backupBytes);
    expect(await folder.list().toList(), hasLength(1));
    expect(await File(missing).exists(), isFalse);
    expect(await services.paths.backupsDir.list().toList(), isEmpty);
  });
}
