import '../../../core/storage/settings_store.dart';

/// Подписи значений настроек (экран и семантика).
String themeLabel(ThemeChoice v) => switch (v) {
  ThemeChoice.system => 'Как в системе',
  ThemeChoice.light => 'Светлая',
  ThemeChoice.dark => 'Тёмная',
};

String textSizeLabel(TextSizeChoice v) => switch (v) {
  TextSizeChoice.system => 'Как в системе',
  TextSizeChoice.larger => 'Крупнее',
  TextSizeChoice.largest => 'Максимальный',
};

/// Идентификаторы настроек, которые уже работают (S1). Пункт без обработчика в каталог не попадает.
enum SettingId {
  theme,
  textSize,
  changePin,
  faceId,
  autoLock,
  hideAmounts,
  reminders,
  listSort,
  termSuppliers,
  termCustomers,
  cloud,
  support,
  about,
}

/// Описание настройки для списка и поиска: название, раздел и синонимы (слова, которыми человек её называет).
class SettingEntry {
  const SettingEntry(this.id, this.section, this.title, this.synonyms);

  final SettingId id;
  final String section;
  final String title;
  final List<String> synonyms;
}

const String sectionAppearance = 'Внешний вид';
const String sectionSecurity = 'Безопасность';
const String sectionData = 'Данные';
const String sectionNotifications = 'Уведомления';
const String remindersEntryTitle = 'Напоминания о сроках';
const String sectionAccount = 'Аккаунт';

/// Каталог работающих настроек в порядке показа. Новые пункты добавляются вместе с их реализацией (этапы S2 и дальше).
const List<SettingEntry> settingsCatalog = [
  SettingEntry(SettingId.theme, sectionAppearance, 'Тема', [
    'тёмная',
    'светлая',
    'ночная',
    'дневная',
    'оформление',
    'цвет',
    'режим',
    'внешний вид',
    'dark',
    'light',
  ]),
  SettingEntry(SettingId.textSize, sectionAppearance, 'Размер текста', [
    'шрифт',
    'размер',
    'крупнее',
    'крупный',
    'мелкий',
    'масштаб',
    'буквы',
    'читаемость',
  ]),
  SettingEntry(SettingId.changePin, sectionSecurity, 'Код доступа', [
    'пин',
    'пин-код',
    'пароль',
    'код',
    'сменить',
    'изменить код',
    'безопасность',
    'защита',
  ]),
  SettingEntry(SettingId.faceId, sectionSecurity, 'Face ID', [
    'биометрия',
    'отпечаток',
    'лицо',
    'вход по лицу',
    'face',
    'фейс',
    'безопасность',
  ]),
  SettingEntry(SettingId.autoLock, sectionSecurity, 'Автоблокировка', [
    'блокировка',
    'таймер',
    'заблокировать',
    'через сколько',
    'сразу',
    'безопасность',
  ]),
  SettingEntry(SettingId.hideAmounts, sectionSecurity, 'Скрывать суммы', [
    'суммы',
    'деньги',
    'приватность',
    'скрыть',
    'спрятать',
    'точки',
    'конфиденциальность',
    'безопасность',
  ]),
  SettingEntry(SettingId.reminders, sectionNotifications, remindersEntryTitle, [
    'напоминания',
    'уведомления',
    'push',
    'пуш',
    'срок',
    'сроки',
    'платежи',
    'оповещения',
  ]),
  SettingEntry(SettingId.listSort, sectionData, 'Сортировка списков', [
    'сортировка',
    'порядок',
    'список',
    'по сумме',
    'по имени',
    'по дате',
    'долги',
  ]),
  SettingEntry(
    SettingId.termSuppliers,
    sectionData,
    'Срок оплаты: поставщики',
    ['срок', 'оплата', 'отсрочка', 'просрочка', 'долги', 'кредиторка', 'дней'],
  ),
  SettingEntry(
    SettingId.termCustomers,
    sectionData,
    'Срок оплаты: покупатели',
    ['срок', 'оплата', 'отсрочка', 'просрочка', 'долги', 'дебиторка', 'дней'],
  ),
  SettingEntry(SettingId.cloud, sectionData, 'Свободные вопросы (облако)', [
    'облако',
    'модель',
    'ии',
    'согласие',
    'яндекс',
    'вопросы',
    'отправка данных',
    'чат',
  ]),
  SettingEntry(SettingId.support, sectionAccount, 'Поддержка', [
    'связь',
    'помощь',
    'контакт',
    'написать',
    'проблема',
  ]),
  SettingEntry(SettingId.about, sectionAccount, 'О приложении', [
    'версия',
    'поддержка',
    'помощь',
    'контакт',
    'информация',
    'приложение',
    'niysa',
    'нийса',
  ]),
];

/// Нормализация для поиска: строчные, «ё» как «е», пробелы по краям убраны.
String normalizeQuery(String s) => s.toLowerCase().replaceAll('ё', 'е').trim();

List<String> _words(String s) =>
    normalizeQuery(s)
        .split(RegExp(r'[^a-zа-я0-9]+'))
        .where((w) => w.isNotEmpty)
        .toList();

/// Настройки, подходящие под запрос: каждое слово запроса должно быть началом какого-либо слова из названия, раздела или синонимов.
/// Пустой запрос подходит всем. Порядок каталога сохраняется.
List<SettingEntry> searchSettings(
  String query, {
  List<SettingEntry> catalog = settingsCatalog,
}) {
  final q = _words(query);
  if (q.isEmpty) return catalog;
  return [
    for (final e in catalog)
      if (_matches(e, q)) e,
  ];
}

bool _matches(SettingEntry e, List<String> q) {
  final words = <String>{
    ..._words(e.title),
    ..._words(e.section),
    for (final s in e.synonyms) ..._words(s),
  };
  return q.every((qw) => words.any((w) => w.startsWith(qw)));
}
