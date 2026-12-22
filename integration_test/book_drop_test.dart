import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:moye/app/moye_app.dart';
import 'package:moye/app/providers.dart';
import 'package:moye/core/app_services.dart';
import 'package:moye/core/database/library_database.dart';
import 'package:moye/core/storage/app_paths.dart';
import 'package:moye/core/storage/book_file_store.dart';
import 'package:moye/features/library/data/library_repository.dart';
import 'package:path/path.dart' as p;

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  final timeout = DateTime.now().add(const Duration(seconds: 30));
  while (DateTime.now().isBefore(timeout)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) return;
  }
  throw TestFailure('Timed out waiting for $finder');
}

Future<void> _sendDrop(WidgetTester tester, List<String> paths) async {
  // Mirror the Windows runner's StandardMethodCodec messages on the inbound
  // channel. The normal application handler is responsible for importing.
  Future<void> send(String method, [List<String>? arguments]) async {
    const codec = StandardMethodCodec();
    final reply = await tester.binding.defaultBinaryMessenger
        .handlePlatformMessage(
          'app.moye/book_drop',
          codec.encodeMethodCall(MethodCall(method, arguments)),
          null,
        );
    expect(reply, isNotNull, reason: 'No handler for $method');
    codec.decodeEnvelope(reply!);
    await tester.pump();
  }

  final overlay = find.byKey(const Key('book-drop-overlay'));
  expect(overlay, findsNothing);
  await send('enter');
  expect(overlay, findsOneWidget);
  await send('leave');
  await tester.pumpAndSettle();
  expect(overlay, findsNothing);

  await send('enter');
  expect(overlay, findsOneWidget);
  await send('drop', paths);
}

Future<void> _drop(
  WidgetTester tester,
  List<File> files,
  List<String> expectedSummary,
) async {
  await _sendDrop(tester, [for (final file in files) file.absolute.path]);
  await _waitFor(
    tester,
    find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          widget.key == const Key('library-import-summary') &&
          expectedSummary.every((part) => widget.data?.contains(part) ?? false),
      description: 'import summary containing ${expectedSummary.join(', ')}',
    ),
  );
  expect(find.byKey(const Key('book-drop-overlay')), findsNothing);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Windows file drops copy multiple books and refresh the library without navigating',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final temp = await Directory.systemTemp.createTemp('moye_drop_');
      addTearDown(() => temp.delete(recursive: true));
      final source = await Directory(p.join(temp.path, '拖放 测试')).create();
      final paths = await AppPaths.forRoot(
        Directory(p.join(temp.path, 'library')),
      );
      final database = LibraryDatabase.open(paths.databaseFile);
      final services = AppServices(
        paths: paths,
        database: database,
        library: LibraryRepository(
          database: database,
          paths: paths,
          files: BookFileStore(paths),
        ),
      );
      addTearDown(services.dispose);

      Future<File> fixture(String name, String target) =>
          File(p.join('test', 'fixtures', name))
              .copy(p.join(source.path, target));
      final pdf = await fixture('sample.pdf', '第一本 阅读样例.PDF');
      final epub = await fixture('sample.epub', '第二本 中文排版.EPUB');
      final other = await fixture('sample_outline.pdf', '第三本 有目录.pdf');
      final unsupported = await fixture('sample.txt', '无效 格式.bin');
      final originals = <String, String>{
        for (final file in [pdf, epub, other, unsupported])
          p.basename(file.path): sha256
              .convert(await file.readAsBytes())
              .toString(),
      };

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appServicesProvider.overrideWithValue(services)],
          child: const MoyeApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('library-empty')), findsOneWidget);

      await _drop(tester, [pdf, unsupported, epub], ['已导入 2 本', '1 个格式不支持']);
      await _waitFor(tester, find.text('2 本'));
      final initial = await services.library.listBooks();
      expect(
        initial.map((book) => book.format.name),
        unorderedEquals(['pdf', 'epub']),
      );
      expect(
        initial.map((book) => book.originalFileName),
        unorderedEquals([p.basename(pdf.path), p.basename(epub.path)]),
      );
      for (final book in initial) {
        expect(find.byKey(Key('book-card-${book.id}')), findsOneWidget);
      }

      Finder destination(String label) => find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text(label),
      );
      await tester.tap(destination('设置'));
      await tester.pumpAndSettle();
      final stats = find.byKey(const Key('settings-storage-card'));
      expect(
        find.descendant(of: stats, matching: find.text('2 本')),
        findsOneWidget,
      );

      // Drop a duplicate alongside a new file on a different route.
      await _drop(tester, [pdf, other], ['已导入 1 本', '1 本重复']);
      await _waitFor(
        tester,
        find.descendant(of: stats, matching: find.text('3 本')),
      );
      expect(
        tester
            .widget<NavigationRail>(find.byType(NavigationRail))
            .selectedIndex,
        2,
      );
      final books = await services.library.listBooks();
      expect(books, hasLength(3));
      expect(
        books.map((book) => book.id),
        containsAll(initial.map((book) => book.id)),
      );
      expect(
        books.map((book) => book.originalFileName),
        unorderedEquals(
          [pdf, epub, other].map((file) => p.basename(file.path)),
        ),
      );

      // Both originals and private copies must still match the input bytes.
      for (final entry in originals.entries) {
        final file = File(p.join(source.path, entry.key));
        expect(
          sha256.convert(await file.readAsBytes()).toString(),
          entry.value,
        );
      }
      for (final book in books) {
        final copy = paths.resolveRelative(book.relativePath);
        expect(p.isWithin(paths.booksDir.path, copy.path), isTrue);
        expect(book.fileHash, originals[book.originalFileName]);
        expect(
          sha256.convert(await copy.readAsBytes()).toString(),
          book.fileHash,
        );
      }
      expect(await paths.booksDir.list().length, 3);

      await tester.tap(destination('书库'));
      await tester.pumpAndSettle();
      expect(find.text('3 本'), findsOneWidget);
      for (final book in books) {
        expect(find.byKey(Key('book-card-${book.id}')), findsOneWidget);
      }
      // Import one more book while reading. The route and reading position
      // must stay intact, including while the underlying library refreshes.
      final reading = books.singleWhere((b) => b.format.name == 'epub');
      final card = find.byKey(Key('book-card-${reading.id}'));
      final router = GoRouter.of(tester.element(card));
      router.push('/reader/epub/${reading.id}');
      final indicator = find.byKey(const Key('epub-chapter-indicator'));
      await _waitFor(tester, indicator);
      await tester.pumpAndSettle();
      final before = tester.widget<Text>(indicator).data;
      final extra = await fixture('sample_links.epub', '阅读中导入.epub');
      await _drop(tester, [extra], ['已导入 1 本']);
      await _waitFor(tester, find.text('已导入 1 本'));
      expect(tester.widget<Text>(indicator).data, before);
      expect(await services.library.listBooks(), hasLength(4));
      router.pop();
      await _waitFor(tester, find.text('4 本'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    skip: !Platform.isWindows,
  );
}
