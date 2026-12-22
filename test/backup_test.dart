import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moye/core/backup/backup_service.dart';
import 'package:moye/core/database/library_database.dart';
import 'package:moye/core/storage/app_paths.dart';
import 'package:moye/core/storage/book_file_store.dart';
import 'package:moye/features/library/data/library_repository.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late AppPaths paths;
  late LibraryDatabase database;
  late LibraryRepository repository;
  late String bookId;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('moye_backup_test_');
    paths = await AppPaths.forRoot(temp);
    database = LibraryDatabase.open(paths.databaseFile);
    repository = LibraryRepository(
      database: database,
      paths: paths,
      files: BookFileStore(paths),
    );
    final imported = await repository.importFile(
      p.join('test', 'fixtures', 'sample.pdf'),
    );
    expect(imported.book, isNotNull);
    bookId = imported.book!.id;
    await repository.createAnnotation(
      bookId: bookId,
      left: 0.1,
      top: 0.2,
      width: 0.3,
      height: 0.4,
      note: 'backup attachment',
      pageNumber: 1,
      imageBytes: Uint8List.fromList([1, 2, 3, 4]),
    );
  });

  tearDown(() async {
    database.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<void> restartAndApply() async {
    database.close();
    try {
      expect(await BackupService.applyPendingRestore(paths), isNotNull);
    } finally {
      database = LibraryDatabase.open(paths.databaseFile);
      repository = LibraryRepository(
        database: database,
        paths: paths,
        files: BookFileStore(paths),
      );
    }
  }

  test('exports a .moye package and restores it after restart', () async {
    final service = BackupService(paths: paths, database: database);
    final exportFile = File(p.join(temp.path, 'exports', 'library.moye'));
    final result = await service.exportTo(exportFile);

    expect(await exportFile.exists(), isTrue);
    expect(result.fileCount, greaterThanOrEqualTo(2));
    expect(result.totalBytes, greaterThan(0));
    expect(await exportFile.length(), greaterThan(0));

    // Add a second book, then restore the one-book snapshot.
    await repository.importFile(p.join('test', 'fixtures', 'sample.epub'));
    expect((await repository.listBooks()).length, 2);

    database.close();
    final preview = await service.prepareRestore(exportFile);
    expect(preview.manifest.bookCount, 1);
    expect(BackupService.hasPendingRestore(paths), isTrue);

    final applied = await BackupService.applyPendingRestore(paths);
    expect(applied, isNotNull);
    expect(BackupService.hasPendingRestore(paths), isFalse);
    expect(await applied!.safetyDirectory.exists(), isTrue);

    database = LibraryDatabase.open(paths.databaseFile);
    repository = LibraryRepository(
      database: database,
      paths: paths,
      files: BookFileStore(paths),
    );
    final books = await repository.listBooks();
    expect(books.length, 1);
    expect(books.single.title, isNotEmpty);
    expect(
      await paths.resolveRelative(books.single.relativePath).exists(),
      isTrue,
    );
    final annotations = await repository.listAnnotations(bookId);
    expect(annotations.length, 1);
    expect(annotations.single.note, 'backup attachment');
    expect(
      await paths.resolveRelative(annotations.single.imagePath!).exists(),
      isTrue,
    );
  });

  test('a full deletion leaves a restorable empty library', () async {
    await repository.deleteBook(bookId);
    final service = BackupService(paths: paths, database: database);
    final file = File(p.join(temp.path, 'empty.moye'));
    await service.exportTo(file);
    final preview = await service.prepareRestore(file);
    expect(preview.manifest.bookCount, 0);
    await restartAndApply();
    expect(await repository.listAllAnnotations(), isEmpty);
    expect(await repository.listBooks(), isEmpty);
  });

  test('export repairs only the snapshot of a legacy detached mark', () async {
    final mark = (await repository.listAnnotations(bookId)).single;
    await repository.deleteBook(bookId, keepAnnotations: true);
    // Reproduce the old dangling path without changing the actual record.
    await paths
        .resolveRelative(mark.imagePath!)
        .rename(p.join(temp.path, 'saved.png'));
    final service = BackupService(paths: paths, database: database);
    final file = File(p.join(temp.path, 'snapshot.moye'));
    await service.exportTo(file);
    final active = (await repository.listAllAnnotations()).single.annotation;
    expect(active.imagePath, mark.imagePath);
    final preview = await service.prepareRestore(file);
    expect(preview.manifest.appVersion, moyeAppVersion);
    await restartAndApply();
    final restored = (await repository.listAllAnnotations()).single.annotation;
    expect(restored.id, mark.id);
    expect(restored.note, mark.note);
    expect(restored.imagePath, isNull);
  });

  test(
    'old incomplete export keeps detached notes and surviving PNGs',
    () async {
      final old = (await repository.listAnnotations(bookId)).single;
      final intact = await repository.createAnnotation(
        bookId: bookId,
        left: 0,
        top: 0,
        width: 0.5,
        height: 0.5,
        note: '保留截图',
        imageBytes: Uint8List.fromList([4, 3, 2, 1]),
      );
      await repository.deleteBook(bookId, keepAnnotations: true);
      final service = BackupService(paths: paths, database: database);
      final file = File(p.join(temp.path, 'legacy.moye'));
      await service.exportTo(file);
      await _omitImage(file, old.imagePath!);
      final original = await file.readAsBytes();
      await service.prepareRestore(file);
      expect(await file.readAsBytes(), original);
      expect(await paths.resolveRelative(old.imagePath!).exists(), isTrue);
      await restartAndApply();
      final restored = await repository.listAllAnnotations();
      expect(restored, hasLength(2));
      final note = restored.firstWhere((item) => item.annotation.id == old.id);
      expect(note.annotation.imagePath, isNull);
      expect(note.annotation.note, old.note);
      expect(note.bookTitle, 'sample');
      final kept = restored.firstWhere(
        (item) => item.annotation.id == intact.id,
      );
      expect(kept.annotation.imagePath, intact.imagePath);
      expect(await paths.resolveRelative(intact.imagePath!).readAsBytes(), [
        4,
        3,
        2,
        1,
      ]);
    },
  );

  for (final scenario in [
    'listed PNG',
    'unlisted PNG',
    'live book',
    'new package',
  ]) {
    test('rejects inconsistent screenshot data for $scenario', () async {
      final mark = (await repository.listAnnotations(bookId)).single;
      if (scenario != 'live book') {
        await repository.deleteBook(bookId, keepAnnotations: true);
      }
      final service = BackupService(paths: paths, database: database);
      final file = File(p.join(temp.path, 'missing.moye'));
      await service.exportTo(file);
      await _omitImage(
        file,
        mark.imagePath!,
        version: scenario == 'new package' ? moyeAppVersion : '1.4.0+8',
        keepListed: scenario == 'listed PNG',
        keepInZip: scenario == 'unlisted PNG',
      );
      await expectLater(
        service.prepareRestore(file),
        throwsA(isA<BackupException>()),
      );
      expect(BackupService.hasPendingRestore(paths), isFalse);
      expect(await paths.resolveRelative(mark.imagePath!).exists(), isTrue);
    });
  }

  test('rolls back a restore interrupted during the directory swap', () async {
    final service = BackupService(paths: paths, database: database);
    final exportFile = File(p.join(temp.path, 'interrupted.moye'));
    await service.exportTo(exportFile);
    database.close();
    await service.prepareRestore(exportFile);

    final safety = Directory(
      p.join(paths.backupsDir.path, 'pre-restore-crash-test'),
    );
    await safety.create(recursive: true);
    await paths.databaseDir.rename(p.join(safety.path, 'database'));
    final marker = File(
      p.join(paths.backupsDir.path, 'restore-in-progress.json'),
    );
    await marker.writeAsString(
      jsonEncode({'safety': 'pre-restore-crash-test'}),
      flush: true,
    );

    final recovered = await BackupService.recoverInterruptedRestore(paths);
    expect(recovered, isNotNull);
    expect(await marker.exists(), isFalse);
    expect(await paths.databaseFile.exists(), isTrue);

    database = LibraryDatabase.open(paths.databaseFile);
    repository = LibraryRepository(
      database: database,
      paths: paths,
      files: BookFileStore(paths),
    );
    expect((await repository.listBooks()).length, 1);
  });

  test(
    'rejects a corrupted backup without touching the active library',
    () async {
      final service = BackupService(paths: paths, database: database);
      final exportFile = File(p.join(temp.path, 'broken.moye'));
      await service.exportTo(exportFile);

      final bytes = await exportFile.readAsBytes();
      await exportFile.writeAsBytes(bytes.sublist(0, bytes.length - 80));

      await expectLater(
        service.prepareRestore(exportFile),
        throwsA(isA<BackupException>()),
      );
      expect(BackupService.hasPendingRestore(paths), isFalse);
      expect((await repository.listBooks()).length, 1);
    },
  );
}

// Rebuild a real test package, leaving the SQLite bytes and their digest intact.
Future<void> _omitImage(
  File file,
  String imagePath, {
  String version = '1.4.0+8',
  bool keepListed = false,
  bool keepInZip = false,
}) async {
  final source = ZipDecoder().decodeBytes(await file.readAsBytes());
  final manifest = jsonDecode(
    utf8.decode(source.findFile('manifest.json')!.readBytes()!),
  ) as Map<String, dynamic>;
  manifest['appVersion'] = version;
  if (!keepListed) {
    (manifest['files'] as List).removeWhere(
      (entry) => entry['path'] == imagePath,
    );
  }
  final rebuilt = Archive();
  for (final entry in source.files) {
    if (entry.isDirectory || (!keepInZip && entry.name == imagePath)) continue;
    final bytes = entry.name == 'manifest.json'
        ? utf8.encode(jsonEncode(manifest))
        : entry.readBytes()!;
    rebuilt.addFile(ArchiveFile.bytes(entry.name, bytes));
  }
  await file.writeAsBytes(ZipEncoder().encode(rebuilt), flush: true);
}
