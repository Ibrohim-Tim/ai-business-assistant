import 'package:equatable/equatable.dart';

import '../../../core/format/calendar_date.dart';
import '../../../core/network/api_error.dart';

// Плитки карточки наверху «Обзора» (`GET /v1/assistant/highlights`, контракт в docs/tz-ai-assistent-mvp.md). Сервер присылает готовые
// строки: клиент их не пересчитывает и не форматирует. Списки id, tone, target и direction закрытые, но клиент переживает
// незнакомое значение (контракт расширяется без смены версии): плитка остаётся с серверными текстами.

/// Тон плитки. Незнакомый тон читается как [neutral].
enum HighlightTone {
  neutral('neutral'),
  attention('attention'),
  alert('alert');

  const HighlightTone(this.wire);

  final String wire;

  static HighlightTone parse(Object? value) {
    if (value is String) {
      for (final tone in values) {
        if (tone.wire == value) return tone;
      }
    }
    return neutral;
  }
}

/// Куда ведёт нажатие на плитку. Незнакомый или отсутствующий target — [unknown]: плитка без нажатия.
enum HighlightTarget {
  balance('balance'),
  receivables('receivables'),
  payables('payables'),
  deadlines('deadlines'),
  expenses('expenses'),
  profit('profit'),
  payments('payments'),
  unknown('');

  const HighlightTarget(this.wire);

  final String wire;

  static HighlightTarget parse(Object? value) {
    if (value is String) {
      for (final target in values) {
        if (target != unknown && target.wire == value) return target;
      }
    }
    return unknown;
  }
}

/// Направление изменения. Незнакомое направление читается как [flat].
enum HighlightDirection {
  up('up'),
  down('down'),
  flat('flat');

  const HighlightDirection(this.wire);

  final String wire;

  static HighlightDirection parse(Object? value) {
    if (value is String) {
      for (final direction in values) {
        if (direction.wire == value) return direction;
      }
    }
    return flat;
  }
}

/// Изменение у плитки: направление и готовый текст («+8% за 30 дн.»).
class HighlightTrend extends Equatable {
  const HighlightTrend({required this.direction, required this.text});

  final HighlightDirection direction;
  final String text;

  /// `null`, если объекта нет или в нём нет текста (направление без текста показать нечем).
  static HighlightTrend? parse(Object? raw) {
    if (raw is! Map) return null;
    final text = raw['text'];
    if (text is! String || text.trim().isEmpty) return null;
    return HighlightTrend(
      direction: HighlightDirection.parse(raw['direction']),
      text: text,
    );
  }

  @override
  List<Object?> get props => [direction, text];
}

/// Одна плитка. Строки [value], [caption] и [trend] показываются как есть.
class HighlightTile extends Equatable {
  const HighlightTile({
    required this.id,
    required this.value,
    required this.caption,
    this.trend,
    this.tone = HighlightTone.neutral,
    this.target = HighlightTarget.unknown,
    this.byStore = false,
  });

  /// Идентификатор плитки как прислал сервер (список расширяется: незнакомый id не ошибка).
  final String id;
  final String value;
  final String caption;
  final HighlightTrend? trend;
  final HighlightTone tone;
  final HighlightTarget target;

  /// Плитка посчитана по выбранному магазину (`scope: store`); иначе по всей компании. Незнакомая или пустая область читается как «по компании».
  final bool byStore;

  /// Плитка требует внимания (полоска и пометка в семантике).
  bool get needsAttention => tone != HighlightTone.neutral;

  /// Повреждённая плитка (не объект, нет id, value или caption строкой, пустые value или caption) — `null`: она пропускается,
  /// а не роняет ответ.
  static HighlightTile? parse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], value = raw['value'], caption = raw['caption'];
    if (id is! String || id.isEmpty) return null;
    if (value is! String || value.trim().isEmpty) return null;
    if (caption is! String || caption.trim().isEmpty) return null;
    return HighlightTile(
      id: id,
      value: value,
      caption: caption,
      trend: HighlightTrend.parse(raw['trend']),
      tone: HighlightTone.parse(raw['tone']),
      target: HighlightTarget.parse(raw['target']),
      byStore: raw['scope'] == 'store',
    );
  }

  @override
  List<Object?> get props => [id, value, caption, trend, tone, target, byStore];
}

/// Строка «Изъято из кассы» под карточкой компании (`withdrawals` в ответе highlights): готовые тексты сервера. Ключа нет,
/// пока сумма за три месяца равна нулю.
class WithdrawalsLine extends Equatable {
  const WithdrawalsLine({required this.headline, required this.explanation});

  final String headline;
  final String explanation;

  /// Строка из тела ответа; нечитаемая или пустая даёт `null` (строка просто не показывается).
  static WithdrawalsLine? parse(Object? raw) {
    if (raw is! Map) return null;
    final headline = raw['headline'];
    final explanation = raw['explanation'];
    if (headline is! String || headline.trim().isEmpty) return null;
    if (explanation is! String) return null;
    return WithdrawalsLine(headline: headline, explanation: explanation);
  }

  @override
  List<Object?> get props => [headline, explanation];
}

/// Ответ `GET /v1/assistant/highlights`: дата самых старых показанных данных и плитки.
class Highlights extends Equatable {
  const Highlights({this.asOf, this.tiles = const [], this.withdrawals});

  /// Строка «Изъято из кассы» (необязательна, только при ненулевой сумме).
  final WithdrawalsLine? withdrawals;

  /// Пустая карточка: только шапка.
  static const Highlights none = Highlights();

  /// Дата данных (`as_of`); `null` без плиток или при нечитаемой дате.
  final CalendarDate? asOf;

  /// Плитки без повреждённых, не больше [maxTiles].
  final List<HighlightTile> tiles;

  /// Плиток в карточке не больше четырёх (контракт); лишние не показываются.
  static const int maxTiles = 4;

  /// Меньше двух плиток карточка показывает без плиток (контракт: 0 или 1 означает «без плиток»).
  static const int minTiles = 2;

  /// Плитки к показу: пусто, если их меньше [minTiles].
  List<HighlightTile> get visibleTiles =>
      tiles.length < minTiles ? const [] : tiles;

  bool get hasTiles => visibleTiles.isNotEmpty;

  /// Разбор тела. Нет ключа `tiles` или он не список — [ApiBadResponse] (ошибка секции); повреждённая плитка пропускается;
  /// нечитаемая дата — `null`.
  factory Highlights.fromJson(Map<String, dynamic> json) {
    final raw = json['tiles'];
    if (raw is! List) throw const ApiBadResponse();
    final tiles = <HighlightTile>[];
    for (final item in raw) {
      final tile = HighlightTile.parse(item);
      if (tile != null && tiles.length < maxTiles) tiles.add(tile);
    }
    final asOf = json['as_of'];
    return Highlights(
      asOf: asOf is String ? CalendarDate.tryParse(asOf) : null,
      tiles: List.unmodifiable(tiles),
      withdrawals: WithdrawalsLine.parse(json['withdrawals']),
    );
  }

  @override
  List<Object?> get props => [asOf, tiles, withdrawals];
}
