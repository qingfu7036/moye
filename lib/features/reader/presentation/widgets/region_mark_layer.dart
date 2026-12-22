import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/gestures.dart';

import '../../../../core/models/annotation.dart';

/// A screenshot-like rectangular selection layer used by both readers.
///
/// The child is wrapped in a RepaintBoundary so the selected region can be
/// cropped without including the floating controls or the note dialog.
class RegionMarkLayer extends StatefulWidget {
  const RegionMarkLayer({
    super.key,
    required this.boundaryKey,
    required this.child,
    required this.marking,
    required this.annotations,
    required this.onSelected,
    required this.onAnnotationTap,
    required this.onCancel,
  });

  final GlobalKey boundaryKey;
  final Widget child;
  final bool marking;
  final List<RegionAnnotation> annotations;
  final ValueChanged<Rect> onSelected;
  final ValueChanged<RegionAnnotation> onAnnotationTap;
  final VoidCallback onCancel;

  @override
  State<RegionMarkLayer> createState() => _RegionMarkLayerState();
}

class _RegionMarkLayerState extends State<RegionMarkLayer> {
  Offset? _start;
  Offset? _end;

  Rect? get _selection {
    final start = _start;
    final end = _end;
    if (start == null || end == null) return null;
    return Rect.fromPoints(start, end);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final selection = _selection;
        return Stack(
          fit: StackFit.expand,
          children: [
            _CaptureBoundary(key: widget.boundaryKey, child: widget.child),
            if (!widget.marking)
              for (final annotation in widget.annotations)
                _marker(annotation, size),
            if (widget.marking)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onPanCancel: () => setState(() {
                    _start = null;
                    _end = null;
                  }),
                  onPanStart: (details) {
                    setState(() {
                      _start = details.localPosition;
                      _end = details.localPosition;
                    });
                  },
                  onPanUpdate: (details) {
                    setState(() => _end = details.localPosition);
                  },
                  onPanEnd: (_) {
                    final rect = _selection?.intersect(Offset.zero & size);
                    if (rect == null || rect.width < 12 || rect.height < 12) {
                      setState(() {
                        _start = null;
                        _end = null;
                      });
                      return;
                    }
                    final normalized = Rect.fromLTWH(
                      (rect.left / size.width).clamp(0.0, 1.0),
                      (rect.top / size.height).clamp(0.0, 1.0),
                      (rect.width / size.width).clamp(0.0, 1.0),
                      (rect.height / size.height).clamp(0.0, 1.0),
                    );
                    setState(() {
                      _start = null;
                      _end = null;
                    });
                    widget.onSelected(normalized);
                  },
                  child: Stack(
                    children: [
                      Container(color: Colors.black.withValues(alpha: 0.12)),
                      if (selection != null)
                        Positioned.fromRect(
                          rect: selection,
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.18),
                              border: Border.all(color: Colors.amber, width: 2),
                            ),
                          ),
                        ),
                      Positioned(
                        top: 12,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: Material(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.crop_free_rounded,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                                  const SizedBox(width: 7),
                                  const Text(
                                    '拖动框选要标记的区域',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  GestureDetector(
                                    onTap: widget.onCancel,
                                    child: const Text(
                                      '取消',
                                      style: TextStyle(
                                        color: Colors.amber,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _marker(RegionAnnotation annotation, Size size) => RegionMarker(
    annotation: annotation,
    rect: Rect.fromLTWH(
      annotation.left * size.width,
      annotation.top * size.height,
      annotation.width * size.width,
      annotation.height * size.height,
    ),
    onTap: () => widget.onAnnotationTap(annotation),
  );
}

/// Paint each fragment inside its page or content block. A multi-part mark
/// has just one primary fragment, with the note icon and navigation key.
class RegionMarker extends StatelessWidget {
  const RegionMarker({
    super.key,
    required this.annotation,
    required this.rect,
    required this.onTap,
    this.primary = true,
  });

  final RegionAnnotation annotation;
  final Rect rect;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    if (!rect.isFinite || rect.isEmpty) return const SizedBox.shrink();
    return Positioned.fromRect(
      rect: rect,
      child: GestureDetector(
        key: primary ? Key('annotation-marker-${annotation.id}') : null,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.amber.withValues(alpha: 0.16),
            border: Border.all(
              color: Colors.amber.shade700.withValues(alpha: 0.9),
              width: 1.25,
            ),
            borderRadius: BorderRadius.circular(3),
          ),
          child: !primary || rect.shortestSide < 20
              ? null
              : const Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: EdgeInsets.all(2),
                    child: CircleAvatar(
                      backgroundColor: Colors.amber,
                      radius: 7,
                      child: Icon(
                        Icons.notes_rounded,
                        size: 10,
                        color: Colors.black,
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class _CaptureBoundary extends SingleChildRenderObjectWidget {
  const _CaptureBoundary({required super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RegionBoundary();
}

class _RegionBoundary extends RenderRepaintBoundary {
  Future<ui.Image> snapshot(Rect rect, double ratio) =>
      (layer! as OffsetLayer).toImage(rect, pixelRatio: ratio);
}

/// Rasterize only the selection. Avoid encoding, decoding and cropping an
/// extra full-window PNG on the UI thread, particularly on high-DPI desktops.
Future<Uint8List?> captureRegion(
  GlobalKey boundaryKey,
  Rect normalizedSelection, {
  double pixelRatio = 2,
}) async {
  ui.Image? crop;
  try {
    final object = boundaryKey.currentContext?.findRenderObject();
    if (object is! _RegionBoundary ||
        !object.hasSize ||
        !normalizedSelection.isFinite) {
      return null;
    }
    final size = object.size;
    final bounds = Rect.fromLTRB(
      normalizedSelection.left * size.width,
      normalizedSelection.top * size.height,
      normalizedSelection.right * size.width,
      normalizedSelection.bottom * size.height,
    ).intersect(Offset.zero & size);
    if (bounds.isEmpty || pixelRatio <= 0) return null;
    crop = await object.snapshot(bounds, pixelRatio);
    final bytes = await crop.toByteData(format: ui.ImageByteFormat.png);
    return bytes?.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  } catch (_) {
    return null;
  } finally {
    crop?.dispose();
  }
}

/// Small note editor shared by PDF/EPUB marker flows.
Future<String?> showAnnotationNoteDialog(
  BuildContext context, {
  Uint8List? imageBytes,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _NoteEditorDialog(imageBytes: imageBytes),
  );
}

class _NoteEditorDialog extends StatefulWidget {
  const _NoteEditorDialog({this.imageBytes});

  final Uint8List? imageBytes;

  @override
  State<_NoteEditorDialog> createState() => _NoteEditorDialogState();
}

class _NoteEditorDialogState extends State<_NoteEditorDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final imageBytes = widget.imageBytes;
    return AlertDialog(
      title: const Text('给这个标记写备注'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (imageBytes != null && imageBytes.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(
                  imageBytes,
                  height: 150,
                  fit: BoxFit.contain,
                ),
              ),
            if (imageBytes != null && imageBytes.isNotEmpty)
              const SizedBox(height: 12),
            if (imageBytes == null) const Text('截图未成功，保存后仅保留位置与备注。'),
            TextField(
              controller: _controller,
              autofocus: true,
              minLines: 3,
              maxLines: 6,
              decoration: const InputDecoration(
                hintText: '例如：这里解释了…… / 这段很重要 / 待查资料',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '备注可以为空；保存后会出现在本书的标记仓库中。',
              style: TextStyle(fontSize: 11),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          child: const Text('保存标记'),
        ),
      ],
    );
  }
}
