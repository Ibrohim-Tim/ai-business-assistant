import 'package:app/features/settings/domain/settings_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

List<SettingId> ids(String q) => [for (final e in searchSettings(q)) e.id];

void main() {
  test('пустой запрос и пробелы показывают всё в порядке каталога', () {
    expect(ids(''), [
      SettingId.theme,
      SettingId.textSize,
      SettingId.changePin,
      SettingId.faceId,
      SettingId.autoLock,
      SettingId.hideAmounts,
      SettingId.reminders,
      SettingId.listSort,
      SettingId.termSuppliers,
      SettingId.termCustomers,
      SettingId.cloud,
      SettingId.support,
      SettingId.about,
    ]);
    expect(ids('   '), ids(''));
  });

  test('«тёмная» и «темная» находят «Тема» («ё» как «е»)', () {
    expect(ids('тёмная'), [SettingId.theme]);
    expect(ids('темная'), [SettingId.theme]);
    expect(ids('ТЁМНАЯ'), [SettingId.theme]);
  });

  test('по названию, началу слова и синонимам', () {
    expect(ids('тем'), [SettingId.theme]);
    expect(ids('шрифт'), [SettingId.textSize]);
    expect(ids('размер'), [SettingId.textSize]);
    expect(ids('верс'), [SettingId.about]);
    expect(ids('поддержка'), [SettingId.support, SettingId.about]);
  });

  test('раздел тоже ищется: «внешний» находит обе настройки внешнего вида', () {
    expect(ids('внешний'), [SettingId.theme, SettingId.textSize]);
    expect(ids('аккаунт'), [SettingId.support, SettingId.about]);
  });

  test('несколько слов: каждое должно начинать какое-то слово', () {
    expect(ids('размер текста'), [SettingId.textSize]);
    expect(ids('текста размер'), [SettingId.textSize]);
    expect(ids('тема шрифт'), isEmpty);
  });

  test('слово из середины не находит (поиск по началу слова)', () {
    expect(ids('ерсия'), isEmpty);
  });

  test('нет совпадений: пусто', () {
    expect(ids('яяя'), isEmpty);
    for (final later in ['политика', 'тариф']) {
      expect(
        ids(later),
        isEmpty,
        reason: '$later: настройка следующего этапа ещё не работает',
      );
    }
  });

  test('безопасность: названия, синонимы и раздел', () {
    expect(ids('пин'), [SettingId.changePin]);
    expect(ids('пароль'), [SettingId.changePin]);
    expect(ids('код'), [SettingId.changePin]);
    expect(ids('биометрия'), [SettingId.faceId]);
    expect(ids('отпечаток'), [SettingId.faceId]);
    expect(ids('лицо'), [SettingId.faceId]);
    expect(ids('face'), [SettingId.faceId]);
    expect(ids('блокировка'), [SettingId.autoLock]);
    expect(ids('таймер'), [SettingId.autoLock]);
    expect(ids('суммы'), [SettingId.hideAmounts]);
    expect(ids('приватность'), [SettingId.hideAmounts]);
    expect(ids('безопасность'), [
      SettingId.changePin,
      SettingId.faceId,
      SettingId.autoLock,
      SettingId.hideAmounts,
    ]);
  });

  test('напоминания: названия, синонимы, раздел', () {
    expect(ids('напоминания'), [SettingId.reminders]);
    expect(ids('уведомления'), [SettingId.reminders]);
    expect(ids('push'), [SettingId.reminders]);
    expect(ids('сроки'), [SettingId.reminders]);
  });

  test('данные: сортировка и срок оплаты', () {
    expect(ids('сортировка'), [SettingId.listSort]);
    expect(ids('отсрочка'), [SettingId.termSuppliers, SettingId.termCustomers]);
    expect(ids('кредиторка'), [SettingId.termSuppliers]);
    expect(ids('дебиторка'), [SettingId.termCustomers]);
    expect(ids('долги'), [
      SettingId.listSort,
      SettingId.termSuppliers,
      SettingId.termCustomers,
    ]);
  });

  test('облако и поддержка: названия и синонимы', () {
    expect(ids('облако'), [SettingId.cloud]);
    expect(ids('согласие'), [SettingId.cloud]);
    expect(ids('яндекс'), [SettingId.cloud]);
    expect(ids('связь'), [SettingId.support]);
    expect(ids('контакт'), [SettingId.support, SettingId.about]);
    expect(ids('данные'), [
      SettingId.listSort,
      SettingId.termSuppliers,
      SettingId.termCustomers,
      SettingId.cloud,
    ]);
  });

  test('знаки препинания в запросе не мешают', () {
    expect(ids('тема!'), [SettingId.theme]);
    expect(ids('«версия»'), [SettingId.about]);
  });

  test(
    'каталог: идентификаторы и названия уникальны, у каждой есть синонимы',
    () {
      expect(
        settingsCatalog.map((e) => e.id).toSet().length,
        settingsCatalog.length,
      );
      expect(
        settingsCatalog.map((e) => e.title).toSet().length,
        settingsCatalog.length,
      );
      for (final e in settingsCatalog) {
        expect(e.synonyms, isNotEmpty, reason: e.title);
      }
    },
  );
}
