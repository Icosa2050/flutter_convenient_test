import 'dart:async';
import 'dart:ui' as ui;

import 'package:convenient_test_dev/src/functions/binding.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// `pump` called between `handleBeginFrame` and `handleDrawFrame`.
///
/// The engine flushes microtasks there. A test that awaits a platform message
/// resumes in that flush when a frame was already queued behind the message.
void main() {
  final binding = _Binding();

  /// Resumes the caller in the gap of a frame that the binding skips, while the
  /// scheduler counts on a frame, as after any rebuild request.
  Future<void> enterGap() async {
    binding.scheduleFrame();
    await _nextGap(binding);
    await _nextGap(binding);
    expect(binding.hasScheduledFrame, isTrue);
  }

  testWidgets('pumpWidget in the gap draws, and the next pump ends', (t) async {
    await enterGap();
    await t.pumpWidget(const SizedBox(key: Key('inGap')));
    final drawn = find.byKey(const Key('inGap')).evaluate().isNotEmpty;
    final ended = await _ends(binding, t.pump());

    expect(
      (drawn: drawn, nextPumpEnded: ended),
      (drawn: true, nextPumpEnded: true),
    );
  });

  testWidgets('a pump with a duration in the gap keeps its duration', (
    t,
  ) async {
    const duration = Duration(milliseconds: 100);
    await enterGap();
    final watch = Stopwatch()..start();
    await t.pumpWidget(const SizedBox(key: Key('inGap')), duration: duration);

    expect(watch.elapsed, greaterThanOrEqualTo(duration));
    expect(find.byKey(const Key('inGap')), findsOneWidget);
    expect(await _ends(binding, t.pump(duration)), isTrue);
  });

  testWidgets('a pump in the gap fails with the error the draw throws', (
    t,
  ) async {
    binding.handleBeginFrame(null);
    Object? pumpError;
    final pumped = t.pump().then<void>(
      (_) {},
      onError: (Object error) => pumpError = error,
    );
    binding.platformDispatcher.failNextFrameRequest = true;
    expectSync(binding.handleDrawFrame, throwsA(same(_drawError)));
    expect(await _ends(binding, pumped), isTrue);
    expect(pumpError, same(_drawError));

    await t.pumpWidget(const SizedBox(key: Key('after')));
    expect(find.byKey(const Key('after')), findsOneWidget);
  });

  testWidgets('a pump in the gap ends when the frame reports an error', (
    t,
  ) async {
    await t.pumpWidget(const SizedBox());
    final framePolicy = binding.framePolicy;
    addTearDown(() => binding.framePolicy = framePolicy);
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
    binding.scheduleFrameCallback((_) => throw _frameError);
    await _nextGap(binding);
    expect(t.takeException(), same(_frameError));
    await t.pumpWidget(const SizedBox(key: Key('inGap')));

    expect(find.byKey(const Key('inGap')), findsOneWidget);
    expect(await _ends(binding, t.pump()), isTrue);
  });

  testWidgets('a pump outside the gap takes exactly one frame', (t) async {
    await t.pumpWidget(const SizedBox());
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final begun = binding.begunFrames;
    await t.pump();

    expect(binding.begunFrames, begun + 1);
  });
}

final _drawError = StateError('draw');
final _frameError = StateError('frame callback');

Future<void> _nextGap(_Binding binding) {
  final gap = Completer<void>();
  final dispatcher = binding.platformDispatcher;
  final beginFrame = dispatcher.onBeginFrame!;
  dispatcher.onBeginFrame = (timeStamp) {
    dispatcher.onBeginFrame = beginFrame;
    beginFrame(timeStamp);
    gap.complete();
  };
  return gap.future;
}

/// Whether [future] ends within two seconds. Otherwise a frame is requested, so
/// that the stuck pump ends and only this test fails.
Future<bool> _ends(_Binding binding, Future<void> future) async {
  var ended = false;
  unawaited(future.then((_) => ended = true));
  for (var i = 0; i < 100 && !ended; i += 1) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  if (ended) return true;
  binding.platformDispatcher.scheduleFrame();
  await future;
  return false;
}

final class _Binding extends MyIntegrationTestWidgetsFlutterBinding {
  var begunFrames = 0;

  late final _dispatcher = _Dispatcher();

  @override
  _Dispatcher get platformDispatcher => _dispatcher;

  @override
  void handleBeginFrame(Duration? rawTimeStamp) {
    begunFrames += 1;
    super.handleBeginFrame(rawTimeStamp);
  }
}

final class _Dispatcher extends TestPlatformDispatcher {
  _Dispatcher() : super(platformDispatcher: ui.PlatformDispatcher.instance);

  var failNextFrameRequest = false;

  @override
  void scheduleFrame() {
    if (failNextFrameRequest) {
      failNextFrameRequest = false;
      throw _drawError;
    }
    super.scheduleFrame();
  }
}
