// Общие помощники сквозных слоёв (ошибки, нативный слой, доступность): канал команд к хосту, ожидания, снимки.
//
// Канал команд: симулятор делится с хостом файловой системой, поэтому тест кладёт запрос в `CTRL_DIR/req.N` (одна
// строка «команда аргументы»), а агент запускателя (run_all.sh) выполняет ТОЛЬКО команды из белого списка и отвечает
// файлом `res.N` («ok» или «fail: причина»). Произвольных команд канал не принимает. Секреты по каналу не ходят:
// выданный код агент кладёт в файл `code_ИМЯ` (600) и отвечает только «ok».
//
// Правила как у app_flow_test.dart: print и debugPrint запрещены, код и токен не попадают в reason; прогресс шагов
// пишется в `CTRL_DIR/progress.log` строками «OK/FAIL/SKIP …» (запускатель печатает их в итоге слоя).
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app/app/money_loader.dart';
import 'package:app/app/shell.dart' show AppNavBar;
import 'package:app/app/theme.dart' show AppPalette;
import 'package:app/core/storage/token_store.dart' show SecureTokenStore;
import 'package:app/features/auth/bloc/auth_cubit.dart'
    show ActivationOutcome, AuthCubit;
import 'package:app/features/auth/ui/auth_messages.dart'
    show activationErrorText;
import 'package:app/features/more/ui/more_screen.dart' show MoreScreen;
import 'package:app/features/overview/ui/overview_messages.dart'
    show retryLabel;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../../test_driver/blank_check.dart';

// Запуск приложения (`startApp({clock})`) живёт в lib/main.dart и используется здесь без копий.
export 'package:app/main.dart' show startApp;

const ctrlDir = String.fromEnvironment('CTRL_DIR');

const codeTitle = 'Введите код активации';
const lockedTitle = 'Приложение заблокировано';
// Тексты ошибок активации берутся из исходников приложения, а не набираются литералами.
final String noPasscodeText = activationErrorText(
  ActivationOutcome.passcodeNotSet,
)!;
final String invalidCodeText = activationErrorText(
  ActivationOutcome.invalidCode,
)!;
final String tooManyAttemptsText = activationErrorText(
  ActivationOutcome.rateLimited,
)!;
final String noConnectionActivationText = activationErrorText(
  ActivationOutcome.networkError,
)!;

/// Строка для журнала: неразрывный пробел и минус видны словами в угловых скобках.
String visibleText(String s) => s
    .replaceAll('\u00A0', '<nbsp>')
    .replaceAll('\u2212', '<минус>')
    .replaceAll('\n', ' ');

DateTime _beatAt = DateTime.now();

/// Отметка «тест жив» по часам реального времени: ставится при каждом шаге ожидания, записи прогресса и опросе хоста.
/// Сторож (E2e.guarded) останавливает тест, если отметки нет дольше предела (кадр не приходит, хост молчит и т. п.).
void beat() => _beatAt = DateTime.now();

/// Запись прогресса для итога запускателя: OK, FAIL или SKIP, затем описание без секретов.
void progress(String line) {
  beat();
  if (ctrlDir.isEmpty) return;
  File('$ctrlDir/progress.log')
      .writeAsStringSync('$line\n', mode: FileMode.append);
}

/// Часы, которые можно сдвинуть, пока приложение в фоне: сдвиг (секунды) агент запускателя пишет в файл
/// `CTRL_DIR/clock_offset`. Так «5 минут в фоне» проверяются без реального ожидания, а lifecycle остаётся настоящим.
DateTime shiftedNow() {
  var seconds = 0;
  try {
    final text = File('$ctrlDir/clock_offset').readAsStringSync().trim();
    seconds = int.tryParse(text) ?? 0;
  } on FileSystemException {
    seconds = 0;
  }
  return DateTime.now().add(Duration(seconds: seconds));
}

/// Снимок Flutter не должен быть пустым: если больше 99,9% пикселей одного цвета (белая заливка вместо экрана), приложение
/// не рисовало кадры. Падает с понятным сообщением; тот же порог и та же проверка на хосте в test_driver/.
Future<void> assertNotBlank(String name, List<int> png) async {
  final codec = await ui.instantiateImageCodec(Uint8List.fromList(png));
  final frame = await codec.getNextFrame();
  final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null) return;
  final dominant = dominantColor(
    data.buffer.asUint8List(),
    frame.image.width,
    frame.image.height,
  );
  if (isBlankShare(dominant.share)) {
    final message = blankMessage(name, dominant.share, dominant.color);
    progress('FAIL $message');
    fail(message);
  }
}

/// Запросы к хосту (запускателю).
class Host {
  Host(this.dir);

  final String dir;
  int _n = 0;

  /// Ответ хоста ждётся по часам реального времени не дольше [timeoutSeconds] (по умолчанию 30 с; долгие команды задают свой предел).
  Future<String> call(String command, {int timeoutSeconds = 30}) async {
    beat();
    final name = command.split(' ').first;
    final id = ++_n;
    final tmp = File('$dir/tmp.$id');
    await tmp.writeAsString(command);
    await tmp.rename('$dir/req.$id');
    final res = File('$dir/res.$id');
    final end = DateTime.now().add(Duration(seconds: timeoutSeconds));
    while (!res.existsSync()) {
      if (DateTime.now().isAfter(end)) {
        fail('хост не ответил на команду «$name» за $timeoutSeconds с');
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
      beat();
    }
    final answer = (await res.readAsString()).trim();
    await res.delete();
    beat();
    if (!answer.startsWith('ok')) {
      fail('команда хоста «$name» не выполнена: $answer');
    }
    return answer;
  }
}

/// Сценарий слоя. Имя начинается с номера («E4 …», «N5 …»): по нему итог запускателя показывает OK, FAIL или SKIP отдельно по
/// каждому сценарию. [login] — перед сценарием войти новым кодом (сценарий не зависит от предыдущих); [skip] — причина, по
/// которой сценарий не выполняется (записывается как SKIP); [inactiveOk] — приложению можно быть неактивным (фон, окно Face ID).
class Scenario {
  const Scenario(
    this.name,
    this.body, {
    this.login = false,
    this.inactiveOk = false,
    this.skip,
  });

  final String name;
  final Future<void> Function() body;
  final bool login;
  final bool inactiveOk;
  final String? skip;
}

/// Тело слоя: создаёт помощников, проверяет, что приложение resumed, и выполняет [body] под сторожем реального времени.
/// Все сквозные слои начинаются с этого вызова (статический скан следит, что `guarded` не вызывается напрямую).
Future<void> e2eLayer(
  WidgetTester tester,
  IntegrationTestWidgetsFlutterBinding binding, {
  required String layer,
  required Future<void> Function(E2e e) body,
}) async {
  // индикатор загрузки без вечной анимации: ожидания слоёв (settle) не должны упираться в тикер, статичный ₽ виден тем же виджетом
  moneyLoaderAnimationsEnabled = false;
  final e = E2e(tester, binding, layer: layer);
  try {
    await e.guarded(() async {
      await e.requireResumed();
      await body(e);
    });
  } on Object {
    await e.diagnose('слой $layer');
    rethrow;
  }
}

/// Помощники одного теста: ожидания, ввод кода, снимки, команды хоста.
class E2e {
  /// [layer] — метка слоя в именах снимков при падении: `fail_<слой>_<N>.png` (слои не перезаписывают друг друга).
  E2e(this.tester, this.binding, {this.layer = 'x'}) : host = Host(ctrlDir);

  final String layer;

  final WidgetTester tester;
  final IntegrationTestWidgetsFlutterBinding binding;
  final Host host;
  final List<String> _secrets = [];

  double get width =>
      tester.view.physicalSize.width / tester.view.devicePixelRatio;

  int _diag = 0;
  bool _diagnosed = false;
  bool _tripped = false;
  int _inactiveOk = 0;
  String _stepName = '';

  /// Кадр с отметкой жизни; обёртка нужна, чтобы зависание кадра (приложение не рисует) ловил сторож.
  Future<void> pump([Duration duration = Duration.zero]) async {
    _stopIfTripped();
    beat();
    await tester.pump(duration);
    beat();
    _stopIfTripped();
  }

  Future<void> settle() async {
    _stopIfTripped();
    beat();
    await tester.pumpAndSettle();
    beat();
    _stopIfTripped();
  }

  /// После срабатывания сторожа тело сценария продолжать нельзя (оно работает в фоне уже после того, как слой признан упавшим):
  /// первый же кадр или ожидание бросает ошибку, и тело останавливается, а не доделывает шаги и не пишет в журнал «OK».
  void _stopIfTripped() {
    if (_tripped) throw TestFailure('остановлено сторожем реального времени');
  }

  /// Название текущего этапа для сообщений сторожа.
  void stage(String name) => _stepName = name;

  /// Пока [body] выполняется, неактивное приложение не считается ошибкой: так задумано (в фоне, окно Face ID).
  Future<T> expectingInactive<T>(Future<T> Function() body) async {
    _inactiveOk++;
    try {
      return await body();
    } finally {
      _inactiveOk--;
    }
  }

  /// Сторож реального времени. Весь сценарий выполняется под ним: если нет отметки жизни ([beat]) дольше [stallSeconds] с
  /// (например, `pump` не возвращается, потому что приложение не рисует кадры) или приложение не resumed дольше 5 с там, где
  /// это не задумано, тест падает с причиной, DIAG и снимком симулятора (через проверку «код на экране»). Ожидания по
  /// кадрам без этой защиты могли бы висеть до предела слоя.
  Future<void> guarded(
    Future<void> Function() body, {
    int stallSeconds = 40,
  }) async {
    final failed = Completer<void>();
    DateTime? inactiveSince;
    beat();
    final timer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_tripped) return;
      // для запускателя: есть ли сейчас на экране код (по этому файлу он решает, делать ли снимок при таймауте слоя); файл
      // переписывается раз в секунду, запускатель использует его, только если он обновлён не позже 5 с назад
      try {
        File('$ctrlDir/screen_state')
            .writeAsStringSync(secretVisible() ? 'secret' : 'clear');
      } on Object {
        // состояние экрана недоступно: запускатель не будет делать снимок
      }
      final state = WidgetsBinding.instance.lifecycleState;
      final now = DateTime.now();
      if (state != AppLifecycleState.resumed && _inactiveOk == 0) {
        inactiveSince ??= now;
      } else {
        inactiveSince = null;
      }
      String? reason;
      if (inactiveSince != null &&
          now.difference(inactiveSince!) > const Duration(seconds: 5)) {
        reason =
            'приложение неактивно (${state?.name}) дольше 5 с: возможно, висит системное окно';
      } else if (now.difference(_beatAt) > Duration(seconds: stallSeconds)) {
        reason =
            'ожидание не завершилось за $stallSeconds с по часам реального времени (приложение ${state?.name})';
      }
      if (reason == null) return;
      _tripped = true;
      final where = _stepName.isEmpty ? 'тест' : _stepName;
      progress('FAIL $where: $reason');
      await diagnose(where);
      if (!failed.isCompleted) failed.completeError(TestFailure(reason));
    });
    try {
      await Future.any([body(), failed.future]);
    } on Object {
      _reportUnfinished('слой остановлен до его конца');
      rethrow;
    } finally {
      timer.cancel();
    }
  }

  String _hms() {
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  /// Состояние жизненного цикла приложения со временем (для разбора зависаний и влияния внешних действий, например tccd).
  void lifecycleInfo(String when) => progress(
    'INFO $when: жизненный цикл=${WidgetsBinding.instance.lifecycleState?.name}, время=${_hms()}',
  );

  String _screenName() {
    if (find.text(codeTitle).evaluate().isNotEmpty) return 'экран кода';
    if (find.text(lockedTitle).evaluate().isNotEmpty) return 'блокировка';
    if (find.byKey(const Key('insight-card')).evaluate().isNotEmpty ||
        find.byType(ListView).evaluate().isNotEmpty) {
      return 'Обзор';
    }
    return 'ничего из известного';
  }

  AuthCubit? _auth;

  /// Запускает приложение. Дерево предыдущего запуска сначала разбирается: повторный `runApp` с тем же корнем не пересоздаёт
  /// состояние (`AssistantApp` строит маршрутизатор один раз из первой сессии), и на экране остался бы «Обзор» старой
  /// сессии, а новая сессия работала бы без экрана. [launch] возвращает сессию (`startApp`) или ничего (`app.main`).
  Future<void> restartApp(Object? Function() launch) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await pump();
    final old = _auth;
    _auth = null;
    if (old != null) await old.close();
    final started = launch();
    if (started is AuthCubit) _auth = started;
  }

  /// Запускает приложение ([launch], например `startApp` или `app.main`) и приводит его к известному состоянию «экран кода».
  /// Что показано в начале и состояние жизненного цикла со временем пишутся в INFO. Если приложение стартовало со старой
  /// сессией (токен остаётся в связке ключей), оно выходит через интерфейс («Обзор») или токен сбрасывается и приложение
  /// запускается заново (блокировка), чтобы тест не полагался на случай.
  Future<void> startKnown(Object? Function() launch) async {
    await restartApp(launch);
    await pumpUntilAny([
      find.text(codeTitle),
      find.text(lockedTitle),
      find.byKey(const Key('insight-card')),
    ], seconds: 20);
    var screen = _screenName();
    lifecycleInfo('старт: показано «$screen»');
    if (screen == 'Обзор') {
      progress(
        'WARN старт: приложение уже вошло со старой сессией, выхожу через интерфейс',
      );
      await logoutIfLoggedIn();
    } else if (screen == 'блокировка') {
      progress(
        'WARN старт: приложение заблокировано старой сессией, токен сбрасывается и приложение запускается заново',
      );
      await SecureTokenStore().delete();
      await restartApp(launch);
      await pumpUntil(find.text(codeTitle), seconds: 20);
    }
    screen = _screenName();
    if (screen != 'экран кода') {
      fail('приложение не привели к экрану кода, показано «$screen»');
    }
  }

  /// Приложение должно стать resumed за [seconds] с после запуска; иначе падение со снимком симулятора (по часам реального
  /// времени, без кадров). Висящее системное окно держит приложение в inactive.
  Future<void> requireResumed({int seconds = 15}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (WidgetsBinding.instance.lifecycleState !=
        AppLifecycleState.resumed) {
      beat();
      if (DateTime.now().isAfter(end)) {
        final state = WidgetsBinding.instance.lifecycleState?.name;
        await hostScreenshot('${layer}_not_resumed_at_start');
        fail(
          'приложение не стало resumed за $seconds с после запуска (состояние $state): возможно, висит системное окно '
          '(снимок симулятора ${layer}_not_resumed_at_start.png)',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  /// Запоминает значение, которое не должно появляться на снимках и в диагностике.
  void addSecret(String value) => _secrets.add(value);

  bool _looksSecret(String text) =>
      RegExp(r'[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}').hasMatch(text) ||
      _secrets.any((v) => v.isNotEmpty && text.contains(v));

  /// Диагностика падения без секретов: видимые Text (первые 40 знаков, не больше 60), масштаб, наличие карточки и кнопок,
  /// снимок экрана симулятора. Пишется в progress.log строками DIAG; любой сбой самой диагностики молча пропускается.
  Future<void> diagnose(String where) async {
    if (_diagnosed) return;
    _diagnosed = true;
    try {
      final texts = <String>[];
      for (final element in find.byType(Text).evaluate()) {
        final widget = element.widget as Text;
        final data = widget.data ?? widget.textSpan?.toPlainText() ?? '';
        if (data.trim().isEmpty || _looksSecret(data)) continue;
        final shown = visibleText(data);
        texts.add(shown.length > 40 ? shown.substring(0, 40) : shown);
        if (texts.length >= 60) break;
      }
      var scale = 'нет Scaffold';
      if (find.byType(Scaffold).evaluate().isNotEmpty) {
        final context = tester.element(find.byType(Scaffold).first);
        scale = (MediaQuery.textScalerOf(context).scale(10) / 10)
            .toStringAsFixed(2);
      }
      progress(
        'DIAG $where: жизненный цикл=${WidgetsBinding.instance.lifecycleState?.name} масштаб=$scale карточка=${find.byKey(const Key('insight-card')).evaluate().isNotEmpty} '
        'Войти=${find.text('Войти').evaluate().isNotEmpty} Выйти=${find.text('Выйти').evaluate().isNotEmpty} '
        'ListView=${find.byType(ListView).evaluate().isNotEmpty}',
      );
      progress(
        'DIAG $where: тексты на экране (${texts.length}): ${texts.map((t) => '«$t»').join(' | ')}',
      );
      if (find.byType(TextField).evaluate().isNotEmpty) {
        // экран кода: длина текста (не сам текст), «Войти», индикатор и число POST activate в журнале сервера
        var posts = 'недоступно';
        try {
          posts = (await host.call(
            'server_log_count activate',
            timeoutSeconds: 10,
          )).replaceFirst('ok ', '');
        } on Object {
          // хост не ответил
        }
        var length = -1;
        var enabled = 'нет кнопки';
        try {
          length = fieldLength();
          enabled = '${loginEnabled()}';
        } on Object {
          // экран изменился
        }
        progress(
          'DIAG $where: поле кода: длина=$length, «Войти» включена=$enabled, индикатор=${busyIndicator()}, '
          'POST activate в журнале=$posts',
        );
      }
      final id = ++_diag;
      try {
        if (await hostScreenshot('fail_${layer}_$id', timeoutSeconds: 20)) {
          progress('DIAG $where: снимок симулятора fail_${layer}_$id.png');
        }
      } on Object {
        progress('DIAG $where: снимок симулятора не сделан');
      }
    } on Object {
      progress('DIAG $where: диагностика не удалась');
    }
  }

  /// Снимок экрана симулятора целиком через хост. ЕДИНСТВЕННОЕ место, откуда он берётся (статический скан запрещает
  /// прямой вызов команды `screenshot`): если на экране виден код активации (поле ввода или текст), снимок не делается.
  Future<bool> hostScreenshot(String name, {int timeoutSeconds = 30}) async {
    if (secretVisible()) {
      progress('снимок не сделан: на экране код');
      return false;
    }
    await host.call('screenshot $name', timeoutSeconds: timeoutSeconds);
    return true;
  }

  /// Подтверждает Face ID командой «совпал» и ждёт [success]. Окно биометрии должно закрыться от этого события: так проверяется
  /// реальное поведение (симулятор принял включение Face ID и показал окно), а не состояние, которое выставили мы. Если
  /// успеха нет, «совпал» шлётся повторно (до 3 раз, интервал 8 с) и только пока окно, судя по экрану, живо (блокировка с
  /// индикатором ожидания). Приложение в состоянии inactive дольше 5 с после показа блокировки значит, что, возможно, висит
  /// системное окно (например, вопрос о разрешении Face ID).
  Future<void> unlockWithFaceId(
    Finder success, {
    required String where,
    int seconds = 40,
  }) => expectingInactive(
    () => _unlockWithFaceId(success, where: where, seconds: seconds),
  );

  Future<void> _unlockWithFaceId(
    Finder success, {
    required String where,
    required int seconds,
  }) async {
    final lockedSince = DateTime.now();
    bool waiting() =>
        find.text(lockedTitle).evaluate().isNotEmpty &&
        find.byType(MoneyLoader).evaluate().isNotEmpty;
    for (var attempt = 1; attempt <= 3; attempt++) {
      progress(
        'INFO $where: Face ID, попытка $attempt: приложение ${WidgetsBinding.instance.lifecycleState?.name}, '
        'блокировка с ожиданием окна=${waiting()}',
      );
      await host.call('faceid_match');
      final end = DateTime.now().add(
        Duration(seconds: attempt == 3 ? seconds : 8),
      );
      while (success.evaluate().isEmpty && DateTime.now().isBefore(end)) {
        await pump(const Duration(milliseconds: 200));
      }
      if (success.evaluate().isNotEmpty) {
        progress(
          'INFO $where: match №$attempt закрыл окно Face ID, приложение разблокировано',
        );
        return;
      }
      if (!waiting()) break;
    }
    final state = WidgetsBinding.instance.lifecycleState;
    final hung =
        state == AppLifecycleState.inactive &&
        DateTime.now().difference(lockedSince) > const Duration(seconds: 5);
    fail(
      'Face ID: после match экран не разблокировался, приложение ${state?.name}'
      '${hung ? ' дольше 5 с после показа блокировки: возможно, висит системное окно (например, вопрос о разрешении Face ID; если он появился, несмотря на правку TCC.db, правка не подействовала, см. INFO grant_faceid)' : ''}',
    );
  }

  /// Останавливает сервер и убеждается, что он действительно не отвечает (состояние пишется в progress.log как INFO).
  Future<void> stopServer(String where) async {
    await host.call('stop_server', timeoutSeconds: 60);
    final state = (await host.call('server_state')).replaceFirst('ok ', '');
    progress('INFO $where: после stop_server сервер $state');
    if (state != 'down') fail('сервер не остановился: состояние «$state»');
  }

  /// Запускает сервер и убеждается, что он отвечает.
  Future<void> startServer(String where) async {
    await host.call('start_server', timeoutSeconds: 60);
    final state = (await host.call('server_state')).replaceFirst('ok ', '');
    progress('INFO $where: после start_server сервер $state');
    if (state != 'up') fail('сервер не запустился: состояние «$state»');
  }

  /// Просит хост выдать код демо-клиенту и возвращает его (код не печатается и в сообщения не попадает).
  Future<String> newCode(String name) async {
    await host.call('issue_code $name');
    final code = File('$ctrlDir/code_$name').readAsStringSync().trim();
    if (code.isEmpty) fail('хост выдал пустой код');
    addSecret(code);
    return code;
  }

  Future<void> pumpUntilAny(List<Finder> finders, {int seconds = 25}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (finders.every((f) => f.evaluate().isEmpty)) {
      if (DateTime.now().isAfter(end)) {
        fail(
          'не дождались на экране: ${finders.map((f) => f.describeMatch(Plurality.one)).join(' или ')}',
        );
      }
      await pump(const Duration(milliseconds: 200));
    }
    await pump(const Duration(milliseconds: 200));
  }

  Future<void> pumpUntil(Finder finder, {int seconds = 25}) =>
      pumpUntilAny([finder], seconds: seconds);

  /// Ждёт, пока [finder] ничего не найдёт (по часам реального времени). Для событий, после которых элемент должен ПРОПАСТЬ:
  /// ожидание появления того, что уже стоит на экране, возвращается сразу и ничего не доказывает.
  Future<void> pumpUntilGone(Finder finder, {int seconds = 15}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (finder.evaluate().isNotEmpty) {
      if (DateTime.now().isAfter(end)) {
        fail(
          'не исчезло с экрана за $seconds с: ${finder.describeMatch(Plurality.one)}',
        );
      }
      await pump(const Duration(milliseconds: 200));
    }
    await pump(const Duration(milliseconds: 200));
  }

  /// Экран остаётся прежним в течение [seconds] секунд (для проверок «ничего не изменилось»).
  Future<void> pumpFor(int seconds) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (DateTime.now().isBefore(end)) {
      await pump(const Duration(milliseconds: 200));
    }
  }

  bool secretVisible() {
    final texts = <String>[
      for (final e in find.byType(EditableText).evaluate())
        (e.widget as EditableText).controller.text,
      for (final e in find.byType(Text).evaluate())
        (e.widget as Text).data ?? '',
    ];
    for (final secret in _secrets) {
      final plain = secret.replaceAll('-', '');
      if (texts.any(
        (t) =>
            t.isNotEmpty &&
            (t.contains(secret) || t.replaceAll('-', '').contains(plain)),
      )) {
        return true;
      }
    }
    return false;
  }

  /// Приложение сейчас в тёмной теме (настройка симулятора `appearance dark`, проход слоя 5 в тёмной теме).
  bool get isDark {
    final scaffold = find.byType(Scaffold);
    if (scaffold.evaluate().isEmpty) return false;
    return Theme.of(tester.element(scaffold.first)).brightness ==
        Brightness.dark;
  }

  /// Снимок экрана приложения в общую папку; перед снимком код активации на экране недопустим. В тёмной теме к имени добавляется
  /// `_dark`, чтобы снимки тёмного прохода не затирали светлые.
  Future<void> shot(String name) async {
    expect(
      secretVisible(),
      isFalse,
      reason: 'на снимке «$name» виден код активации',
    );
    await pump(const Duration(milliseconds: 300));
    final shotName = isDark ? '${name}_dark' : name;
    final png = await binding.takeScreenshot(shotName);
    await assertNotBlank(shotName, png);
  }

  int fieldLength() =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text.length;

  bool loginEnabled() =>
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed != null;

  bool busyIndicator() => find.byType(MoneyLoader).evaluate().isNotEmpty;

  /// Число запросов `POST /v1/auth/activate` (или другого маршрута из белого списка хоста) в журнале сервера.
  Future<int> requestCount(String name) async {
    final answer = await host.call('server_log_count $name');
    return int.tryParse(answer.replaceFirst('ok ', '').trim()) ?? -1;
  }

  /// Код ответа на последний запрос маршрута из белого списка хоста (три цифры) или `none`, если запросов не было. Хост берёт
  /// только код из строки журнала сервера, остальное содержимое журнала не передаётся.
  Future<String> lastStatus(String name) async =>
      (await host.call('server_log_last $name')).replaceFirst('ok ', '').trim();

  /// Ждёт (15 с по часам реального времени), пока число запросов маршрута [route] в журнале сервера станет больше [after]:
  /// сервер пишет запрос по его завершении, поэтому после этого последний код ответа уже относится к новому запросу.
  Future<void> waitForRequest(String route, {required int after}) async {
    final end = DateTime.now().add(const Duration(seconds: 15));
    while (await requestCount(route) <= after) {
      if (DateTime.now().isAfter(end)) {
        fail('запрос $route не дошёл до сервера за 15 с');
      }
      await pump(const Duration(milliseconds: 300));
    }
  }

  /// Нажимает «Повторить» и ждёт, пока пометка [mark] исчезнет. Чтобы ожидание что-то доказывало, проверяется и сервер: после
  /// нажатия число запросов маршрута [route] должно вырасти, а последний ответ быть `200`. В журнал (INFO) пишутся число
  /// запросов и код ответа до и после. Если пометка не исчезла за 15 с, а запрос дошёл и вернул 200, пишется FINDING (находка
  /// про приложение, проверка остаётся падением). Второе нажатие делается только для диагностики и не превращает падение в
  /// прохождение.
  Future<void> retryAndWaitGone(
    Finder mark, {
    required String route,
    required String where,
  }) async {
    final before = await requestCount(route);
    final statusBefore = await lastStatus(route);
    final retry = find.text(retryLabel).first;
    await tester.ensureVisible(retry);
    await pump(const Duration(milliseconds: 300));
    await tester.tap(retry);
    await pump(const Duration(milliseconds: 300));
    try {
      await waitForRequest(route, after: before);
      await pumpUntilGone(mark, seconds: 15);
      final after = await requestCount(route);
      final status = await lastStatus(route);
      progress(
        'INFO $where: «Повторить»: запросов $route $before → $after, последний ответ $statusBefore → $status',
      );
      if (status != '200') {
        fail('после «Повторить» последний ответ $route $status, ожидался 200');
      }
    } on TestFailure catch (error) {
      final after = await requestCount(route);
      final status = await lastStatus(route);
      progress(
        'INFO $where: «Повторить» не дал результата: запросов $route $before → $after, последний ответ $statusBefore → $status; ${(error.message ?? '').split('\n').first}',
      );
      if (after > before && status == '200' && mark.evaluate().isNotEmpty) {
        progress(
          'FINDING $where: запрос $route дошёл и вернул 200, а пометка осталась на экране: возможный дефект приложения (не исправлялось)',
        );
      }
      if (find.text(retryLabel).evaluate().isNotEmpty) {
        progress(
          'WARN $where: диагностика, второе нажатие «Повторить» (падение шага остаётся)',
        );
        await tester.tap(find.text(retryLabel).first);
        await pump(const Duration(seconds: 3));
        progress(
          'INFO $where: после второго нажатия пометка на экране=${mark.evaluate().isNotEmpty}, запросов $route ${await requestCount(route)}, последний ответ ${await lastStatus(route)}',
        );
      }
      rethrow;
    }
  }

  /// Вводит [code] в поле и убеждается, что он действительно в поле (проверяется длина, текст не читается и не печатается).
  /// Поле на время запроса отключается и теряет фокус, поэтому сначала ждём конца запроса, затем нажимаем на поле, затем
  /// вводим; до трёх попыток. Не вписался — падение «ошибка теста», а не молчаливый пропуск.
  Future<void> typeCode(String code) async {
    final end = DateTime.now().add(const Duration(seconds: 10));
    while (busyIndicator() && DateTime.now().isBefore(end)) {
      await pump(const Duration(milliseconds: 200));
    }
    final expectedLength =
        code.length; // только длина: сам код в сообщения не попадает
    final field = find.byType(TextField);
    await tester.ensureVisible(field);
    for (var attempt = 1; attempt <= 3; attempt++) {
      final lengthBefore = fieldLength();
      await tester.tap(field);
      await pump(const Duration(milliseconds: 150));
      await tester.enterText(field, code);
      await pump(const Duration(milliseconds: 300));
      if (fieldLength() == expectedLength) return;
      // Повтор ввода — сигнал: если нужен чаще одного раза в E2 или E3, возможно, поле не принимает ввод, пока идёт запрос.
      progress(
        'WARN ввод кода: попытка $attempt не сработала, длина в поле до=$lengthBefore после=${fieldLength()} '
        '(ожидалось $expectedLength), «Войти» включена=${loginEnabled()}, индикатор=${busyIndicator()}',
      );
    }
    fail(
      'ошибка теста: текст не вписался в поле за 3 попытки (длина ${fieldLength()} вместо $expectedLength)',
    );
  }

  /// Нажимает «Войти»: сначала прокручивает кнопку в видимую область (при крупном шрифте она может быть ниже экрана) и
  /// проверяет, что она действительно на экране выше клавиатуры; иначе падает с описанием, а не нажимает вхолостую.
  Future<void> tapLogin() async {
    final button = find.text('Войти');
    await tester.ensureVisible(button);
    await pump(const Duration(milliseconds: 300));
    final rect = tester.getRect(button);
    final ratio = tester.view.devicePixelRatio;
    final screen = tester.view.physicalSize / ratio;
    final bottom = screen.height - tester.view.viewInsets.bottom / ratio;
    if (rect.left < 0 ||
        rect.top < 0 ||
        rect.right > screen.width ||
        rect.bottom > bottom) {
      progress(
        'DIAG кнопка «Войти» вне видимой области: ${rect.left.toStringAsFixed(0)},${rect.top.toStringAsFixed(0)} '
        '— ${rect.right.toStringAsFixed(0)},${rect.bottom.toStringAsFixed(0)}; экран ${screen.width.toStringAsFixed(0)}x${screen.height.toStringAsFixed(0)}, '
        'над клавиатурой до ${bottom.toStringAsFixed(0)}',
      );
      fail(
        'кнопка «Войти» недостижима: после прокрутки она вне видимой области (подробности в DIAG)',
      );
    }
    await tester.tap(button);
    await pump(const Duration(milliseconds: 300));
  }

  /// Вводит код и нажимает «Войти». Если задан [trace], в progress.log пишутся строки INFO: длина текста в поле до и после
  /// ввода (сам текст не пишется), включена ли «Войти», есть ли индикатор загрузки, число POST activate в журнале сервера
  /// до и после нажатия.
  Future<void> submitCode(String code, {String? trace}) async {
    final lengthBefore = trace == null ? 0 : fieldLength();
    final countBefore = trace == null ? 0 : await requestCount('activate');
    await typeCode(code);
    if (trace != null) {
      progress(
        'INFO $trace: длина в поле до=$lengthBefore после=${fieldLength()}, «Войти» включена=${loginEnabled()}, '
        'индикатор=${busyIndicator()}, POST activate в журнале до=$countBefore',
      );
    }
    await tapLogin();
    if (trace != null) {
      await pump(const Duration(seconds: 2));
      progress(
        'INFO $trace: через 2 с после нажатия: POST activate в журнале ${await requestCount('activate')} (было $countBefore), '
        'индикатор=${busyIndicator()}, «Войти» включена=${loginEnabled()}, длина в поле=${fieldLength()}',
      );
    }
  }

  /// Вход по коду до экрана «Обзор» (карточка загружена). Без включённого Face ID падает с понятной подсказкой.
  Future<void> login(String code) async {
    await submitCode(code);
    await pumpUntilCard(alt: [find.text(noPasscodeText)]);
    if (find.text(noPasscodeText).evaluate().isNotEmpty) {
      fail(
        'вход невозможен: на симуляторе не включён Face ID (Device Hub, меню Device/Controls → Face ID → Enrolled), '
        'включите и запустите заново',
      );
    }
    await settle();
  }

  ScrollPosition position() =>
      tester.state<ScrollableState>(find.byType(Scrollable).first).position;

  /// Сколько раз пробуем вернуть список наверх, если положение «уезжает» обратно (фокус после возврата с экрана).
  static const int scrollTopTries = 5;

  /// Возвращает первый список экрана к началу и проверяет, что он там остался. Список ленивый: всё, что стоит выше текущего
  /// положения (плашка устаревших данных, подпись «Данные на …»), после прокрутки вниз не построено и `find` его не видит.
  Future<void> scrollTop() async {
    for (var attempt = 1; attempt <= scrollTopTries; attempt++) {
      FocusManager.instance.primaryFocus?.unfocus();
      position().jumpTo(0);
      await settle();
      if (position().pixels <= 0.5) return;
    }
    fail(
      'список не вернулся наверх за $scrollTopTries попыток (прокрутка ${position().pixels.toStringAsFixed(0)})',
    );
  }

  /// Ждёт, пока в ленивом списке экрана появится любой из [targets]. Список ленивый: на крупном шрифте нужный элемент может оказаться
  /// за краем первого экрана и не быть построенным, поэтому, пока его нет, а список уже длиннее окна, он докручивается вниз шагами
  /// (показ), а после находки возвращается к началу (проверки верха списка начинаются с начала).
  Future<void> pumpUntilShown(
    List<Finder> targets, {
    required String what,
    int seconds = 25,
  }) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (targets.every((f) => f.evaluate().isEmpty)) {
      if (DateTime.now().isAfter(end)) {
        fail('не дождались на экране: $what');
      }
      if (find.byType(Scrollable).evaluate().isNotEmpty) {
        final p = position();
        if (p.maxScrollExtent > p.viewportDimension * 0.5 &&
            p.pixels < p.maxScrollExtent) {
          p.jumpTo(
            (p.pixels + p.viewportDimension * 0.5).clamp(
              0.0,
              p.maxScrollExtent,
            ),
          );
        }
      }
      await pump(const Duration(milliseconds: 200));
    }
    if (find.byType(Scrollable).evaluate().isNotEmpty) await scrollTop();
    await pump(const Duration(milliseconds: 200));
  }

  /// Ждёт карточку «Главное сегодня» (или любое из [alt]) на «Обзоре» (с показом, см. [pumpUntilShown]).
  Future<void> pumpUntilCard({
    List<Finder> alt = const [],
    int seconds = 25,
  }) => pumpUntilShown(
    [find.byKey(const Key('insight-card')), ...alt],
    what:
        'карточка «Главное сегодня»${alt.isEmpty ? '' : ' или ${alt.map((f) => f.describeMatch(Plurality.one)).join(' или ')}'}',
    seconds: seconds,
  );

  /// Проверка карточки «Главное сегодня» после того, как список вернули к началу.
  Future<void> expectOverviewCard(Matcher matcher, {String? reason}) async {
    await scrollTop();
    expect(find.byKey(const Key('insight-card')), matcher, reason: reason);
  }

  /// Плашка устаревших данных и подпись свежести стоят в НАЧАЛЕ ленивого списка («Обзор», «Сроки»). Любая проверка их ключей идёт
  /// только здесь: список сначала возвращается к началу, и только потом ищется ключ (после прокрутки вниз плашка не построена, и
  /// проверка падала бы, хотя плашка есть). Охрана: `test/integration_support/top_keys_guard_test.dart`.
  Future<void> expectStaleNotice({
    required bool stale,
    required String screen,
    bool checkFreshnessGone = false,
    bool several = false,
    String? text,
  }) async {
    await scrollTop();
    expect(
      find.byKey(const Key('stale-notice')),
      stale ? (several ? findsWidgets : findsOneWidget) : findsNothing,
      reason: 'плашка устаревших данных на «$screen» по правилу трёх суток',
    );
    if (stale && text != null) {
      expect(
        find.text(text),
        findsOneWidget,
        reason: 'текст плашки на «$screen»',
      );
    }
    if (stale && checkFreshnessGone) {
      expect(
        find.byKey(const Key('freshness')),
        findsNothing,
        reason: 'при устаревших данных обычной подписи свежести нет',
      );
    }
  }

  /// Подпись свежести «Данные на …» (данные свежие), проверка в начале списка.
  Future<void> expectFreshnessLabel({required String screen}) async {
    await scrollTop();
    expect(
      find.byKey(const Key('freshness')),
      findsOneWidget,
      reason: 'подпись «Данные на …» на «$screen» (данные свежие)',
    );
  }

  /// Семантическая подпись плашки (для VoiceOver одним блоком), прочитанная после возврата к началу; `null`, если плашки нет.
  Future<String?> staleNoticeSemanticsLabel() async {
    await scrollTop();
    final notice = find.byKey(const Key('stale-notice'));
    if (notice.evaluate().isEmpty) return null;
    return tester.getSemantics(notice).label;
  }

  /// Плашка над списком срок: абсолютное положение нижнего края плашки (в начале списка) выше абсолютного положения верха
  /// [firstText] (его сначала показывают: на максимальном шрифте он за краем первого экрана и в начале списка не построен).
  Future<void> expectNoticeAbove(
    Finder firstText, {
    required String name,
  }) async {
    await scrollTop();
    final noticeBottom = tester
        .getBottomLeft(find.byKey(const Key('stale-notice')))
        .dy;
    await revealInList(firstText, name: name);
    final textTop = position().pixels + tester.getTopLeft(firstText).dy;
    expect(noticeBottom, lessThan(textTop), reason: 'плашка над списком срок');
  }

  /// Показывает [target] в ленивом списке: от начала шагами вниз, пока он не построен (на максимальном шрифте за краем первого
  /// экрана). Нет и после прохода до конца — падение с названием.
  Future<void> revealInList(Finder target, {required String name}) async {
    await scrollTop();
    var guard = 0;
    while (target.evaluate().isEmpty) {
      final p = position();
      if (p.pixels >= p.maxScrollExtent - 0.5 || guard++ > 120) {
        fail('«$name» не построено и после прокрутки списка до конца');
      }
      p.jumpTo(
        (p.pixels + p.viewportDimension * 0.7).clamp(0.0, p.maxScrollExtent),
      );
      await settle();
    }
  }

  Future<void> pullToRefresh() async {
    await scrollTop();
    await tester.fling(find.byType(ListView).first, const Offset(0, 400), 1000);
    await pump(const Duration(milliseconds: 500));
  }

  /// Прокручиваемый список экрана «Ещё». Он ленивый: на крупном шрифте всё, что ниже первого экрана (в том числе «Выйти»),
  /// пока не прокрутили, в дереве не построено, и `find` её не видит.
  Finder get moreScrollable => find
      .descendant(
        of: find.byType(MoreScreen),
        matching: find.byType(Scrollable),
      )
      .first;

  Future<void> scrollMoreTop() async {
    tester.state<ScrollableState>(moreScrollable).position.jumpTo(0);
    await settle();
  }

  /// Докручивает «Ещё» до строки «Выйти» и проверяет, что она построена, видна целиком (не выше верхнего края и не под
  /// нижней панелью) и что её область нажатия не меньше 44 pt. Строку, которой нет и после прокрутки, это не маскирует:
  /// `scrollUntilVisible` падает, не найдя её.
  Future<void> revealLogout() async {
    final logout = find.byKey(const Key('logout'));
    await tester.scrollUntilVisible(logout, 120, scrollable: moreScrollable);
    await settle();
    expect(logout, findsOneWidget, reason: '«Выйти» построена после прокрутки');
    final row = tester.getRect(logout);
    final bar = tester.getRect(find.byType(AppNavBar));
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(
      row.top,
      greaterThanOrEqualTo(0),
      reason: '«Выйти» ниже верхнего края',
    );
    expect(
      row.bottom,
      lessThanOrEqualTo(bar.top),
      reason: '«Выйти» целиком над нижней панелью, а не под ней',
    );
    expect(row.left, greaterThanOrEqualTo(0));
    expect(row.right, lessThanOrEqualTo(width));
    expect(
      row.height,
      greaterThanOrEqualTo(44),
      reason: 'область нажатия «Выйти»',
    );
  }

  /// Выход из приложения. Признак входа — панель вкладок (`nav-Ещё`); «Выйти» лежит на вкладке «Ещё»: тест открывает её и
  /// нажимает строку «Выйти». Не найдена — падение с диагностикой (токен остался бы активным). Если приложение уже на экране
  /// кода (панели нет), ничего не делает.
  Future<void> logoutIfLoggedIn() async {
    final more = find.byKey(const Key('nav-Ещё'));
    if (more.evaluate().isEmpty) return;
    await tester.tap(more);
    await settle();
    final logout = find.byKey(const Key('logout'));
    // список ленивый: «Выйти» строится только после прокрутки; не найдена и после неё — падение с диагностикой
    try {
      await revealLogout();
    } on Object catch (error) {
      fail(
        'пользователь вошёл (видна панель вкладок), но «Выйти» не найдена на вкладке «Ещё»: выход пропущен ($error)',
      );
    }
    await pump(const Duration(milliseconds: 300));
    // «Выйти» сначала открывает подтверждение; выход выполняется только после «Выйти» в диалоге
    await tester.tap(logout);
    await pumpUntil(find.byKey(const Key('logout-dialog')));
    await tester.tap(find.byKey(const Key('logout-confirm')));
    await pumpUntil(find.text(codeTitle));
  }

  /// Открывает подтверждение выхода с вкладки «Ещё» (вкладку открывает и докручивает до строки сам) и возвращает управление,
  /// когда диалог на экране. Выхода не выполняет: дальше тест нажимает «Отмена», закрывает вне диалога или подтверждает.
  Future<void> openLogoutDialog() async {
    await tester.tap(find.byKey(const Key('nav-Ещё')));
    await settle();
    await revealLogout();
    await tester.tap(find.byKey(const Key('logout')));
    await pumpUntil(find.byKey(const Key('logout-dialog')));
    await settle();
  }

  final List<String> _planned = [];
  final Set<String> _finished = {};

  void _reportUnfinished(String reason) {
    for (final name in _planned) {
      if (_finished.add(name)) progress('SKIP $name: $reason');
    }
  }

  /// Выполняет сценарии независимо друг от друга: перед каждым [prepare] (перезапуск сервера и приложения до известного
  /// состояния), при необходимости вход новым кодом; падение сценария пишется как FAIL и не отменяет остальные. Если не прошёл
  /// [setup] (общая подготовка слоя), остальные записываются как SKIP. После всех сценариев слой падает, если упал хотя бы
  /// один. После сценария сессия сбрасывается (выход, при неудаче токен стирается), чтобы следующий начал с экрана кода.
  Future<void> runScenarios(
    List<Scenario> scenarios, {
    required Future<void> Function() prepare,
    Future<void> Function()? setup,
  }) async {
    _planned.addAll(scenarios.map((s) => s.name));
    final failed = <String>[];
    String idOf(Scenario s) => s.name.split(' ').first;
    var setupOk = true;
    if (setup != null) {
      _diagnosed = false;
      try {
        await step('подготовка слоя', setup, inactiveOk: true);
      } on Object {
        _stopIfTripped();
        setupOk = false;
        failed.add('подготовка слоя');
      }
    }
    for (var i = 0; i < scenarios.length; i++) {
      final scenario = scenarios[i];
      if (scenario.skip != null) {
        _finished.add(scenario.name);
        progress('SKIP ${scenario.name}: ${scenario.skip}');
        continue;
      }
      if (!setupOk) {
        _finished.add(scenario.name);
        progress('SKIP ${scenario.name}: общая подготовка слоя не прошла');
        continue;
      }
      _diagnosed = false;
      stage(scenario.name);
      try {
        try {
          await prepare();
          if (scenario.login) await login(await newCode('s$i'));
        } on Object catch (error) {
          _stopIfTripped();
          progress(
            'FAIL ${scenario.name}: подготовка сценария не удалась: ${error is TestFailure ? (error.message ?? '').split('\n').first : error.runtimeType}',
          );
          await diagnose(scenario.name);
          rethrow;
        }
        await step(
          scenario.name,
          scenario.body,
          inactiveOk: scenario.inactiveOk,
        );
      } on Object {
        _stopIfTripped();
        failed.add(idOf(scenario));
      }
      _finished.add(scenario.name);
      await _resetSession();
    }
    if (failed.isNotEmpty) fail('упали: ${failed.join(', ')}');
  }

  /// Сбрасывает сессию после сценария: выход через интерфейс, при неудаче токен стирается (отзыв оставшихся токенов делает
  /// запускатель), чтобы следующий сценарий начал с экрана кода без окна Face ID.
  Future<void> _resetSession() async {
    try {
      await logoutIfLoggedIn();
    } on Object {
      _stopIfTripped();
      progress(
        'WARN после сценария выйти через интерфейс не удалось, токен стирается',
      );
    }
    await SecureTokenStore().delete();
  }

  /// Шаг сценария: при успехе в итог пишется OK, при падении FAIL и тест останавливается.
  Future<void> step(
    String name,
    Future<void> Function() body, {
    bool inactiveOk = false,
  }) async {
    _stepName = name;
    try {
      if (inactiveOk) {
        await expectingInactive(body);
      } else {
        await body();
      }
    } on Object {
      progress('FAIL $name');
      await diagnose(name);
      rethrow;
    }
    progress('OK $name');
  }
}

/// Палитра темы, в которой сейчас работает приложение (светлая или тёмная по настройке симулятора): ожидания по цветам в слоях 1 и 5
/// не привязаны к светлой теме, поэтому слой 5 можно гнать и в тёмной (`run_all.sh`).
AppPalette paletteOf(WidgetTester tester) => AppPalette.of(
  Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
);
