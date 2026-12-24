import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The outgoing reader can still be mounted while another reader is opening.
class ReaderImmersion extends ChangeNotifier {
  static const _channel = MethodChannel('app.moye/reader');
  static ReaderImmersion? _owner;

  bool get enabled => Platform.isAndroid;
  bool get active => _owner == this;

  void toggle() {
    if (!enabled) return;
    if (active) {
      showControls();
      return;
    }
    _owner = this;
    unawaited(_setBarsHidden(true));
    notifyListeners();
  }

  void showControls() {
    if (!active) return;
    _owner = null;
    unawaited(_setBarsHidden(false));
    notifyListeners();
  }

  Future<void> _setBarsHidden(bool hidden) async {
    try {
      await _channel.invokeMethod<void>('setImmersive', hidden);
    } on PlatformException {
      // In multi-window mode the system may keep its own bars visible.
    }
  }

  @override
  void dispose() {
    if (active) {
      _owner = null;
      unawaited(_setBarsHidden(false));
    }
    super.dispose();
  }
}
