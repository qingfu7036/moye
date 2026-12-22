import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'epub_parser.dart';

/// The UI isolate never opens or inflates the ZIP. Running a top-level
/// function also keeps UI state out of messages sent to the worker.
Future<EpubDocument> openEpub(String path) =>
    Isolate.run(() => const EpubParser().parseFile(path));

/// One lazy worker per open book. Keep the ZIP directory and the underlying
/// input stream together so every lookup can seek straight to its image.
Future<void> _imageWorker((String, SendPort) start) async {
  final (path, replies) = start;
  final requests = ReceivePort();
  InputFileStream? input;
  Archive? archive;
  try {
    replies.send(requests.sendPort);
    await for (final name in requests) {
      if (name == null) break;
      archive ??= ZipDecoder().decodeStream(
        input ??= InputFileStream(path),
        verify: true,
      );
      TransferableTypedData? payload;
      try {
        // readBytes() would retain a decompressed copy in each ArchiveFile.
        final entry = archive.findFile(name as String);
        final bytes = entry?.rawContent?.getStream().toUint8List();
        if (bytes != null) payload = TransferableTypedData.fromList([bytes]);
      } catch (_) {
        // A damaged image must not take down the reader or other requests.
      }
      replies.send((name, payload));
    }
  } finally {
    requests.close();
    input?.closeSync();
  }
}

/// Keep only a bounded LRU of encoded bytes. One request in flight gives
/// backpressure when the user scrolls quickly and makes shutdown inexpensive.
class EpubImages {
  EpubImages(this.path, {this.maxBytes = 16 * 1024 * 1024});
  final String path;
  final int maxBytes;
  final _recent = <String, Uint8List>{};
  final _pending = <String, Completer<Uint8List?>>{};
  final _stopped = Completer<void>();
  ReceivePort? _replies;
  SendPort? _requests;
  bool _closed = false;
  int _bytes = 0;

  Future<Uint8List?> load(String name) {
    if (_closed) return Future.value(null);
    final cached = _recent.remove(name);
    if (cached != null) {
      _recent[name] = cached;
      return Future.value(cached);
    }
    final existing = _pending[name];
    if (existing != null) return existing.future;
    final request = _pending[name] = Completer<Uint8List?>();
    if (_replies == null) {
      unawaited(_start());
    } else if (_pending.length == 1) {
      _requests?.send(name);
    }
    return request.future;
  }

  Future<void> _start() async {
    final replies = _replies = ReceivePort();
    replies.listen(_receive);
    try {
      await Isolate.spawn(
        _imageWorker,
        (path, replies.sendPort),
        onExit: replies.sendPort,
        onError: replies.sendPort,
        debugName: 'epub-images',
      );
    } catch (_) {
      _finish(); // Spawn failed, so no onExit message will arrive.
    }
  }

  void _receive(dynamic message) {
    if (message == null) {
      _finish();
    } else if (message is SendPort) {
      _requests = message;
      // dispose() may have run while the worker was starting.
      message.send(_closed ? null : _pending.keys.first);
    } else if (!_closed && message is (String, TransferableTypedData?)) {
      final (name, payload) = message;
      final data = payload?.materialize().asUint8List();
      if (data != null && data.isNotEmpty && data.length <= maxBytes) {
        _recent[name] = data;
        _bytes += data.length;
        while (_bytes > maxBytes) {
          _bytes -= _recent.remove(_recent.keys.first)!.length;
        }
      }
      _pending.remove(name)!.complete(data);
      if (_pending.isNotEmpty) _requests!.send(_pending.keys.first);
    }
    // A fatal worker error (e.g. a missing file) is followed by onExit.
  }

  void _cancel() {
    _closed = true;
    for (final request in _pending.values) {
      request.complete(null);
    }
    _pending.clear();
    _recent.clear();
    _bytes = 0;
  }

  void _finish() {
    if (_stopped.isCompleted) return;
    _cancel();
    _replies?.close();
    _replies = null;
    _requests = null;
    _stopped.complete();
  }

  /// Cancels queued reads immediately. Await before moving or deleting the
  /// book on Windows to ensure the worker has closed its file handle.
  Future<void> dispose() {
    if (!_closed) {
      _cancel();
      if (_replies == null) {
        _finish();
      } else {
        _requests?.send(null);
      }
    }
    return _stopped.future;
  }
}

/// Cumulative offsets keep progress independent of font size and the number
/// of spine items. Images count as a block even if there is no alt text.
class EpubProgressIndex {
  EpubProgressIndex(EpubDocument document) {
    for (final chapter in document.chapters) {
      final offsets = [_total];
      for (final block in chapter.blocks) {
        _total += block.kind == EpubBlockKind.image
            ? 200
            : block.text.length + 1;
        offsets.add(_total);
      }
      _chapters.add(offsets);
    }
  }

  int _total = 0;
  final _chapters = <List<int>>[];

  bool lastChapter(int chapter) =>
      chapter >= 0 &&
      chapter < _chapters.length &&
      _chapters[chapter].last == _total;

  double fraction(
    int chapter,
    int block,
    double within, {
    bool reachedEnd = false,
  }) {
    if (_total == 0 || chapter < 0 || chapter >= _chapters.length) return 0;
    final offsets = _chapters[chapter];
    if (reachedEnd && lastChapter(chapter)) return 1;
    if (offsets.length == 1) return offsets.first / _total;
    final index = block.clamp(0, offsets.length - 2);
    final units = offsets[index + 1] - offsets[index];
    return (offsets[index] + within.clamp(0.0, 1.0) * units) / _total;
  }
}
