import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../core/format/calendar_date.dart';
import '../core/time/app_clock.dart';
import '../core/time/data_staleness.dart';
import 'capped_scale.dart' show CappedScale, scaledIconSize;
import 'theme.dart';

/// Текст плашки: «Данные на 29 сентября 2026. Они могли устареть: проверьте, что учёт в 1С обновлён.» Дата переносится только
/// перед годом ([formatLongDateBreakable]); «1С» с кириллической «С».
String staleDataText(CalendarDate asOf) =>
    'Данные на ${formatLongDateBreakable(asOf)}. Они могли устареть: проверьте, что учёт в 1\u0421 обновлён.';

/// Предел масштаба текста и значка плашки. На максимальном шрифте (до 3,12) плашка без предела занимала весь первый экран и прятала
/// первую карточку (слой 1 при максимуме шрифта не находил её); с пределом 1,6 на экране помещаются плашка и начало первой карточки.
const double staleNoticeMaxTextScale = 1.6;

/// Плашка «Данные могли устареть» над данными с датой. Показывается, только если дата [asOf] известна и старше
/// [staleDataAfterDays] суток относительно сегодняшней даты по Москве (часы берутся из `RepositoryProvider<AppClock>`,
/// не из системного времени). Свежие данные, дата в будущем и отсутствие даты не показывают ничего (и места не занимают).
///
/// Заметная, но не тревожная: тёплая плашка со значком «часы» и текстом (цвет не единственный признак). Читается
/// VoiceOver одним блоком, значок из дерева семантики исключён. Текст переносится по словам целиком (без многоточия) и растёт
/// вместе с системным шрифтом до [staleNoticeMaxTextScale].
class StaleDataNotice extends StatelessWidget {
  const StaleDataNotice({super.key, required this.asOf, this.bottomGap = 0});

  final CalendarDate? asOf;

  /// Отступ под плашкой, только пока она показана (когда её нет, отступа тоже нет).
  final double bottomGap;

  @override
  Widget build(BuildContext context) {
    final date = asOf;
    final today = context.read<AppClock>().moscowToday();
    if (date == null || !isDataStale(date, today)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.only(bottom: bottomGap),
      child: StaleDataBanner(text: staleDataText(date)),
    );
  }
}

/// Сама плашка с готовым текстом: «Данные могли устареть» над данными «Обзора» и «Сроков» ([StaleDataNotice] решает, показывать ли
/// её, по дате и часам приложения) и плашка чата, где признак устаревания приходит с сервера.
class StaleDataBanner extends StatelessWidget {
  const StaleDataBanner({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Container(
        key: const Key('stale-notice'),
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: cardDecoration(
          context,
          color: context.palette.alertBackground,
          borderColor: context.palette.alertBorder,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.schedule_rounded,
                  size: scaledIconSize(
                    context,
                    20,
                    maxScale: staleNoticeMaxTextScale,
                  ),
                  color: context.palette.alertText,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: CappedScale(
                maxScale: staleNoticeMaxTextScale,
                child: Text(
                  text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: context.palette.alertText,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
