import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moye/core/epub/epub_parser.dart';
import 'package:moye/core/epub/epub_reader_source.dart';

void main() {
  test(
    'evicted images reload and closing releases the Windows file handle',
    () async {
      final home = await Directory.systemTemp.createTemp('moye_image_worker_');
      addTearDown(() => home.delete(recursive: true));
      final file = File('${home.path}/fixture.epub');
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('a', utf8.encode('aaaa')))
        ..addFile(ArchiveFile.bytes('b', utf8.encode('bbbb')));
      await file.writeAsBytes(ZipEncoder().encode(archive));
      final images = EpubImages(file.path, maxBytes: 4);
      addTearDown(images.dispose);
      final first = await images.load('a');
      expect(utf8.decode(first!), 'aaaa');
      expect(utf8.decode((await images.load('b'))!), 'bbbb');
      final reloaded = await images.load('a');
      expect(reloaded, orderedEquals(first));
      expect(identical(first, reloaded), isFalse);
      final pending = images.load('b');
      final closing = images.dispose();
      expect(await pending, isNull);
      expect(await images.load('a'), isNull);
      await closing;
      await images.dispose();
      final moved = await file.rename('${home.path}/closed.epub');
      expect(await moved.exists(), isTrue);
    },
  );

  test(
    'startup cancellation and worker failure settle every queued request',
    () async {
      final missing = 'test/fixtures/missing-worker-book.epub';
      final idle = EpubImages(missing);
      await idle.dispose();
      expect(await idle.load('a'), isNull);
      final opening = EpubImages(missing);
      final requests = [opening.load('a'), opening.load('b')];
      await opening.dispose();
      expect(await Future.wait(requests), everyElement(isNull));
      final failed = EpubImages(missing);
      addTearDown(failed.dispose);
      expect(
        await Future.wait([failed.load('a'), failed.load('b')]),
        everyElement(isNull),
      );
      expect(await failed.load('c'), isNull);
      await failed.dispose();
    },
  );

  test(
    'file reader retains text and anchors without eagerly extracting images',
    () async {
      final home = await Directory.systemTemp.createTemp('moye_lazy_');
      addTearDown(() => home.delete(recursive: true));
      final file = File('${home.path}/fixture.epub');
      final archive = Archive();
      void add(String name, String data) =>
          archive.addFile(ArchiveFile.bytes(name, utf8.encode(data)));
      add(
        'META-INF/container.xml',
        '<container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>',
      );
      add('OPS/book.opf', '''<package><manifest>
      <item id="one" href="one.xhtml" media-type="application/xhtml+xml"/>
      </manifest><spine><itemref idref="one"/></spine></package>''');
      add(
        'OPS/one.xhtml',
        '''<html><body><h1>Start</h1><p id="a">Paragraph<img src="a.png"/></p>
      <img src="b.png"/><p>Last paragraph</p></body></html>''',
      );
      add('OPS/a.png', 'first');
      add('OPS/b.png', 'second');
      await file.writeAsBytes(ZipEncoder().encode(archive));
      final document = await openEpub(file.path);
      final chapter = document.chapters.single;
      expect(chapter.anchors['a'], 1);
      expect(chapter.blocks, hasLength(5));
      expect(chapter.blocks[2].imageEntry, 'OPS/a.png');
      expect(chapter.blocks[3].imageEntry, 'OPS/b.png');
      expect(chapter.blocks.every((b) => b.imageBytes == null), isTrue);
      final images = EpubImages(file.path, maxBytes: 5);
      addTearDown(images.dispose);
      final request = images.load('OPS/a.png');
      expect(identical(images.load('OPS/a.png'), request), isTrue);
      final second = images.load('OPS/b.png');
      expect(utf8.decode((await request)!), 'first');
      expect(utf8.decode((await second)!), 'second');
      expect(identical(await request, await images.load('OPS/a.png')), isTrue);
      expect(await images.load('missing.png'), isNull);
      final index = EpubProgressIndex(document);
      expect(index.fraction(0, 0, 0), 0);
      expect(index.fraction(0, 4, 0), lessThan(1));
      expect(index.fraction(0, 4, 0, reachedEnd: true), 1);
    },
  );

  test(
    'background parser preserves chapter text and progress is monotonic',
    () async {
      final file = File('test/fixtures/sample_links.epub');
      final doc = await openEpub(file.path);
      final eager = const EpubParser().parse(await file.readAsBytes());
      expect(
        doc.chapters.map((c) => c.plainText),
        eager.chapters.map((c) => c.plainText),
      );
      expect(doc.toc.map((c) => c.href), eager.toc.map((c) => c.href));
      final index = EpubProgressIndex(doc);
      double previous = -1;
      for (final chapter in doc.chapters) {
        for (var b = 0; b < chapter.blocks.length; b++) {
          final start = index.fraction(chapter.index, b, 0);
          final half = index.fraction(chapter.index, b, 0.5);
          expect(start, greaterThan(previous));
          expect(half, greaterThan(start));
          expect(half, lessThan(1));
          previous = half;
        }
      }
    },
  );
}
