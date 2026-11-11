// Слой 2: сценарии ошибок против живого бэкенда. Сервер останавливают и запускают, токены приложения отзывают,
// лимиты вызывают реально (запускатель выполняет команды из белого списка, см. support/e2e_support.dart).
import 'package:app/features/auth/bloc/auth_state.dart' show AuthNotice;
import 'package:app/features/auth/ui/auth_messages.dart' show noticeText;
import 'package:app/features/overview/bloc/overview_state.dart'
    show SectionFailure;
import 'package:app/features/overview/ui/overview_messages.dart';
import 'package:app/features/subscription/ui/subscription_messages.dart'
    show checkPaymentLabel, expiredTitle, notConfirmedText;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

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
          ],
        );
      },
    );
  }, timeout: const Timeout(Duration(minutes: 14)));
}
