import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moye/core/models/annotation.dart';
import 'package:moye/features/reader/presentation/epub_anchor.dart';
import 'package:moye/features/reader/presentation/widgets/region_mark_layer.dart';

RegionAnnotation _saved(Map<String, dynamic>? anchor) => RegionAnnotation(
  id: 'mark',
  bookId: 'book',
  chapterIndex: 0,
  blockIndex: 3,
  left: 0,
  top: 0,
  width: 1,
  height: 1,
  note: '',
  createdAt: DateTime.utc(2025),
  anchor: anchor == null
      ? null
      : jsonDecode(jsonEncode(anchor)) as Map<String, dynamic>,
);

const _viewport = Key('viewport');
const _primary = Key('annotation-marker-mark');

Widget _reader(
  EpubAnchors anchors, {
  double width = 360,
  double fontSize = 16,
  int chapter = 0,
  bool image = false,
  ScrollController? vertical,
  ScrollController? horizontal,
}) {
  Widget block(Widget child, int index) => EpubAnchorBlock(
    anchors: anchors,
    chapter: chapter,
    index: index,
    isText: !image,
    marking: false,
    onTap: (_) {},
    child: child,
  );
  final style = TextStyle(fontSize: fontSize, height: 1.2);
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: width,
        height: 180,
        child: RepaintBoundary(
          key: _viewport,
          child: SingleChildScrollView(
            controller: vertical,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 40),
                if (image)
                  SingleChildScrollView(
                    controller: horizontal,
                    scrollDirection: Axis.horizontal,
                    child: block(const SizedBox(width: 720, height: 120), 3),
                  )
                else ...[
                  block(SelectableText('alpha beta TARGET', style: style), 3),
                  const SizedBox(height: 8),
                  block(SelectableText('second', style: style), 4),
                ],
                const SizedBox(height: 400),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

Rect _word(WidgetTester tester) {
  final state = tester.state<EditableTextState>(
    find.byType(EditableText).first,
  );
  final text = state.renderEditable;
  const selection = TextSelection(baseOffset: 11, extentOffset: 17);
  final local = text.getBoxesForSelection(selection).single.toRect();
  return local.shift(text.localToGlobal(Offset.zero));
}

EpubSelection? _capture(WidgetTester tester, EpubAnchors anchors, Rect rect) {
  final box = tester.renderObject<RenderBox>(find.byKey(_viewport));
  final local = rect.shift(-box.localToGlobal(Offset.zero));
  return anchors.capture(
    box,
    0,
    Rect.fromLTRB(
      local.left / box.size.width,
      local.top / box.size.height,
      local.right / box.size.width,
      local.bottom / box.size.height,
    ),
  );
}

void main() {
  testWidgets(
    'tracks the selected characters after reflow, scrolling and reopening',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final anchors = EpubAnchors();
      await tester.pumpWidget(_reader(anchors, vertical: controller));
      final before = _word(tester);
      final selected = _capture(tester, anchors, before.deflate(1))!;
      expect(selected.quote, 'TARGET');
      expect(selected.firstBlock, 3);
      final restored = EpubAnchors()..add(_saved(selected.anchor));
      await tester.pumpWidget(
        _reader(restored, vertical: controller, width: 165, fontSize: 20),
      );
      await tester.pumpAndSettle();
      expect(_word(tester).top, greaterThan(before.top));
      expect(tester.getRect(find.byKey(_primary)), _word(tester));
      controller.jumpTo(35);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(_primary)), _word(tester));
      await tester.pumpWidget(_reader(restored, chapter: 1));
      await tester.pumpAndSettle();
      expect(find.byType(RegionMarker), findsNothing);
    },
  );

  testWidgets('captures two paragraphs but draws only one primary marker', (
    tester,
  ) async {
    final anchors = EpubAnchors();
    await tester.pumpWidget(_reader(anchors));
    final selection = _capture(
      tester,
      anchors,
      const Rect.fromLTWH(0, 32, 360, 88),
    )!;
    expect(selection.quote, 'alpha beta TARGET\nsecond');
    expect(selection.anchor['parts'], hasLength(2));
    anchors.add(_saved(selection.anchor));
    await tester.pumpWidget(_reader(anchors));
    await tester.pumpAndSettle();
    expect(find.byType(RegionMarker), findsNWidgets(2));
    expect(find.byKey(_primary), findsOneWidget);
  });

  testWidgets(
    'image fragment tracks horizontal pan and can be revealed on return',
    (tester) async {
      final controller = ScrollController(initialScrollOffset: 300);
      addTearDown(controller.dispose);
      final anchors = EpubAnchors();
      await tester.pumpWidget(
        _reader(anchors, image: true, horizontal: controller),
      );
      final selected = _capture(
        tester,
        anchors,
        const Rect.fromLTWH(120, 70, 90, 60),
      )!;
      expect(selected.quote, isEmpty);
      anchors.add(_saved(selected.anchor));
      await tester.pumpWidget(
        _reader(anchors, image: true, horizontal: controller),
      );
      await tester.pumpAndSettle();
      final mark = find.byKey(_primary);
      expect(tester.getTopLeft(mark).dx, closeTo(120, 0.01));
      controller.jumpTo(220);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(mark).dx, closeTo(200, 0.01));
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(mark).dx, greaterThan(360));
      anchors.revealId = 'mark';
      await tester.pumpWidget(
        _reader(anchors, image: true, horizontal: controller),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(_viewport)).contains(tester.getCenter(mark)),
        isTrue,
      );
      expect(anchors.revealId, isNull);
    },
  );

  testWidgets(
    'ignores viewport-only or malformed markers, and blank selections',
    (tester) async {
      final anchors = EpubAnchors()
        ..add(_saved(null))
        ..add(
          _saved({
            'type': 'epub',
            'version': 1,
            'parts': [
              {
                'block': 3,
                'rect': [0, 'bad', 1, 1],
              },
              {
                'block': 3,
                'rect': [0, 0, 1, 1],
                'ranges': [
                  [0, 9999],
                ],
              },
            ],
          }),
        );
      await tester.pumpWidget(_reader(anchors));
      await tester.pumpAndSettle();
      expect(find.byType(RegionMarker), findsNothing);
      expect(
        _capture(tester, anchors, const Rect.fromLTWH(0, 120, 300, 36)),
        isNull,
      );
    },
  );
}
