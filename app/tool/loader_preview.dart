// Предпросмотр индикатора загрузки `MoneyLoader` и серых заглушек с бегущей полосой на телефоне. Отдельная точка входа со своим `main`: её не импортирует ни один файл из
// lib/, в сборку приложения (в том числе релизную: `flutter build` берёт lib/main.dart) она не попадает. Запуск без сервера и кода
// активации: `bash app/integration_test/run_on_phone.sh --loader-preview` (внутри `flutter run -t tool/loader_preview.dart --debug`).
// Анимация включена. Пять кнопок («₽», «диаграмма», «AI», «календарь», «щит») замораживают крупный индикатор на знаке
// целиком (чтобы рассмотреть форму; крупный индикатор 160 pt выше порога размера, буквы «AI» на нём тонкие), «Снова»
// запускает цикл. Ниже индикаторы тех размеров, что в приложении (28 внутри кнопки, 32 в кружке вытягивания, 40 на месте кнопки, 72 заставка и блокировка) и статичный ₽ — режим «Уменьшить движение»,
// затем примеры серых заглушек (карточка «Обзора», срок, список должников, область графика) и они же без полосы при «Уменьшить движение».
import 'package:app/app/money_loader.dart';
import 'package:app/app/skeleton_layouts.dart';
import 'package:app/app/theme.dart';
import 'package:flutter/material.dart';

void main() {
  moneyLoaderAnimationsEnabled = true;
  runApp(const LoaderPreviewApp());
}

class LoaderPreviewApp extends StatelessWidget {
  const LoaderPreviewApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Предпросмотр индикатора',
    debugShowCheckedModeBanner: false,
    theme: buildAppTheme(),
    home: const LoaderPreviewScreen(),
  );
}

class LoaderPreviewScreen extends StatefulWidget {
  const LoaderPreviewScreen({super.key});

  @override
  State<LoaderPreviewScreen> createState() => _LoaderPreviewScreenState();
}

class _LoaderPreviewScreenState extends State<LoaderPreviewScreen> {
  /// Знак, на котором крупный индикатор заморожен (индекс в наборе `MoneyLoader`: 0 — ₽, 1 — диаграмма, 2 — «AI» в квадрате, 3 — календарь,
  /// 4 — щит); `null` — идёт цикл.
  int? _frozen;

  static const double _big = 160;
  static const List<String> _glyphLabels = [
    '₽',
    'диаграмма',
    'AI',
    'календарь',
    'щит',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final caption = theme.textTheme.titleLarge;
    final frozen = _frozen;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text('MoneyLoader', style: theme.textTheme.headlineLarge),
            const SizedBox(height: 24),
            Center(
              child: frozen == null
                  ? const MoneyLoader(key: Key('preview-big'), size: _big)
                  : Semantics(
                      label: moneyLoaderLabel,
                      container: true,
                      child: ExcludeSemantics(
                        child: SizedBox.square(
                          key: const Key('preview-big'),
                          dimension: _big,
                          child: CustomPaint(
                            painter: MoneyLoaderPainter(
                              frame: () => MoneyLoaderFrame(frozen, 1),
                              color:
                                  theme.progressIndicatorTheme.color ??
                                  theme.colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: 12),
            Center(
              child: Text(
                frozen == null
                    ? 'Идёт цикл: все знаки по очереди'
                    : 'Знак ${_glyphLabels[frozen]} целиком',
                style: caption,
              ),
            ),
            const SizedBox(height: 24),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                for (var i = 0; i < _glyphLabels.length; i++)
                  FilledButton(
                    key: Key('freeze-$i'),
                    onPressed: () => setState(() => _frozen = i),
                    child: Text(_glyphLabels[i], style: caption),
                  ),
                OutlinedButton(
                  key: const Key('resume'),
                  onPressed: () => setState(() => _frozen = null),
                  child: Text('Снова', style: caption),
                ),
              ],
            ),
            const SizedBox(height: 32),
            Text('Размеры в приложении', style: caption),
            const SizedBox(height: 12),
            const _SizeRow(
              label: '28 pt: внутри кнопки («Войти»)',
              child: MoneyLoader.inButton(),
            ),
            const _SizeRow(
              label: '32 pt: кружок «потяни для обновления»',
              child: MoneyLoader.pull(),
            ),
            const _SizeRow(
              label: '40 pt: на месте кнопки («Проверить оплату»)',
              child: MoneyLoader.slot(),
            ),
            const _SizeRow(
              label: '72 pt: заставка и блокировка',
              child: MoneyLoader.screen(),
            ),
            const SizedBox(height: 8),
            // режим «Уменьшить движение»: тот же виджет без анимации, один статичный ₽
            MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: const _SizeRow(
                label: 'Уменьшить движение (72 pt)',
                child: MoneyLoader.screen(),
              ),
            ),
            const SizedBox(height: 32),
            Text('Заглушки загрузки (серые блоки с полосой)', style: caption),
            const SizedBox(height: 12),
            const InsightCardSkeleton(),
            const SizedBox(height: 12),
            const DeadlineCardSkeleton(),
            const SizedBox(height: 12),
            const _PlainCard(
              child: ChartCardSkeleton(areaHeight: 160, rows: 3),
            ),
            const SizedBox(height: 12),
            const _PlainCard(child: DebtorsSkeleton(rows: 3)),
            const SizedBox(height: 24),
            Text('Уменьшить движение: те же блоки без полосы', style: caption),
            const SizedBox(height: 12),
            MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: const InsightCardSkeleton(),
            ),
          ],
        ),
      ),
    );
  }
}

/// Белая карточка с рамкой, как у настоящих карточек «Графиков», вокруг заглушки без собственной оболочки.
class _PlainCard extends StatelessWidget {
  const _PlainCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(screenPadding),
    decoration: cardDecoration(context),
    child: child,
  );
}

class _SizeRow extends StatelessWidget {
  const _SizeRow({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        SizedBox(width: 96, child: Center(child: child)),
        const SizedBox(width: 16),
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.titleLarge),
        ),
      ],
    ),
  );
}
