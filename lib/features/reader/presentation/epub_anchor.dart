import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/models/annotation.dart';
import 'widgets/region_mark_layer.dart';

typedef EpubSelection = ({
  int firstBlock,
  String quote,
  Map<String, dynamic> anchor,
});
typedef _Fragment = ({
  RegionAnnotation annotation,
  bool primary,
  Rect rect,
  List<TextSelection> ranges,
});
typedef _Marker = ({RegionAnnotation annotation, Rect rect, bool primary});

/// Only mounted blocks participate in capture. Saved fragments are indexed
/// separately so scrolling never has to scan every annotation in the book.
class EpubAnchors {
  final _blocks = <_EpubAnchorBlockState>{};
  final _byBlock = <(int, int), List<_Fragment>>{};
  String? revealId;

  void add(RegionAnnotation annotation) {
    final anchor = annotation.anchor;
    final chapter = annotation.chapterIndex;
    if (chapter == null ||
        anchor?['type'] != 'epub' ||
        anchor?['version'] != 1) {
      return; // Older viewport-only markers have no reliable content coordinates.
    }
    final parts = anchor?['parts'];
    if (parts is! List) return;
    var primary = true;
    for (final part in parts) {
      if (part is! Map) continue;
      final index = part['block'];
      final coords = part['rect'];
      if (index is! int ||
          index < 0 ||
          coords is! List ||
          coords.length != 4 ||
          !coords.every((n) => n is num && n >= 0 && n <= 1)) {
        continue;
      }
      final values = coords.cast<num>();
      final rect = Rect.fromLTRB(
        values[0].toDouble(),
        values[1].toDouble(),
        values[2].toDouble(),
        values[3].toDouble(),
      );
      if (rect.isEmpty) continue;
      final ranges = <TextSelection>[];
      if (part['ranges'] case final List offsets) {
        for (final range in offsets) {
          if (range case [final int start, final int end]
              when start >= 0 && end > start) {
            ranges.add(TextSelection(baseOffset: start, extentOffset: end));
          }
        }
      }
      (_byBlock[(chapter, index)] ??= []).add((
        annotation: annotation,
        primary: primary,
        rect: rect,
        ranges: ranges,
      ));
      primary = false;
    }
  }

  EpubSelection? capture(RenderBox viewport, int chapter, Rect normalized) {
    final area = _expand(
      normalized,
      viewport.size,
    ).intersect(Offset.zero & viewport.size);
    if (area.isEmpty) return null;
    final parts = <int, Map<String, dynamic>>{};
    final quotes = <int, String>{};
    for (final state in _blocks) {
      if (!state.mounted || state.widget.chapter != chapter) continue;
      final box = state.context.findRenderObject();
      if (box is! RenderBox ||
          !box.attached ||
          !box.hasSize ||
          box.size.isEmpty) {
        continue;
      }
      final offset = box.localToGlobal(Offset.zero, ancestor: viewport);
      final hit = area.shift(-offset).intersect(Offset.zero & box.size);
      if (!hit.isFinite || hit.isEmpty) continue;
      final index = state.widget.index;
      final part = <String, dynamic>{
        'block': index,
        'rect': [
          hit.left / box.size.width,
          hit.top / box.size.height,
          hit.right / box.size.width,
          hit.bottom / box.size.height,
        ],
      };
      if (state.widget.isText) {
        final text = _findText(box);
        if (text == null) continue;
        final local = hit.shift(
          -text.localToGlobal(Offset.zero, ancestor: box),
        );
        final ranges = _rangesForRect(text, local);
        if (ranges.isEmpty) continue;
        part['ranges'] = [
          for (final range in ranges) [range.start, range.end],
        ];
        quotes[index] = ranges
            .map((range) => range.textInside(text.plainText))
            .join('\n');
      }
      parts[index] = part;
    }
    if (parts.isEmpty) return null;
    final indices = parts.keys.toList()..sort();
    return (
      firstBlock: indices.first,
      quote: indices
          .map((index) => quotes[index])
          .whereType<String>()
          .join('\n'),
      anchor: {
        'type': 'epub',
        'version': 1,
        'parts': [for (final index in indices) parts[index]!],
      },
    );
  }
}

Rect _expand(Rect relative, Size size) => Rect.fromLTRB(
  relative.left * size.width,
  relative.top * size.height,
  relative.right * size.width,
  relative.bottom * size.height,
);

// Use the actual SelectableText layout, including text scaling, ruby spans,
// glyph fallback, list indentation and the current direction of each line.
RenderEditable? _findText(RenderObject root) {
  if (root is RenderEditable) return root;
  RenderEditable? result;
  root.visitChildren((child) => result ??= _findText(child));
  return result;
}

List<TextSelection> _rangesForRect(RenderEditable text, Rect selected) {
  final all = TextSelection(baseOffset: 0, extentOffset: text.plainText.length);
  final ranges = <TextSelection>[];
  for (final line in text.getBoxesForSelection(all)) {
    final box = line.toRect().intersect(selected);
    if (box.isEmpty) continue;
    final y = (line.top + line.bottom) / 2;
    int offset(double x) =>
        text.getPositionForPoint(text.localToGlobal(Offset(x, y))).offset;
    final a = offset(box.left);
    final b = offset(box.right);
    if (a != b) ranges.add(TextSelection(baseOffset: a, extentOffset: b));
  }
  ranges.sort((a, b) => a.start.compareTo(b.start));
  final merged = <TextSelection>[];
  for (final range in ranges) {
    if (merged.isEmpty || merged.last.end < range.start) {
      merged.add(range);
    } else if (range.end > merged.last.end) {
      merged.last = TextSelection(
        baseOffset: merged.last.start,
        extentOffset: range.end,
      );
    }
  }
  return merged;
}

/// This stack sits *inside* both scroll axes. Text fragments follow glyphs
/// after reflow. An image/table fragment scales in that object's coordinates.
class EpubAnchorBlock extends StatefulWidget {
  const EpubAnchorBlock({
    super.key,
    required this.anchors,
    required this.chapter,
    required this.index,
    required this.isText,
    required this.marking,
    required this.onTap,
    required this.child,
  });

  final EpubAnchors anchors;
  final int chapter;
  final int index;
  final bool isText;
  final bool marking;
  final ValueChanged<RegionAnnotation> onTap;
  final Widget child;

  @override
  State<EpubAnchorBlock> createState() => _EpubAnchorBlockState();
}

class _EpubAnchorBlockState extends State<EpubAnchorBlock> {
  List<_Marker> _markers = const [];
  bool _pending = false;

  @override
  void initState() {
    super.initState();
    widget.anchors._blocks.add(this);
  }

  @override
  void didUpdateWidget(EpubAnchorBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.anchors != widget.anchors) {
      oldWidget.anchors._blocks.remove(this);
      widget.anchors._blocks.add(this);
    }
  }

  @override
  void dispose() {
    widget.anchors._blocks.remove(this);
    super.dispose();
  }

  void _measureAfterLayout() {
    if (_pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (!mounted) return;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return;
      final text = widget.isText ? _findText(box) : null;
      final origin =
          text?.localToGlobal(Offset.zero, ancestor: box) ?? Offset.zero;
      final fresh = <_Marker>[];
      final fragments = widget.anchors._byBlock[(widget.chapter, widget.index)];
      for (final part in fragments ?? const <_Fragment>[]) {
        var primary = part.primary;
        void add(Rect rect) {
          if (rect.isEmpty || !rect.isFinite) return;
          fresh.add((
            annotation: part.annotation,
            rect: rect,
            primary: primary,
          ));
          primary = false;
        }

        if (!widget.isText) {
          add(_expand(part.rect, box.size));
        } else if (text != null) {
          for (final range in part.ranges) {
            if (range.end > text.plainText.length) continue;
            for (final line in text.getBoxesForSelection(range)) {
              add(line.toRect().shift(origin));
            }
          }
        }
      }
      if (!listEquals(_markers, fresh)) setState(() => _markers = fresh);
    });
  }

  Widget _marker(_Marker mark) {
    final child = RegionMarker(
      annotation: mark.annotation,
      rect: mark.rect,
      primary: mark.primary,
      onTap: () => widget.onTap(mark.annotation),
    );
    if (!mark.primary || mark.annotation.id != widget.anchors.revealId) {
      return child;
    }
    return Builder(
      builder: (markerContext) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!markerContext.mounted ||
              widget.anchors.revealId != mark.annotation.id) {
            return;
          }
          widget.anchors.revealId = null;
          Scrollable.ensureVisible(markerContext, alignment: 0.25);
        });
        return child;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final marked = widget.anchors._byBlock.containsKey((
      widget.chapter,
      widget.index,
    ));
    if (marked && !widget.marking) _measureAfterLayout();
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        if (marked && !widget.marking) _measureAfterLayout();
        return false;
      },
      child: SizeChangedLayoutNotifier(
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            if (marked && !widget.marking)
              for (final marker in _markers) _marker(marker),
          ],
        ),
      ),
    );
  }
}
