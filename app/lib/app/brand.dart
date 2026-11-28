/// Название продукта: единственное место в `lib/`, где оно записано (охрана `test/app/brand_name_guard_test.dart`). Меняется
/// здесь, плюс в платформенных файлах (iOS `Info.plist`, `Info-Debug.plist`, Android `AndroidManifest.xml`); их совпадение с этой
/// константой проверяет тот же тест. Цвета бренда: `BrandColors` в `theme.dart`.
const String appName = 'Niysa';

/// Как название читает VoiceOver: латиницу «Niysa» он произнёс бы по-английски.
const String appNameSpoken = 'Нийса';
