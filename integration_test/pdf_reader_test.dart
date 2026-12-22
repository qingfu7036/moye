import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:intl/intl.dart';
import 'package:moye/app/moye_app.dart';
import 'package:moye/app/providers.dart';
import 'package:moye/core/app_services.dart';
import 'package:moye/core/database/library_database.dart';
import 'package:moye/core/models/book.dart';
import 'package:moye/core/storage/app_paths.dart';
import 'package:moye/core/storage/book_file_store.dart';
import 'package:moye/features/library/data/library_repository.dart';
import 'package:moye/features/reader/presentation/pdf_region_anchor.dart';
import 'package:moye/features/reader/presentation/widgets/region_mark_layer.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

AppServices _services(AppPaths paths) {
  final database = LibraryDatabase.open(paths.databaseFile);
  return AppServices(
    paths: paths,
    database: database,
    library: LibraryRepository(
      database: database,
      paths: paths,
      files: BookFileStore(paths),
    ),
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty) return;
  }
  throw TestFailure(
    'Timed out waiting for ${finder.describeMatch(Plurality.many)}',
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  pdfrxFlutterInitialize();

  testWidgets('opens a PDF at its saved page and returns to the library', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final temp = await tester.runAsync(
      () => Directory.systemTemp.createTemp('moye_reader_test_'),
    );
    final paths = (await tester.runAsync(() => AppPaths.forRoot(temp!)))!;
    final services = _services(paths);
    addTearDown(() async {
      try {
        services.dispose();
      } catch (_) {}
      if (await temp!.exists()) await temp.delete(recursive: true);
    });

    final fixture = p.join('test', 'fixtures', 'sample_outline.pdf');
    final imported = await tester.runAsync(
      () => services.library.importFile(fixture),
    );
    final book = imported!.book!;

    await tester.runAsync(() async {
      Pdfrx.cacheDirectoryPath ??= paths.cacheDir.path;
      final document = await PdfDocument.openFile(fixture);
      final pages = document.pages.length;
      await document.dispose();
      await services.library.saveProgress(
        book.id,
        pageNumber: pages >= 2 ? 2 : 1,
        totalPages: pages,
        pageOffset: 0.35,
      );
      await services.library.saveReaderSetting('reader.pdf.zoom', '1.5');
      await services.library.createBookmark(
        bookId: book.id,
        pageNumber: 1,
        pageOffset: 0.12,
        label: '其他页书签',
      );
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appServicesProvider.overrideWithValue(services)],
        child: const MoyeApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('book-card-${book.id}')));
    await tester.pumpAndSettle();

    final detailsScrollable = find
        .descendant(
          of: find.byKey(const Key('book-details')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.byKey(const Key('open-reader-button')),
      220,
      scrollable: detailsScrollable,
      maxScrolls: 20,
    );
    await tester.tap(find.byKey(const Key('open-reader-button')));
    await _pumpUntil(tester, find.byKey(const Key('reader-page-indicator')));

    expect(find.byType(PdfViewer), findsOneWidget);
    expect(find.textContaining('2 /'), findsOneWidget);
    expect(find.byTooltip('选择文字'), findsNothing);
    expect(find.byTooltip('复制选中文字'), findsNothing);

    await tester.pump(const Duration(milliseconds: 700));
    final viewer = tester.widget<PdfViewer>(find.byType(PdfViewer));
    final controller = viewer.controller!;
    final pageRect = controller.layout.pageLayouts[1];
    final visibleOffset =
        (controller.visibleRect.top - pageRect.top) / pageRect.height;
    expect(visibleOffset, closeTo(0.35, 0.08));
    expect(controller.currentZoom, closeTo(1.5, 0.05));

    final toggle = find.byKey(const Key('current-bookmark-toggle'));
    void expectBookmarkSelected(bool selected) {
      final button = tester.widget<IconButton>(toggle);
      expect(button.isSelected, selected);
      expect(button.tooltip, selected ? '删除当前书签' : '添加当前书签');
    }

    expectBookmarkSelected(false);
    await tester.tap(find.byTooltip('更多阅读工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('书签'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('bookmark-add-current')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭书签'));
    await tester.pumpAndSettle();
    expectBookmarkSelected(true);
    final savedBookmarks = await services.library.listBookmarks(book.id);
    expect(savedBookmarks, hasLength(2));
    final otherBookmark = savedBookmarks.singleWhere((b) => b.pageNumber == 1);
    final original = savedBookmarks.singleWhere((b) => b.pageNumber == 2);
    expect(original.pageOffset, closeTo(visibleOffset, 0.01));

    final ribbon = find.byKey(ValueKey('bookmark-ribbon-${original.id}'));
    expect(ribbon, findsOneWidget);
    final ribbonCenter = tester.getCenter(ribbon);
    expect(
      tester.getRect(find.byType(RegionMarkLayer)).contains(ribbonCenter),
      isTrue,
    );
    // pdfrx dispatches a single tap after its double-tap window elapses.
    await tester.tapAt(ribbonCenter);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expectBookmarkSelected(false);
    expect(ribbon, findsNothing);
    await tester.tap(find.widgetWithText(SnackBarAction, '撤销'));
    await tester.pumpAndSettle();
    expectBookmarkSelected(true);
    expect(ribbon, findsOneWidget);

    // Capture at a nonzero page offset, then change both pan and zoom.
    await tester.tap(find.byTooltip('标记区域'));
    await tester.pumpAndSettle();
    final start = tester.getCenter(find.byType(RegionMarkLayer));
    await tester.dragFrom(start, const Offset(120, 80));
    await _pumpUntil(tester, find.text('给这个标记写备注'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'PDF 定位回归');
    await tester.tap(find.text('保存标记'));
    await tester.pumpAndSettle();
    final notes = await tester.runAsync(
      () => services.library.listAnnotations(book.id),
    );
    final note = notes!.single;
    final part = PdfRegionAnchor.decode(note.anchor)!.parts.single;
    expect(part.page, 2);
    final marker = find.byKey(Key('annotation-marker-${note.id}'));
    await _pumpUntil(tester, marker);
    expect((tester.getTopLeft(marker) - start).distance, lessThan(2));
    final savedRect = part.inPage(pageRect);
    await controller.goToPosition(
      documentOffset: Offset(
        pageRect.left,
        pageRect.top + pageRect.height * 0.28,
      ),
      zoom: 1.8,
    );
    await tester.pumpAndSettle();
    final expected = controller.documentToGlobal(savedRect.topLeft)!;
    expect((tester.getTopLeft(marker) - expected).distance, lessThan(2));
    expect(
      tester.getSize(marker).width,
      closeTo(savedRect.width * controller.currentZoom, 1),
    );
    await tester.tapAt(tester.getCenter(marker));
    await _pumpUntil(tester, find.byType(AlertDialog));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('更多阅读工具'), findsOneWidget);
    await tester.tap(find.byTooltip('更多阅读工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('朗读'));
    await _pumpUntil(tester, find.byKey(const Key('tts-current-sentence')));
    await tester.pumpAndSettle();
    expect(find.text('系统语音 · 逐句朗读'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭朗读'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('目录'));
    await tester.pumpAndSettle();
    expect(find.text('第一章 文本型 PDF 与坐标'), findsOneWidget);
    await tester.tap(find.text('第二章 标注定位'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 /'), findsOneWidget);

    await tester.tap(find.byKey(const Key('reader-page-indicator')));
    await tester.pumpAndSettle();
    expect(find.text('跳转页码'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('pdf-page-input')), '3');
    await tester.tap(find.byKey(const Key('pdf-page-jump-confirm')));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 /'), findsOneWidget);
    expectBookmarkSelected(false);

    await tester.tap(find.byTooltip('更多阅读工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('书签'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第 2 页'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 /'), findsOneWidget);
    expectBookmarkSelected(true);
    expect(
      (controller.visibleRect.top - pageRect.top) / pageRect.height,
      closeTo(visibleOffset, 0.01),
    );

    // Delete on the bookmarked page, away from the saved position. Undo
    // must restore the original offset, not the current viewport's offset.
    await controller.goToPosition(
      documentOffset: Offset(
        pageRect.left,
        pageRect.top + pageRect.height * 0.10,
      ),
    );
    await tester.pumpAndSettle();
    expectBookmarkSelected(true);
    final beforeDelete = controller.visibleRect.top;
    expect(
      (beforeDelete - pageRect.top) / pageRect.height,
      closeTo(0.10, 0.01),
    );
    await tester.tap(toggle);
    final undo = find.widgetWithText(SnackBarAction, '撤销');
    await _pumpUntil(tester, undo);
    await tester.pumpAndSettle();
    expectBookmarkSelected(false);
    expect(
      tester.widget<PdfViewer>(find.byType(PdfViewer)).controller,
      same(controller),
    );
    expect(find.textContaining('2 /'), findsOneWidget);
    expect(find.byTooltip('关闭书签'), findsNothing);
    expect(controller.visibleRect.top, closeTo(beforeDelete, 1));
    final remaining = await services.library.listBookmarks(book.id);
    expect(remaining.single.id, otherBookmark.id);
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expectBookmarkSelected(true);
    final restored = await services.library.listBookmarks(book.id);
    expect(restored, hasLength(2));
    expect(restored.singleWhere((b) => b.pageNumber == 1).id, otherBookmark.id);
    expect(
      restored.singleWhere((b) => b.pageNumber == 2).pageOffset,
      closeTo(original.pageOffset, 0.001),
    );
    expect(controller.visibleRect.top, closeTo(beforeDelete, 1));

    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pdf-search-input')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('pdf-search-input')),
      'MOYE-PHASE0-ANCHOR',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, find.textContaining('1 / 1 个结果'));
    expect(find.textContaining('2 /'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭搜索'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pdf-search-input')), findsNothing);

    await tester.tap(find.byTooltip('返回书库'));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('book-card-${book.id}')), findsOneWidget);
    final progress = await tester.runAsync(
      () => services.library.getProgress(book.id),
    );
    expect(progress, isNotNull);
    expect(progress!.pageNumber, greaterThanOrEqualTo(1));
    final refreshed = await tester.runAsync(
      () => services.library.findById(book.id),
    );
    expect(refreshed!.lastOpenedAt, isNotNull);
    expect(refreshed.status, BookStatus.notStarted);

    // Returning from the reader must refresh the details timestamp, not leave
    // the pre-read value in the Riverpod cache.
    await tester.tap(find.byKey(Key('book-card-${book.id}')));
    await tester.pumpAndSettle();
    expect(find.text('最近阅读'), findsOneWidget);
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final recentRow = find
        .ancestor(of: find.text('最近阅读'), matching: find.byType(Row))
        .first;
    expect(
      find.descendant(of: recentRow, matching: find.textContaining(today)),
      findsOneWidget,
    );

    // Opening a saved mark should override the last reading position.
    await tester.scrollUntilVisible(
      find.byKey(const Key('open-annotations-button')),
      180,
      scrollable: detailsScrollable,
    );
    await tester.tap(find.byKey(const Key('open-annotations-button')));
    await _pumpUntil(tester, find.text('PDF 定位回归'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PDF 定位回归'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('annotation-go-to-source')));
    await _pumpUntil(tester, marker);
    await tester.pumpAndSettle();
    final reopened = tester
        .widget<PdfViewer>(find.byType(PdfViewer))
        .controller!;
    final target = part.inPage(reopened.layout.pageLayouts[part.page - 1]);
    expect(reopened.visibleRect.center.dy, closeTo(target.center.dy, 2));
    await tester.tap(find.byTooltip('返回书库'));
    await tester.pumpAndSettle();
  });
}
