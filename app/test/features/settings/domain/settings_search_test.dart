import 'package:app/features/settings/domain/settings_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

List<SettingId> ids(String q) => [for (final e in searchSettings(q)) e.id];

void main() {
  test('пустой запрос и пробелы показывают всё в порядке каталога', () {
    expect(ids(''), [SettingId.theme, SettingId.textSize, SettingId.about]);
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
    expect(ids('поддержка'), [SettingId.about]);
  });

  test('раздел тоже ищется: «внешний» находит обе настройки внешнего вида', () {
    expect(ids('внешний'), [SettingId.theme, SettingId.textSize]);
    expect(ids('аккаунт'), [SettingId.about]);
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
    expect(
      ids('пин'),
      isEmpty,
      reason: 'настройки защиты ещё не работают и не показываются',
    );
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
