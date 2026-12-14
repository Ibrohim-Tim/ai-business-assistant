import 'package:equatable/equatable.dart';

import '../../../core/format/calendar_date.dart';
import '../../../core/network/api_error.dart';

/// Важность находки; незнакомое значение читается как «К сведению» (список правил на сервере растёт без смены контракта).
enum Importance {
  important,
  attention,
  info;

  static Importance parse(Object? v) => switch (v) {
    'important' => important,
    'attention' => attention,
    _ => info,
  };
}

/// Статус находки у клиента: открыта, проверена или скрыта. Незнакомый читается как открытая.
enum FindingStatus {
  open('open'),
  checked('checked'),
  hidden('hidden');

  const FindingStatus(this.key);

  final String key;

  static FindingStatus parse(Object? v) => switch (v) {
    'checked' => checked,
    'hidden' => hidden,
    _ => open,
  };
}

Map<String, dynamic> _map(Object? v) {
  if (v is Map<String, dynamic>) return v;
  throw const ApiBadResponse();
}

List<Map<String, dynamic>> _list(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is! List) throw const ApiBadResponse();
  return [for (final e in v) _map(e)];
}

String _text(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is String) return v;
  throw const ApiBadResponse();
}

int _int(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is int) return v;
  throw const ApiBadResponse();
}

CalendarDate? _date(Map<String, dynamic> json, String key) {
  final v = json[key];
  return v is String ? CalendarDate.tryParse(v) : null;
}

/// Строка «подпись: значение» находки.
class ControlFact extends Equatable {
  const ControlFact({required this.label, required this.value});

  factory ControlFact.fromJson(Map<String, dynamic> json) =>
      ControlFact(label: _text(json, 'label'), value: _text(json, 'value'));

  final String label;
  final String value;

  @override
  List<Object?> get props => [label, value];
}

/// Столбец графика находки.
class ControlChartPoint extends Equatable {
  const ControlChartPoint({required this.label, required this.valueKopecks});

  factory ControlChartPoint.fromJson(Map<String, dynamic> json) =>
      ControlChartPoint(
        label: _text(json, 'label'),
        valueKopecks: _int(json, 'value_kopecks'),
      );

  final String label;
  final int valueKopecks;

  @override
  List<Object?> get props => [label, valueKopecks];
}

class ControlChart extends Equatable {
  const ControlChart({
    required this.title,
    required this.points,
    required this.speech,
  });

  factory ControlChart.fromJson(Map<String, dynamic> json) => ControlChart(
    title: _text(json, 'title'),
    points: [
      for (final p in _list(json, 'points')) ControlChartPoint.fromJson(p),
    ],
    speech: _text(json, 'speech'),
  );

  final String title;
  final List<ControlChartPoint> points;
  final String speech;

  @override
  List<Object?> get props => [title, points, speech];
}

/// Находка. В списке `facts` и `chart` пусты, целиком её отдаёт `GET /v1/control/finding`.
class ControlFinding extends Equatable {
  const ControlFinding({
    required this.id,
    required this.key,
    required this.importance,
    required this.title,
    required this.headline,
    required this.facts,
    required this.chart,
    required this.question,
    required this.status,
    required this.asOf,
  });

  factory ControlFinding.fromJson(Map<String, dynamic> json) {
    final facts = json['facts'];
    final chart = json['chart'];
    return ControlFinding(
      id: _text(json, 'id'),
      key: _text(json, 'key'),
      importance: Importance.parse(json['importance']),
      title: _text(json, 'title'),
      headline: _text(json, 'headline'),
      facts: facts == null
          ? const []
          : [for (final f in _list(json, 'facts')) ControlFact.fromJson(f)],
      chart: chart == null ? null : ControlChart.fromJson(_map(chart)),
      question: _text(json, 'question'),
      status: FindingStatus.parse(json['status']),
      asOf: _date(json, 'as_of'),
    );
  }

  final String id;
  final String key;
  final Importance importance;
  final String title;
  final String headline;
  final List<ControlFact> facts;
  final ControlChart? chart;
  final String question;
  final FindingStatus status;
  final CalendarDate? asOf;

  @override
  List<Object?> get props => [
    id,
    key,
    importance,
    title,
    headline,
    facts,
    chart,
    question,
    status,
    asOf,
  ];
}

/// Ответ `GET /v1/control/findings`.
class ControlList extends Equatable {
  const ControlList({
    required this.asOf,
    required this.important,
    required this.attention,
    required this.info,
    required this.findings,
    required this.resolvedCount,
    required this.resolved,
  });

  factory ControlList.fromJson(Map<String, dynamic> json) {
    final counts = _map(json['counts']);
    return ControlList(
      asOf: _date(json, 'as_of'),
      important: _int(counts, 'important'),
      attention: _int(counts, 'attention'),
      info: _int(counts, 'info'),
      findings: [
        for (final f in _list(json, 'findings')) ControlFinding.fromJson(f),
      ],
      resolvedCount: _int(json, 'resolved_count'),
      resolved: [
        for (final f in _list(json, 'resolved')) ControlFinding.fromJson(f),
      ],
    );
  }

  final CalendarDate? asOf;
  final int important;
  final int attention;
  final int info;
  final List<ControlFinding> findings;
  final int resolvedCount;
  final List<ControlFinding> resolved;

  @override
  List<Object?> get props => [
    asOf,
    important,
    attention,
    info,
    findings,
    resolvedCount,
    resolved,
  ];
}

/// Полоса покрытия: сколько записей из скольких имеют нужное свойство.
class CoverageItem extends Equatable {
  const CoverageItem({
    required this.id,
    required this.label,
    required this.count,
    required this.total,
    required this.shareBps,
  });

  factory CoverageItem.fromJson(Map<String, dynamic> json) => CoverageItem(
    id: _text(json, 'id'),
    label: _text(json, 'label'),
    count: _int(json, 'count'),
    total: _int(json, 'total'),
    shareBps: _int(json, 'share_bps'),
  );

  final String id;
  final String label;
  final int count;
  final int total;
  final int shareBps;

  @override
  List<Object?> get props => [id, label, count, total, shareBps];
}

class QualityCheck extends Equatable {
  const QualityCheck({
    required this.id,
    required this.label,
    required this.ok,
    required this.detail,
    this.notRun = false,
  });

  factory QualityCheck.fromJson(Map<String, dynamic> json) => QualityCheck(
    id: _text(json, 'id'),
    label: _text(json, 'label'),
    ok: json['result'] == 'ok',
    detail: _text(json, 'detail'),
    notRun: json['result'] == 'not_run',
  );

  final String id;
  final String label;
  final bool ok;
  final String detail;

  /// Сверка не проводилась: для неё нет данных (не «без расхождений» и не «есть расхождения»).
  final bool notRun;

  @override
  List<Object?> get props => [id, label, ok, detail, notRun];
}

/// Ответ `GET /v1/control/quality`. Чего сервер не знает, того в ответе нет.
class ControlQuality extends Equatable {
  const ControlQuality({
    required this.updatedAt,
    required this.source,
    required this.from,
    required this.to,
    required this.coverage,
    required this.checks,
    required this.manualChecked,
    required this.manualTotal,
  });

  factory ControlQuality.fromJson(Map<String, dynamic> json) {
    final period = _map(json['period']);
    final manual = _map(json['manual']);
    return ControlQuality(
      updatedAt: _date(json, 'updated_at'),
      source: _text(json, 'source'),
      from: _date(period, 'from'),
      to: _date(period, 'to'),
      coverage: [
        for (final c in _list(json, 'coverage')) CoverageItem.fromJson(c),
      ],
      checks: [for (final c in _list(json, 'checks')) QualityCheck.fromJson(c)],
      manualChecked: _int(manual, 'checked'),
      manualTotal: _int(manual, 'total'),
    );
  }

  final CalendarDate? updatedAt;
  final String source;
  final CalendarDate? from;
  final CalendarDate? to;
  final List<CoverageItem> coverage;
  final List<QualityCheck> checks;
  final int manualChecked;
  final int manualTotal;

  @override
  List<Object?> get props => [
    updatedAt,
    source,
    from,
    to,
    coverage,
    checks,
    manualChecked,
    manualTotal,
  ];
}
