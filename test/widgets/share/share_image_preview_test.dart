import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/l10n/generated/app_localizations.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/localization_metadata.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/theme/app_theme.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/theme/tokens.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/share/share_image_preview.dart';

/// 產生 [w]×[h] 的純色 PNG。
Future<Uint8List> _png(int w, int h) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF336699),
  );
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

Widget _host(Widget child, {MediaQueryData? media}) {
  final app = MaterialApp(
    theme: buildDarkTheme(),
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('zh'),
    home: Scaffold(body: SizedBox(width: 400, height: 600, child: child)),
  );
  return media == null ? app : MediaQuery(data: media, child: app);
}

AppLocalizations _l(WidgetTester tester) =>
    AppLocalizations.of(tester.element(find.byType(ShareImagePreview)))!;

void main() {
  testWidgets('pngAspectRatio reads IHDR', (tester) async {
    final png = (await tester.runAsync(() => _png(30, 60)))!;
    expect(pngAspectRatio(png), 0.5);
  });

  testWidgets('loading shows skeleton and generating label', (tester) async {
    await tester.pumpWidget(
      _host(
        ShareImagePreview(
          png: null,
          failed: false,
          aspectRatio: kShareCardDefaultAspectRatio,
          onRetry: () {},
          onZoom: () {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text(_l(tester).shareImagePreviewGenerating), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('ready shows image and zoom tap calls onZoom', (tester) async {
    final png = (await tester.runAsync(() => _png(30, 60)))!;
    var zoom = 0;
    await tester.pumpWidget(
      _host(
        ShareImagePreview(
          png: png,
          failed: false,
          aspectRatio: 0.5,
          onRetry: () {},
          onZoom: () => zoom++,
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    await tester.tap(find.byType(Image));
    expect(zoom, 1);
    final tooltip = _l(tester).shareImagePreviewZoom;
    expect(find.byTooltip(tooltip), findsOneWidget);
    await tester.tap(find.byTooltip(tooltip));
    expect(zoom, 2);

    final button = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.zoom_in),
    );
    final bg = button.style?.backgroundColor?.resolve({});
    expect(bg, isNotNull);
    expect(bg, Colors.black.withValues(alpha: 0.4));
    expect(button.style?.foregroundColor?.resolve({}), Colors.white);
  });

  testWidgets('loading block contrasts with preview background', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        ShareImagePreview(
          png: null,
          failed: false,
          aspectRatio: 0.5,
          onRetry: () {},
          onZoom: () {},
        ),
      ),
    );
    await tester.pump();
    final tokens = Theme.of(
      tester.element(find.byType(ShareImagePreview)),
    ).gacha;
    final block = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((d) => d.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.color)
        .whereType<Color>();
    expect(block, contains(tokens.textPrimary.withValues(alpha: 0.08)));
  });

  // 預覽框 400×600：0.75 時高 400 / 0.75 ≈ 533 放得下；0.5 時高 800 超出，壓到 600。
  for (final (ratio, height) in const [(0.75, 400 / 0.75), (0.5, 600.0)]) {
    testWidgets('loading skeleton follows aspect ratio $ratio', (tester) async {
      await tester.pumpWidget(
        _host(
          ShareImagePreview(
            png: null,
            failed: false,
            aspectRatio: ratio,
            onRetry: () {},
            onZoom: () {},
          ),
        ),
      );
      await tester.pump();
      final skeleton = tester.getRect(
        find.descendant(
          of: find.byType(ShareImagePreview),
          matching: find.byType(FadeTransition),
        ),
      );
      final pane = tester.getRect(find.byType(ShareImagePreview));
      expect(skeleton.top, pane.top);
      expect(skeleton.width, pane.width);
      expect(skeleton.height, moreOrLessEquals(height));
    });
  }

  testWidgets('failed shows retry', (tester) async {
    var retry = 0;
    var zoom = 0;
    await tester.pumpWidget(
      _host(
        ShareImagePreview(
          png: null,
          failed: true,
          aspectRatio: 0.5,
          onRetry: () => retry++,
          onZoom: () => zoom++,
        ),
      ),
    );
    await tester.pump();
    final l = _l(tester);
    expect(find.text(l.shareImagePreviewFailed), findsOneWidget);
    await tester.tap(find.text(l.actionRetry));
    expect(retry, 1);
    await tester.tapAt(const Offset(10, 10));
    expect(zoom, 0);
  });

  testWidgets('reduced motion stops pulse', (tester) async {
    await tester.pumpWidget(
      _host(
        ShareImagePreview(
          png: null,
          failed: false,
          aspectRatio: 0.5,
          onRetry: () {},
          onZoom: () {},
        ),
        media: const MediaQueryData(disableAnimations: true),
      ),
    );
    await tester.pump();
    double opacity() => tester
        .widget<FadeTransition>(
          find.descendant(
            of: find.byType(ShareImagePreview),
            matching: find.byType(FadeTransition),
          ),
        )
        .opacity
        .value;
    final before = opacity();
    await tester.pump(const Duration(seconds: 2));
    expect(opacity(), before);
  });
}
