// Слой 2: сценарии ошибок против живого бэкенда. Сервер останавливают и запускают, токены приложения отзывают,
// лимиты вызывают реально (запускатель выполняет команды из белого списка, см. support/e2e_support.dart). С 8В: ошибки своего кода
// на приветствии (E9 пять неверных и пауза, E10 десять неверных и стирание), «Забыли код?» без сети (E11), закрытие посреди создания
// кода (E12). Этап 6: чат «ИИ» (E13 обрыв связи посреди чата и повтор, E14 «Сессия закончилась» по 401, E15 «Оплата истекла» по 403,
// E16 лимит 429 и сброс); каждый сценарий на своём экземпляре сервера (перед ним restart_server), вопросов к чату во всём слое (CHAT_Q_L2).
import 'package:app/app/shell.dart' show AppNavBar;
import 'package:app/features/auth/bloc/auth_state.dart' show AuthNotice;
import 'package:app/features/auth/domain/pin_attempts.dart'
    show pinAttemptsHint;
import 'package:app/features/auth/ui/auth_messages.dart'
    show noticeText, pinCreateTitle;
import 'package:app/features/chat/bloc/chat_state.dart' show ChatFailure;
import 'package:app/features/overview/bloc/overview_state.dart'
    show SectionFailure;
import 'package:app/features/overview/ui/overview_messages.dart';
import 'package:app/features/subscription/ui/subscription_messages.dart'
    show checkPaymentLabel, expiredTitle, notConfirmedText;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/chat_e2e.dart';
import 'support/debts_checks.dart';
import 'support/e2e_support.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('ошибки: ввод, сеть, сессия, лимиты', (tester) async {
    await e2eLayer(
      tester,
      binding,
      layer: 'l2',
      body: (e) async {
        FilledButton button() =>
            tester.widget<FilledButton>(find.byType(FilledButton));
        final staleNetwork = find.text(staleText(SectionFailure.network));
        final card = find.byKey(const Key('insight-card'));

        // Сценарии независимы: перед каждым сервер перезапускается (сбрасывает лимиты в памяти) и приложение запускается заново
        // с экрана кода; сценарии с `login` входят новым кодом сами. Упавший сценарий остальные не отменяет.
        await e.runScenarios(
          prepare: () async {
            await e.host.call('restart_server', timeoutSeconds: 60);
            await e.startKnown(startApp);
          },
          [
            Scenario('E1 пустой и короткий ввод: «Войти» недоступна', () async {
              expect(button().onPressed, isNull, reason: 'пустое поле');
              await e.typeCode('ABCD-12');
              expect(button().onPressed, isNull, reason: 'короткий ввод');
              await e.typeCode('');
            }),
            Scenario(
              'E2 неверный код: «Код не подошёл…», поле очищено',
              () async {
                await e.submitCode('AAAA-AAAA-AAAA', trace: 'E2');
                await e.pumpUntil(find.text(invalidCodeText));
                expect(
                  tester
                      .widget<TextField>(find.byType(TextField))
                      .controller!
                      .text
                      .isEmpty,
                  isTrue,
                  reason: 'поле очищено',
                );
                await e.shot('20_errors_invalid_code');
              },
            ),
            Scenario('E3 сервер остановлен при вводе кода: «Нет связи», поле не очищено', () async {
              await e.stopServer('E3');
              await e.submitCode('BBBB-BBBB-BBBB', trace: 'E3');
              await e.pumpUntil(find.text(noConnectionActivationText));
              expect(
                tester
                    .widget<TextField>(find.byType(TextField))
                    .controller!
                    .text
                    .isEmpty,
                isFalse,
                reason: 'при сбое сети поле остаётся',
              );
              await e.startServer('E3');
              await e.typeCode('');
            }),
            Scenario(
              'E4 сервер остановлен при обновлении: данные остаются, пометка и «Повторить»',
              login: true,
              () async {
                await e.stopServer('E4');
                await e.pullToRefresh();
                await e.pumpUntil(staleNetwork);
                expect(
                  card,
                  findsOneWidget,
                  reason: 'данные на экране остались',
                );
                expect(
                  find.text(retryLabel),
                  findsWidgets,
                  reason: '«Повторить» есть',
                );
                await e.shot('21_errors_stale_offline');
                await e.startServer('E4');
                // после нажатия ждём, пока пометка исчезнет, и сверяем это с журналом сервера (запрос дошёл, ответ 200)
                await e.retryAndWaitGone(
                  staleNetwork,
                  route: 'insight',
                  where: 'E4',
                );
                await e.settle();
                expect(
                  staleNetwork,
                  findsNothing,
                  reason: 'пометка снята после удачного повтора',
                );
                expect(card, findsOneWidget, reason: 'данные на месте');
              },
            ),
            Scenario(
              'E5 «Сессия закончилась»: токен отозван, экран обновлён, повторный вход новым кодом',
              login: true,
              () async {
                await e.host.call('revoke_app_tokens');
                await e.pullToRefresh();
                await e.pumpUntil(
                  find.text(noticeText(AuthNotice.sessionExpired)),
                );
                expect(
                  find.text(codeTitle),
                  findsOneWidget,
                  reason: 'экран кода',
                );
                await e.shot('22_errors_session_expired');
                await e.login(await e.newCode('c2'));
                expect(card, findsOneWidget);
              },
            ),
            Scenario(
              'E6 лимит запросов карточки (429): сообщение без «Повторить» для карточки',
              login: true,
              () async {
                final rateLimited = find.text(
                  staleText(SectionFailure.rateLimited),
                );
                await e.host.call('exhaust_insight_quota', timeoutSeconds: 200);
                await e.pullToRefresh();
                // данные уже на экране, поэтому ошибка секции показана как «Не удалось обновить. …»
                await e.pumpUntil(rateLimited);
                expect(
                  find.text(retryLabel),
                  findsNothing,
                  reason: 'при исчерпанной квоте «Повторить» нет, у баланса ошибки нет',
                );
                await e.shot('23_errors_rate_limited');
                await e.host.call('restart_server', timeoutSeconds: 60);
                final before = await e.requestCount('insight');
                await e.pullToRefresh();
                await e.waitForRequest('insight', after: before);
                await e.pumpUntilGone(rateLimited);
                final after = await e.requestCount('insight');
                final status = await e.lastStatus('insight');
                progress(
                  'INFO E6: после сброса лимита запросов insight $before → $after, последний ответ $status',
                );
                expect(
                  status,
                  '200',
                  reason: 'после сброса лимита сервер ответил 200',
                );
                await e.settle();
                expect(
                  rateLimited,
                  findsNothing,
                  reason: 'после сброса лимита сообщения нет',
                );
                expect(card, findsOneWidget);
              },
            ),
            Scenario(
              'E7 лимит неудачных активаций (429), затем восстановление',
              () async {
                var seen = false;
                for (var i = 0; i < 14 && !seen; i++) {
                  await e.submitCode('CCCC-CCCC-CCCC');
                  await e.pumpUntilAny([
                    find.text(invalidCodeText),
                    find.text(tooManyAttemptsText),
                  ]);
                  seen = find.text(tooManyAttemptsText).evaluate().isNotEmpty;
                }
                expect(
                  seen,
                  isTrue,
                  reason: 'после серии неудач ожидалось сообщение о лимите',
                );
                await e.shot('24_errors_too_many_attempts');
                await e.host.call('restart_server', timeoutSeconds: 60);
                await e.login(await e.newCode('c3'));
                expect(
                  card,
                  findsOneWidget,
                  reason: 'вход после сброса лимита',
                );
              },
            ),
            Scenario(
              'E8 «Оплата истекла»: подписка закончилась, экран оплаты вместо «Обзора», «Проверить оплату» возвращает',
              login: true,
              () async {
                final check = find.widgetWithText(
                  FilledButton,
                  checkPaymentLabel,
                );
                try {
                  // хост выставляет демо-клиенту «оплачено до» вчера (командой subscription), как E5 отзывает токен
                  await e.host.call('expire_demo_subscription');
                  await e.pullToRefresh();
                  await e.pumpUntil(find.text(expiredTitle));
                  final status = await e.lastStatus('balance');
                  progress(
                    'INFO E8: последний ответ баланса после просрочки $status',
                  );
                  expect(status, '403', reason: 'отчёт закрыт ответом 403');
                  expect(
                    find.byKey(const Key('nav-Ещё')),
                    findsNothing,
                    reason: 'нижней панели на экране оплаты нет',
                  );
                  expect(
                    card,
                    findsNothing,
                    reason: 'данные «Обзора» с экрана пропали',
                  );
                  await e.shot('25_errors_subscription_expired');
                  // оплаты ещё нет: проверка по живому /me отвечает пометкой, экран остаётся
                  await tester.tap(check);
                  await e.pumpUntil(find.text(notConfirmedText));
                  expect(find.text(expiredTitle), findsOneWidget);
                  // хост возвращает подписку, «Проверить оплату» ведёт на «Обзор» с загрузкой данных
                  await e.host.call('restore_demo_subscription');
                  await tester.tap(check);
                  await e.pumpUntil(card);
                  expect(find.text(expiredTitle), findsNothing);
                  expect(find.byKey(const Key('nav-Ещё')), findsOneWidget);
                } finally {
                  try {
                    await e.host.call('restore_demo_subscription');
                  } on Object {
                    // не удалось вернуть: подписку вернёт очистка запускателя
                  }
                }
              },
            ),
            Scenario(
              'E9 неверный код на приветствии: «Неверный код» и «Осталось N попыток», пауза 30 с после пятого, потом ввод снова открыт',
              login: true,
              () async {
                await e.restartApp(startApp);
                await e.pumpUntil(e.lockKeyboard, seconds: 40);
                for (var failures = 1; failures <= 4; failures++) {
                  await e.enterWrongPin(demoWrongPin, failures: failures);
                  expect(
                    find.text(pinAttemptsHint(failures, paused: false)!),
                    findsOneWidget,
                    reason: 'подсказка после $failures-го неверного кода',
                  );
                  if (failures == 1) await e.shot('26_errors_pin_wrong_1');
                  expect(
                    card,
                    findsNothing,
                    reason: 'неверный код «Обзор» не открывает',
                  );
                  await e.pumpFor(
                    1,
                  ); // точки очищаются за ≈ 0,55 с, ввод снова принимается
                }
                // пятый: подсказки нет, вместо подписи «Подождите N с», клавиши закрыты (цифры не вводятся)
                await e.enterWrongPin(demoWrongPin, failures: 5);
                await e.shot('27_errors_pin_paused');
                await e.pumpFor(1);
                await tester.tap(e.digitKey('1'), warnIfMissed: false);
                await e.pump(const Duration(milliseconds: 200));
                expect(
                  e.filledDots(),
                  0,
                  reason: 'во время паузы цифры не принимаются',
                );
                // пауза 30 с идёт по часам приложения: ждём её конец
                await e.pumpUntilGone(e.pauseLabel, seconds: 45);
                await e.enterWrongPin(demoWrongPin, failures: 6);
                expect(
                  find.text(pinAttemptsHint(6, paused: false)!),
                  findsOneWidget,
                  reason: 'после паузы: «Осталось 4 попытки до сброса входа»',
                );
                await e.shot('28_errors_pin_after_pause');
              },
            ),
            Scenario(
              'E10 десять неверных кодов: данные на телефоне стёрты, токен отозван на сервере, нужен код активации',
              login: true,
              () async {
                await e.restartApp(startApp);
                await e.pumpUntil(e.lockKeyboard, seconds: 40);
                final logoutsBefore = await e.requestCount('logout');
                for (var failures = 1; failures <= 4; failures++) {
                  await e.enterWrongPin(demoWrongPin, failures: failures);
                  await e.pumpFor(1);
                }
                await e.enterWrongPin(demoWrongPin, failures: 5);
                await e.pumpUntilGone(e.pauseLabel, seconds: 45);
                for (var failures = 6; failures <= 9; failures++) {
                  await e.enterWrongPin(demoWrongPin, failures: failures);
                  expect(
                    find.text(pinAttemptsHint(failures, paused: false)!),
                    findsOneWidget,
                    reason: 'подсказка после $failures-го неверного кода',
                  );
                  await e.pumpFor(1);
                }
                await e.tapPin(demoWrongPin); // десятый
                await e.pumpUntil(find.text(codeTitle), seconds: 30);
                expect(
                  find.text(noticeText(AuthNotice.pinAttemptsExhausted)),
                  findsOneWidget,
                  reason:
                      'пояснение: слишком много неверных вводов, данные стёрты',
                );
                await e.shot('29_errors_pin_wiped');
                await e.waitForRequest('logout', after: logoutsBefore);
                expect(
                  await e.lastStatus('logout'),
                  '204',
                  reason: 'токен отозван на сервере',
                );
                // данные стёрты на телефоне: перезапуск ведёт на ввод кода активации, а не на приветствие
                await e.restartApp(startApp);
                await e.pumpUntil(find.text(codeTitle), seconds: 20);
                expect(e.lockScreen, findsNothing);
              },
            ),
            Scenario(
              'E11 «Забыли код?» без связи с сервером: данные на телефоне всё равно стёрты',
              login: true,
              () async {
                await e.restartApp(startApp);
                await e.pumpUntil(e.lockKeyboard, seconds: 40);
                await e.stopServer('E11');
                await e.openForgotDialog();
                await e.confirmForgotDialog();
                expect(
                  find.text(noticeText(AuthNotice.signedOutTokenNotWiped)),
                  findsNothing,
                  reason: 'без сети отзыв не удался, но стирание выполнено без пояснения об ошибке',
                );
                await e.startServer('E11');
                await e.restartApp(startApp);
                await e.pumpUntil(find.text(codeTitle), seconds: 20);
                expect(
                  e.lockScreen,
                  findsNothing,
                  reason: 'после «Забыли код?» приветствия с кодом нет',
                );
              },
            ),
            Scenario('E12 приложение закрыто посреди создания кода: после запуска сразу «Придумайте код», новый код активации не нужен', () async {
              await e.submitCode(await e.newCode('c4'));
              await e.awaitCreatePin();
              final activations = await e.requestCount('activate');
              await e.restartApp(startApp);
              await e.pumpUntilAny([
                find.text(pinCreateTitle),
                find.text(codeTitle),
              ], seconds: 30);
              expect(
                find.text(pinCreateTitle),
                findsOneWidget,
                reason: 'токен есть, кода нет: создание кода, а не ввод потраченного кода активации',
              );
              expect(find.text(codeTitle), findsNothing);
              await e.shot('2a_errors_resume_create_pin');
              await e.createPin(demoPin);
              await e.answerFaceIdOffer(enable: false);
              await e.finishFirstGreeting();
              await e.pumpUntilCard();
              expect(
                card,
                findsOneWidget,
                reason: 'после создания кода «Обзор» открыт',
              );
              expect(
                await e.requestCount('activate'),
                activations,
                reason: 'код активации повторно не отправлялся',
              );
            }),
            Scenario(
              'E13 чат: связь оборвалась посреди переписки, прежний ответ на месте, «Повторить» отправляет тот же вопрос',
              login: true,
              () async {
                // Данные демо-клиента устарели (плашка и «Данные на …» в каждом ответе), ответы выше экрана, лента ленивая: ничего здесь
                // не ищется по тексту на экране, реплики считаются по состоянию ChatCubit и находятся по ключу `chat-message-<id>`.
                await e.openChatTab();
                await e.chatTapChip(chatChipBalance);
                expect(
                  e.chatHeadlineCount(),
                  1,
                  reason:
                      'E13: первый ответ получен; переписка: ${e.chatTranscript()}',
                );
                await e.chatLastHeadline(where: 'E13: первый ответ');
                await e.stopServer('E13');
                final before = await e.chatAsk(chatTypedReceivables);
                expect(before, 1);
                await e.expectChatError(
                  ChatFailure.network,
                  where: 'E13: под вопросом ошибка сети и «Повторить»',
                );
                expect(
                  e.chatHeadlineCount(),
                  1,
                  reason:
                      'E13: прежний ответ остался в переписке; переписка: ${e.chatTranscript()}',
                );
                await e.shot('2b_errors_chat_offline');
                await e.startServer('E13');
                await e.chatTapRetry(where: 'E13: «Повторить»');
                await e.waitChatHeadlines(2);
                e.expectChatNoError(where: 'E13: после удачного повтора');
                expect(
                  await e.lastStatus('chat'),
                  '200',
                  reason: 'повтор дошёл до сервера',
                );
                await e.expectChatQuestionShown(
                  chatTypedReceivables,
                  where: 'E13: повтор не дублирует вопрос',
                );
              },
            ),
            Scenario(
              'E14 чат: токен отозван (401) — «Сессия закончилась», экран кода, после нового входа чат пуст',
              login: true,
              () async {
                await e.openChatTab();
                await e.host.call('revoke_app_tokens');
                await e.chatAsk(chatTypedBalance, wait: false);
                await e.pumpUntil(
                  find.text(noticeText(AuthNotice.sessionExpired)),
                );
                expect(
                  find.text(codeTitle),
                  findsOneWidget,
                  reason: 'экран кода',
                );
                expect(
                  e.chatScreen,
                  findsNothing,
                  reason: 'чата на экране кода нет',
                );
                await e.shot('2c_errors_chat_session_expired');
                await e.login(await e.newCode('c5'));
                await e.openChatTab();
                await e.expectChatEmpty(where: 'E14: после нового входа');
              },
            ),
            Scenario(
              'E15 чат: подписка закончилась (403) — «Оплата истекла», после оплаты чат пуст',
              login: true,
              () async {
                final check = find.widgetWithText(
                  FilledButton,
                  checkPaymentLabel,
                );
                try {
                  await e.openChatTab();
                  await e.host.call('expire_demo_subscription');
                  await e.chatAsk(chatTypedBalance, wait: false);
                  await e.pumpUntil(find.text(expiredTitle));
                  expect(
                    await e.lastStatus('chat'),
                    '403',
                    reason: 'чат закрыт ответом 403',
                  );
                  expect(
                    e.chatScreen,
                    findsNothing,
                    reason: 'чата на экране оплаты нет',
                  );
                  expect(
                    find.byKey(const Key('nav-ИИ')),
                    findsNothing,
                    reason: 'панели нет',
                  );
                  await e.shot('2d_errors_chat_subscription_expired');
                  await e.host.call('restore_demo_subscription');
                  await tester.tap(check);
                  await e.pumpUntil(card);
                  await e.openChatTab();
                  await e.expectChatEmpty(where: 'E15: после оплаты');
                } finally {
                  try {
                    await e.host.call('restore_demo_subscription');
                  } on Object {
                    // не удалось вернуть: подписку вернёт очистка запускателя
                  }
                }
              },
            ),
            Scenario(
              'E16 чат: лимит 60 вопросов в час (429) — сообщение без «Повторить», после сброса лимита вопрос проходит',
              login: true,
              () async {
                await e.openChatTab();
                await e.host.call('exhaust_chat_quota', timeoutSeconds: 200);
                await e.chatAsk(chatTypedBalance);
                // сообщение о лимите в пузыре ошибки (по ключу реплики), «Повторить» при исчерпанной квоте нет
                await e.expectChatError(
                  ChatFailure.rateLimited,
                  where: 'E16: под вопросом сообщение о лимите',
                );
                expect(await e.lastStatus('chat'), '429');
                await e.shot('2e_errors_chat_rate_limited');
                await e.host.call('restart_server', timeoutSeconds: 60);
                await e.chatAsk(chatTypedReceivables);
                expect(
                  e.chatHeadlineCount(),
                  1,
                  reason:
                      'E16: после сброса лимита ответ пришёл; переписка: ${e.chatTranscript()}',
                );
                await e.chatLastHeadline(
                  where: 'E16: ответ после сброса лимита',
                );
                expect(await e.lastStatus('chat'), '200');
              },
            ),
            Scenario(
              'E17 долги: 403 при обновлении карточки и возврат после оплаты',
              login: true,
              () async {
                final debts = DebtsReader(e);
                final check = find.widgetWithText(
                  FilledButton,
                  checkPaymentLabel,
                );
                try {
                  await debts.openMore();
                  await debts.show(debts.key('debts-filters'));
                  await debts.tap(debts.rows.first);
                  await debts.waitCard();
                  expect(await e.lastStatus('debt_card'), '200');
                  await e.host.call('expire_demo_subscription');
                  await e.pullToRefresh();
                  await e.pumpUntil(find.text(expiredTitle));
                  await e.settle();
                  expect(await e.lastStatus('debt_card'), '403');
                  expect(find.byType(AppNavBar), findsNothing);
                  expect(debts.key('card-amount'), findsNothing);
                  expect(debts.key('card-documents'), findsNothing);
                  expect(debts.key('debts-summary'), findsNothing);
                  await e.shot('2f_errors_debt_card_subscription_expired');

                  await e.host.call('restore_demo_subscription');
                  await tester.tap(check);
                  await e.pumpUntilCard();
                  await debts.openMore();
                  await debts.show(debts.key('debts-filters'));
                  await debts.tap(debts.rows.first);
                  await debts.waitCard();
                  expect(await e.lastStatus('debt_card'), '200');
                  expect(find.text(expiredTitle), findsNothing);
                  await debts.back();
                  await debts.waitList();
                  await debts.back(route: '/more');
                } finally {
                  await e.host.call('restore_demo_subscription');
                }
              },
            ),
          ],
        );
      },
    );
  }, timeout: const Timeout(Duration(minutes: 30)));
}
