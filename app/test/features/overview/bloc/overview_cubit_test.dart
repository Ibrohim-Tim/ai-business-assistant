import 'dart:async';
import 'dart:convert';

import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_client.dart';
import 'package:app/features/overview/bloc/overview_cubit.dart';
import 'package:app/features/overview/bloc/overview_state.dart';
import 'package:app/features/overview/data/highlights_models.dart';
import 'package:app/features/overview/data/overview_api.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';

http.Response jsonResponse(int status, Object body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

const insightJson = {
  'status': 'all_clear',
  'variant': 'calm',
  'rule': '',
  'tone': '',
  'main': 'Всё стабильно: ничего тревожного не найдено.',
  'source': 'template',
  'notes': <String>[],
  'others': <String>[],
  'as_of': '2026-09-29',
};

final insightJson2 = {
  ...insightJson,
  'status': 'inconclusive',
  'variant': 'info',
  'main': 'Из проверенного ничего тревожного не найдено. Не проверялось: запас хода.',
};

const balanceJson = {
  'as_of': '2026-09-29',
  'balance_kopecks': 150012345,
  'change_30d_kopecks': null,
  'history': <Object>[],
};

final balanceJson2 = {...balanceJson, 'balance_kopecks': 99900};

/// Ответ плиток без плиток (меньше двух плиток сервер отдаёт как пустой список) и с двумя плитками.
const highlightsEmptyJson = {'tiles': <Object>[], 'as_of': null};
const highlightsJson = {
  'tiles': [
    {
      'id': 'balance',
      'value': '1 500 123 ₽',
      'caption': 'на счёте',
      'tone': 'neutral',
      'target': 'balance',
    },
    {
      'id': 'next_deadline',
      'value': '12 дней',
      'caption': 'до ближайшего платежа',
      'tone': 'attention',
      'target': 'deadlines',
    },
  ],
  'as_of': '2026-09-29',
};
final highlightsJson2 = {
  'tiles': [
    {
      'id': 'balance',
      'value': '99 900 ₽',
      'caption': 'на счёте',
      'tone': 'neutral',
      'target': 'balance',
    },
    {
      'id': 'profit_month',
      'value': '10 000 ₽',
      'caption': 'прибыль за месяц',
      'tone': 'neutral',
      'target': 'profit',
    },
  ],
  'as_of': '2026-09-29',
};

final insightCard = InsightCard.fromJson(Map.of(insightJson));
final insightCard2 = InsightCard.fromJson(Map.of(insightJson2));
final balance = BalanceSummary.fromJson(Map.of(balanceJson));
final balance2 = BalanceSummary.fromJson(Map.of(balanceJson2));
final noTiles = Highlights.fromJson(Map.of(highlightsEmptyJson));
final tiles = Highlights.fromJson(Map.of(highlightsJson));
final tiles2 = Highlights.fromJson(Map.of(highlightsJson2));

/// Сервер на MockClient: ответы по маршрутам задаются функциями; счётчики запросов и сбросов сессии.
class Backend {
  Backend({Duration requestTimeout = const Duration(seconds: 5)}) {
    api = OverviewApi(
      ApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:8080'),
        httpClient: MockClient((request) async {
          switch (request.url.path) {
            case dailyInsightPath:
              insightCalls++;
              return insight();
            case balancePath:
              balanceCalls++;
              return balanceReply();
            case highlightsPath:
              highlightsCalls++;
              return highlightsReply();
          }
          throw StateError('неожиданный маршрут ${request.url.path}');
        }),
        readToken: () => 'session-token',
        onUnauthorized: () => unauthorized++,
        requestTimeout: requestTimeout,
      ),
    );
  }

  Future<http.Response> Function() insight = () async =>
      jsonResponse(200, insightJson);
  Future<http.Response> Function() balanceReply = () async =>
      jsonResponse(200, balanceJson);
  Future<http.Response> Function() highlightsReply = () async =>
      jsonResponse(200, highlightsEmptyJson);

  int insightCalls = 0;
  int balanceCalls = 0;
  int highlightsCalls = 0;
  int unauthorized = 0;
  late final OverviewApi api;

  /// Ответы вручную: тест сам решает, когда и каким ответом закончить запрос.
  late final Completer<http.Response> insightGate;
  late final Completer<http.Response> balanceGate;
  void manual() {
    insightGate = Completer<http.Response>();
    balanceGate = Completer<http.Response>();
    insight = () => insightGate.future;
    balanceReply = () => balanceGate.future;
  }
}

Section<InsightCard> insightData(InsightCard c, {bool loading = false}) =>
    Section(data: c, loading: loading);
Section<BalanceSummary> balanceData(BalanceSummary b, {bool loading = false}) =>
    Section(data: b, loading: loading);
Section<Highlights> highlightsData(Highlights h, {bool loading = false}) =>
    Section(data: h, loading: loading);

class MockOverviewApi extends Mock implements OverviewApi {}

void main() {
  group('Section и OverviewState', () {
    test('переходы секции', () {
      const failed = Section<int>(data: 1, failure: SectionFailure.server);
      expect(failed.started(), const Section<int>(data: 1, loading: true));
      expect(failed.loaded(2), const Section<int>(data: 2));
      expect(
        const Section<int>(data: 1).failed(SectionFailure.network),
        const Section<int>(data: 1, failure: SectionFailure.network),
      );
      expect(
        const Section<int>(data: 1, loading: true).stopped(),
        const Section<int>(data: 1),
      );
    });

    test('isIdle: нет данных, нет ошибки и ничего не грузится', () {
      expect(const Section<int>().isIdle, isTrue);
      expect(const Section<int>.loading().isIdle, isFalse);
      expect(const Section<int>(data: 1).isIdle, isFalse);
      expect(
        const Section<int>(failure: SectionFailure.server).isIdle,
        isFalse,
      );
    });

    test('isLoading: грузится любая из секций', () {
      Section<InsightCard> i(bool l) => Section(loading: l);
      Section<BalanceSummary> b(bool l) => Section(loading: l);
      expect(
        OverviewState(insight: i(false), balance: b(false)).isLoading,
        isFalse,
      );
      expect(
        OverviewState(insight: i(true), balance: b(false)).isLoading,
        isTrue,
      );
      expect(
        OverviewState(insight: i(false), balance: b(true)).isLoading,
        isTrue,
      );
      expect(
        OverviewState(
          insight: i(false),
          balance: b(false),
          highlights: const Section<Highlights>.loading(),
        ).isLoading,
        isTrue,
        reason: 'плитки тоже часть первой загрузки',
      );
    });
  });

  group('начальное состояние', () {
    test(
      'все три секции грузятся, данных и ошибок нет, запросов до load() нет',
      () {
        final b = Backend();
        final cubit = OverviewCubit(api: b.api);
        expect(cubit.state.insight, const Section<InsightCard>.loading());
        expect(cubit.state.balance, const Section<BalanceSummary>.loading());
        expect(cubit.state.highlights, const Section<Highlights>.loading());
        expect(b.insightCalls + b.balanceCalls + b.highlightsCalls, 0);
        cubit.close();
      },
    );
  });

  group('load', () {
    blocTest<OverviewCubit, OverviewState>(
      'обе секции приходят по мере готовности: сначала карточка, потом баланс',
      build: () {
        final b = Backend()..manual();
        _current = b;
        return OverviewCubit(api: b.api);
      },
      act: (cubit) async {
        final done = cubit.load();
        await pumpEventQueue();
        _current.insightGate.complete(jsonResponse(200, insightJson));
        await pumpEventQueue();
        _current.balanceGate.complete(jsonResponse(200, balanceJson));
        await done;
      },
      expect: () => [
        OverviewState(
          insight: const Section<InsightCard>.loading(),
          balance: const Section<BalanceSummary>.loading(),
          highlights: highlightsData(noTiles),
        ),
        OverviewState(
          insight: insightData(insightCard),
          balance: const Section<BalanceSummary>.loading(),
          highlights: highlightsData(noTiles),
        ),
        OverviewState(
          insight: insightData(insightCard),
          balance: balanceData(balance),
          highlights: highlightsData(noTiles),
        ),
      ],
      verify: (_) {
        expect(_current.insightCalls, 1);
        expect(_current.balanceCalls, 1);
        expect(_current.highlightsCalls, 1);
      },
    );

    blocTest<OverviewCubit, OverviewState>(
      'порядок обратный: баланс раньше карточки — секции не ждут друг друга',
      build: () {
        final b = Backend()..manual();
        _current = b;
        return OverviewCubit(api: b.api);
      },
      act: (cubit) async {
        final done = cubit.load();
        await pumpEventQueue();
        _current.balanceGate.complete(jsonResponse(200, balanceJson));
        await pumpEventQueue();
        expect(cubit.state.balance.data, balance);
        expect(cubit.state.insight.loading, isTrue);
        _current.insightGate.complete(jsonResponse(200, insightJson));
        await done;
      },
      expect: () => [
        OverviewState(
          insight: const Section<InsightCard>.loading(),
          balance: const Section<BalanceSummary>.loading(),
          highlights: highlightsData(noTiles),
        ),
        OverviewState(
          insight: const Section<InsightCard>.loading(),
          balance: balanceData(balance),
          highlights: highlightsData(noTiles),
        ),
        OverviewState(
          insight: insightData(insightCard),
          balance: balanceData(balance),
          highlights: highlightsData(noTiles),
        ),
      ],
    );

    test(
      'пока цикл идёт, повторный load не создаёт запросов и ждёт тот же цикл',
      () async {
        final b = Backend()..manual();
        final cubit = OverviewCubit(api: b.api);

        final first = cubit.load();
        await pumpEventQueue();
        final second = cubit.load();
        final third = cubit.refresh();
        await pumpEventQueue();
        expect(b.insightCalls, 1);
        expect(b.balanceCalls, 1);
        expect(b.highlightsCalls, 1);

        b.insightGate.complete(jsonResponse(200, insightJson));
        b.balanceGate.complete(jsonResponse(200, balanceJson));
        await Future.wait([first, second, third]);

        expect(b.insightCalls, 1);
        expect(b.balanceCalls, 1);
        expect(
          b.highlightsCalls,
          1,
          reason: 'плитки в том же цикле, не отдельным',
        );
        expect(cubit.state.isLoading, isFalse);
        await cubit.close();
      },
    );

    test('после окончания цикла новый load снова ходит на сервер', () async {
      final b = Backend();
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      await cubit.load();
      expect(b.insightCalls, 2);
      expect(b.balanceCalls, 2);
      expect(b.highlightsCalls, 2);
      await cubit.close();
    });

    test('цикл, в котором оба запроса упали, не блокирует следующий', () async {
      final b = Backend()
        ..insight = (() async => jsonResponse(500, {'error': 'internal_error'}))
        ..balanceReply = (() async =>
            jsonResponse(500, {'error': 'internal_error'}));
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.isLoading, isFalse);
      await cubit.load();
      expect(b.insightCalls, 2);
      await cubit.close();
    });
  });

  group('секции независимы', () {
    test('карточка упала (500), баланс на месте', () async {
      final b = Backend()
        ..insight = (() async =>
            jsonResponse(500, {'error': 'internal_error'}));
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();

      expect(cubit.state.insight.failure, SectionFailure.server);
      expect(cubit.state.insight.data, isNull);
      expect(cubit.state.balance.data, balance);
      expect(cubit.state.balance.failure, isNull);
      await cubit.close();
    });

    test('баланс упал (нет связи), карточка на месте', () async {
      final b = Backend()
        ..balanceReply = (() async => throw http.ClientException('обрыв'));
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();

      expect(cubit.state.balance.failure, SectionFailure.network);
      expect(cubit.state.insight.data, insightCard);
      expect(cubit.state.insight.failure, isNull);
      await cubit.close();
    });

    test('обе упали — разными причинами', () async {
      final b = Backend()
        ..insight = (() async => jsonResponse(429, {'error': 'rate_limited'}))
        ..balanceReply = (() async =>
            jsonResponse(500, {'error': 'internal_error'}));
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();

      expect(cubit.state.insight.failure, SectionFailure.rateLimited);
      expect(cubit.state.balance.failure, SectionFailure.server);
      await cubit.close();
    });
  });

  group('причины ошибок', () {
    Future<OverviewState> run(Backend b) async {
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      final state = cubit.state;
      await cubit.close();
      return state;
    }

    test('нет связи → network', () async {
      final b = Backend()
        ..insight = (() async => throw http.ClientException('нет сети'));
      expect((await run(b)).insight.failure, SectionFailure.network);
    });

    test('сервер не ответил вовремя → timeout', () async {
      final b = Backend(requestTimeout: const Duration(milliseconds: 50))
        ..insight = (() => Completer<http.Response>().future);
      final state = await run(b);
      expect(state.insight.failure, SectionFailure.timeout);
      expect(state.balance.data, balance);
    });

    test('5xx, прочие 4xx и перенаправление → server', () async {
      for (final status in [500, 502, 503, 400, 404, 413, 302]) {
        final b = Backend()..insight = (() async => http.Response('', status));
        expect(
          (await run(b)).insight.failure,
          SectionFailure.server,
          reason: '$status',
        );
      }
    });

    test(
      '200 с повреждённым телом → badResponse (карточка и баланс)',
      () async {
        final b = Backend()
          ..insight = (() async => jsonResponse(200, {'status': 'flag'}))
          ..balanceReply = (() async => http.Response('<html>', 200));
        final state = await run(b);
        expect(state.insight.failure, SectionFailure.badResponse);
        expect(state.balance.failure, SectionFailure.badResponse);
      },
    );

    test('непредвиденное исключение → unexpected, цикл не зависает', () async {
      final api = MockOverviewApi();
      when(api.dailyInsight).thenThrow(StateError('сбой'));
      when(api.balance).thenAnswer((_) async => balance);
      final cubit = OverviewCubit(api: api);
      await cubit.load();
      expect(cubit.state.insight.failure, SectionFailure.unexpected);
      expect(cubit.state.balance.data, balance);
      expect(cubit.state.isLoading, isFalse);
      await cubit.close();
    });
  });

  group('429: только у карточки', () {
    test('карточка: rateLimited', () async {
      final b = Backend()
        ..insight = (() async => jsonResponse(429, {'error': 'rate_limited'}));
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.insight.failure, SectionFailure.rateLimited);
      await cubit.close();
    });

    test(
      'баланс: «слишком много запросов» не бывает, это обычный отказ сервера',
      () async {
        final b = Backend()
          ..balanceReply = (() async =>
              jsonResponse(429, {'error': 'rate_limited'}));
        final cubit = OverviewCubit(api: b.api);
        await cubit.load();
        expect(cubit.state.balance.failure, SectionFailure.server);
        expect(cubit.state.balance.failure, isNot(SectionFailure.rateLimited));
        expect(cubit.state.insight.data, insightCard);
        await cubit.close();
      },
    );
  });

  group('401: состояния не рисует', () {
    test('оба запроса вернули 401: секции пусты и не грузятся, ошибок нет, сессия сброшена один раз', () async {
      final b = Backend()
        ..insight = (() async => jsonResponse(401, {'error': 'unauthorized'}))
        ..balanceReply = (() async =>
            jsonResponse(401, {'error': 'unauthorized'}));
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();

      expect(cubit.state.insight.isIdle, isTrue);
      expect(cubit.state.balance.isIdle, isTrue);
      expect(cubit.state.insight.failure, isNull);
      expect(cubit.state.balance.failure, isNull);
      expect(b.unauthorized, 1);
      await cubit.close();
    });

    test('401 у одной секции: вторая всё равно показывается', () async {
      final b = Backend()
        ..insight = (() async => jsonResponse(401, {'error': 'unauthorized'}));
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.insight.isIdle, isTrue);
      expect(cubit.state.balance.data, balance);
      await cubit.close();
    });

    test(
      '401 при обновлении не стирает уже показанные данные и не рисует ошибку',
      () async {
        final b = Backend();
        final cubit = OverviewCubit(api: b.api);
        await cubit.load();

        b.insight = () async => jsonResponse(401, {'error': 'unauthorized'});
        b.balanceReply = () async =>
            jsonResponse(401, {'error': 'unauthorized'});
        await cubit.refresh();

        expect(cubit.state.insight.data, insightCard);
        expect(cubit.state.balance.data, balance);
        expect(cubit.state.insight.failure, isNull);
        expect(cubit.state.balance.failure, isNull);
        expect(cubit.state.isLoading, isFalse);
        await cubit.close();
      },
    );
  });

  group('refresh', () {
    test('старые данные остаются на экране, пока идёт обновление', () async {
      final b = Backend();
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();

      b.manual();
      final done = cubit.refresh();
      await pumpEventQueue();
      expect(cubit.state.insight, insightData(insightCard, loading: true));
      expect(cubit.state.balance, balanceData(balance, loading: true));

      b.insightGate.complete(jsonResponse(200, insightJson2));
      b.balanceGate.complete(jsonResponse(200, balanceJson2));
      await done;
      expect(cubit.state.insight, insightData(insightCard2));
      expect(cubit.state.balance, balanceData(balance2));
      await cubit.close();
    });

    test('refresh, где изменился только others, даёт новую карточку', () async {
      final b = Backend();
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.insight.data!.others, isEmpty);

      b.insight = () async => jsonResponse(200, {
        ...insightJson,
        'others': ['Новый флаг.'],
      });
      await cubit.refresh();
      expect(cubit.state.insight.data!.others, ['Новый флаг.']);
      expect(cubit.state.insight.data, isNot(insightCard));
      await cubit.close();
    });

    test('обновление не удалось: данные остаются, причина запомнена; следующее удачное её снимает', () async {
      final b = Backend();
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();

      b.insight = () async => jsonResponse(500, {'error': 'internal_error'});
      b.balanceReply = () async => throw http.ClientException('нет сети');
      await cubit.refresh();
      expect(
        cubit.state.insight,
        Section<InsightCard>(data: insightCard, failure: SectionFailure.server),
      );
      expect(
        cubit.state.balance,
        Section<BalanceSummary>(data: balance, failure: SectionFailure.network),
      );

      b.insight = () async => jsonResponse(200, insightJson2);
      b.balanceReply = () async => jsonResponse(200, balanceJson2);
      await cubit.refresh();
      expect(cubit.state.insight, insightData(insightCard2));
      expect(cubit.state.balance, balanceData(balance2));
      await cubit.close();
    });

    test('после ошибки первой загрузки «Повторить» (load) переводит секцию в загрузку и очищает ошибку', () async {
      final b = Backend()
        ..insight = (() async =>
            jsonResponse(500, {'error': 'internal_error'}));
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.insight.failure, SectionFailure.server);

      b.manual();
      final done = cubit.load();
      await pumpEventQueue();
      expect(cubit.state.insight, const Section<InsightCard>.loading());

      b.insightGate.complete(jsonResponse(200, insightJson));
      b.balanceGate.complete(jsonResponse(200, balanceJson));
      await done;
      expect(cubit.state.insight, insightData(insightCard));
      await cubit.close();
    });
  });

  group('плитки карточки компании: третья независимая секция', () {
    test('загрузка: плитки приходят вместе с остальными', () async {
      final b = Backend()
        ..highlightsReply = () async => jsonResponse(200, highlightsJson);
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.highlights, highlightsData(tiles));
      expect(cubit.state.highlights.data!.visibleTiles, hasLength(2));
      expect(cubit.state.insight.data, insightCard);
      expect(cubit.state.balance.data, balance);
      await cubit.close();
    });

    test('сбой плиток (500) не трогает карточку и баланс', () async {
      final b = Backend()
        ..highlightsReply = (() async =>
            jsonResponse(500, {'error': 'internal_error'}));
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.highlights.failure, SectionFailure.server);
      expect(cubit.state.highlights.data, isNull);
      expect(cubit.state.insight, insightData(insightCard));
      expect(cubit.state.balance, balanceData(balance));
      expect(
        cubit.state.isLoading,
        isFalse,
        reason: 'ошибка тоже конец загрузки',
      );
      await cubit.close();
    });

    test('и наоборот: карточка и баланс упали, плитки на месте', () async {
      final b = Backend()
        ..highlightsReply = (() async => jsonResponse(200, highlightsJson))
        ..insight = (() async => jsonResponse(500, {'error': 'internal_error'}))
        ..balanceReply = (() async => throw http.ClientException('обрыв'));
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.insight.failure, SectionFailure.server);
      expect(cubit.state.balance.failure, SectionFailure.network);
      expect(cubit.state.highlights, highlightsData(tiles));
      await cubit.close();
    });

    test('429 у плиток — обычный отказ сервера, квоты у них нет', () async {
      final b = Backend()
        ..highlightsReply = (() async =>
            jsonResponse(429, {'error': 'rate_limited'}));
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.highlights.failure, SectionFailure.server);
      await cubit.close();
    });

    test('нет связи и таймаут → network и timeout', () async {
      var b = Backend()
        ..highlightsReply = (() async => throw http.ClientException('обрыв'));
      var cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.highlights.failure, SectionFailure.network);
      await cubit.close();
      b = Backend(requestTimeout: const Duration(milliseconds: 50))
        ..highlightsReply = (() => Completer<http.Response>().future);
      cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.highlights.failure, SectionFailure.timeout);
      expect(cubit.state.insight.data, insightCard);
      await cubit.close();
    });

    test(
      '200 не JSON или без списка tiles → badResponse, остальные секции целы',
      () async {
        for (final reply in <Future<http.Response> Function()>[
          () async => http.Response('<html>', 200),
          () async => jsonResponse(200, {'as_of': '2026-09-29'}),
          () async => jsonResponse(200, {'tiles': 'нет'}),
        ]) {
          final b = Backend()..highlightsReply = reply;
          final cubit = OverviewCubit(api: b.api);
          await cubit.load();
          expect(cubit.state.highlights.failure, SectionFailure.badResponse);
          expect(cubit.state.insight.data, insightCard);
          expect(cubit.state.balance.data, balance);
          await cubit.close();
        }
      },
    );

    test('401 у плиток: секция не грузится, ошибки нет, сессия сброшена один раз, остальные показываются', () async {
      final b = Backend()
        ..highlightsReply = (() async =>
            jsonResponse(401, {'error': 'unauthorized'}));
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.highlights.isIdle, isTrue);
      expect(cubit.state.highlights.failure, isNull);
      expect(b.unauthorized, 1);
      expect(cubit.state.insight.data, insightCard);
      expect(cubit.state.balance.data, balance);
      expect(cubit.state.isLoading, isFalse);
      await cubit.close();
    });

    test('403 subscription_inactive и 503 subscription_unavailable: состояния не рисуют', () async {
      for (final reply in <Future<http.Response> Function()>[
        () async => jsonResponse(403, {'error': 'subscription_inactive'}),
        () async => jsonResponse(503, {'error': 'subscription_unavailable'}),
      ]) {
        final b = Backend()..highlightsReply = reply;
        final cubit = OverviewCubit(api: b.api);
        await cubit.load();
        expect(cubit.state.highlights.isIdle, isTrue);
        expect(cubit.state.highlights.failure, isNull);
        await cubit.close();
      }
    });

    test('401 при обновлении не стирает показанные плитки', () async {
      final b = Backend()
        ..highlightsReply = () async => jsonResponse(200, highlightsJson);
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      b.highlightsReply = () async =>
          jsonResponse(401, {'error': 'unauthorized'});
      await cubit.refresh();
      expect(cubit.state.highlights, highlightsData(tiles));
      await cubit.close();
    });

    test(
      'refresh: старые плитки остаются, пока идёт обновление; затем новые',
      () async {
        final b = Backend()
          ..highlightsReply = () async => jsonResponse(200, highlightsJson);
        final cubit = OverviewCubit(api: b.api);
        await cubit.load();
        final gate = Completer<http.Response>();
        b.highlightsReply = () => gate.future;
        final done = cubit.refresh();
        await pumpEventQueue();
        expect(cubit.state.highlights, highlightsData(tiles, loading: true));
        gate.complete(jsonResponse(200, highlightsJson2));
        await done;
        expect(cubit.state.highlights, highlightsData(tiles2));
        expect(b.highlightsCalls, 2);
        await cubit.close();
      },
    );

    test('refreshHighlights (смена магазина): грузятся только плитки, старые видны до ответа', () async {
      final b = Backend()
        ..highlightsReply = () async => jsonResponse(200, highlightsJson);
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      final before = (b.insightCalls, b.balanceCalls);
      final gate = Completer<http.Response>();
      b.highlightsReply = () => gate.future;
      final done = cubit.refreshHighlights();
      await pumpEventQueue();
      expect(cubit.state.highlights, highlightsData(tiles, loading: true));
      gate.complete(jsonResponse(200, highlightsJson2));
      await done;
      expect(cubit.state.highlights, highlightsData(tiles2));
      expect((b.insightCalls, b.balanceCalls), before);
      expect(b.highlightsCalls, 2);
      await cubit.close();
    });

    test('обновление не удалось: плитки остаются, причина запомнена; удачное её снимает', () async {
      final b = Backend()
        ..highlightsReply = () async => jsonResponse(200, highlightsJson);
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      b.highlightsReply = () async => throw http.ClientException('нет сети');
      await cubit.refresh();
      expect(
        cubit.state.highlights,
        Section<Highlights>(data: tiles, failure: SectionFailure.network),
      );
      b.highlightsReply = () async => jsonResponse(200, highlightsJson2);
      await cubit.refresh();
      expect(cubit.state.highlights, highlightsData(tiles2));
      await cubit.close();
    });

    test('«Повторить» после сбоя первой загрузки: плитки снова грузятся, ошибка очищена', () async {
      final b = Backend()
        ..highlightsReply = (() async =>
            jsonResponse(500, {'error': 'internal_error'}));
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.highlights.failure, SectionFailure.server);
      final gate = Completer<http.Response>();
      b.highlightsReply = () => gate.future;
      final done = cubit.load();
      await pumpEventQueue();
      expect(cubit.state.highlights, const Section<Highlights>.loading());
      gate.complete(jsonResponse(200, highlightsJson));
      await done;
      expect(cubit.state.highlights, highlightsData(tiles));
      await cubit.close();
    });

    test(
      'плитки приходят позже остальных: загрузка идёт, пока их нет',
      () async {
        final b = Backend();
        final gate = Completer<http.Response>();
        b.highlightsReply = () => gate.future;
        final cubit = OverviewCubit(api: b.api);
        final done = cubit.load();
        await pumpEventQueue();
        expect(cubit.state.insight.data, insightCard);
        expect(cubit.state.balance.data, balance);
        expect(
          cubit.state.isLoading,
          isTrue,
          reason: 'приветствие ждёт все три секции',
        );
        gate.complete(jsonResponse(200, highlightsJson));
        await done;
        expect(cubit.state.isLoading, isFalse);
        await cubit.close();
      },
    );

    test('плитки не ждут карточку: карточка ещё грузится, плитки и баланс уже на месте', () async {
      final b = Backend()..manual();
      b.highlightsReply = () async => jsonResponse(200, highlightsJson);
      final cubit = OverviewCubit(api: b.api);
      final done = cubit.load();
      await pumpEventQueue();
      expect(cubit.state.highlights, highlightsData(tiles));
      expect(
        cubit.state.insight.loading,
        isTrue,
        reason: 'карточка ещё в пути',
      );
      b.insightGate.complete(jsonResponse(200, insightJson));
      b.balanceGate.complete(jsonResponse(200, balanceJson));
      await done;
      await cubit.close();
    });

    test(
      'непредвиденное исключение в плитках → unexpected, цикл не зависает',
      () async {
        final api = MockOverviewApi();
        when(api.dailyInsight).thenAnswer((_) async => insightCard);
        when(api.balance).thenAnswer((_) async => balance);
        when(api.highlights).thenThrow(StateError('сбой'));
        final cubit = OverviewCubit(api: api);
        await cubit.load();
        expect(cubit.state.highlights.failure, SectionFailure.unexpected);
        expect(cubit.state.insight.data, insightCard);
        expect(cubit.state.isLoading, isFalse);
        await cubit.close();
      },
    );
  });

  group('после close', () {
    test(
      'ответы, пришедшие после close, состояний не выпускают и ошибок не дают',
      () async {
        final b = Backend()..manual();
        final highlightsGate = Completer<http.Response>();
        b.highlightsReply = () => highlightsGate.future;
        final cubit = OverviewCubit(api: b.api);
        final emitted = <OverviewState>[];
        final sub = cubit.stream.listen(emitted.add);

        final done = cubit.load();
        await pumpEventQueue();
        await cubit.close();

        b.insightGate.complete(jsonResponse(200, insightJson));
        b.balanceGate.complete(jsonResponse(500, {'error': 'internal_error'}));
        highlightsGate.complete(jsonResponse(200, highlightsJson));
        await done;
        await sub.cancel();

        expect(emitted, isEmpty);
      },
    );

    test(
      'ошибки, пришедшие после close, тоже не выпускают состояний',
      () async {
        final b = Backend()..manual();
        final cubit = OverviewCubit(api: b.api);
        final done = cubit.load();
        await pumpEventQueue();
        await cubit.close();

        b.insightGate.complete(jsonResponse(401, {'error': 'unauthorized'}));
        b.balanceGate.completeError(http.ClientException('обрыв'));
        await done;
      },
    );

    test('load и refresh после close запросов не создают', () async {
      final b = Backend();
      final cubit = OverviewCubit(api: b.api);
      await cubit.close();
      await cubit.load();
      await cubit.refresh();
      expect(b.insightCalls + b.balanceCalls + b.highlightsCalls, 0);
    });
  });

  test('состояние ошибки не содержит текстов ответа и адреса', () async {
    final b = Backend()
      ..insight = (() async => http.Response('секретный текст ошибки', 500));
    final cubit = OverviewCubit(api: b.api);
    await cubit.load();
    final printed = cubit.state.toString() + cubit.state.insight.toString();
    expect(printed.contains('секретный'), isFalse);
    expect(printed.contains('127.0.0.1'), isFalse);
    await cubit.close();
  });

  test(
    'дата в данных остаётся датой данных, а не временем обновления',
    () async {
      final b = Backend();
      final cubit = OverviewCubit(api: b.api);
      await cubit.load();
      expect(cubit.state.insight.data!.asOf, CalendarDate(2026, 9, 29));
      expect(cubit.state.balance.data!.asOf, CalendarDate(2026, 9, 29));
      await cubit.close();
    },
  );
}

/// Сервер текущего теста `blocTest` (его `build` и `act` в разных замыканиях).
late Backend _current;
