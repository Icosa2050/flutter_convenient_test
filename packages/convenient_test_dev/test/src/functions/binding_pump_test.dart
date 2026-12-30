import 'dart:async';
import 'dart:ui' as ui;

import 'package:convenient_test_dev/src/functions/binding.dart';
import 'package:flutter/scheduler.dart';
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
    expect(binding.schedulerPhase, SchedulerPhase.idle);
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

  testWidgets(
    'a pump in the gap fails when the skipped draw cannot request a frame',
    (t) async {
      binding.handleBeginFrame(null);
      Object? pumpError;
      final pumped = t.pump().then<void>(
        (_) {},
        onError: (Object error) => pumpError = error,
      );
      binding.platformDispatcher.failNextFrameRequest = true;
      expectSync(binding.handleDrawFrame, throwsA(same(_requestError)));
      expect(await _ends(binding, pumped), isTrue);
      expect(pumpError, same(_requestError));

      await t.pumpWidget(const SizedBox(key: Key('after')));
      expect(find.byKey(const Key('after')), findsOneWidget);
    },
  );

  testWidgets('a pump in the gap of a drawn frame ends with that draw', (
    t,
  ) async {
    await t.pumpWidget(const SizedBox.expand());
    // The binding draws the next frame to show the simulated pointer.
    final pointer = await t.startGesture(Offset.zero);
    await _nextGap(binding);
    expect(binding.schedulerPhase, SchedulerPhase.midFrameMicrotasks);

    await t.pumpWidget(const _TwoStates());
    expect(find.byKey(const Key('first')), findsOneWidget);
    await t.pump();
    expect(find.byKey(const Key('second')), findsOneWidget);
    await pointer.up();
  });

  testWidgets('a pump outside the gap takes exactly one frame', (t) async {
    await t.pumpWidget(const SizedBox());
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final begun = binding.begunFrameCount;
    await t.pump();

    expect(binding.begunFrameCount, begun + 1);
  });
}

/// Shows its first state for one frame, then corrects itself.
class _TwoStates extends StatefulWidget {
  const _TwoStates();

  @override
  State<_TwoStates> createState() => _TwoStatesState();
}

class _TwoStatesState extends State<_TwoStates> {
  var _state = 'first';

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => setState(() => _state = 'second'),
    );
  }

  @override
  Widget build(BuildContext context) => SizedBox(key: Key(_state));
}

final _requestError = StateError('frame request');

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
  late final _dispatcher = _Dispatcher();

  @override
  _Dispatcher get platformDispatcher => _dispatcher;
}

final class _Dispatcher extends TestPlatformDispatcher {
  _Dispatcher() : super(platformDispatcher: ui.PlatformDispatcher.instance);

  var failNextFrameRequest = false;

  @override
  void scheduleFrame() {
    if (failNextFrameRequest) {
      failNextFrameRequest = false;
      throw _requestError;
    }
    super.scheduleFrame();
  }
}
