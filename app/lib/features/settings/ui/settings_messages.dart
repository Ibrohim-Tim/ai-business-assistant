import '../../auth/domain/auto_lock.dart';

// Тексты раздела «Безопасность» (и соседних разделов по мере появления).

const String changePinTitle = 'Код доступа';
const String changePinValue = 'Сменить';

const String faceIdTitle = 'Face ID';
const String faceIdUnavailableNote =
    'Face ID не настроен на этом телефоне. Включите его в настройках iPhone.';
const String faceIdNotConfirmedText =
    'Face ID не включён: проверка не прошла. Попробуйте ещё раз.';

const String hideAmountsNote =
    'Суммы на экранах и в чате заменяются на «•••», в напоминаниях их нет.';

const String autoLockTitle = 'Автоблокировка';
const String autoLockSheetNote =
    'Через сколько после ухода из приложения снова нужен код.';

const String securitySaveFailedText =
    'Не удалось записать настройку на телефоне. Прежнее значение осталось.';

String autoLockLabel(AutoLock v) => switch (v) {
  AutoLock.immediately => 'Сразу',
  AutoLock.oneMinute => 'Через 1 минуту',
  AutoLock.fiveMinutes => 'Через 5 минут',
  AutoLock.fifteenMinutes => 'Через 15 минут',
};

// Смена кода.
const String changePinCurrentTitle = 'Введите текущий код';
const String changePinCurrentHint =
    'Чтобы сменить код, сначала подтвердите прежний.';
const String changePinNewTitle = 'Новый код';
const String changePinNewHint =
    'Пять цифр. Простые коды, например 12345 или 00000, не принимаются.';
const String changePinRepeatTitle = 'Повторите новый код';
const String changePinRepeatHint = 'Введите новый код ещё раз.';
const String changePinCancel = 'Отмена';
const String changePinDone = 'Код изменён';
const String changePinCancelSemantics = 'Отмена, закрыть смену кода';
