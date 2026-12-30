import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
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

  /// How many frames the engine has begun, including those this binding skips.
  ///
  /// While [hasScheduledFrame] is true, a count that stands still means that no
  /// frame arrives.
  int get begunFrameCount => _begunFrameCount;
  int _begunFrameCount = 0;

  bool _isInSkippedFrame = false;
  Completer<void>? _drawEnded;

  @override
  void handleBeginFrame(Duration? rawTimeStamp) {
    _begunFrameCount += 1;
    super.handleBeginFrame(rawTimeStamp);
    // The scheduler does not hear of a skipped frame. In a drawn one it waits
    // in midFrameMicrotasks for the draw.
    _isInSkippedFrame = schedulerPhase == SchedulerPhase.idle;
  }

  @override
  void handleDrawFrame() {
    final drawEnded = _drawEnded;
    _drawEnded = null;
    _isInSkippedFrame = false;
    try {
      super.handleDrawFrame();
    } catch (error, stackTrace) {
      drawEnded?.completeError(error, stackTrace);
      rethrow;
    }
    drawEnded?.complete();
  }

  /// Waits for the current frame to end when called in a skipped frame.
  ///
  /// The engine flushes microtasks between the begin and the draw of a frame,
  /// so a test that awaits a platform message can resume there. When
  /// LiveTestWidgetsFlutterBinding skips that frame, its handleDrawFrame would
  /// complete this pump without drawing and without requesting another frame,
  /// while hasScheduledFrame stays true: the next pump would request none
  /// either and never end. A frame that is drawn completes the pump itself.
  @override
  Future<void> pump([
    Duration? duration,
    EnginePhase newPhase = EnginePhase.sendSemanticsUpdate,
  ]) {
    if (!_isInSkippedFrame) return super.pump(duration, newPhase);
    final drawEnded = _drawEnded ??= Completer<void>();
    return TestAsyncUtils.guard<void>(() async {
      await drawEnded.future;
      await pump(duration, newPhase);
    });
  }
}
