import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

class MyIntegrationTestWidgetsFlutterBinding
    extends IntegrationTestWidgetsFlutterBinding {
  @override
  void handlePointerEvent(PointerEvent event) {
    // A desktop pointer packet can outlive its render view across a hot
    // restart. LiveTestWidgetsFlutterBinding assumes that every device event
    // still has a matching view and uses firstWhere, which throws before the
    // new application view is attached. Ignore only that stale-view packet;
    // current-view device events and all other binding errors remain visible.
    final isStaleDeviceEvent =
        pointerEventSource == TestBindingEventSource.device &&
        !shouldPropagateDevicePointerEvents &&
        deviceEventDispatcher != null &&
        !renderViews.any(
          (renderView) => renderView.flutterView.viewId == event.viewId,
        );
    if (isStaleDeviceEvent) {
      return;
    }

    super.handlePointerEvent(event);
  }

  bool _isBetweenBeginAndDraw = false;
  Completer<void>? _drawEnded;

  @override
  void handleBeginFrame(Duration? rawTimeStamp) {
    // Set first: this call decides whether the frame is skipped, and the engine
    // calls handleDrawFrame even when it throws.
    _isBetweenBeginAndDraw = true;
    super.handleBeginFrame(rawTimeStamp);
  }

  @override
  void handleDrawFrame() {
    final drawEnded = _drawEnded;
    _drawEnded = null;
    _isBetweenBeginAndDraw = false;
    try {
      super.handleDrawFrame();
    } catch (error, stackTrace) {
      drawEnded?.completeError(error, stackTrace);
      rethrow;
    }
    drawEnded?.complete();
  }

  /// Waits for the current frame to end when called between its begin and draw.
  ///
  /// The engine flushes microtasks there, so a test that awaits a platform
  /// message can resume in the middle of a frame.
  /// LiveTestWidgetsFlutterBinding may have decided to skip that frame. Its
  /// handleDrawFrame would then complete this pump without drawing and without
  /// requesting another frame, while hasScheduledFrame stays true: the next
  /// pump would request none either and never end.
  @override
  Future<void> pump([
    Duration? duration,
    EnginePhase newPhase = EnginePhase.sendSemanticsUpdate,
  ]) {
    if (!_isBetweenBeginAndDraw) return super.pump(duration, newPhase);
    final drawEnded = _drawEnded ??= Completer<void>();
    return TestAsyncUtils.guard<void>(() async {
      await drawEnded.future;
      await pump(duration, newPhase);
    });
  }
}
