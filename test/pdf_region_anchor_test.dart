import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:moye/features/reader/presentation/pdf_region_anchor.dart';

void main() {
  const pages = [
    Rect.fromLTWH(100, 10, 400, 800),
    Rect.fromLTWH(50, 830, 500, 600),
  ];

  test(
    'a scrolled selection scales and translates with its page, not its view',
    () {
      final anchor = PdfRegionAnchor.fromSelection(
        selection: const Rect.fromLTWH(0.25, 0.25, 0.5, 0.5),
        viewport: const Rect.fromLTWH(150, 210, 200, 400),
        pages: pages,
      )!;
      final part = anchor.parts.single;
      expect(part.page, 1);
      expect(part.inPage(pages.first), const Rect.fromLTWH(200, 310, 100, 200));
      expect(
        part.inPage(const Rect.fromLTWH(-220, -300, 800, 1600)),
        const Rect.fromLTWH(-20, 300, 200, 400),
      );
    },
  );

  test('cross-page selection skips margins and survives a JSON round trip', () {
    final anchor = PdfRegionAnchor.fromSelection(
      selection: const Rect.fromLTWH(0, 0, 1, 1),
      viewport: const Rect.fromLTWH(0, 710, 300, 270),
      pages: pages,
    )!;
    final saved =
        jsonDecode(jsonEncode(anchor.toJson())) as Map<String, dynamic>;
    final parts = PdfRegionAnchor.decode(saved)!.parts;
    expect(parts.map((part) => part.page), [1, 2]);
    expect(
      parts.first.inPage(pages.first),
      const Rect.fromLTWH(100, 710, 200, 100),
    );
    expect(
      parts.last.inPage(pages.last),
      const Rect.fromLTWH(50, 830, 250, 150),
    );
  });

  test('a selection entirely in a gutter has no anchor', () {
    expect(
      PdfRegionAnchor.fromSelection(
        selection: const Rect.fromLTWH(0, 0, 1, 1),
        viewport: const Rect.fromLTWH(0, 810, 450, 20),
        pages: pages,
      ),
      isNull,
    );
  });

  test('legacy, future and malformed anchors never draw guessed overlays', () {
    expect(PdfRegionAnchor.decode(null), isNull);
    expect(
      PdfRegionAnchor.decode({'type': 'pdf', 'v': 2, 'pages': []}),
      isNull,
    );
    for (final rect in [
      [0, 0, -1, 1],
      [0, 0, 1.2, 1],
      [0, 0, double.nan, 1],
      [0, 0, 1],
      [0, 0, '1', 1],
    ]) {
      expect(
        PdfRegionAnchor.decode({
          'type': 'pdf',
          'v': 1,
          'pages': [
            {'page': 1, 'rect': rect},
          ],
        }),
        isNull,
      );
    }
  });
}
