import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:moye/app/app_shell.dart';
import 'package:moye/app/providers.dart';
import 'package:moye/app/theme.dart';
import 'package:moye/core/models/book.dart';
import 'package:moye/features/library/presentation/library_page.dart';

Book _book(BookFormat format) => Book(
  id: format.name,
  title: '测试书籍 ${format.name}',
  author: '测试作者',
  format: format,
  originalFileName: 'book.${format.name}',
  relativePath: 'books/book.${format.name}',
  fileHash: '0123456789abcdef',
  fileSize: 256,
  status: BookStatus.notStarted,
  addedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  metadataSource: 'file_name',
);

Future<GoRouter> _pumpLibrary(WidgetTester tester, List<Book> books) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 720);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetViewInsets);
  final router = GoRouter(
    initialLocation: '/library',
    routes: [
      GoRoute(
        path: '/library',
        builder: (_, _) =>
            const AppShell(location: '/library', child: LibraryPage()),
      ),
      for (final path in ['/reader/:bookId', '/reader/epub/:bookId'])
        GoRoute(
          path: path,
          builder: (_, state) => Scaffold(body: Text(state.uri.path)),
        ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        coverBackfillProvider.overrideWith((ref) async {}),
        libraryBooksProvider.overrideWith((ref) async {
          final query = ref.watch(libraryFilterProvider).query;
          return books.where((book) => book.title.contains(query)).toList();
        }),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        theme: moyeTheme(Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  for (final grid in [true, false]) {
    testWidgets(
      'Android ${grid ? 'grid' : 'list'} opens covers directly and keeps details reachable',
      (tester) async {
        final router = await _pumpLibrary(tester, [
          _book(BookFormat.pdf),
          _book(BookFormat.epub),
        ]);
        if (!grid) {
          await tester.tap(find.byKey(const Key('library-view-toggle')));
          await tester.pumpAndSettle();
        }
        expect(
          find.byKey(Key(grid ? 'library-grid' : 'library-list')),
          findsOneWidget,
        );
        for (final id in ['pdf', 'epub']) {
          final cover = find.byKey(Key('book-cover-$id'));
          await tester.tap(cover);
          await tester.pumpAndSettle();
          expect(
            find.text(id == 'pdf' ? '/reader/pdf' : '/reader/epub/epub'),
            findsOneWidget,
          );
          expect(find.byKey(const Key('book-details')), findsNothing);
          router.pop();
          await tester.pumpAndSettle();
          await tester.longPress(cover);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('book-details')), findsOneWidget);
          await tester.tap(find.byTooltip('关闭'));
          await tester.pumpAndSettle();
          final title = find.byKey(Key('book-title-$id'));
          await tester.ensureVisible(title);
          await tester.tap(title);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('details-title')), findsOneWidget);
          await tester.tap(find.byTooltip('关闭'));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      },
      variant: android,
    );
  }

  testWidgets('Android unsupported formats retain details and management', (
    tester,
  ) async {
    await _pumpLibrary(tester, [_book(BookFormat.docx)]);
    await tester.tap(find.byKey(const Key('book-card-docx')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('book-details')), findsOneWidget);
    expect(find.byKey(const Key('open-reader-button')), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: android);

  testWidgets(
    'Android search leaves room for text and results with keyboard and rotation',
    (tester) async {
      await _pumpLibrary(tester, [
        _book(BookFormat.pdf),
        _book(BookFormat.epub),
      ]);
      final search = find.byKey(const Key('library-search'));
      expect(tester.getSize(search).width, greaterThan(260));
      await tester.enterText(search, 'pdf');
      tester.view.viewInsets = const FakeViewPadding(bottom: 350);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      final editable = find.descendant(
        of: search,
        matching: find.byType(EditableText),
      );
      expect(tester.getSize(editable).width, greaterThan(140));
      expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
      expect(
        find.byKey(const Key('book-cover-pdf')).hitTestable(),
        findsOneWidget,
      );
      expect(find.byKey(const Key('book-card-epub')), findsNothing);
      tester.view.physicalSize = const Size(720, 320);
      tester.view.viewInsets = const FakeViewPadding(bottom: 135);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('book-cover-pdf')).hitTestable(),
        findsOneWidget,
      );
      await tester.enterText(search, 'no matches');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('library-no-results')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: android,
  );
}
