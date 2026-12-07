import 'package:material_ui/material_ui.dart';

/// SnackBar 的「訊息＋動作按鈕」共用排版：放得下就同一行（文字靠左、按鈕靠右並垂直置中），
/// 放不下時按鈕換到下一行靠右；按鈕文字可換行，不會像 [SnackBarAction] 在窄螢幕溢出。
class SnackBarActionContent extends StatelessWidget {
  /// 建立排版；[onPressed] 會在 SnackBar 收起後呼叫。
  const SnackBarActionContent({
    super.key,
    required this.message,
    required this.actionLabel,
    required this.onPressed,
  });

  /// 左側（或上方）的訊息文字。
  final String message;

  /// 動作按鈕文字。
  final String actionLabel;

  /// 按下按鈕後執行的動作。
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final messenger = ScaffoldMessenger.of(context);
    return OverflowBar(
      alignment: MainAxisAlignment.spaceBetween,
      overflowAlignment: OverflowBarAlignment.end,
      overflowSpacing: 4,
      children: [
        Text(message),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor:
                theme.snackBarTheme.actionTextColor ??
                theme.colorScheme.inversePrimary,
            alignment: AlignmentDirectional.centerEnd,
          ),
          onPressed: () {
            messenger.hideCurrentSnackBar(reason: SnackBarClosedReason.action);
            onPressed();
          },
          child: Text(actionLabel, textAlign: TextAlign.end),
        ),
      ],
    );
  }
}
