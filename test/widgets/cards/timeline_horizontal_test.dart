import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wuthering_waves_convene_gacha_analyzer/l10n/generated/app_localizations.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/localization_metadata.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/models/gacha_record.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/item_image_index.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/timeline_entries.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/item_image_index.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/theme/app_theme.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/theme/tokens.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/banner_colors.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/cards/timeline_horizontal.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/cards/timeline_node.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/gacha_item_icon.dart';

TimelineEntry _e(String name, String gachaType, int pulls, DateTime time) =>
    TimelineEntry(
      name: name,
      gachaType: gachaType,
      time: time,
      pullsSincePrev: pulls,
    );

Widget _wrap(Widget Function(BuildContext ctx, BannerColors colors) build) =>
    MaterialApp(
      theme: buildDarkTheme(),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SizedBox(
          width: 1000,
          height: 160,
          child: Builder(
            builder: (ctx) {
              final colors = BannerColors.of(Theme.of(ctx).brightness);
              return build(ctx, colors);
            },
          ),
        ),
      ),
    );

/// 在所有 Text.rich 子樹中遞迴找 text 等於 [text] 的 span，回傳其顏色。
Color? richSpanColor(WidgetTester tester, String text) {
  TextSpan? search(TextSpan span) {
    if (span.text == text) return span;
    for (final child in span.children ?? const <InlineSpan>[]) {
      if (child is TextSpan) {
        final r = search(child);
        if (r != null) return r;
      }
    }
    return null;
  }

  for (final w in tester.widgetList<Text>(find.byType(Text))) {
    final span = w.textSpan;
    if (span is TextSpan) {
      final r = search(span);
      if (r != null) return r.style?.color;
    }
  }
  return null;
}

void main() {
  testWidgets('empty + no nowPulls → shows timelineNoRecords', (tester) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) => TimelineHorizontal(entries: const [], targetRank: 5),
      ),
    );
    final l = AppLocalizations.of(
      tester.element(find.byType(TimelineHorizontal)),
    )!;
    expect(
      find.text(l.timelineNoRecordsForRank(l.rarityStar(5))),
      findsOneWidget,
    );
  });

  testWidgets('renders one column per entry', (tester) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) => TimelineHorizontal(
          entries: [
            _e('夜蘭', '301', 87, DateTime(2025, 4, 1)),
            _e('流浪者', '301', 74, DateTime(2025, 3, 1)),
          ],
          targetRank: 5,
        ),
      ),
    );
    expect(find.text('夜蘭'), findsOneWidget);
    expect(find.text('流浪者'), findsOneWidget);
  });

  testWidgets('nowPulls != null → adds Now column at the leftmost', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) => TimelineHorizontal(
          entries: [_e('夜蘭', '301', 87, DateTime(2025, 4, 1))],
          nowPulls: 28,
          targetRank: 5,
        ),
      ),
    );
    final l = AppLocalizations.of(
      tester.element(find.byType(TimelineHorizontal)),
    )!;
    expect(find.text(l.timelineNowLabel), findsOneWidget);
    expect(find.text(l.timelineNowPulls(28)), findsOneWidget);
  });

  testWidgets('empty + nowPulls != null → renders only the Now column', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) =>
            TimelineHorizontal(entries: const [], nowPulls: 5, targetRank: 5),
      ),
    );
    final l = AppLocalizations.of(
      tester.element(find.byType(TimelineHorizontal)),
    )!;
    expect(find.text(l.timelineNowLabel), findsOneWidget);
    expect(
      find.text(l.timelineNoRecordsForRank(l.rarityStar(5))),
      findsNothing,
    );
  });

  testWidgets('Now column appears leftmost (before entry columns)', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) => TimelineHorizontal(
          entries: [_e('夜蘭', '301', 87, DateTime(2025, 4, 1))],
          nowPulls: 28,
          targetRank: 5,
        ),
      ),
    );
    final l = AppLocalizations.of(
      tester.element(find.byType(TimelineHorizontal)),
    )!;
    final nowLeft = tester.getTopLeft(find.text(l.timelineNowLabel)).dx;
    final entryLeft = tester.getTopLeft(find.text('夜蘭')).dx;
    expect(nowLeft, lessThan(entryLeft));
  });

  testWidgets('overflowing content is horizontally scrollable', (tester) async {
    // 20 entries × 90px = 1800px content; viewport is 1000px → must overflow.
    final entries = [
      for (var i = 19; i >= 0; i--)
        _e(
          'E$i',
          '301',
          60 + (19 - i),
          DateTime(2025, 1, 1).add(Duration(days: i)),
        ),
    ];
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) => TimelineHorizontal(entries: entries, targetRank: 5),
      ),
    );
    final scrollableState = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(TimelineHorizontal),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollableState.position.axis, Axis.horizontal);
    expect(
      scrollableState.position.maxScrollExtent,
      greaterThan(0),
      reason:
          '20 entries × 90px (1800px) must overflow the test viewport (800px) '
          'so scroll is enabled. If this fails the timeline lost its '
          'scrollability.',
    );
  });

  // ---- Scroll affordance (fade + arrows) ----

  List<TimelineEntry> manyEntries(int n) => [
    for (var i = n - 1; i >= 0; i--)
      _e(
        'E$i',
        '301',
        60 + (n - 1 - i),
        DateTime(2025, 1, 1).add(Duration(days: i)),
      ),
  ];

  testWidgets('overflow + offset=0 → right arrow visible, left hidden', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) =>
            TimelineHorizontal(entries: manyEntries(20), targetRank: 5),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    expect(find.byIcon(Icons.chevron_left), findsNothing);
  });

  testWidgets('overflow + offset=middle → both arrows visible', (tester) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) =>
            TimelineHorizontal(entries: manyEntries(20), targetRank: 5),
      ),
    );
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(TimelineHorizontal),
        matching: find.byType(Scrollable),
      ),
    );
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent / 2);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    expect(find.byIcon(Icons.chevron_left), findsOneWidget);
  });

  testWidgets('overflow + offset=max → left arrow visible, right hidden', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) =>
            TimelineHorizontal(entries: manyEntries(20), targetRank: 5),
      ),
    );
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(TimelineHorizontal),
        matching: find.byType(Scrollable),
      ),
    );
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.chevron_left), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
  });

  testWidgets('no overflow (2 entries) → no arrows on either side', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) => TimelineHorizontal(
          entries: [
            _e('夜蘭', '301', 87, DateTime(2025, 4, 1)),
            _e('流浪者', '301', 74, DateTime(2025, 3, 1)),
          ],
          targetRank: 5,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.chevron_left), findsNothing);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
  });

  testWidgets('drag cursor only shows over columns, not empty space', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) =>
            const TimelineHorizontal(entries: [], targetRank: 5, nowPulls: 3),
      ),
    );
    final mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      pointer: 1,
    );
    addTearDown(mouse.removePointer);
    final origin = tester.getTopLeft(find.byType(TimelineHorizontal));

    await mouse.addPointer(location: origin + const Offset(45, 80));
    await tester.pump();
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.resizeLeftRight,
    );

    await mouse.moveTo(origin + const Offset(500, 80));
    await tester.pump();
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.basic,
    );
  });

  testWidgets('only builds the columns near the viewport', (tester) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) =>
            TimelineHorizontal(entries: manyEntries(300), targetRank: 5),
      ),
    );
    expect(find.text('E299'), findsOneWidget);
    expect(find.text('E0', skipOffstage: false), findsNothing);
  });

  testWidgets('scroll offset survives being scrolled out of a lazy list', (
    tester,
  ) async {
    const listKey = Key('outer');
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ListView(
            key: listKey,
            children: [
              SizedBox(
                height: 160,
                child: TimelineHorizontal(
                  entries: manyEntries(60),
                  targetRank: 5,
                ),
              ),
              const SizedBox(height: 5000),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();

    await tester.drag(find.byKey(listKey), const Offset(0, -6000));
    await tester.pumpAndSettle();
    expect(find.byType(TimelineHorizontal), findsNothing);
    await tester.drag(find.byKey(listKey), const Offset(0, 6000));
    await tester.pumpAndSettle();

    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(TimelineHorizontal),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollable.position.pixels, closeTo(180, 0.5));
  });

  testWidgets('tap right arrow → scrolls by one column (90 px)', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) =>
            TimelineHorizontal(entries: manyEntries(20), targetRank: 5),
      ),
    );
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(TimelineHorizontal),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollable.position.pixels, 0);
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, closeTo(90, 0.5));
  });

  testWidgets(
    'tap right arrow repeatedly → clamps at maxScrollExtent and hides right arrow',
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          (ctx, colors) =>
              TimelineHorizontal(entries: manyEntries(20), targetRank: 5),
        ),
      );
      await tester.pumpAndSettle();
      final scrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(TimelineHorizontal),
          matching: find.byType(Scrollable),
        ),
      );
      // 1800 - 1000 = 800 px max; 90 px/tap → 10 taps is plenty
      for (var i = 0; i < 12; i++) {
        await tester.tap(find.byIcon(Icons.chevron_right));
        await tester.pumpAndSettle();
      }
      expect(
        scrollable.position.pixels,
        closeTo(scrollable.position.maxScrollExtent, 0.5),
      );
      expect(find.byIcon(Icons.chevron_right), findsNothing);
      expect(find.byIcon(Icons.chevron_left), findsOneWidget);
    },
  );

  testWidgets(
    'entries shrink from overflow to non-overflow → arrows disappear',
    (tester) async {
      Widget makeWidget(List<TimelineEntry> entries) => _wrap(
        (ctx, colors) => TimelineHorizontal(entries: entries, targetRank: 5),
      );
      await tester.pumpWidget(makeWidget(manyEntries(20)));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);

      await tester.pumpWidget(
        makeWidget([
          _e('夜蘭', '301', 87, DateTime(2025, 4, 1)),
          _e('流浪者', '301', 74, DateTime(2025, 3, 1)),
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.chevron_right), findsNothing);
      expect(find.byIcon(Icons.chevron_left), findsNothing);
    },
  );

  testWidgets(
    'empty + no nowPulls → no scroll affordance even if widget renders',
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          (ctx, colors) => TimelineHorizontal(entries: const [], targetRank: 5),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.chevron_left), findsNothing);
      expect(find.byIcon(Icons.chevron_right), findsNothing);
    },
  );

  /// 呈現帶圖示的兩欄時間軸（夜蘭、納西妲），回傳其條目；[height] 為 null 時高度不受限（依內容）。
  Future<List<TimelineEntry>> pumpIconTimeline(
    WidgetTester tester, {
    double? height = 240,
  }) async {
    late Directory tempDir;
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('timeline_h_icon_test_');
    });
    addTearDown(() async {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    });
    final container = ProviderContainer(
      overrides: [
        itemImageIndexStorageProvider.overrideWithValue(
          ItemImageIndexStorage(tempDir),
        ),
        itemImageCacheDirProvider.overrideWithValue(tempDir),
      ],
    );
    addTearDown(container.dispose);
    await tester.runAsync(
      () => container.read(itemImageIndexProvider.notifier).waitForLoad(),
    );

    final records = [
      GachaRecord(
        resourceId: 1001,
        qualityLevel: 5,
        resourceType: '角色',
        cardPoolType: '1',
        name: '夜蘭',
        count: 1,
        time: DateTime(2025, 4, 1),
      ),
      GachaRecord(
        resourceId: 1002,
        qualityLevel: 5,
        resourceType: '角色',
        cardPoolType: '1',
        name: '納西妲',
        count: 1,
        time: DateTime(2025, 3, 1),
      ),
    ];
    final entries = buildTimelineEntries(records, targetRank: 5);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildDarkTheme(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 1000,
                height: height,
                child: TimelineHorizontal(entries: entries, targetRank: 5),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return entries;
  }

  testWidgets('每欄名稱上方顯示 GachaItemIcon', (tester) async {
    final entries = await pumpIconTimeline(tester);
    expect(find.byType(GachaItemIcon), findsNWidgets(entries.length));
  });

  testWidgets('nodes with an icon above stay on the axis line', (tester) async {
    await pumpIconTimeline(tester);
    final axisY = tester.getCenter(find.byType(TimelineHorizontal)).dy;
    for (final node in find.byType(TimelineNode).evaluate()) {
      expect(
        tester.getCenter(find.byWidget(node.widget)).dy,
        closeTo(axisY, 0.5),
      );
    }
    expect(tester.takeException(), isNull);
  });

  /// 時間軸背景軸線（2dp 高的 Container）。
  Finder axisLine() => find.descendant(
    of: find.byType(TimelineHorizontal),
    matching: find.byWidgetPredicate(
      (w) => w is Container && w.constraints?.maxHeight == 2,
    ),
  );

  for (final scale in [1.0, 1.3]) {
    testWidgets('now and entry nodes sit on the axis line at ${scale}x', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        _wrap(
          (ctx, colors) => TimelineHorizontal(
            entries: [_e('A', '1', 70, DateTime(2026, 6, 2))],
            targetRank: 5,
            nowPulls: 5,
          ),
        ),
      );
      final axisY = tester.getCenter(axisLine()).dy;
      expect(find.byType(TimelineNode), findsNWidgets(2));
      for (final node in find.byType(TimelineNode).evaluate()) {
        expect(
          tester.getCenter(find.byWidget(node.widget)).dy,
          closeTo(axisY, 0.5),
        );
      }
    });
  }

  testWidgets('unbounded height leaves no blank band under the date row', (
    tester,
  ) async {
    await pumpIconTimeline(tester, height: null);
    final timeline = tester.getRect(find.byType(TimelineHorizontal));
    final lowestText = find
        .descendant(
          of: find.byType(TimelineHorizontal),
          matching: find.byType(RichText),
        )
        .evaluate()
        .map((e) => tester.getRect(find.byWidget(e.widget)).bottom)
        .reduce((a, b) => a > b ? a : b);
    expect(timeline.bottom - lowestText, lessThanOrEqualTo(16));
    expect(tester.takeException(), isNull);
  });

  testWidgets('unbounded height keeps the nodes on the axis line', (
    tester,
  ) async {
    await pumpIconTimeline(tester, height: null);
    final axisY = tester.getCenter(axisLine()).dy;
    for (final node in find.byType(TimelineNode).evaluate()) {
      expect(
        tester.getCenter(find.byWidget(node.widget)).dy,
        closeTo(axisY, 0.5),
      );
    }
  });

  testWidgets('歐非色：40 抽名稱為 stateSuccess、70 抽為 stateDanger', (tester) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) => TimelineHorizontal(
          entries: [
            _e('歐神', '1', 40, DateTime(2025, 4, 1)),
            _e('非酋', '1', 70, DateTime(2025, 3, 1)),
          ],
          targetRank: 5,
        ),
      ),
    );
    Color nameColor(String name) =>
        tester.widget<Text>(find.text(name)).style!.color!;
    const t = GachaTokens.dark;
    expect(nameColor('歐神'), t.stateSuccess);
    expect(nameColor('非酋'), t.stateDanger);
  });

  testWidgets('歐非色：幾抽文字 40→stateSuccess、70→stateDanger', (tester) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) => TimelineHorizontal(
          entries: [
            _e('歐神', '1', 40, DateTime(2025, 4, 1)),
            _e('非酋', '1', 70, DateTime(2025, 3, 1)),
          ],
          targetRank: 5,
        ),
      ),
    );
    final l = AppLocalizations.of(
      tester.element(find.byType(TimelineHorizontal)),
    )!;
    const t = GachaTokens.dark;
    expect(richSpanColor(tester, l.timelineSinceLast(40)), t.stateSuccess);
    expect(richSpanColor(tester, l.timelineSinceLast(70)), t.stateDanger);
  });

  testWidgets('年/月區隔：每個月份分組顯示一個年/月標籤', (tester) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) => TimelineHorizontal(
          entries: [
            _e('A', '1', 40, DateTime(2025, 4, 28)),
            _e('B', '1', 30, DateTime(2025, 4, 12)),
            _e('C', '1', 50, DateTime(2025, 3, 15)),
          ],
          targetRank: 5,
        ),
      ),
    );
    final l = AppLocalizations.of(
      tester.element(find.byType(TimelineHorizontal)),
    )!;
    // 兩個月份分組（2025/04 兩筆 + 2025/03 一筆）→ 各一個標籤。
    expect(find.text(l.timelineMonthLabel('2025', '04')), findsOneWidget);
    expect(find.text(l.timelineMonthLabel('2025', '03')), findsOneWidget);
  });

  testWidgets('hover tooltip 只顯示物品名稱（不含分級/抽數）', (tester) async {
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) => TimelineHorizontal(
          entries: [_e('歐神', '1', 40, DateTime(2025, 4, 1))],
          targetRank: 5,
        ),
      ),
    );
    final l = AppLocalizations.of(
      tester.element(find.byType(TimelineHorizontal)),
    )!;
    expect(
      find.byWidgetPredicate((w) => w is Tooltip && w.message == '歐神'),
      findsOneWidget,
    );
    // 不得含抽數（分級名稱「歐」是名稱子字串、不適合反向斷言，改驗抽數）。
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Tooltip &&
            (w.message?.contains(l.timelineSinceLast(40)) ?? false),
      ),
      findsNothing,
    );
  });

  testWidgets('timeline scrolls with a finger drag', (tester) async {
    final entries = [
      for (var i = 19; i >= 0; i--)
        _e(
          'E$i',
          '301',
          60 + (19 - i),
          DateTime(2025, 1, 1).add(Duration(days: i)),
        ),
    ];
    await tester.pumpWidget(
      _wrap(
        (ctx, colors) => TimelineHorizontal(entries: entries, targetRank: 5),
      ),
    );
    await tester.drag(find.byType(TimelineHorizontal), const Offset(-300, 0));
    await tester.pumpAndSettle();
    final state = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(TimelineHorizontal),
        matching: find.byType(Scrollable),
      ),
    );
    expect(state.position.pixels, greaterThan(0));
    expect(tester.takeException(), isNull);
  });
}
