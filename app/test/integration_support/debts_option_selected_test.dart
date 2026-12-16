import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../integration_test/support/debts_checks.dart'
    show debtOptionSelected;
import '../features/debts/ui/debts_screen_test.dart' show openDebts, tapKey;
import '../support/roboto.dart';

// Шаг слоя 1 «выбрана строка листа фильтров»: признак лежит у Semantics внутри строки, ключ стоит на строке.

void main() {
  setUpAll(loadRoboto);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('выбранная строка отмечена, соседняя нет', (tester) async {
    await openDebts(tester);
    await tapKey(tester, 'debts-filters');
    await tester.tap(find.byKey(const Key('sort-name')));
    await tester.pumpAndSettle();
    expect(
      debtOptionSelected(tester, find.byKey(const Key('sort-name'))),
      isTrue,
    );
    expect(
      debtOptionSelected(tester, find.byKey(const Key('filter-all'))),
      isTrue,
    );
    expect(
      debtOptionSelected(tester, find.byKey(const Key('filter-overdue'))),
      isFalse,
    );
  });
}
