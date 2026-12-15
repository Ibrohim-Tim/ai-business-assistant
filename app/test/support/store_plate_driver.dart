import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Нажатие без прокрутки, если элемент уже на экране: прокрутка к краю сдвигала бы список и уводила плашку за верх окна.
Future<void> _tap(WidgetTester t, Finder f) async {
  final rect = t.getRect(f);
  final view = t.view.physicalSize / t.view.devicePixelRatio;
  if (rect.top < 0 || rect.bottom > view.height) {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
  }
  await t.tap(f);
  await t.pumpAndSettle();
}

/// Выбор магазинов через плашку так, как это делает пользователь: открыть, отметить нужные, нажать «Готово».
Future<void> openPlate(WidgetTester t) async {
  await _tap(t, find.byKey(const Key('store-filter')));
}

bool rowChecked(WidgetTester t, String id) => find
    .descendant(
      of: find.byKey(Key('store-row-$id')),
      matching: find.byKey(const Key('store-check-on')),
    )
    .evaluate()
    .isNotEmpty;

Future<void> tapRow(WidgetTester t, String id) async {
  await _tap(t, find.byKey(Key('store-row-$id')));
}

Future<void> tapDone(WidgetTester t) async {
  await _tap(t, find.byKey(const Key('store-done')));
}

/// Оставляет отмеченными ровно [ids] (из [all] — всех магазинов клиента) и применяет выбор по «Готово».
Future<void> chooseStores(
  WidgetTester t, {
  required Set<String> ids,
  required List<String> all,
}) async {
  await openPlate(t);
  for (final id in all) {
    if (rowChecked(t, id) != ids.contains(id)) await tapRow(t, id);
  }
  await tapDone(t);
}
