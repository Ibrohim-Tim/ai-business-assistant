import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../app/brand/hero_stage.dart';
import '../../../overview/bloc/overview_cubit.dart';

/// Связка слоя приветствия с «Обзором»: готовность данных, «слой закрывает „Обзор“» и сцена схлопывания (положение карточки, сигналы
/// проявления). Один на приложение, живёт дольше любого слоя и «Обзора».
class IntroGate {
  /// Первая загрузка всех секций «Обзора» кончилась чем угодно (данные, ошибка, закрытый доступ): скелетон или ошибку тогда рисует
  /// сам «Обзор». Пока ни один Cubit «Обзора» не отслежен, ждать нечего (готов).
  final ValueNotifier<bool> ready = ValueNotifier<bool>(true);

  /// Слой закрывает «Обзор» непрозрачным экраном: данные под ним не видны, блюр (заставка) над ним не нужен (его решает
  /// `isSensitiveState`). `true` с появления слоя; `false` в момент, когда под ним начинают открываться данные (начало расцвета),
  /// и при уходе слоя. Приложение слушает и публикует нативной стороне сразу, до кадра, в котором данные становятся видны.
  final ValueNotifier<bool> covers = ValueNotifier<bool>(false);

  /// Сцена схлопывания: ключи карточки, слота логотипа и заголовка, сигналы проявления.
  final HeroStage stage = HeroStage();

  StreamSubscription<dynamic>? _subscription;

  /// Следит за загрузкой [cubit] (вызывается при его создании; предыдущий отслеживаемый забывается).
  void watch(OverviewCubit cubit) {
    unawaited(_subscription?.cancel());
    ready.value = !cubit.state.isLoading;
    _subscription = cubit.stream.listen((s) => ready.value = !s.isLoading);
  }
}
