import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moye/core/models/book.dart';
import 'package:moye/core/storage/android_book_cache.dart';
import 'package:moye/core/storage/app_paths.dart';
import 'package:moye/core/storage/book_file_store.dart';
import 'package:path/path.dart' as p;

void main() {
  const stamp = '1735689600123';
  const title = '墨页 阅读样本.pdf';
  const openName = 'open-book-1234567890123456789.tmp';
  late Directory sandbox;
  late Directory root;
  late File original;
  late String pickerDir;
  final bytes = List<int>.generate(150001, (i) => i % 251);

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('moye_android_cache_');
    addTearDown(() => sandbox.delete(recursive: true));
    root = await Directory(p.join(sandbox.path, 'cache')).create();
    pickerDir = p.join(root.path, 'file_picker', stamp);
    await Directory(pickerDir).create(recursive: true);
    original = await File(p.join(sandbox.path, title)).writeAsBytes(bytes);
  });

  for (final picker in [true, false]) {
    final kind = picker ? 'picker' : 'open';
    final validate = picker
        ? AndroidBookCache.forPicker
        : AndroidBookCache.forOpen;
    String cachePath() =>
        picker ? p.join(pickerDir, title) : p.join(root.path, openName);

    test('$kind releases only its own temporary copy', () async {
      final copy = await original.copy(cachePath());
      final sibling = await original.copy(
        p.join(copy.parent.path, picker ? '另一本.epub' : 'open-book-12345.tmp'),
      );
      final cache = await validate(root, copy.path);
      expect(cache, isNotNull);
      await cache!.release();
      await cache.release();
      expect(await copy.exists(), isFalse);
      expect(await sibling.readAsBytes(), bytes);
      expect(await original.readAsBytes(), bytes);
    });

    test(
      '$kind imports and hashes the cached bytes without reading the stream',
      () async {
        final paths = await AppPaths.forRoot(
          Directory(p.join(sandbox.path, 'library')),
        );
        final copy = await original.copy(cachePath());
        final cache = await validate(root, copy.path);
        expect(cache, isNotNull);
        var listened = false;
        Stream<List<int>> failingSource() async* {
          listened = true;
          throw StateError('The picker stream should not be opened again');
        }

        final stored = await BookFileStore(paths).copyIntoLibrary(
          id: 'test-book',
          format: BookFormat.pdf,
          source: picker ? failingSource() : const Stream<List<int>>.empty(),
          cache: cache,
        );
        // Both directories are on the same volume. The original staging
        // pathname must already be free, even before picker cleanup.
        expect(await copy.exists(), isFalse);
        await copy.writeAsString('a later request');
        await cache!.release();
        expect(listened, isFalse);
        expect(stored.relativePath, 'books/test-book.pdf');
        expect(stored.size, bytes.length);
        expect(stored.sha256, sha256.convert(bytes).toString());
        expect(
          await paths.resolveRelative(stored.relativePath).readAsBytes(),
          bytes,
        );
        expect(await paths.booksDir.list().toList(), hasLength(1));
        expect(await copy.readAsString(), 'a later request');
        expect(await original.readAsBytes(), bytes);
      },
    );

    test(
      '$kind rejects non-files, traversal and similarly named roots',
      () async {
        final valid = await original.copy(cachePath());
        final relative = p.relative(valid.path, from: root.path);
        final outside = File(p.join(sandbox.path, 'cache-other', relative));
        await outside.parent.create(recursive: true);
        await original.copy(outside.path);
        final directory = Directory(
          picker
              ? p.join(pickerDir, 'directory.pdf')
              : p.join(root.path, 'open-book-456.tmp'),
        );
        await directory.create();
        for (final path in [
          original.path,
          outside.path,
          directory.path,
          p.join(root.path, '..', 'cache-other', relative),
          p.join(root.path, '..', 'cache', relative),
          picker
              ? p.join(pickerDir, 'missing.pdf')
              : p.join(root.path, 'open-book-789.tmp'),
        ]) {
          expect(await validate(root, path), isNull, reason: path);
        }
        expect(await valid.readAsBytes(), bytes);
        expect(await outside.readAsBytes(), bytes);
      },
    );

    test('$kind rejects a symlink to the original', () async {
      final link = await Link(cachePath()).create(original.path);
      expect(await validate(root, link.path), isNull);
      expect(await original.readAsBytes(), bytes);
    }, skip: Platform.isWindows);
  }

  test('factories only accept their own exact cache layouts', () async {
    final picked = await original.copy(p.join(pickerDir, title));
    final incoming = await original.copy(p.join(root.path, openName));
    expect(await AndroidBookCache.forPicker(root, incoming.path), isNull);
    expect(await AndroidBookCache.forOpen(root, picked.path), isNull);
    for (final path in [
      p.join(root.path, title),
      p.join(root.path, 'downloads', stamp, title),
      p.join(root.path, 'file_picker', '173568960012', title),
      p.join(root.path, 'file_picker', '17356896001234', title),
      p.join(root.path, 'file_picker', '173568960012a', title),
      p.join(pickerDir, 'nested', title),
      p.join(root.path, 'subdir', openName),
      p.join(root.path, 'open-book-.tmp'),
      p.join(root.path, 'open-book-42a.tmp'),
      p.join(root.path, 'open-book-42.tmp.pdf'),
    ]) {
      await File(path).parent.create(recursive: true);
      final candidate = await original.copy(path);
      expect(
        await AndroidBookCache.forPicker(root, path),
        isNull,
        reason: path,
      );
      expect(await AndroidBookCache.forOpen(root, path), isNull, reason: path);
      expect(await candidate.exists(), isTrue);
    }
  });

  test('picker rejects a symlink at the timestamp directory', () async {
    final outside = await Directory(p.join(sandbox.path, 'outside')).create();
    await original.copy(p.join(outside.path, title));
    final link = await Link(p.join(root.path, 'file_picker', '1735689600124'))
        .create(outside.path);
    final path = p.join(link.path, title);
    expect(await File(path).exists(), isTrue);
    expect(await AndroidBookCache.forPicker(root, path), isNull);
    expect(await original.readAsBytes(), bytes);
  }, skip: Platform.isWindows);
}
