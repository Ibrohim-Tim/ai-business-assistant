import '../../../core/format/calendar_date.dart';
import '../../../core/format/plural.dart';
import '../data/stores_models.dart';

/// Выбор магазинов в плашке: чистые правила без виджетов.
///
/// Три состояния набора идентификаторов: пустой — «все магазины» (так хранится и уходит в запросы: параметра нет); набор из части
/// магазинов; набор из всех магазинов клиента — тоже «все магазины» и приводится к пустому ([normalizeSelection]).

Set<String> _knownIds(Dimensions dims) => {for (final s in dims.stores) s.id};

/// Выбор в виде, который применяется и хранится: чужие идентификаторы убраны, пустой и полный наборы — «все» (пустой набор).
Set<String> normalizeSelection(Dimensions dims, Set<String> ids) {
  final known = _knownIds(dims);
  final kept = ids.where(known.contains).toSet();
  return kept.isEmpty || kept.length == known.length ? const {} : kept;
}

/// Черновик при открытии плашки: «все магазины» (пустой выбор) открываются с отмеченными всеми магазинами.
Set<String> draftFrom(Dimensions dims, Set<String> applied) =>
    applied.isEmpty ? _knownIds(dims) : {...applied};

/// «Все магазины» отмечено, когда в черновике отмечены все магазины клиента.
bool isAllSelected(Dimensions dims, Set<String> draft) {
  final known = _knownIds(dims);
  return known.isNotEmpty && known.every(draft.contains);
}

/// Нажатие на магазин: отметка меняется на обратную.
Set<String> toggleStore(Set<String> draft, String id) =>
    draft.contains(id) ? ({...draft}..remove(id)) : {...draft, id};

/// Нажатие на «Все магазины»: отмечены все — снимается всё, иначе отмечаются все.
Set<String> toggleAll(Dimensions dims, Set<String> draft) =>
    isAllSelected(dims, draft) ? <String>{} : _knownIds(dims);

/// Подпись плашки: «Все магазины», название одного магазина или «N магазина» (`2 магазина`, `5 магазинов`). Пустой и полный наборы —
/// «Все магазины»; набор из одного магазина клиента с единственным магазином не бывает (плашки нет).
String selectionLabel(Dimensions dims, Set<String> ids) {
  final chosen = normalizeSelection(dims, ids);
  if (chosen.isEmpty) return 'Все магазины';
  if (chosen.length == 1) {
    return dims.store(chosen.single)?.name ?? 'Все магазины';
  }
  return '${chosen.length} ${pluralRu(chosen.length, 'магазин', 'магазина', 'магазинов')}';
}

/// «работает» или «закрыт 28.02.2026».
String storeStatus(StoreInfo store) {
  final closed = store.closedOn;
  if (closed == null) return 'работает';
  return 'закрыт ${_dotted(closed)}';
}

String _dotted(CalendarDate d) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}.${two(d.month)}.${d.year.toString().padLeft(4, '0')}';
}
