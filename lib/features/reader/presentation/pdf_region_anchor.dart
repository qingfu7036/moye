import 'dart:ui';

/// A single rectangle expressed as fractions of a PDF page, origin top left.
/// Page numbers are one-based, as in pdfrx and the bookmarks table.
class PdfPageRegion {
  const PdfPageRegion(this.page, this.rect);

  final int page;
  final Rect rect;

  /// Pass a page in document coordinates for navigation, or a page-local
  /// rectangle at the current zoom for painting a page overlay.
  Rect inPage(Rect pageRect) => _project(rect, pageRect);
}

Rect _project(Rect unitRect, Rect bounds) => Rect.fromLTRB(
  bounds.left + bounds.width * unitRect.left,
  bounds.top + bounds.height * unitRect.top,
  bounds.left + bounds.width * unitRect.right,
  bounds.top + bounds.height * unitRect.bottom,
);

class PdfRegionAnchor {
  const PdfRegionAnchor._(this.parts);

  final List<PdfPageRegion> parts;

  /// The viewer and the selection layer occupy the same rectangle. Convert
  /// once, before awaiting the screenshot or letting the reader scroll again.
  static PdfRegionAnchor? fromSelection({
    required Rect selection,
    required Rect viewport,
    required List<Rect> pages,
  }) {
    if (!selection.isFinite || !viewport.isFinite || viewport.isEmpty) {
      return null;
    }
    final area = _project(selection, viewport).intersect(viewport);
    if (area.isEmpty) return null;
    final parts = <PdfPageRegion>[];
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      if (page.isEmpty || !page.isFinite || !page.overlaps(area)) continue;
      final hit = page.intersect(area);
      parts.add(
        PdfPageRegion(
          i + 1,
          Rect.fromLTRB(
            (hit.left - page.left) / page.width,
            (hit.top - page.top) / page.height,
            (hit.right - page.left) / page.width,
            (hit.bottom - page.top) / page.height,
          ),
        ),
      );
    }
    return parts.isEmpty ? null : PdfRegionAnchor._(parts);
  }

  Map<String, dynamic> toJson() => {
    'type': 'pdf',
    'v': 1,
    'pages': [
      for (final part in parts)
        {
          'page': part.page,
          'rect': [
            part.rect.left,
            part.rect.top,
            part.rect.right,
            part.rect.bottom,
          ],
        },
    ],
  };

  /// Old screenshots do not contain enough information for exact placement.
  /// Keep them readable in the warehouse, but never draw a guessed rectangle.
  static PdfRegionAnchor? decode(Map<String, dynamic>? data) {
    if (data == null || data['type'] != 'pdf' || data['v'] != 1) return null;
    final rows = data['pages'];
    if (rows is! List || rows.isEmpty) return null;
    final parts = <PdfPageRegion>[];
    var previousPage = 0;
    for (final row in rows) {
      if (row case {'page': int page, 'rect': [num l, num t, num r, num b]}) {
        final rect = Rect.fromLTRB(
          l.toDouble(),
          t.toDouble(),
          r.toDouble(),
          b.toDouble(),
        );
        if (page <= previousPage ||
            !rect.isFinite ||
            rect.isEmpty ||
            l < 0 ||
            t < 0 ||
            r > 1 ||
            b > 1) {
          return null;
        }
        parts.add(PdfPageRegion(page, rect));
        previousPage = page;
      } else {
        return null;
      }
    }
    return PdfRegionAnchor._(parts);
  }
}
