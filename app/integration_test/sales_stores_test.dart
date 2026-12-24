// Слой 1 (дополнение): третий выдуманный демо-клиент с продажами баз магазинов (seeddemo --sales-client). Свой вход новым кодом; экраны
// «Магазины» и карточка магазина в режиме продаж («Данные до …», только выручка и валовая прибыль), находки сверок продаж в «Контроле»
// и проверки в «Качестве данных» (`SalesStoresDriver`). Эталон — ответы API этого клиента, собранные запускателем (команды хоста
// `facts sales_…`). Запускается запускателем отдельным прогоном (`run_all.sh`, слой 1), только если в demo_client.env задан
// DEMO_SALES_CLIENT_ID; масштаб 1.0.
import 'dart:io';

import 'package:app/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/e2e_support.dart';
import 'support/sales_stores_checks.dart';

const _codeFile = String.fromEnvironment('CODE_FILE');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'третий демо-клиент (продажи баз): вход, «Магазины», «Контроль», «Качество данных»',
    (tester) async {
      await e2eLayer(
        tester,
        binding,
        layer: 'l1sales',
        body: (e) async {
          late final String code;
          try {
            code = File(_codeFile).readAsStringSync().trim();
          } on Object {
            fail(
              'приложение на симуляторе не прочитало файл с кодом по пути хоста (CODE_FILE): проверьте путь и права',
            );
          }
          expect(code.isNotEmpty, isTrue, reason: 'файл с кодом пуст');
          e.addSecret(code);

          final facts = await SalesFacts.load(e.host.call);
          // защита от тихого прохода: эталон должен быть тем, что проверяет тест
          expect(
            facts.overview.salesBased,
            isTrue,
            reason: 'эталон: клиент в режиме продаж',
          );
          expect(
            facts.salesFindings,
            isNotEmpty,
            reason: 'эталон: у демо есть находки сверок продаж',
          );

          e.stage('1 вход');
          await e.startKnown(app.main);
          await e.login(code);

          e.stage('2 «Магазины» и карточка магазина в режиме продаж');
          final driver = SalesStoresDriver(tester, e.settle, width: e.width);
          await tester.tap(find.byKey(const Key('nav-Ещё')));
          await e.settle();
          await driver.walkSalesStores(facts);
          await driver.walkSalesStoreCard(facts);

          e.stage('3 «Контроль учёта» и «Качество данных»');
          await driver.walkSalesControl(facts);

          e.stage('4 выход');
          await e.logoutIfLoggedIn();
        },
      );
    },
  );
}
