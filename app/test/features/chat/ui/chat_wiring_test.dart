import 'package:app/app/shell.dart' show AppNavBar;
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/chat/bloc/chat_cubit.dart';
import 'package:app/features/chat/bloc/chat_state.dart';
import 'package:app/features/chat/ui/chat_screen.dart';
import 'package:flutter/widgets.dart' show Key;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/auth_fixture.dart';
import '../../../support/chat_fixture.dart';
import '../../../support/pin_ui.dart';
import '../../../support/roboto.dart';

// ChatCubit в ветке вкладки «ИИ»: создаётся при первом открытии вкладки, живёт, пока открыта оболочка, закрывается при любом
// уходе из неё (блокировка, выход, 401, «Забыли код?»), после чего чат пуст.

ChatCubit cubitOf(WidgetTester tester) =>
    tester.element(find.byType(ChatScreen)).read<ChatCubit>();

void main() {
  setUpAll(loadRoboto);

  testWidgets('без чата в приложении вкладка «ИИ» пуста и без Cubit', (
    tester,
  ) async {
    await pumpShell(tester);
    await openTab(tester, 'ИИ');
    expect(find.byType(ChatScreen), findsNothing);
    expect(find.byKey(const Key('chat-disabled')), findsOneWidget);
  });

  testWidgets(
    'Cubit создаётся при первом открытии вкладки и запросов сам не шлёт',
    (tester) async {
      final chat = ChatFixture();
      await pumpShell(tester, chat: chat);
      await tester.pumpAndSettle();
      expect(chat.asked, isEmpty);
      await openTab(tester, 'ИИ');
      final c = cubitOf(tester);
      expect(c.state.messages, isEmpty);
      expect(c.state.sending, isFalse);
      expect(
        chat.asked,
        isEmpty,
        reason: 'открытие вкладки запросов не создаёт',
      );
    },
  );

  testWidgets('переписка и черновик переживают смену вкладки', (tester) async {
    final chat = ChatFixture();
    await pumpShell(tester, chat: chat);
    await openTab(tester, 'ИИ');
    final first = cubitOf(tester);
    first.sendQuestion('Сколько на счетах?');
    await tester.pumpAndSettle();
    first.setDraft('недописанное');
    await openTab(tester, 'Сроки');
    await openTab(tester, 'ИИ');
    final again = cubitOf(tester);
    expect(identical(again, first), isTrue, reason: 'тот же Cubit, а не новый');
    expect(again.state.messages, hasLength(2));
    expect(again.state.draft, 'недописанное');
    expect(chat.asked, [
      'Сколько на счетах?',
    ], reason: 'возврат на вкладку запроса не создаёт');
  });

  testWidgets(
    'блокировка: Cubit закрыт, после разблокировки чат пуст и черновика нет',
    (tester) async {
      final f = AuthFixture();
      final chat = ChatFixture();
      final h = await pumpShell(tester, authFixture: f, chat: chat);
      await openTab(tester, 'ИИ');
      final old = cubitOf(tester);
      old.sendQuestion('Сколько на счетах?');
      await tester.pumpAndSettle();
      old.setDraft('черновик');
      expect(old.state.messages, isNotEmpty);

      h.auth.onAppPaused();
      f.now = f.now.add(const Duration(minutes: 6));
      f.faceIdReturns([UnlockResult.cancelled, UnlockResult.success]);
      await h.auth.onAppResumed();
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsNothing);
      expect(old.isClosed, isTrue, reason: 'ушли из оболочки — Cubit закрыт');

      await tester.tap(faceIdKey);
      await tester.pumpAndSettle();
      await openTab(tester, 'ИИ');
      final fresh = cubitOf(tester);
      expect(identical(fresh, old), isFalse);
      expect(fresh.isClosed, isFalse);
      expect(fresh.state.messages, isEmpty);
      expect(fresh.state.draft, '');
      expect(fresh.state.sending, isFalse);
    },
  );

  testWidgets(
    'блокировка с вкладки «ИИ»: после Face ID открыт «Обзор» (не «ИИ»), чат пуст',
    (tester) async {
      final f = AuthFixture();
      final h = await pumpShell(tester, authFixture: f, chat: ChatFixture());
      await openTab(tester, 'ИИ');
      final old = cubitOf(tester);
      old.sendQuestion('Сколько на счетах?');
      await tester.pumpAndSettle();
      h.auth.onAppPaused();
      f.now = f.now.add(const Duration(minutes: 6));
      f.faceIdReturns([UnlockResult.cancelled, UnlockResult.success]);
      await h.auth.onAppResumed();
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsNothing);
      await tester.tap(faceIdKey);
      await tester.pumpAndSettle();
      expect(
        find.text('Главное сегодня'),
        findsOneWidget,
        reason: 'слой 3 (N7) ждёт карточку «Обзора» сразу после Face ID',
      );
      expect(find.byType(ChatScreen), findsNothing);
      await openTab(tester, 'ИИ');
      expect(cubitOf(tester).state.messages, isEmpty);
    },
  );

  testWidgets(
    'подписка закончилась и возобновилась: Cubit закрыт, после «Проверить оплату» чат пуст',
    (tester) async {
      final h = await pumpShell(tester, chat: ChatFixture());
      await openTab(tester, 'ИИ');
      final old = cubitOf(tester);
      old.sendQuestion('Сколько на счетах?');
      await tester.pumpAndSettle();
      h.auth.subscriptionInactive();
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsNothing);
      expect(
        find.byType(AppNavBar),
        findsNothing,
        reason: 'экран «Оплата истекла»',
      );
      expect(old.isClosed, isTrue);
      await h.auth.checkPayment();
      await tester.pumpAndSettle();
      expect(find.text('Главное сегодня'), findsOneWidget);
      await openTab(tester, 'ИИ');
      final fresh = cubitOf(tester);
      expect(identical(fresh, old), isFalse);
      expect(fresh.state.messages, isEmpty);
    },
  );

  testWidgets('выход: Cubit закрыт', (tester) async {
    final h = await pumpShell(tester, chat: ChatFixture());
    await openTab(tester, 'ИИ');
    final c = cubitOf(tester);
    c.sendQuestion('расходы');
    await tester.pumpAndSettle();
    await h.auth.logout();
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsNothing);
    expect(c.isClosed, isTrue);
  });

  testWidgets('401: Cubit закрыт', (tester) async {
    final h = await pumpShell(tester, chat: ChatFixture());
    await openTab(tester, 'ИИ');
    final c = cubitOf(tester);
    await h.auth.expireSession();
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsNothing);
    expect(c.isClosed, isTrue);
  });

  testWidgets(
    '«Забыли код?»: Cubit закрыт и после блокировки, и после стирания',
    (tester) async {
      final f = AuthFixture();
      final h = await pumpShell(tester, authFixture: f, chat: ChatFixture());
      await openTab(tester, 'ИИ');
      final c = cubitOf(tester);
      h.auth.onAppPaused();
      f.now = f.now.add(const Duration(minutes: 6));
      f.faceIdReturns([UnlockResult.cancelled]);
      await h.auth.onAppResumed();
      await tester.pumpAndSettle();
      expect(c.isClosed, isTrue);
      await h.auth.forgotPin();
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsNothing);
      expect(find.text('Введите код активации'), findsOneWidget);
    },
  );

  testWidgets(
    'закрытие доступа посреди вопроса: экран уходит, Cubit закрыт без ошибки в ленте',
    (tester) async {
      final f = AuthFixture();
      final chat = ChatFixture();
      final h = await pumpShell(tester, authFixture: f, chat: chat);
      await openTab(tester, 'ИИ');
      final c = cubitOf(tester);
      c.sendQuestion('расходы');
      await h.auth.expireSession();
      await tester.pumpAndSettle();
      expect(c.isClosed, isTrue);
      expect(c.state.messages.whereType<ChatError>(), isEmpty);
    },
  );
}
