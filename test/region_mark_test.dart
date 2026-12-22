import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moye/features/reader/presentation/widgets/region_mark_layer.dart';

void main() {
  testWidgets('captures a selected rectangle as a PNG', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 240,
          height: 180,
          child: RegionMarkLayer(
            boundaryKey: key,
            marking: false,
            annotations: const [],
            onSelected: (_) {},
            onAnnotationTap: (_) {},
            onCancel: () {},
            child: Container(color: Colors.orange),
          ),
        ),
      ),
    );
    final bytes = await tester.runAsync(
      () => captureRegion(key, const Rect.fromLTWH(0.1, 0.1, 0.4, 0.4)),
    );
    expect(bytes, isNotNull);
    expect(bytes!.length, greaterThan(20));
    final png = ByteData.sublistView(bytes);
    final size = tester.getSize(find.byKey(key));
    expect(png.getUint32(16), closeTo(size.width * 0.8, 1));
    expect(png.getUint32(20), closeTo(size.height * 0.8, 1));
    expect(
      await captureRegion(key, const Rect.fromLTWH(1.1, 0, 0.5, 0.6)),
      isNull,
    );
  });
}
