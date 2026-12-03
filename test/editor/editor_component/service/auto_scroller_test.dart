import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:appflowy_editor/src/editor/editor_component/service/scroll/auto_scroller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Captures the rect passed to [startAutoScrollIfNecessary] without triggering
/// real scrolling, so we can assert on the proxy rect computation.
class _CapturingAutoScroller extends AutoScroller {
  _CapturingAutoScroller(super.scrollable);

  Rect? capturedRect;

  @override
  void startAutoScrollIfNecessary(Rect dragTarget, {Duration? duration}) {
    capturedRect = dragTarget;
    // intentionally do not call super — we only want the rect
  }
}

void main() {
  group('AutoScroller.startAutoScroll', () {
    late ScrollableState scrollableState;

    setUp(() async {});

    /// Builds a minimal scrollable so we can obtain a real [ScrollableState].
    Future<void> buildScrollable(WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SingleChildScrollView(
            child: SizedBox(height: 2000),
          ),
        ),
      );
      await tester.pumpAndSettle();
      scrollableState =
          tester.state<ScrollableState>(find.byType(Scrollable).first);
    }

    // Regression test for:
    // When dragging the left selection handle upward on iOS/Android, the screen
    // was scrolling DOWN (showing content below) instead of UP (showing content
    // above). The root cause was that the proxy rect used for auto-scroll
    // detection extended 220px DOWNWARD from the selection start, so when the
    // handle was in the lower portion of the viewport the rect's bottom exceeded
    // the viewport edge and triggered a downward scroll.
    testWidgets(
      'left handle drag (AxisDirection.up) — proxy rect extends upward from offset',
      (tester) async {
        await buildScrollable(tester);

        final scroller = _CapturingAutoScroller(scrollableState);
        const offset = Offset(100, 500);
        const edgeOffset = 200.0;

        scroller.startAutoScroll(
          offset,
          direction: AxisDirection.up,
        );

        expect(scroller.capturedRect, isNotNull);

        // Rect must extend UPWARD: top = offset.dy - edgeOffset, bottom = offset.dy
        expect(
          scroller.capturedRect!.top,
          offset.dy - edgeOffset,
          reason: 'proxy rect should start edgeOffset pixels ABOVE the handle',
        );
        expect(
          scroller.capturedRect!.bottom,
          offset.dy,
          reason:
              'proxy rect bottom should be at the handle position, not below it',
        );

        // Guard: bottom must NOT be offset.dy + edgeOffset (the old buggy value
        // that caused downward scrolling when the handle was near the bottom of
        // the viewport).
        expect(
          scroller.capturedRect!.bottom,
          isNot(offset.dy + edgeOffset),
          reason:
              'old buggy value extended the rect downward, triggering wrong-direction scroll',
        );
      },
    );

    testWidgets(
      'right handle drag (AxisDirection.down) — proxy rect is centered on offset',
      (tester) async {
        await buildScrollable(tester);

        final scroller = _CapturingAutoScroller(scrollableState);
        const offset = Offset(100, 300);
        const edgeOffset = 200.0;

        scroller.startAutoScroll(
          offset,
          direction: AxisDirection.down,
        );

        expect(scroller.capturedRect, isNotNull);

        // For AxisDirection.down the rect starts at offset and extends downward.
        expect(
          scroller.capturedRect!.top,
          offset.dy,
          reason: 'proxy rect should start at the handle position',
        );
        expect(
          scroller.capturedRect!.bottom,
          offset.dy + edgeOffset,
          reason: 'proxy rect should extend edgeOffset pixels BELOW the handle',
        );
        expect(scroller.capturedRect!.height, edgeOffset);
      },
    );

    testWidgets(
      'no direction — proxy rect is centered on offset',
      (tester) async {
        await buildScrollable(tester);

        final scroller = _CapturingAutoScroller(scrollableState);
        const offset = Offset(50, 200);
        const edgeOffset = 100.0;

        scroller.startAutoScroll(offset, edgeOffset: edgeOffset);

        expect(scroller.capturedRect, isNotNull);
        expect(scroller.capturedRect!.center, offset);
        expect(scroller.capturedRect!.width, edgeOffset);
        expect(scroller.capturedRect!.height, edgeOffset);
      },
    );
  });

  // The caret follows the selection with a zero duration, so every step is a
  // jumpTo and the next step runs as a microtask. A bounce between both edges
  // then never yields a frame and freezes the app (an ANR on Android). Without
  // the guards these tests never finish: the loop starves the test's own
  // timeout as well.
  group('AutoScroller with a zero duration', () {
    late ScrollableState scrollable;

    Future<void> buildViewport(
      WidgetTester tester, {
      double initialOffset = 0,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              height: 150,
              child: SingleChildScrollView(
                controller: ScrollController(
                  initialScrollOffset: initialOffset,
                ),
                child: const SizedBox(height: 2000),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      scrollable = tester.state<ScrollableState>(find.byType(Scrollable).first);
    }

    testWidgets('leaves a target taller than the viewport alone',
        (tester) async {
      await buildViewport(tester);
      final scroller = AutoScroller(scrollable);

      scroller.startAutoScroll(
        const Offset(100, 75),
        edgeOffset: 220,
        duration: Duration.zero,
      );
      await tester.pump();

      expect(scrollable.position.pixels, 0);
      expect(scroller.scrolling, isFalse);
    });

    testWidgets('stops instead of bouncing back when a step overshoots',
        (tester) async {
      await buildViewport(tester, initialOffset: 500);
      final scroller = AutoScroller(scrollable);

      // A 145-high target 3 above the top edge. The first step (20, the
      // largest) overshoots it, and its bottom ends up below the viewport.
      scroller.startAutoScroll(
        const Offset(100, 69.5),
        edgeOffset: 145,
        duration: Duration.zero,
      );
      await tester.pump();

      expect(scrollable.position.pixels, 480);
      expect(scroller.scrolling, isFalse);
    });

    testWidgets('still reveals a target that fits', (tester) async {
      await buildViewport(tester);
      final scroller = AutoScroller(scrollable);

      // A 100-high target whose bottom is 30 below the viewport.
      scroller.startAutoScroll(
        const Offset(100, 130),
        edgeOffset: 100,
        duration: Duration.zero,
      );
      await tester.pump();

      expect(scrollable.position.pixels, greaterThanOrEqualTo(30));
      expect(scroller.scrolling, isFalse);
    });

    testWidgets('a caret move in a long document in a short editor settles',
        (tester) async {
      final document = Document.blank();
      for (var i = 0; i < 40; i++) {
        document.insert(
          [i],
          [paragraphNode(text: 'Line $i of a post far longer than the editor')],
        );
      }
      final editorState = EditorState(document: document);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SizedBox(
                  // Shorter than the default 220 auto-scroll edge offset.
                  height: 150,
                  child: AppFlowyEditor(
                    editorState: editorState,
                    editorScrollController: EditorScrollController(
                      editorState: editorState,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final caret = Selection.collapsed(Position(path: [2], offset: 5));
      editorState.selection = caret;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(editorState.selection, caret);
    });
  });
}
