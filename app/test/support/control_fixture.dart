import 'package:app/features/control/data/control_api.dart';
import 'package:app/features/control/data/control_models.dart';
import 'package:mocktail/mocktail.dart';

class MockControlApi extends Mock implements ControlApi {}

// Выдуманные находки: три группы важности, ключи условные.

Map<String, Object?> findingJson({
  String id = 'cash_accumulates',
  String key = 'cash_accumulates|cash|2026-09',
  String importance = 'important',
  String title = 'Касса копится',
  String headline = 'Прирост кассы за 3 месяца: 550 000 ₽, 31% выручки',
  String status = 'open',
  bool full = false,
}) => {
  'id': id,
  'key': key,
  'importance': importance,
  'title': title,
  'headline': headline,
  'facts': full
      ? [
          {'label': 'Период', 'value': 'июль 2026 — сентябрь 2026'},
          {'label': 'Прирост кассы', 'value': '550 000 ₽'},
        ]
      : null,
  'chart': full
      ? {
          'title': 'Прирост кассы по месяцам',
          'points': [
            {'label': 'апрель 2026', 'value_kopecks': 10000000},
            {'label': 'май 2026', 'value_kopecks': 20000000},
            {'label': 'июнь 2026', 'value_kopecks': -5000000},
          ],
          'speech': 'Прирост кассы по месяцам. апрель 2026: 100 000 ₽; май 2026: 200 000 ₽; июнь 2026: −50 000 ₽.',
        }
      : null,
  'question': 'Почему выручка поступает в кассу, а в банк не вносится? Как эти суммы оформлены в учёте?',
  'status': status,
  'as_of': '2026-09-30',
};

Map<String, Object?> listJson({
  bool empty = false,
  int resolved = 0,
  bool withResolved = false,
  Object? asOf = '2026-09-30',
}) => {
  'as_of': asOf,
  'counts': empty
      ? {'important': 0, 'attention': 0, 'info': 0}
      : {'important': 1, 'attention': 1, 'info': 1},
  'findings': empty
      ? <Object>[]
      : [
          findingJson(),
          findingJson(
            id: 'supplier_advances',
            key: 'supplier_advances|payables|2026-09',
            importance: 'attention',
            title: 'Авансы поставщикам не закрыты',
            headline: '3 поставщика, 250 000 ₽',
          ),
          findingJson(
            id: 'duplicate_entries',
            key: 'duplicate_entries|ledger|2026-09',
            importance: 'info',
            title: 'Возможные дубли проводок',
            headline: '2 копии на 40 ₽',
          ),
        ],
  'resolved_count': resolved,
  'resolved': withResolved
      ? [
          findingJson(
            id: 'overdue_payables',
            key: 'overdue_payables|payables|2026-09',
            title: 'Просроченная кредиторка',
            headline: 'Просрочено: 10 ₽',
            status: 'hidden',
          ),
        ]
      : <Object>[],
};

Map<String, Object?> qualityJson({bool empty = false}) => {
  'updated_at': empty ? null : '2026-12-03',
  'source': empty ? '' : '1С, выгрузка проводок',
  'period': {'from': '2025-01-01', 'to': '2026-09-30'},
  'coverage': empty
      ? <Object>[]
      : [
          {
            'id': 'expenses_categorized',
            'label': 'Расходы с категорией',
            'count': 80,
            'total': 100,
            'share_bps': 8000,
          },
          {
            'id': 'debts_with_term',
            'label': 'Долги со сроком оплаты по договору',
            'count': 0,
            'total': 12,
            'share_bps': 0,
          },
        ],
  'checks': empty
      ? <Object>[]
      : [
          {
            'id': 'loader_control',
            'label': 'Сверка загрузчика с книгой проводок',
            'result': 'ok',
            'detail': 'Сверено значений: 500, расхождений: 0',
          },
          {
            'id': 'recon_bank',
            'label': 'Сверка с выпиской банка',
            'result': 'issues',
            'detail': 'Сверено значений: 20, расхождений: 2',
          },
          {
            'id': 'recon_osv',
            'label': 'Сверка с оборотной ведомостью',
            'result': 'not_run',
            'detail': 'Сверка не проводилась: нет данных',
          },
        ],
  'manual': {'checked': 1, 'total': 3},
};

ControlList sampleList({
  bool empty = false,
  int resolved = 0,
  bool withResolved = false,
}) => ControlList.fromJson(
  listJson(empty: empty, resolved: resolved, withResolved: withResolved),
);

ControlFinding sampleFinding({String status = 'open'}) =>
    ControlFinding.fromJson(findingJson(full: true, status: status));

ControlQuality sampleQuality({bool empty = false}) =>
    ControlQuality.fromJson(qualityJson(empty: empty));

/// Фальшивый `ControlApi`: по умолчанию отвечает образцами; сводка важных равна 1.
class ControlFixture {
  ControlFixture() {
    registerFallbackValue(FindingStatus.open);
    when(() => api.findings(includeResolved: any(named: 'includeResolved')))
        .thenAnswer(
          (i) async => sampleList(
            resolved: 1,
            withResolved: i.namedArguments[#includeResolved] == true,
          ),
        );
    when(() => api.finding(any())).thenAnswer((_) async => sampleFinding());
    when(() => api.setStatus(any(), any())).thenAnswer((_) async {});
    when(api.quality).thenAnswer((_) async => sampleQuality());
    when(api.importantCount).thenAnswer((_) async => 1);
  }

  final MockControlApi api = MockControlApi();

  void listReturns(ControlList value) =>
      when(() => api.findings(includeResolved: any(named: 'includeResolved')))
          .thenAnswer((_) async => value);

  void listThrows(Object error) =>
      when(() => api.findings(includeResolved: any(named: 'includeResolved')))
          .thenAnswer((_) async => throw error);

  void findingThrows(Object error) =>
      when(() => api.finding(any())).thenAnswer((_) async => throw error);

  void statusThrows(Object error) =>
      when(() => api.setStatus(any(), any()))
          .thenAnswer((_) async => throw error);

  void qualityReturns(ControlQuality value) =>
      when(api.quality).thenAnswer((_) async => value);

  void qualityThrows(Object error) =>
      when(api.quality).thenAnswer((_) async => throw error);

  /// Сколько раз запрошена сводка важных.
  int get summaryCalls => verify(api.importantCount).callCount;

  void summaryReturns(int n) =>
      when(api.importantCount).thenAnswer((_) async => n);

  void summaryThrows(Object error) =>
      when(api.importantCount).thenAnswer((_) async => throw error);
}
