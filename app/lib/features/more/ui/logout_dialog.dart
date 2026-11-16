import 'package:flutter/material.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/theme.dart';

const String logoutDialogTitle = 'Выйти из аккаунта?';

/// Правда: код активации одноразовый и уже потрачен, после выхода токен устройства стёрт и отозван, войти тем же кодом
/// нельзя (сквозной тест: повторный ввод того же кода даёт «Код не подошёл»).
const String logoutDialogText =
    'Чтобы войти снова, понадобится новый код активации.';
const String logoutCancelLabel = 'Отмена';
const String logoutConfirmLabel = 'Выйти';

/// Показывает подтверждение выхода. `true` только после нажатия «Выйти»; «Отмена», тап вне диалога и системное «назад»
/// дают `false`.
Future<bool> confirmLogout(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => const LogoutDialog(),
  );
  return result == true;
}

/// Диалог «Выйти из аккаунта?»: «Отмена» (кнопка по умолчанию: на ней фокус) и «Выйти» цветом предупреждения. Кнопки не
/// ниже [logoutDialogButtonHeight]; подписи устроены как у всех кнопок приложения ([ButtonLabel]). Диалог объявляется как
/// диалог (`scopesRoute`/`namesRoute` у AlertDialog), заголовок — заголовок экрана для VoiceOver.
class LogoutDialog extends StatelessWidget {
  const LogoutDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('logout-dialog'),
      // Свой фон вместо подкраски Material 3 (её отключает `dialogTheme`): цвет проверен на контраст (theme_contrast_test).
      backgroundColor: context.palette.card,
      // Поля уже, чем по умолчанию: на самом крупном шрифте самое длинное слово («понадобится») должно влезать в строку, а не
      // рваться посреди слова (проверяют тесты на 360 pt и масштабе 3,12).
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      actionsPadding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
      // Заголовок, как все заголовки приложения, растёт не дальше предела [headingMaxTextScale].
      title: Semantics(
        header: true,
        child: CappedScale(
          child: Text(logoutDialogTitle, style: theme.textTheme.titleLarge),
        ),
      ),
      content: Text(logoutDialogText, style: theme.textTheme.bodyMedium),
      actions: [
        TextButton(
          key: const Key('logout-cancel'),
          autofocus: true,
          style: _style(context.palette.accent),
          onPressed: () => Navigator.of(context).pop(false),
          child: const ButtonLabel(logoutCancelLabel),
        ),
        TextButton(
          key: const Key('logout-confirm'),
          style: _style(context.palette.error),
          onPressed: () => _confirm(context),
          child: const ButtonLabel(logoutConfirmLabel),
        ),
      ],
    );
  }

  /// Второе нажатие, пока диалог уже закрывается, ничего не делает: иначе второй `pop` убрал бы экран под диалогом.
  void _confirm(BuildContext context) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    Navigator.of(context).pop(true);
  }

  static ButtonStyle _style(Color color) => TextButton.styleFrom(
    foregroundColor: color,
    minimumSize: const Size(64, logoutDialogButtonHeight),
    textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
  );
}

/// Высота кнопок диалога: не меньше 48 pt (цель касания).
const double logoutDialogButtonHeight = 52;
