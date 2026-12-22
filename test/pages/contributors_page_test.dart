import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wuthering_waves_convene_gacha_analyzer/data/contributors.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/l10n/generated/app_localizations.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/localization_metadata.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/pages/contributors_page.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/theme/app_theme.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/app_link.dart';

import '../helpers/fake_url_launcher.dart';

Widget _wrap(Widget child) => ProviderScope(
  child: MaterialApp(
    theme: buildDarkTheme(),
    locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  ),
);

void main() {
  testWidgets('PageHeader 顯示 contributorsTitle', (tester) async {
    await tester.pumpWidget(_wrap(const ContributorsPage()));
    await tester.pumpAndSettle();
    expect(find.text('貢獻名單'), findsOneWidget);
  });

  testWidgets('渲染 6 張 SectionCard 標題', (tester) async {
    await tester.pumpWidget(_wrap(const ContributorsPage()));
    await tester.pumpAndSettle();
    expect(find.text('專案負責人'), findsOneWidget);
    expect(find.text('測試人員'), findsOneWidget);
    expect(find.text('GitHub 貢獻者'), findsOneWidget);
    expect(find.text('翻譯審稿人'), findsOneWidget);
    expect(find.text('已翻譯語言'), findsOneWidget);
    expect(find.text('專案授權'), findsOneWidget);
  });

  testWidgets('專案負責人 SectionCard 顯示 GoneTone 並包成 AppLink', (tester) async {
    await tester.pumpWidget(_wrap(const ContributorsPage()));
    await tester.pumpAndSettle();
    expect(find.text('GoneTone'), findsOneWidget);
    expect(
      find.ancestor(of: find.text('GoneTone'), matching: find.byType(AppLink)),
      findsOneWidget,
    );
    final link = tester.widget<AppLink>(
      find.ancestor(of: find.text('GoneTone'), matching: find.byType(AppLink)),
    );
    expect(link.url, 'https://github.com/GoneTone');
  });

  testWidgets('測試人員 SectionCard 顯示世界へいわ，不再顯示 Zhi', (tester) async {
    await tester.pumpWidget(_wrap(const ContributorsPage()));
    await tester.pumpAndSettle();
    expect(find.text('世界へいわ'), findsWidgets);
    expect(find.text('Zhi'), findsNothing);
  });

  testWidgets('翻譯審稿人 SectionCard 不再顯示 pan93412 / Lemon7777', (tester) async {
    await tester.pumpWidget(_wrap(const ContributorsPage()));
    await tester.pumpAndSettle();
    expect(find.text('pan93412'), findsNothing);
    expect(find.text('Lemon7777'), findsNothing);
  });

  testWidgets('GitHub 貢獻者 SectionCard 顯示完整 URL', (tester) async {
    await tester.pumpWidget(_wrap(const ContributorsPage()));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'https://github.com/GoneTone/wuthering-waves-convene-gacha-analyzer/graphs/contributors',
      ),
      findsOneWidget,
    );
  });

  testWidgets('已翻譯語言 SectionCard 顯示繁體中文 / 簡體中文 / English', (tester) async {
    await tester.pumpWidget(_wrap(const ContributorsPage()));
    await tester.pumpAndSettle();
    expect(find.text('繁體中文'), findsOneWidget);
    expect(find.text('简体中文'), findsOneWidget);
    expect(find.textContaining('English'), findsWidgets);
  });

  testWidgets('已翻譯語言 SectionCard 的「翻譯說明」按鈕開啟翻譯文件', (tester) async {
    final launcher = installFakeUrlLauncher();
    await tester.pumpWidget(_wrap(const ContributorsPage()));
    await tester.pumpAndSettle();
    expect(find.textContaining('沒有您的語言嗎'), findsOneWidget);
    await tester.ensureVisible(find.text('翻譯說明'));
    await tester.tap(find.text('翻譯說明'));
    await tester.pumpAndSettle();
    expect(launcher.launched, [translationGuideUrl]);
  });

  testWidgets('專案授權 SectionCard 顯示「MIT License」', (tester) async {
    await tester.pumpWidget(_wrap(const ContributorsPage()));
    await tester.pumpAndSettle();
    expect(find.text('MIT License'), findsOneWidget);
  });

  testWidgets('繁體中文（localeTranslator 空字串）只顯示語言名稱，不含破折號', (tester) async {
    await tester.pumpWidget(_wrap(const ContributorsPage()));
    await tester.pumpAndSettle();
    // 裸 zh ARB 的 localeTranslator 為空字串，_LanguageList 應跳過 Row 分支，
    // 只顯示純 Text(nativeName)，畫面上不該出現 "繁體中文 — "。
    expect(find.textContaining('繁體中文 —'), findsNothing);
  });
}
