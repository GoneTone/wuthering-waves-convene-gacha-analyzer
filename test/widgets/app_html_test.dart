import 'package:material_ui/material_ui.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_html_svg/flutter_html_svg.dart';
import 'package:flutter_html_table/flutter_html_table.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/app_html.dart';

void main() {
  testWidgets('純文字網址被渲染成連結文字', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AppHtml(data: 'visit https://example.com now')),
      ),
    );
    expect(find.byType(Html), findsOneWidget);
    final html = tester.widget<Html>(find.byType(Html));
    expect(html.data, contains('<a href="https://example.com"'));
  });

  testWidgets('onLinkTap 已接上（callback 非 null）', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AppHtml(data: 'see https://example.com')),
      ),
    );
    final html = tester.widget<Html>(find.byType(Html));
    expect(html.onLinkTap, isNotNull);
  });

  testWidgets('呼叫端 style 覆蓋預設 a 樣式', (tester) async {
    final overrideAnchor = Style(color: Colors.red);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppHtml(
            data: 'see https://example.com',
            style: {'a': overrideAnchor},
          ),
        ),
      ),
    );
    final html = tester.widget<Html>(find.byType(Html));
    expect(identical(html.style['a'], overrideAnchor), isTrue);
  });

  testWidgets('預設掛上 SVG 與表格 extension', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AppHtml(data: 'x')),
      ),
    );
    final html = tester.widget<Html>(find.byType(Html));
    expect(html.extensions.whereType<SvgHtmlExtension>(), hasLength(1));
    expect(html.extensions.whereType<TableHtmlExtension>(), hasLength(1));
  });

  testWidgets('table 內容會渲染', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppHtml(
            data: '<table><tr><th>H1</th></tr><tr><td>C1</td></tr></table>',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('C1', findRichText: true), findsOneWidget);
  });

  testWidgets('broken image does not throw', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppHtml(
            data:
                '<p>before</p><img src="https://example.invalid/x.png" '
                'alt="Badge"><p>after</p>',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('after', findRichText: true), findsOneWidget);
  });

  testWidgets('SVG 載入失敗時顯示 alt 文字', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppHtml(
            data:
                '<img src="https://example.invalid/badge.svg" '
                'alt="Download for Windows" height="80">',
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Download for Windows'), findsOneWidget);
  });

  testWidgets('task list 勾選框顯示為圖示', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppHtml(
            data:
                '<ul><li><input type="checkbox" checked="true">done</li>'
                '<li><input type="checkbox">todo</li></ul>',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
  });
}
