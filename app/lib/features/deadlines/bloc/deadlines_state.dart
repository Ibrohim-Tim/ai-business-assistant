import '../../../core/state/section.dart';
import '../data/deadlines_models.dart';

/// Состояние «Сроков»: одна секция (данные, ошибка, загрузка), как у секций «Обзора».
typedef DeadlinesState = Section<DeadlinesReport>;
