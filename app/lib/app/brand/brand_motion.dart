import 'package:flutter/animation.dart' show Cubic, Curve, Curves;

// Движение фона из знаков (`DriftingIconsBackground`): всё, что подкручивают глазами на телефоне, лежит здесь, одной строкой на
// значение. Остальное (поперечное и продольное положение знаков, наборы размеров и поворотов) — в `drifting_icons_layout.dart`.

/// Скорость ленты, pt в секунду, вдоль направления движения. 14 pt/с: экран высотой 844 pt проходится примерно за минуту.
const double ribbonSpeedPtPerSec = 14;

/// Угол движения от вертикали, градусов: лента плывёт вниз и вправо. 0 — строго вниз.
const double ribbonAngleDeg = 18;

/// Непрозрачность знаков в середине экрана (белый бренда на бирюзовом фоне): очень тихо.
const double ribbonIconOpacity = 0.10;

/// Доля высоты экрана, на которой знаки плавно появляются сверху и растворяются снизу. У самого края 0, дальше от края растёт
/// до [ribbonIconOpacity] (плавная ступень), в середине полная.
const double ribbonEdgeFade = 0.12;

/// Размеры знаков, pt (сторона квадрата, в котором нарисован знак): от и до. Размеры внутри набора идут фиксированным чередованием.
const double ribbonIconMinSize = 60;
const double ribbonIconMaxSize = 100;

// ---- внутреннее: менять осторожно, на этом держатся тесты раскладки (зазоры, число знаков на экране).

/// Толщина линии знаков в единицах сетки 24 × 24 (круглые концы и углы), то есть доля размера знака.
const double ribbonStrokeUnits = 1.6;

/// Сколько знаков в среднем должно быть видно на экране (центр на экране и непрозрачность не ниже половины). Длина плитки
/// подбирается под экран так, чтобы на маленьком и большом телефоне их было примерно поровну: при одной длине на высоте 568 pt
/// их было бы вдвое меньше, чем на 932 pt.
const double ribbonTargetVisible = 10;

/// Пределы длины плитки, pt вдоль движения. Нижний держит зазор между знаками, верхний — «примерно 900 pt» из задания для 15 знаков,
/// для 17 знаков те же плотность и зазоры дают 1020. Длина подбирается под экран (`ribbonTileLength`): на 390 × 844 около 930 pt, на
/// 320 × 568 около 675, на 430 × 932 упирается в верхний предел.
const double ribbonMinTileLength = 555;
const double ribbonMaxTileLength = 1020;

/// Зазор между знаками, pt: расстояние между краями кругов знаков не меньше этого.
const double ribbonMinGapPt = 8;

/// Доля размера знака, которую занимает рисунок (знак нарисован в сетке 24, поля вокруг линий): радиус «чернил» знака.
const double ribbonInkRadiusFactor = 0.4;

// ======================================================================================================================
// Этап 8Б: заставка загрузки, экран приветствия и разблокировки, эффект успеха, схлопывание «экран, полоса, карточка». Одна константа
// на строку, подкручивать глазами здесь. Время в миллисекундах от начала своего этапа, размеры в точках.
// ======================================================================================================================

// ---- Заставка загрузки (холодный старт, состояние AuthStarting)

/// Слово «Niysa» на заставке не анимируется: с первого кадра оно то же, что на `LaunchScreen.storyboard` (8М).

/// Дорожка прогресса под словом: ширина, высота, отступ от слова.
const double splashTrackWidth = 120;
const double splashTrackHeight = 2;
const double splashTrackGap = 28;

/// Заставка показывается не короче этого времени (чтобы анимация читалась); искусственных пауз сверх него нет.
const Duration splashMinShow = Duration(milliseconds: 700);

/// Честный прогресс: плавно идёт к [splashProgressCap] (постоянная времени [splashProgressTau]), а когда состояние готово, добегает до
/// 100% за [splashFinishRun].
const double splashProgressCap = 0.9;
const Duration splashProgressTau = Duration(milliseconds: 450);
const Duration splashFinishRun = Duration(milliseconds: 250);

// ---- Экран приветствия и разблокировки

// Числа эталона 8Е (`~/Desktop/app_screens/intro_8E/SPEC.md`) для экрана 390 × 844 pt; на других экранах положение берётся долями
// ширины и высоты (`intro_geometry.dart`), размеры (эмблема, шрифты) масштабируются на min(ширина / 390, высота / 844).

/// Размеры эталонного экрана.
const double introRefWidth = 390;
const double introRefHeight = 844;

/// Эмблема «Ni» сверху слева: сторона, скругление, слева и сверху от краёв экрана, рамка и заливка белым, размер «Ni» (доля стороны).
const double emblemSize = 68;
const double emblemRadius = 20;
const double emblemLeft = 31;
const double emblemTop = 109;
const double emblemBorderWidth = 1.3;
const double emblemBorderAlpha = 0.38;
const double emblemFillAlpha = 0.08;
const double emblemMonogramFactor = 0.49;

/// Появление эмблемы: длительность, масштаб в начале, размытие в начале (pt), кривая масштаба с лёгким перелётом.
const Duration emblemInDuration = Duration(milliseconds: 700);
const double emblemScaleFrom = 0.55;
const double emblemBlurFrom = 5;
const Curve emblemScaleCurve = Cubic(0.34, 1.56, 0.64, 1);

/// Приветствие: слева, верх первой строки, размеры строк, высота строки первой (она же сдвиг второй) и второй, зазор до клавиатуры.
const double greetingLeft = 31;
const double greetingLine1Top = 192;
const double greetingLine1Size = 22;
const double greetingLine2Size = 39;
const double greetingLine1Height = 1.3;
const double greetingLine2Height = 1.15;
const double greetingKeyboardGap = 12;

/// Блок кода под словами (8К, поправка к эталону 8Е): верх подписи «Введите код», верх точек, верх подсказки о попытках под точками,
/// верх первого ряда клавиш, диаметр клавиши, зазоры между клавишами по горизонтали и по вертикали (шаг = диаметр + зазор: 90 и 82), размеры
/// подписи, подсказки и точки, шаг между точками, отступ снизу до безопасной зоны. Блок клавиш по центру ширины (слева (390 − 250) / 2 = 70).
/// Верх блока берётся долей высоты экрана (сверху, не прижимается к низу), размеры умножаются на min(ширина / 390, высота / 844). На
/// низком экране, если блок не помещается над нижней безопасной зоной, сначала сжимается вертикальный зазор (до [introPadKeyGapYMin]),
/// потом клавиши.
const double introPadTitleTop = 302;
const double introPadDotsTop = 333;
const double introPadHintTop = 360;
const double introPadKeysTop = 414;
const double introPadKeySize = 70;
const double introPadKeyGapX = 20;
const double introPadKeyGapY = 12;
const double introPadKeyGapYMin = 4;
const double introPadTitleSize = 17;
const double introPadHintSize = 14;
const double introPadDotSize = 18;
const double introPadDotGap = 13;
const double introPadBottomMargin = 8;

/// Системное окно Face ID просят не раньше, чем через столько после начала показа приветствия (показ от него не зависит и идёт
/// параллельно); успех раньше конца показа ждёт его конца.
const Duration faceIdRequestDelay = Duration(milliseconds: 500);

/// Имя длиннее строки сжимается до этой доли размера, дальше переносится на вторую строку.
const double greetingNameMinScale = 0.72;

/// Побуквенное появление: длительность буквы, подъём (pt), размытие в начале (pt); старт и шаг первой и второй строки.
const Duration greetingLetterDuration = Duration(milliseconds: 650);
const double greetingLetterRise = 18;
const double greetingLetterBlur = 7;
const Duration greetingLine1Delay = Duration(milliseconds: 350);
const Duration greetingLine1Step = Duration(milliseconds: 34);
const Duration greetingLine2Delay = Duration(milliseconds: 550);
const Duration greetingLine2Step = Duration(milliseconds: 40);

/// Свечения фона (мягкие круги на радиальном градиенте): одна композиция для экрана и карточки. Центр в долях ширины и высоты
/// поверхности, диаметр в долях ширины, непрозрачность; градиент идёт от цвета к прозрачному на [glowFadeStop] радиуса.
const double glowOrangeX = 0.88;
const double glowOrangeY = 0.20;
const double glowOrangeSize = 0.95;
const double glowOrangeAlpha = 0.55;
const double glowBlueX = 0.10;
const double glowBlueY = 0.74;
const double glowBlueSize = 1.15;
const double glowBlueAlpha = 0.60;
const double glowTealX = 0.60;
const double glowTealY = 0.55;
const double glowTealSize = 0.60;
const double glowTealAlpha = 0.20;
const double glowFadeStop = 0.68;

/// Успех: непрозрачность всех свечений растёт в столько раз (потолок 1) за [successGlowDuration].
const double glowSuccessGain = 1.7;

/// Приветствие первого входа («добро пожаловать») держится столько, потом схлопывание.
const Duration firstGreetingHold = Duration(milliseconds: 1600);

/// Появление слоя приветствия после экранов первого входа (при разблокировке слой появляется сразу и непрозрачным).
const Duration greetingEntryFade = Duration(milliseconds: 160);

// ---- Клавиатура: клавиши выезжают волной

const Duration keyWaveStep = Duration(milliseconds: 35);
const double keyWaveStartScale = 0.55;
const Duration keyWaveDuration = Duration(milliseconds: 500);

// ---- Эффект успеха

/// Face ID: два кольца от точки под системным окном (центр по горизонтали, [successRingTop] от верха), масштаб 1 → [successRingScaleEnd]
/// с затуханием; второе с задержкой.
const double successRingTop = 78;
const double successRingScaleEnd = 8;
const Duration successRingDuration = Duration(milliseconds: 1100);
const Duration successRingStagger = Duration(milliseconds: 220);
const double successRingBaseRadius = 14;

/// Код: точки по очереди становятся зелёными, клавиши уходят вниз волной в обратном порядке, кольцо от ряда точек.
const Duration successDotStep = Duration(milliseconds: 70);
const Duration successKeyStep = Duration(milliseconds: 25);
const Duration successKeyDuration = Duration(milliseconds: 400);

/// Свечения при успехе: длительность роста непрозрачности ([glowSuccessGain]).
const Duration successGlowDuration = Duration(milliseconds: 700);

/// Пауза после вспышки до схлопывания.
const Duration successPause = Duration(milliseconds: 750);

// ---- Схлопывание, вариант A (пружина; эталон `~/Desktop/app_screens/intro_8E/collapse_A/`). Времена от начала схлопывания (T0 — слова
// и эмблема начинают уходить); SH = T0 + [collapseSpringStart] — старт пружины, от него отсчитывается всё остальное.

/// 1. Слова уходят вверх на [collapseWordsRise] pt за [collapseWordsUp] с затуханием, эмблема уменьшается на [collapseBadgeShrink] и гаснет
/// за [collapseBadgeOut].
const Duration collapseWordsUp = Duration(milliseconds: 350);
const double collapseWordsRise = 30;
const Duration collapseBadgeOut = Duration(milliseconds: 250);
const double collapseBadgeShrink = 0.1;

/// 2. Форма (непрозрачный бирюзовый прямоугольник) от всего экрана к карточке «Обзора» одной пружиной с коэффициентом затухания
/// [collapseSpringDamping] и частотой [collapseSpringOmega] (рад/с); старт через [collapseSpringStart] после T0. Радиус от радиуса экрана
/// [collapseScreenRadius] к [collapseCardRadius] не меньше [collapseMinRadius] и всегда не выше min(ширина, высота) / 2.
const Duration collapseSpringStart = Duration(milliseconds: 150);
const double collapseSpringDamping = 0.7;
const double collapseSpringOmega = 12;
const double collapseScreenRadius = 44;
const double collapseCardRadius = 22;
const double collapseMinRadius = 6;

/// Размеры макета карточки (на деле карточку берут у `HeroStage`, это запасные значения до первого кадра «Обзора»).
const double collapseCardHeight = 156;

/// 3. Усиление свечений (после успеха [glowSuccessGain]) держится до SH и возвращается к 1 за [collapseGlowReturn] по кривой 1 − (1 − u)³.
const Duration collapseGlowReturn = Duration(milliseconds: 900);

/// 4. Оранжевое свечение по краю формы: огибающая 1 до [collapseEdgeHold] от SH, потом линейно к 0 за [collapseEdgeFade] (вне 0…1200 мс
/// от SH ровно 0); интенсивность = огибающая × clamp([collapseEdgeBase] + [collapseEdgeSlope] × |1 − p|, 0, 1) × [collapseEdgeStrength].
/// Ореол (тень под формой): alpha [collapseHaloAlpha] × min(1, интенсивность), размытие [collapseHaloBlur] + [collapseHaloBlurGain] ×
/// интенсивность, распространение [collapseHaloSpread] + [collapseHaloSpreadGain] × интенсивность. Кромка: обводка [collapseRimWidth] pt,
/// alpha [collapseRimAlpha] × min(1, интенсивность).
const Duration collapseEdgeHold = Duration(milliseconds: 650);
const Duration collapseEdgeFade = Duration(milliseconds: 550);
const double collapseEdgeBase = 0.35;
const double collapseEdgeSlope = 3.5;
const double collapseEdgeStrength = 1.8;
const double collapseHaloAlpha = 0.55;
const double collapseHaloBlur = 10;
const double collapseHaloBlurGain = 34;
const double collapseHaloSpread = 2;
const double collapseHaloSpreadGain = 10;
const double collapseRimWidth = 3;
const double collapseRimAlpha = 0.85;

/// 5. «Обзор» (от SH, «open»): заголовок с [cascadeTitleStart], блоки под карточкой с [cascadeStart] и шагом [cascadeStep], каждый
/// [cascadeItemDuration] со сдвигом [cascadeRise] (у нижней панели [cascadeNavRise]); содержимое карточки: название с [contentStart]
/// на [contentTitleReveal], плитки с [contentStart] + [contentTileDelay] + [contentTileStep] × i на [contentTileDuration] со сдвигом
/// [contentTileRise] и счётчиком [contentCountUp], буквы логотипа с [contentStart] шагом [contentLogoLetterStep] на [contentLogoLetterDuration]
/// со сдвигом [contentLogoRise]; плашка над «ı» без капли: масштаб по X 0 → 1 пружиной [contentBarCurve] за [contentBarDuration] с
/// [contentBarStart].
const Duration cascadeTitleStart = Duration(milliseconds: 300);
const Duration cascadeStart = Duration(milliseconds: 150);
const Duration cascadeStep = Duration(milliseconds: 80);
const double cascadeRise = 22;
const double cascadeNavRise = 52;
const Duration cascadeItemDuration = Duration(milliseconds: 400);

/// Блок под карточкой не показывается, пока нижний край формы ниже его верха минус [cascadeFormGap]; полностью виден, когда край
/// выше на [cascadeFormGap] + [cascadeFormFade].
const double cascadeFormGap = 8;
const double cascadeFormFade = 16;
const Duration contentStart = Duration(milliseconds: 350);
const Duration contentTitleReveal = Duration(milliseconds: 300);
const Duration contentTileDelay = Duration(milliseconds: 100);
const Duration contentTileStep = Duration(milliseconds: 90);
const Duration contentTileDuration = Duration(milliseconds: 400);
const double contentTileRise = 12;
const Duration contentLogoLetterStep = Duration(milliseconds: 60);
const Duration contentLogoLetterDuration = Duration(milliseconds: 500);
const double contentLogoRise = 10;
const Duration contentStripeDraw = Duration(milliseconds: 500);
const Duration contentCountUp = Duration(milliseconds: 1000);
const Duration contentBarStart = Duration(milliseconds: 800);
const Duration contentBarDuration = Duration(milliseconds: 400);
const Curve contentBarCurve = Cubic(0.34, 1.56, 0.64, 1);

/// Без движения (`disableAnimations`) вместо всей хореографии плавная смена за это время.
const Duration reducedMotionFade = Duration(milliseconds: 200);

/// Сколько ещё ждать данные «Обзора» после паузы успеха, если они не готовы; потом схлопывание идёт как есть (скелетон или ошибка).
const Duration introDataWaitMax = Duration(milliseconds: 1200);

/// Плитки карточки: появление, когда данные пришли позже схлопывания (стандартная анимация карточки), и плавная смена высоты.
const Duration heroTileFade = Duration(milliseconds: 250);
const Duration heroCardResize = Duration(milliseconds: 250);

/// Плавный переход числа плитки от показанного к новому, когда обновление принесло другое значение (после набора цифр): не дольше 400 мс.
const Duration heroValueSwap = Duration(milliseconds: 300);

/// Сколько кадров должно пройти после смены экрана или возврата, прежде чем Flutter подтвердит нативной крышке, что кадр показан
/// (`confirmCoverScreenShown`): в первом роутер ведёт на нужный экран, второй — запас на то, что кадр дошёл до экрана.
const int coverConfirmFrames = 2;

// ======================================================================================================================
// Этап Б2: переходы между экранами и появление содержимого. Общие для всех экранов; «Уменьшить движение» и флаг анимаций тестов
// обнуляют их через `motionDuration` (`brand_transitions.dart`), у открытия внутреннего экрана вместо сдвига кросс-фейд
// [reduceMotionPageFade].
// ======================================================================================================================

/// Открытие внутреннего экрана: сдвиг справа налево в стиле iOS, нижняя страница уходит влево с параллаксом, свайп «назад» от левого края.
const Duration detailPushDuration = Duration(milliseconds: 450);

/// Закрытие внутреннего экрана («назад» или свайп).
const Duration detailPopDuration = Duration(milliseconds: 400);

/// Экраны вне оболочки вкладок («Оплата истекла», «Нет связи»): общее затухание при появлении и уходе.
const Duration statusScreenFade = Duration(milliseconds: 250);

/// Смена вкладки нижней панели: новая вкладка проступает над прежней.
const Duration tabSwitchFade = Duration(milliseconds: 200);
const Curve tabSwitchCurve = Curves.easeInOut;

/// Панель вкладок при открытии и закрытии внутреннего экрана: уходит вниз с затуханием вместе со сдвигом экрана и так же возвращается.
const Duration tabBarHideDuration = detailPushDuration;
const Duration tabBarShowDuration = detailPopDuration;
const Curve tabBarCurve = Curves.easeInOutCubic;

/// Появление содержимого вместо скелетона (и скелетона вместо ошибки и наоборот): перекрёстное затухание, высота меняется плавно за то же время.
const Duration contentFade = Duration(milliseconds: 220);
const Curve contentFadeCurve = Curves.easeOut;

/// Листание месяцев налогового календаря (свайп по сетке и стрелки): сетка нового месяца въезжает со стороны листания, прежняя уезжает,
/// высота сетки (5 или 6 недель) меняется за то же время. Жест засчитывается от [calendarSwipeMinDistance] pt смещения или
/// [calendarSwipeMinVelocity] pt/с. На границе диапазона месяцев сетка слегка подаётся в сторону жеста на [calendarNudgeDistance] pt и
/// возвращается за [calendarNudgeDuration] (мягкий отказ). Без движения смена мгновенная, подачи нет.
const Duration calendarSwipeDuration = Duration(milliseconds: 250);
const Curve calendarSwipeCurve = Curves.easeOutCubic;
const double calendarSwipeMinDistance = 40;
const double calendarSwipeMinVelocity = 300;
const double calendarNudgeDistance = 14;
const Duration calendarNudgeDuration = Duration(milliseconds: 220);

/// «Уменьшить движение»: открытие и закрытие внутреннего экрана простым кросс-фейдом без сдвига и без жеста.
const Duration reduceMotionPageFade = Duration(milliseconds: 150);

// ======================================================================================================================
// Этап Б3: графики. Общие для всех: круг, столбцы, линии и прогноз получают появление и переход этими константами; без движения
// (флаг тестов, «Уменьшить движение») рисуются сразу в конечном виде.
// ======================================================================================================================

/// Первое появление: круг рисуется по дуге от нуля, столбцы растут от нулевой линии, линии выводятся слева направо.
const Duration chartAppearDuration = Duration(milliseconds: 700);
const Curve chartAppearCurve = Curves.easeOutCubic;

/// Смена данных («Месяц / Год / Всё», другой период): сегменты круга перетекают из старых значений в новые, сумма в центре
/// меняется перекрёстным затуханием, столбцы и линии рисуются заново за то же время.
const Duration chartMorphDuration = Duration(milliseconds: 400);
const Curve chartMorphCurve = Curves.easeInOutCubic;
