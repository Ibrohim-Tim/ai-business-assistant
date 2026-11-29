// Слой 3: нативная часть iOS на симуляторе (с 8В: приветствие и есть экран блокировки; вход с включённым Face ID; провал Face ID и
// клавиатура кода на симуляторе не проверяются, см. N3 и N3b ниже). Фон и возврат идут настоящими командами симулятора (simctl запускает другое
// приложение и возвращает наше), Face ID имитируется через notifyutil, часы приложения сдвигаются агентом запускателя,
// пока приложение в фоне («5 минут» без реального ожидания). Вид размытия не оценивается: снимки хоста
// (`native_*.png` в папке снимков) смотрит человек.
//
// Чего слой НЕ проверяет: отмену системного окна Face ID (кнопку «Отмена» симулятор нажать не может, нужен XCUITest);
// настоящий холодный запуск процесса (перезапуск здесь внутри процесса: дерево приложения разбирается, заново собираются
// зависимости и сессия, Keychain и Face ID те же); нативную крышку как таковую (видимость наружу не отдаётся, см. README).
import 'dart:io';

import 'package:app/features/overview/bloc/overview_state.dart'
    show SectionFailure;
import 'package:app/features/overview/ui/overview_messages.dart';
import 'package:app/features/auth/ui/auth_messages.dart' show unavailableText;
import 'package:app/features/auth/bloc/auth_state.dart' show UnavailableReason;
import 'package:app/features/auth/ui/intro/intro_layer.dart' show introLayerKey;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/chat_e2e.dart';
import 'support/e2e_support.dart';

/// Запоминает смену состояний приложения и то, были ли на экране данные «Обзора» после возврата, пока блокировка
/// ещё не показана (в Dart-дереве; нативный устаревший кадр так не виден).
class _Watch with WidgetsBindingObserver {
  final List<AppLifecycleState> states = [];
  bool resumedSeen = false;
  bool lockSeen = false;
  bool dataAfterResumeBeforeLock = false;

  void start() {
    WidgetsBinding.instance.addObserver(this);
    SchedulerBinding.instance.addPersistentFrameCallback((_) {
      if (!resumedSeen || lockSeen) return;
      if (find.byKey(introLayerKey).evaluate().isNotEmpty) {
        lockSeen = true;
      } else if (find.byKey(const Key('insight-card')).evaluate().isNotEmpty) {
        dataAfterResumeBeforeLock = true;
      }
    });
  }

  void reset() {
    states.clear();
    resumedSeen = false;
    lockSeen = false;
    dataAfterResumeBeforeLock = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    states.add(state);
    if (state == AppLifecycleState.resumed &&
        states.contains(AppLifecycleState.paused)) {
      resumedSeen = true;
    }
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('нативная часть: фон, возврат, блокировка, Face ID, перезапуск', (
    tester,
  ) async {
    await e2eLayer(
      tester,
      binding,
      layer: 'l3',
      body: (e) async {
        final watch = _Watch()..start();
        final lockTitle = e.lockScreen;
        final card = find.byKey(const Key('insight-card'));
        Object? launch() => startApp(clock: shiftedNow);

        // Сценарии N1–N6 независимы: перед каждым сервер и приложение запускаются заново, сдвиг часов сбрасывается, вход выполняется новым кодом.
        // Приложение в них намеренно уходит в фон или ждёт окно Face ID, поэтому неактивность там не ошибка (inactiveOk).
        await e.runScenarios(
          // Приложение установлено и запущено, Face ID ещё не использовался: запускатель выдаёт разрешение (правка TCC.db
          // симулятора этого запуска, без аргументов от теста). Сообщение хоста попадает в журнал.
          setup: () async {
            await e.startKnown(launch);
            try {
              e.lifecycleInfo('до grant_faceid');
              final answer = await e.host.call('grant_faceid');
              e.lifecycleInfo('сразу после grant_faceid');
              progress('INFO grant_faceid: ${answer.replaceFirst('ok ', '')}');
              await e.pumpFor(3);
              e.lifecycleInfo('через 3 с после grant_faceid');
            } on TestFailure catch (error) {
              progress(
                'INFO grant_faceid: ${(error.message ?? '').split('\n').first}',
              );
              rethrow;
            }
          },
          prepare: () async {
            await e.host.call('restart_server', timeoutSeconds: 60);
            // сдвиг часов от прошлого сценария (N2 копит +315 с) не переносится: каждый сценарий начинает с настоящего времени
            File('$ctrlDir/clock_offset').writeAsStringSync('0');
            await e.startKnown(launch);
          },
          [
            Scenario(
              'N1 короткий уход в фон (3 с): данные сразу, блокировки нет',
              login: true,
              faceId: true,
              inactiveOk: true,
              () async {
                await e.shot('30_native_01_overview');
                watch.reset();
                await e.host.call('background_for 3 0', timeoutSeconds: 60);
                // Ждём возврата в resumed до 15 с (сразу после возврата последнее состояние может быть inactive).
                final backEnd = DateTime.now().add(const Duration(seconds: 15));
                while (watch.states.isEmpty ||
                    watch.states.last != AppLifecycleState.resumed) {
                  if (DateTime.now().isAfter(backEnd)) {
                    // что на экране симулятора: окно другого приложения, системное окно или наше приложение
                    await e.hostScreenshot('l3_n1_not_resumed');
                    fail(
                      'приложение не вернулось в resumed за 15 с (экран симулятора на снимке l3_n1_not_resumed.png), состояния: ${watch.states.map((s) => s.name).join(' → ')}',
                    );
                  }
                  await e.pump(const Duration(milliseconds: 200));
                }
                await e.pump(const Duration(milliseconds: 500));
                expect(
                  watch.states.contains(AppLifecycleState.paused),
                  isTrue,
                  reason: 'приложение действительно ушло в paused',
                );
                expect(
                  watch.states.last,
                  AppLifecycleState.resumed,
                  reason: 'и вернулось в resumed',
                );
                expect(lockTitle, findsNothing, reason: 'блокировки нет');
                expect(card, findsOneWidget, reason: 'данные на месте');
                expect(watch.lockSeen, isFalse);
                await e.shot('31_native_02_after_short_return');
              },
            ),
            Scenario(
              'N2 долгая пауза (часы +5 мин 15 с): блокировка, данные не мелькают, Face ID совпал',
              login: true,
              faceId: true,
              inactiveOk: true,
              () async {
                watch.reset();
                // команда: в фон на 3 с реальных, часы приложения сдвинуты на 315 с; возврат уже внутри команды
                final back = e.host.call('background_for 3 315');
                await e.pumpUntil(lockTitle, seconds: 60);
                await back;
                expect(
                  watch.dataAfterResumeBeforeLock,
                  isFalse,
                  reason: 'после возврата данные «Обзора» не показывались до блокировки (по дереву Dart)',
                );
                expect(card, findsNothing, reason: 'данных на экране нет');
                await e.pumpFor(2);
                await e.hostScreenshot('native_03_faceid_prompt_over_cover');
                await e.shot('32_native_03_locked');
                await e.unlockWithFaceId(card, where: 'N2');
                await e.settle();
                await e.shot('33_native_04_after_unlock');
              },
            ),
            // 8Г: N3 и N3b сняты из слоя. После нераспознанного Face ID (`faceid_nomatch`) симулятор оставляет системное окно «Лицо не
            // распознано / Повторить Face ID / Отменить»: закрыть его можно только нажатием (нужен XCUITest), без нажатия оно висит
            // поверх приложения (приложение inactive, клавиатуру кода тест не видит) и роняет следующие сценарии (N5 на первом прогоне).
            // Цепочка «Face ID не совпал → клавиатура кода → верный код → «Обзор»» на телефоне подтверждена записью владельца
            // (README, «Слой 3: что проверяется только на телефоне»); логика выезда клавиатуры и неверного кода покрыта виджет-тестами
            // (`test/app/intro_layer_test.dart`: отказ Face ID → клавиатура → верный код) и слоем 2 (E9, E10: клавиатура приветствия).
            Scenario(
              'N3 Face ID не совпал: приветствие остаётся, выезжает клавиатура кода',
              () async {},
              skip: 'системное окно «Лицо не распознано» симулятор не закрывает без нажатия; проверено на телефоне записью владельца, виджет-тестами и слоем 2',
            ),
            Scenario(
              'N3b Face ID не совпал: «Обзор» открывается верным кодом с клавиатуры, неверный код отвергается',
              () async {},
              skip: 'то же окно Face ID, что у N3; проверено на телефоне записью владельца, виджет-тестами и слоем 2',
            ),
            Scenario(
              'N4 отмена окна Face ID',
              () async {},
              skip: 'симулятор не нажимает «Отмена» (нужен XCUITest); отмена проверена виджет-тестами',
            ),
            Scenario(
              'N5 перезапуск с Face ID (в процессе): блокировка, совпал, «Обзор»',
              login: true,
              faceId: true,
              inactiveOk: true,
              () async {
                // Дерево разбирается и собирается заново: без этого повторный runApp оставил бы на экране «Обзор» старой сессии.
                await e.restartApp(launch);
                await e.pumpUntil(lockTitle, seconds: 40);
                expect(card, findsNothing, reason: 'до Face ID «Обзора» нет');
                await e.pumpFor(2);
                // приветствие и есть экран блокировки: имя из Keychain на нём видно до проверки (решение 8Б), снимок
                e.expectGreetingName(demoFirstName);
                await e.shot('34_native_05_greeting_lock');
                await e.unlockWithFaceId(card, where: 'N5');
                await e.settle();
              },
            ),
            Scenario(
              'N6 перезапуск при остановленном сервере: «Нет связи» и «Повторить», затем «Обзор»',
              login: true,
              faceId: true,
              inactiveOk: true,
              () async {
                await e.stopServer('N6');
                await e.restartApp(launch);
                await e.pumpUntil(lockTitle, seconds: 40);
                await e.pumpFor(2);
                await e.unlockWithFaceId(
                  find.text(unavailableText(UnavailableReason.network)),
                  where: 'N6',
                );
                expect(find.text(retryLabel), findsWidgets);
                await e.shot('35_native_06_no_connection_on_start');
                await e.startServer('N6');
                await tester.tap(find.text(retryLabel).first);
                await e.pumpUntil(card, seconds: 40);
                await e.settle();
                expect(
                  find.text(staleText(SectionFailure.network)),
                  findsNothing,
                  reason: 'после удачной загрузки пометки нет',
                );
              },
            ),
            Scenario(
              'N7 чат: после блокировки (5 минут в фоне) и Face ID переписки нет, чат пуст',
              login: true,
              faceId: true,
              inactiveOk: true,
              () async {
                // один вопрос чипом перед блокировкой (CHAT_Q_L3 в run_all.sh)
                await e.openChatTab();
                await e.chatTapChip(chatChipBalance);
                expect(
                  e.chatHeadlines,
                  findsOneWidget,
                  reason: 'ответ получен',
                );
                await e.shot('36_native_07_chat_before_lock');
                watch.reset();
                final back = e.host.call('background_for 3 315');
                await e.pumpUntil(lockTitle, seconds: 60);
                await back;
                expect(
                  e.chatScreen,
                  findsNothing,
                  reason: 'на экране блокировки чата нет',
                );
                expect(
                  e.chatHeadlines,
                  findsNothing,
                  reason: 'ответов чата на блокировке не видно',
                );
                await e.unlockWithFaceId(card, where: 'N7');
                await e.settle();
                await e.openChatTab();
                await e.expectChatEmpty(where: 'N7: после блокировки');
                await e.shot('37_native_07_chat_after_unlock');
              },
            ),
          ],
        );
      },
    );
  }, timeout: const Timeout(Duration(minutes: 16)));
}
