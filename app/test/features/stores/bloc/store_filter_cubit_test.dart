import 'package:app/features/stores/bloc/stores_cubits.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/stores/data/stores_models.dart';

import 'dart:async';

import 'package:app/features/stores/data/stores_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/stores_fixture.dart';

class _RecordingStore extends MemoryStoreFilterStore {
  _RecordingStore();

  final writes = <Set<String>>[];

  @override
  Future<void> write(Set<String> ids) async {
    writes.add({...ids});
    await super.write(ids);
  }
}

class _MockStoresApi extends Mock implements StoresApi {}

void main() {
  late StoreScope scope;
  late _RecordingStore store;
  late StoreFilterCubit cubit;

  setUp(() {
    scope = StoreScope();
    store = _RecordingStore();
    cubit = StoreFilterCubit(store, scope);
  });

  tearDown(() => cubit.close());

  test('выбор пишется в слой запросов, в состояние и на устройство', () async {
    await cubit.select({s1Id});
    expect(cubit.state, {s1Id});
    expect(scope.ids, {s1Id});
    expect(scope.query, s1Id);
    expect(store.writes, [
      {s1Id},
    ]);
    await cubit.select({});
    expect(cubit.state, isEmpty);
    expect(scope.ids, isEmpty);
    expect(scope.query, isNull);
    expect(store.writes, [
      {s1Id},
      <String>{},
    ]);
  });

  test(
    'несколько магазинов: запрос несёт их по возрастанию через запятую',
    () async {
      await cubit.select({s2Id, s1Id});
      expect(cubit.state, {s1Id, s2Id});
      expect(scope.query, '$s1Id,$s2Id');
    },
  );

  test('тот же выбор повторно ничего не пишет, порядок не важен', () async {
    await cubit.select({s1Id, s2Id});
    await cubit.select({s2Id, s1Id});
    await cubit.select({s1Id});
    await cubit.select({s1Id});
    await cubit.select({});
    await cubit.select({});
    expect(store.writes, hasLength(3));
  });

  test('набор в состоянии не меняется снаружи', () async {
    final mine = {s1Id};
    await cubit.select(mine);
    mine.add(s2Id);
    expect(cubit.state, {s1Id});
    expect(scope.ids, {s1Id});
  });

  test(
    'запуск читает сохранённый выбор и сообщает его слою запросов',
    () async {
      store.value = {s2Id};
      await cubit.restore();
      expect(cubit.state, {s2Id});
      expect(scope.ids, {s2Id});
      expect(store.writes, isEmpty);
    },
  );

  test('сохранённого выбора нет: все магазины', () async {
    await cubit.restore();
    expect(cubit.state, isEmpty);
    expect(scope.ids, isEmpty);
    expect(scope.query, isNull);
  });

  group('«Сотрудники»: запросы', () {
    late _MockStoresApi api;
    late EmployeesCubit employees;
    setUp(() {
      api = _MockStoresApi();
      employees = EmployeesCubit(api);
    });
    tearDown(() => employees.close());

    void when_(_MockStoresApi api, Future<EmployeesReport> Function() answer) =>
        when(
          () => api.employees(
            query: any(named: 'query'),
            departmentId: any(named: 'departmentId'),
            sort: any(named: 'sort'),
          ),
        ).thenAnswer((_) => answer());

    test('запрос обрезается по краям', () async {
      when_(api, () async => EmployeesReport.fromJson(employeesJson()));
      await employees.setQuery('  Директор ');
      verify(
        () =>
            api.employees(query: 'Директор', departmentId: null, sort: 'name'),
      ).called(1);
    });

    test(
      'устаревший ответ отбрасывается: показан ответ на последний запрос',
      () async {
        final first = Completer<EmployeesReport>();
        final second = Completer<EmployeesReport>();
        final answers = [first, second];
        when_(api, () => answers.removeAt(0).future);
        final a = employees.setQuery('а');
        final b = employees.setQuery('аб');
        second.complete(
          EmployeesReport.fromJson(employeesJson(query: 'Березин')),
        );
        await b;
        first.complete(EmployeesReport.fromJson(employeesJson()));
        await a;
        expect(employees.state.section.data!.employees.length, 1);
        expect(employees.state.query, 'аб');
      },
    );
  });

  test('ответ без has_split читается как «разбивки нет»', () {
    expect(Dimensions.fromJson(const {}).hasSplit, isFalse);
    expect(
      EmployeesReport.fromJson({...employeesJson(), 'has_split': null})
          .hasSplit,
      isFalse,
    );
  });

  group('«Магазины»: выбор уходит в запрос', () {
    test(
      'без выбора параметра нет, с набором — по возрастанию через запятую',
      () async {
        final api = _MockStoresApi();
        when(() => api.overview(any(), storeIds: any(named: 'storeIds')))
            .thenAnswer(
              (_) async => StoresOverview.fromJson(overviewJson('year')),
            );
        final c = StoresOverviewCubit(api, scope);
        addTearDown(c.close);
        await c.load();
        verify(() => api.overview('year', storeIds: null)).called(1);
        await cubit.select({s2Id, s1Id});
        await c.load();
        verify(() => api.overview('year', storeIds: '$s1Id,$s2Id')).called(1);
        await cubit.select({});
        await c.load();
        verify(() => api.overview('year', storeIds: null)).called(1);
      },
    );
  });

  group('сверка со справочниками', () {
    final dims = Dimensions.fromJson(dimensionsJson());
    final none = Dimensions.fromJson(dimensionsJson(hasSplit: false));

    test('магазин есть у клиента: выбор остаётся', () async {
      await cubit.select({s1Id});
      await cubit.reconcile(dims);
      expect(cubit.state, {s1Id});
      expect(scope.ids, {s1Id});
    });

    test(
      'магазина у клиента нет: сброс на «все магазины» и на устройстве тоже',
      () async {
        await cubit.select({'99999999-9999-4999-8999-999999999999'});
        await cubit.reconcile(dims);
        expect(cubit.state, isEmpty);
        expect(scope.ids, isEmpty);
        expect(store.value, isEmpty);
      },
    );

    test('часть выбранных магазинов чужая: остаются только свои', () async {
      await cubit.select({s1Id, '99999999-9999-4999-8999-999999999999'});
      await cubit.reconcile(dims);
      expect(cubit.state, {s1Id});
      expect(store.value, {s1Id});
    });

    test(
      'выбраны все магазины клиента: это «все магазины», набор пустой',
      () async {
        await cubit.select({s1Id, s2Id});
        await cubit.reconcile(dims);
        expect(cubit.state, isEmpty);
        expect(scope.query, isNull);
      },
    );

    test('у клиента нет разбивки: любой выбор сбрасывается', () async {
      await cubit.select({s1Id});
      await cubit.reconcile(none);
      expect(cubit.state, isEmpty);
    });

    test('выбора нет: сверка ничего не пишет', () async {
      await cubit.reconcile(dims);
      await cubit.reconcile(none);
      expect(store.writes, isEmpty);
    });
  });
}
