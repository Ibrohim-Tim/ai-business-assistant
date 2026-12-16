import 'package:flutter/material.dart';

import '../money_loader.dart' show moneyLoaderAnimationsEnabled;

/// Сколько строк строится в первом кадре и сколько добавляется за каждый следующий кадр.
const int chunkedInitialRows = 10;
const int chunkedRowsPerFrame = 10;

/// Колонка из [count] строк, которая строится по частям: первые [initial] строк в первом кадре, дальше по [perFrame] строк за кадр, пока
/// не соберутся все. Вид и порядок те же, что у обычной `Column`; отличие только во времени: список в сотню строк с тяжёлой строкой
/// (кнопка, семантика) не строится одним кадром и не вешает экран при открытии.
///
/// Достройка идёт только новыми строками: уже построенные виджеты остаются теми же объектами и в следующих кадрах не перестраиваются
/// (иначе каждый кадр стоил бы дороже предыдущего). Любое обновление снаружи (новые данные, «Ещё N») строит видимые строки заново.
/// Без анимаций (флаг тестов [moneyLoaderAnimationsEnabled]) все строки строятся сразу, поэтому тесты
/// экранов не ждут кадров.
class ChunkedColumn extends StatefulWidget {
  const ChunkedColumn({
    super.key,
    required this.count,
    required this.itemBuilder,
    this.initial = chunkedInitialRows,
    this.perFrame = chunkedRowsPerFrame,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  }) : assert(initial > 0 && perFrame > 0);

  final int count;
  final IndexedWidgetBuilder itemBuilder;
  final int initial;
  final int perFrame;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  State<ChunkedColumn> createState() => _ChunkedColumnState();
}

class _ChunkedColumnState extends State<ChunkedColumn> {
  late int _shown = moneyLoaderAnimationsEnabled
      ? widget.initial
      : widget.count;
  bool _scheduled = false;

  /// Построенные строки по порядку: достройка добавляет в конец, обновление снаружи очищает.
  final List<Widget> _built = [];

  @override
  void didUpdateWidget(ChunkedColumn old) {
    super.didUpdateWidget(old);
    _built.clear();
  }

  int get _visible => _shown < widget.count ? _shown : widget.count;

  void _scheduleNext() {
    if (_scheduled || _visible >= widget.count) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      setState(() => _shown = _visible + widget.perFrame);
    });
  }

  @override
  Widget build(BuildContext context) {
    _scheduleNext();
    final visible = _visible;
    while (_built.length < visible) {
      _built.add(widget.itemBuilder(context, _built.length));
    }
    return Column(
      crossAxisAlignment: widget.crossAxisAlignment,
      children: _built,
    );
  }
}
