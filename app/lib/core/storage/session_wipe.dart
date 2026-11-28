import 'first_name_store.dart';
import 'pin_store.dart';
import 'token_store.dart';

/// Что из стираемого удалось стереть.
class WipeResult {
  const WipeResult({
    required this.pin,
    required this.token,
    required this.name,
  });

  /// Код входа, счётчик, пауза и признак Face ID.
  final bool pin;
  final bool token;
  final bool name;
}

/// ЕДИНСТВЕННОЕ место, где стираются данные входа на телефоне: токен, имя, запись кода, счётчик неверных вводов, время паузы и
/// признак Face ID. Им пользуются все пути: выход, конец сессии (`401`), первый запуск, десять неверных вводов, «Забыли код?»,
/// токен без записи кода (старая установка). Новый элемент входа добавляется сюда и в таблицу тестов
/// (`test/core/storage/session_wipe_test.dart`).
///
/// Порядок: сначала токен, потом имя, потом код (8В). Код стирается, только если стёрт токен: токен без записи кода при следующем
/// запуске ведёт на создание кода (приложение закрыли посреди первого входа), и недостёртый токен после выхода дал бы такой вход без
/// кода активации и без старого кода. Не стёрся токен — запись кода остаётся (экран кода по-прежнему защищает вход, а счётчик
/// неверных вводов достирает стирание при следующем запуске). Имя пытаются стереть в любом случае; сбои не пробрасываются,
/// результат по каждому элементу в [WipeResult] (`pin` ложь и когда код не трогали из-за токена).
Future<WipeResult> wipeSessionData({
  required TokenStore tokens,
  required FirstNameStore names,
  required PinStore pins,
}) async {
  var pin = true;
  var token = true;
  var name = true;
  try {
    await tokens.delete();
  } on Exception {
    token = false;
  }
  try {
    await names.delete();
  } on Exception {
    name = false;
  }
  if (token) {
    try {
      await pins.deleteAll();
    } on Exception {
      pin = false;
    }
  } else {
    pin = false;
  }
  return WipeResult(pin: pin, token: token, name: name);
}
