// Слой 1 (дополнение): второй выдуманный демо-клиент на УСН «доходы» (seeddemo --income-client), экран «Налоги». Свой вход новым кодом,
// проверки подписей и сумм «доходов»: налог равен ставке от доходов нарастающим итогом, нет минимального налога и шагов про расходы
// (`StoresTaxDriver.walkTaxOf`). Эталон — ответ /v1/tax/overview этого клиента, собранный запускателем (команда хоста `facts tax_income`).
// Запускается запускателем отдельным прогоном (`run_all.sh`, слой 1), только если в demo_client.env задан DEMO_INCOME_CLIENT_ID; масштаб 1.0.
import 'dart:convert';
import 'dart:io';

import 'package:app/features/tax/data/tax_models.dart';
import 'package:app/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/e2e_support.dart';
import 'support/stores_tax_checks.dart';

const _codeFile = String.fromEnvironment('CODE_FILE');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('второй демо-клиент на УСН «доходы»: вход и «Налоги»', (
    tester,
  ) async {
    await e2eLayer(
      tester,
      binding,
      layer: 'l1income',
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

        final answer = await e.host.call('facts tax_income');
        expect(
          answer.startsWith('ok '),
          isTrue,
          reason: 'эталон «Налогов» второго демо не получен',
        );
        final raw = jsonDecode(answer.substring(3));
        expect(raw, isA<Map<String, dynamic>>());
        final tax = TaxOverview.fromJson(raw as Map<String, dynamic>);
        // защита от тихого прохода: эталон должен быть тем, что проверяет тест
        expect(
          tax.incomeOnly,
          isTrue,
          reason: 'эталон: ожидался режим «доходы»',
        );
        expect(
          tax.quarters.any((q) => q.status != TaxPeriodStatus.future),
          isTrue,
          reason: 'эталон: нет периода с суммой',
        );

        e.stage('1 вход');
        await e.startKnown(app.main);
        await e.login(code);

        e.stage('2 «Налоги» на УСН «доходы»');
        await tester.tap(find.byKey(const Key('nav-Ещё')));
        await e.settle();
        final driver = StoresTaxDriver(tester, e.settle, width: e.width);
        await driver.walkTaxOf(tax);
        await e.scrollMoreTop();

        e.stage('3 выход');
        await e.logoutIfLoggedIn();
      },
    );
  });
}
