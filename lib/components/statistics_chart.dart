//
//  statistics_chart.dart
//
//  Renders Telegram statistical graphs (TDLib `statisticalGraphData` JSON:
//  columns / types / names / colors / stacked / percentage). Supports
//  a selectable time window over the loaded data, tap-to-inspect values and
//  tap-to-zoom. Zoomed (finer granularity) views use a distinct palette so
//  the same metric is visually distinguishable at different granularities.
//

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../l10n/app_localizations.dart';
import 'navo_feedback.dart';

/// Parsed TDLib statistical graph JSON.
class StatsGraphData {
  StatsGraphData._();

  final List<String> seriesOrder = [];
  final Map<String, List<num>> columns = {};
  final Map<String, String> types = {};
  final Map<String, String> names = {};
  final Map<String, Color> colors = {};
  List<num> x = [];
  String zoomToken = '';
  bool yScaled = false;
  bool stacked = false;
  bool percentage = false;
  num? min;
  num? max;

  bool get isEmpty => x.isEmpty || seriesOrder.isEmpty;

  /// Returns a copy containing only points whose x (epoch milliseconds) lies
  /// inside [start, end] (inclusive). Returns null when the window is empty.
  /// Series metadata (types/names/colors/stacked/zoom) is preserved so the
  /// sliced chart renders identically to the full one.
  StatsGraphData? slice(DateTime start, DateTime end) {
    if (x.isEmpty) return null;
    final startMs = start.millisecondsSinceEpoch;
    final endMs = end.millisecondsSinceEpoch;
    final indices = <int>[];
    for (var i = 0; i < x.length; i++) {
      final v = x[i].toDouble();
      if (v >= startMs && v <= endMs) indices.add(i);
    }
    if (indices.isEmpty) return null;
    final out = StatsGraphData._();
    out.seriesOrder.addAll(seriesOrder);
    out.types.addAll(types);
    out.names.addAll(names);
    out.colors.addAll(colors);
    out.zoomToken = zoomToken;
    out.yScaled = yScaled;
    out.stacked = stacked;
    out.percentage = percentage;
    out.min = min;
    out.max = max;
    out.x = [for (final i in indices) x[i]];
    for (final entry in columns.entries) {
      final values = entry.value;
      out.columns[entry.key] = [for (final i in indices) values[i]];
    }
    return out.isEmpty ? null : out;
  }

  /// Returns a copy with every series value multiplied by [factor] (x axis
  /// unchanged) — used to convert nanoton revenue graphs into TON.
  StatsGraphData? scaled(double factor) {
    if (factor == 1 || x.isEmpty) return this;
    final out = StatsGraphData._();
    out.seriesOrder.addAll(seriesOrder);
    out.types.addAll(types);
    out.names.addAll(names);
    out.colors.addAll(colors);
    out.zoomToken = zoomToken;
    out.yScaled = yScaled;
    out.stacked = stacked;
    out.percentage = percentage;
    out.min = min;
    out.max = max;
    out.x = List.of(x);
    for (final entry in columns.entries) {
      out.columns[entry.key] = [for (final v in entry.value) v * factor];
    }
    return out.isEmpty ? null : out;
  }

  static StatsGraphData? tryParse(String json) {
    final trimmed = json.trim();
    if (trimmed.isEmpty) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;
    final raw = decoded;
    final data = StatsGraphData._();
    final columnsRaw = raw['columns'];
    if (columnsRaw is! List) return null;
    for (final column in columnsRaw) {
      if (column is! List || column.isEmpty) continue;
      final name = column.first;
      if (name is! String) continue;
      final values = <num>[];
      for (final v in column.skip(1)) {
        if (v is num) {
          values.add(v);
        } else if (v is String) {
          final parsed = num.tryParse(v);
          if (parsed != null) values.add(parsed);
        }
      }
      if (values.isEmpty) continue;
      if (name == 'x') {
        data.x = values;
        continue;
      }
      data.seriesOrder.add(name);
      data.columns[name] = values;
      final typesRaw = raw['types'];
      final type = typesRaw is Map ? typesRaw[name] : null;
      data.types[name] = type is String ? type : 'line';
      final namesRaw = raw['names'];
      final label = namesRaw is Map ? namesRaw[name] : null;
      data.names[name] = label is String ? label : name;
    }
    // Every series must be visually distinct: keep the server color when it
    // exists and is unique, otherwise assign the next unused palette color.
    final colorsRaw = raw['colors'];
    final provided = <String, Color>{};
    if (colorsRaw is Map) {
      for (final entry in colorsRaw.entries) {
        if (entry.key is! String) continue;
        final color = _parseColor(entry.value);
        if (color != null) provided[entry.key as String] = color;
      }
    }
    final usedColors = <Color>{};
    for (var i = 0; i < data.seriesOrder.length; i++) {
      final name = data.seriesOrder[i];
      var color = provided[name];
      if (color == null || usedColors.contains(color)) {
        var offset = 0;
        while (offset < 100 &&
            usedColors.contains(
              _defaultSeriesPalette[(i + offset) %
                  _defaultSeriesPalette.length],
            )) {
          offset++;
        }
        color =
            _defaultSeriesPalette[(i + offset) % _defaultSeriesPalette.length];
      }
      usedColors.add(color);
      data.colors[name] = color;
    }
    if (data.isEmpty) return null;
    // Telegram stats graph x values are Unix milliseconds (the official client
    // divides by 1000 when formatting). Older/newer mirrors may send seconds;
    // normalize to milliseconds so downstream date math is unambiguous.
    final firstX = data.x.first.toDouble();
    if (firstX != 0 && firstX < 1e12) {
      data.x = [for (final v in data.x) v * 1000];
    }
    final zoom = raw['zoom_token'];
    if (zoom is String) data.zoomToken = zoom;
    data.yScaled = raw['y_scaled'] == true;
    data.stacked = raw['stacked'] == true || raw['is_stacked'] == true;
    data.percentage = raw['percentage'] == true;
    final mn = raw['min'];
    if (mn is num) data.min = mn;
    final mx = raw['max'];
    if (mx is num) data.max = mx;
    return data;
  }

  static Color? _parseColor(Object? hex) {
    if (hex is String && hex.isNotEmpty) {
      final cleaned = hex.replaceFirst('#', '');
      if (cleaned.length == 6) {
        final value = int.tryParse(cleaned, radix: 16);
        if (value != null) return Color(0xFF000000 | value);
      }
    }
    return null;
  }

  static const _defaultSeriesPalette = [
    Color(0xFF3A8DFF),
    Color(0xFFED3B4D),
    Color(0xFF2BC06B),
    Color(0xFFE3A13A),
    Color(0xFF8E6EFE),
    Color(0xFF00B3A4),
    Color(0xFFFF5CA8),
    Color(0xFF5C9DFF),
    Color(0xFFFF8C42),
    Color(0xFF9A6BFF),
    Color(0xFF4CB94C),
    Color(0xFFD45D9A),
  ];
}

/// Compactly formats counts the way Telegram stats do (1.2K / 3.4M).
String formatCompactCount(num value) {
  final v = value.toDouble();
  if (v.abs() >= 1000000000) {
    return '${(v / 1000000000).toStringAsFixed(1)}B';
  }
  if (v.abs() >= 1000000) {
    return '${(v / 1000000).toStringAsFixed(1)}M';
  }
  if (v.abs() >= 1000) {
    return '${(v / 1000).toStringAsFixed(1)}K';
  }
  if (v == v.roundToDouble()) return v.toInt().toString();
  return v.toStringAsFixed(1);
}

/// Formats a growth-rate percentage like "+12.5%".
String formatGrowthPercent(double value) {
  final sign = value > 0 ? '+' : '';
  final abs = value.abs();
  if (abs >= 100) return '$sign${abs.round()}%';
  if (abs >= 10) return '$sign${abs.toStringAsFixed(1)}%';
  return '$sign${abs.toStringAsFixed(2)}%';
}

class StatisticsChart extends StatefulWidget {
  const StatisticsChart({
    super.key,
    required this.data,
    this.height = 190,
    this.zoomLoader,
    this.valueFormatter,
    this.showRangeTimeline = true,
    this.showTimelineLabels = true,
    this.fallbackColors = const [
      Color(0xFF3A8DFF),
      Color(0xFFED3B4D),
      Color(0xFF2BC06B),
      Color(0xFFE3A13A),
      Color(0xFF8E6EFE),
      Color(0xFF00B3A4),
    ],
  });

  final StatsGraphData data;
  final double height;

  /// Loads a zoomed graph via TDLib `getStatisticalGraph(token, x)`.
  /// When null, tapping the chart only inspects values (no zoom).
  final Future<StatsGraphData?> Function(String token, int x)? zoomLoader;

  /// Overrides the default compact K/M formatting for axis and tooltip values
  /// (used for precise TON revenue charts).
  final String Function(num value)? valueFormatter;

  /// Hides the draggable range timeline (fixed-window charts such as the
  /// two-week ad-impressions comparison don't need free range selection).
  final bool showRangeTimeline;

  /// Hides the date range text above the timeline (used when the graph x is
  /// hour-based and date labels render incorrectly, e.g. "Jan 1").
  final bool showTimelineLabels;
  final List<Color> fallbackColors;

  @override
  State<StatisticsChart> createState() => _StatisticsChartState();
}

class _StatisticsChartState extends State<StatisticsChart> {
  int? _selectedIndex;
  bool _focused = false;

  void _step(int delta) {
    final last = _effectiveEnd - _effectiveStart;
    if (last < 0) return;
    final index = _selectedIndex;
    setState(
      () => _selectedIndex = index == null
          ? (delta > 0 ? 0 : last)
          : (index + delta).clamp(0, last),
    );
  }

  StatsGraphData? _displayed;
  final List<StatsGraphData> _zoomHistory = [];
  final List<(int?, int?)> _selectionHistory = [];
  int? _startIndex;
  int? _endIndex;
  bool _baseSelectionInitialized = false;
  bool _zooming = false;

  StatsGraphData get _data => _displayed ?? widget.data;

  @override
  Widget build(BuildContext context) {
    final visible = _visibleSlices();
    final n = visible.x.length;
    if (n == 0) {
      return Column(
        children: [
          if (_zoomHistory.isNotEmpty) _zoomOutButton(context),
          SizedBox(
            height: widget.height,
            child: Center(
              child: Text(
                _emptyLabel(context),
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      );
    }
    final legend = _legend(visible);
    final tooltip = _selectedIndex != null ? _tooltipRow(visible) : null;
    final axisMax = _axisMax(visible);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_zoomHistory.isNotEmpty) _zoomOutButton(context),
        if (legend != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
            child: Wrap(spacing: 14, runSpacing: 4, children: legend),
          ),
        if (tooltip != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Semantics(liveRegion: true, child: tooltip),
          ),
        SizedBox(
          height: widget.height,
          width: double.infinity,
          child: Stack(
            children: [
              Positioned.fill(
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                        _step(-1),
                    const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                        _step(1),
                    const SingleActivator(
                      LogicalKeyboardKey.enter,
                      includeRepeats: false,
                    ): _requestZoom,
                  },
                  child: Focus(
                    onFocusChange: (value) => setState(() => _focused = value),
                    child: Semantics(
                      onIncrease: () => _step(1),
                      onDecrease: () => _step(-1),
                      child: DecoratedBox(
                        position: DecorationPosition.foreground,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: _focused
                              ? Border.all(
                                  color: Theme.of(context).colorScheme.primary,
                                  width: 2,
                                )
                              : null,
                        ),
                        child: MouseRegion(
                          key: const ValueKey('statsPlot'),
                          cursor: SystemMouseCursors.precise,
                          onHover: (event) => _selectAt(event.localPosition),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapDown: (details) =>
                                _selectAt(details.localPosition),
                            onTapUp: (_) => _requestZoom(),
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: _ChartPainter(
                                  data: visible,
                                  axisMax: axisMax,
                                  valueFormatter: widget.valueFormatter,
                                  seriesColors: {
                                    for (final name in _data.seriesOrder)
                                      name: _effectiveColor(name),
                                  },
                                  selectedIndex: _selectedIndex,
                                  gridColor: Theme.of(context)
                                      .colorScheme
                                      .onSurface
                                      .withValues(alpha: 0.08),
                                  labelFont: DefaultTextStyle.of(
                                    context,
                                  ).style.fontFamily,
                                  labelColor: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (_zooming) const Center(child: NavoBusyIndicator(size: 22)),
            ],
          ),
        ),
        if (widget.showRangeTimeline &&
            visible.length >= 2 &&
            _data.x.length >= 2)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: _RangeTimeline(
              x: _data.x,
              showLabels: widget.showTimelineLabels,
              startIndex: _effectiveStart,
              endIndex: _effectiveEnd,
              onStartChanged: _setStart,
              onEndChanged: _setEnd,
              onRangeChanged: _setRange,
            ),
          ),
      ],
    );
  }

  /// Applies a whole-window move (both handles together) in a single
  /// [setState], keeping the current window width while clamping to the data.
  void _setRange(int start, int end) {
    final n = _data.x.length;
    if (n < 2) return;
    final s = start.clamp(0, n - 2);
    var e = end.clamp(1, n - 1);
    if (e <= s) e = s + 1;
    if (s != _startIndex || e != _endIndex) {
      setState(() {
        _selectedIndex = null;
        _startIndex = s;
        _endIndex = e;
      });
    }
  }

  int get _effectiveStart {
    final n = _data.x.length;
    final start = _startIndex ?? 0;
    return start.clamp(0, n - 1);
  }

  int get _effectiveEnd {
    final n = _data.x.length;
    final end = _endIndex ?? n - 1;
    return end.clamp(0, n - 1);
  }

  void _setStart(int value) {
    final n = _data.x.length;
    if (n < 2) return;
    final max = _effectiveEnd - 1;
    final index = value.clamp(0, max);
    if (index != _startIndex) {
      setState(() {
        _selectedIndex = null;
        _startIndex = index;
      });
    }
  }

  void _setEnd(int value) {
    final n = _data.x.length;
    if (n < 2) return;
    final min = _effectiveStart + 1;
    final index = value.clamp(min, n - 1);
    if (index != _endIndex) {
      setState(() {
        _selectedIndex = null;
        _endIndex = index;
      });
    }
  }

  /// Default selection: [start of current month, now], intersected with the
  /// available data; falls back to the full range when the month window has
  /// fewer than two data points.
  void _initDefaultSelection() {
    final x = _data.x;
    if (x.length < 2) return;
    final now = DateTime.now();
    final monthStartMs = DateTime(now.year, now.month).millisecondsSinceEpoch;
    final nowMs = now.millisecondsSinceEpoch;
    var start = 0;
    var end = x.length - 1;
    for (var i = 0; i < x.length; i++) {
      if (x[i].toDouble() >= monthStartMs) {
        start = i;
        break;
      }
    }
    for (var i = x.length - 1; i >= 0; i--) {
      if (x[i].toDouble() <= nowMs) {
        end = i;
        break;
      }
    }
    if (end - start + 1 < 2) {
      start = 0;
      end = x.length - 1;
    }
    _startIndex = start;
    _endIndex = end;
  }

  void _selectAt(Offset position) {
    final size = context.size;
    if (size == null) return;
    final n = _effectiveEnd - _effectiveStart + 1;
    if (n < 1) return;
    final innerWidth = math.max(
      1.0,
      size.width - _ChartPainter.leftPad - _ChartPainter.rightPad,
    );
    final ratio = (position.dx - _ChartPainter.leftPad) / innerWidth;
    final index = (ratio.clamp(0.0, 1.0) * (n - 1)).round();
    if (_selectedIndex != index) setState(() => _selectedIndex = index);
  }

  Future<void> _requestZoom() async {
    final loader = widget.zoomLoader;
    if (loader == null || _zooming) return;
    final data = _data;
    if (data.zoomToken.isEmpty) return;
    final index = _selectedIndex;
    final range = (_effectiveStart, _effectiveEnd);
    if (index == null || index < 0 || range.$1 + index > range.$2) return;
    final x = data.x[range.$1 + index].toInt();
    setState(() => _zooming = true);
    StatsGraphData? zoomed;
    try {
      zoomed = await loader(data.zoomToken, x);
    } finally {
      if (mounted) setState(() => _zooming = false);
    }
    if (!mounted ||
        data != _data ||
        zoomed == null ||
        zoomed.isEmpty ||
        range != (_effectiveStart, _effectiveEnd)) {
      return;
    }
    setState(() {
      _selectionHistory.add((_startIndex, _endIndex));
      _zoomHistory.add(data);
      _displayed = zoomed;
      _startIndex = null;
      _endIndex = null;
      _selectedIndex = null;
    });
  }

  void _zoomOut() {
    if (_zoomHistory.isEmpty) return;
    setState(() {
      final previous = _zoomHistory.removeLast();
      _displayed = _zoomHistory.isEmpty ? null : previous;
      final selection = _selectionHistory.removeLast();
      _startIndex = selection.$1;
      _endIndex = selection.$2;
      _selectedIndex = null;
    });
  }

  Widget _zoomOutButton(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: TextButton(
          onPressed: _zoomOut,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              AppStrings.t(AppStringKeys.channelStatsZoomOut),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSecondaryContainer,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Slice the raw columns to the currently selected index range.
  _VisibleSlices _visibleSlices() {
    final data = _data;
    final all = data.x;
    if (all.isEmpty) return _VisibleSlices._(data, all, data.seriesOrder);
    if (_displayed == null && !_baseSelectionInitialized) {
      _baseSelectionInitialized = true;
      _initDefaultSelection();
    }
    final start = _effectiveStart;
    final end = _effectiveEnd;
    return _VisibleSlices._(
      data,
      all.sublist(start, end + 1),
      data.seriesOrder,
      start,
    );
  }

  List<Widget>? _legend(_VisibleSlices slices) {
    final data = _data;
    if (data.seriesOrder.isEmpty) return null;
    final textStyle = TextStyle(
      fontSize: 12,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return [
      for (var i = 0; i < data.seriesOrder.length; i++)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: _effectiveColor(data.seriesOrder[i]),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
            Text(data.names[data.seriesOrder[i]] ?? '', style: textStyle),
          ],
        ),
    ];
  }

  Widget _tooltipRow(_VisibleSlices slices) {
    final data = _data;
    final index = _selectedIndex!;
    if (index < 0 || index >= slices.x.length) return const SizedBox.shrink();
    final date = DateTime.fromMillisecondsSinceEpoch(slices.x[index].toInt());
    final format = _isZoomed
        ? DateFormat('MMM d, HH:mm')
        : DateFormat('MMM d, yyyy');
    final textStyle = TextStyle(
      fontSize: 12,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final parts = <String>[
      format.format(date),
      for (final name in slices.order)
        '${data.names[name] ?? name}: ${_formatValue(slices.valueAt(name, index))}',
    ];
    return Text(parts.join('  ·  '), style: textStyle);
  }

  String _formatValue(num value) =>
      (widget.valueFormatter ?? formatCompactCount)(value);

  bool get _isZoomed => _displayed != null;

  /// Zoomed views show the same metric at a finer granularity; use a distinct
  /// palette so users can tell the granularity apart at a glance.
  Color _effectiveColor(String name) {
    final data = _data;
    final index = data.seriesOrder.indexOf(name);
    if (index < 0) return const Color(0xFF3A8DFF);
    if (_isZoomed) return _zoomedPalette[index % _zoomedPalette.length];
    return data.colors[name] ??
        widget.fallbackColors[index % widget.fallbackColors.length];
  }

  static const _zoomedPalette = [
    Color(0xFF00B3A4),
    Color(0xFFFF8C42),
    Color(0xFF9A6BFF),
    Color(0xFFFF5CA8),
    Color(0xFF4ECB71),
    Color(0xFF5C9DFF),
  ];

  double _axisMax(_VisibleSlices slices) {
    final data = _data;
    if (data.percentage) return 100;
    if (data.max != null) return data.max!.toDouble();
    var maxValue = 0.0;
    for (final name in slices.order) {
      for (final v in slices.series(name)) {
        if (v > maxValue) maxValue = v.toDouble();
      }
    }
    return maxValue <= 0 ? 1.0 : maxValue;
  }

  String _emptyLabel(BuildContext context) {
    return AppStrings.t(AppStringKeys.channelStatsEmpty);
  }
}

class _VisibleSlices {
  _VisibleSlices._(this._data, this.x, this.order, [this.offset = 0]);
  final int offset;

  final StatsGraphData _data;
  final List<num> x;
  final List<String> order;

  int get length => x.length;

  List<num> series(String name) {
    final all = _data.columns[name];
    if (all == null) return const [];
    if (offset == 0 && length == all.length) return all;
    if (offset >= all.length) return const [];
    return all.sublist(offset, math.min(offset + length, all.length));
  }

  double valueAt(String name, int index) {
    final values = _data.columns[name];
    if (values == null ||
        index < 0 ||
        index >= length ||
        offset + index >= values.length) {
      return 0;
    }
    return values[offset + index].toDouble();
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.data,
    required this.axisMax,
    this.valueFormatter,
    required this.seriesColors,
    required this.gridColor,
    required this.labelColor,
    required this.labelFont,
    this.selectedIndex,
  });

  static const leftPad = 44.0;
  static const rightPad = 8.0;
  static const topPad = 8.0;
  static const bottomPad = 18.0;

  final _VisibleSlices data;
  final double axisMax;
  final String Function(num value)? valueFormatter;
  final Map<String, Color> seriesColors;
  final Color gridColor;
  final Color labelColor;
  final String? labelFont;
  final int? selectedIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final n = data.length;
    if (n == 0) return;
    final innerWidth = size.width - leftPad - rightPad;
    final innerHeight = size.height - topPad - bottomPad;
    if (innerWidth <= 0 || innerHeight <= 0) return;

    double xFor(int i) =>
        leftPad + (n == 1 ? innerWidth / 2 : i / (n - 1) * innerWidth);
    double yFor(double v) =>
        topPad + innerHeight - (v / axisMax).clamp(0.0, 1.0) * innerHeight;

    // Horizontal grid + y labels.
    const gridLines = 4;
    for (var g = 0; g <= gridLines; g++) {
      final fraction = g / gridLines;
      final y = topPad + innerHeight * fraction;
      canvas.drawLine(
        Offset(leftPad, y),
        Offset(size.width - rightPad, y),
        Paint()
          ..color = gridColor
          ..strokeWidth = 1,
      );
      final value = axisMax * (1 - fraction);
      _paintText(
        canvas,
        (valueFormatter ?? formatCompactCount)(value),
        Offset(leftPad - 5, y - 6),
        labelColor,
        alignRight: true,
      );
    }

    // X labels (first / last).
    final dateFormat = DateFormat('MMM d');
    _paintText(
      canvas,
      dateFormat.format(
        DateTime.fromMillisecondsSinceEpoch(data.x.first.toInt()),
      ),
      Offset(leftPad, size.height - 14),
      labelColor,
    );
    _paintText(
      canvas,
      dateFormat.format(
        DateTime.fromMillisecondsSinceEpoch(data.x.last.toInt()),
      ),
      Offset(size.width - rightPad, size.height - 14),
      labelColor,
      alignRight: true,
    );

    // Series. Bar charts (StackBar / Bar) render columns; everything else
    // renders lines (area columns get a translucent fill).
    final isBarChart = data.order.any(
      (name) => data._data.types[name] == 'bar',
    );
    final cumulative = List<double>.filled(n, 0);
    if (isBarChart) {
      final barWidth = math.max(2.0, innerWidth / n * 0.65);
      for (var i = 0; i < n; i++) {
        var bottom = 0.0;
        for (final name in data.order) {
          var v = data.valueAt(name, i);
          if (data._data.percentage) {
            final total = data.order
                .map((s) => data.valueAt(s, i))
                .fold<double>(0, (a, b) => a + b);
            v = total <= 0 ? 0 : v / total * 100;
          }
          final base = data._data.stacked ? bottom : 0.0;
          if (data._data.stacked) bottom += v;
          final top = yFor(base + v);
          final bottomY = yFor(base);
          canvas.drawRect(
            Rect.fromLTRB(
              xFor(i) - barWidth / 2,
              top,
              xFor(i) + barWidth / 2,
              bottomY,
            ),
            Paint()..color = _colorFor(name),
          );
        }
      }
    } else {
      for (final name in data.order) {
        final values = data.series(name);
        final color = _colorFor(name);
        final points = <Offset>[];
        for (var i = 0; i < n; i++) {
          var v = i < values.length ? values[i].toDouble() : 0;
          if (data._data.percentage) {
            final total = data.order
                .map((s) => data.valueAt(s, i))
                .fold<double>(0, (a, b) => a + b);
            v = total <= 0 ? 0 : v / total * 100;
          }
          final bottom = data._data.stacked ? cumulative[i] : 0.0;
          if (data._data.stacked) cumulative[i] += v;
          points.add(Offset(xFor(i), yFor(bottom + v)));
        }
        final line = Path()..moveTo(points.first.dx, points.first.dy);
        for (final p in points.skip(1)) {
          line.lineTo(p.dx, p.dy);
        }
        if (data._data.types[name] == 'area') {
          final area = Path.from(line)
            ..lineTo(points.last.dx, yFor(0))
            ..lineTo(points.first.dx, yFor(0))
            ..close();
          canvas.drawPath(area, Paint()..color = color.withValues(alpha: 0.28));
        }
        canvas.drawPath(
          line,
          Paint()
            ..color = color
            ..strokeWidth = 2
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round,
        );
      }
    }

    // Selected point marker.
    final sel = selectedIndex;
    if (sel != null && sel >= 0 && sel < n) {
      final x = xFor(sel);
      if (isBarChart) {
        canvas.drawLine(
          Offset(x, topPad),
          Offset(x, topPad + innerHeight),
          Paint()
            ..color = labelColor
            ..strokeWidth = 1,
        );
      } else {
        var yBottom = 0.0;
        for (final name in data.order) {
          final v = data.valueAt(name, sel);
          if (data._data.stacked) yBottom += v;
          final y = yFor(data._data.stacked ? yBottom : v);
          canvas.drawCircle(Offset(x, y), 3, Paint()..color = _colorFor(name));
        }
      }
    }
  }

  Color _colorFor(String name) {
    return seriesColors[name] ?? const Color(0xFF3A8DFF);
  }

  void _paintText(
    Canvas canvas,
    String text,
    Offset anchor,
    Color color, {
    bool alignRight = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontFamily: labelFont, fontSize: 10, color: color),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    painter.paint(
      canvas,
      alignRight ? anchor - Offset(painter.width, 0) : anchor,
    );
    painter.dispose();
  }

  @override
  bool shouldRepaint(_ChartPainter oldDelegate) =>
      oldDelegate.data != data ||
      oldDelegate.axisMax != axisMax ||
      oldDelegate.seriesColors != seriesColors ||
      oldDelegate.selectedIndex != selectedIndex ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.labelFont != labelFont ||
      oldDelegate.labelColor != labelColor;
}

/// Video-editor style dual-handle timeline: drag the two handles to select the
/// visible time window. The track spans the full loaded data; the highlighted
/// region is the current selection.
class _RangeTimeline extends StatefulWidget {
  const _RangeTimeline({
    required this.x,
    this.showLabels = true,
    required this.startIndex,
    required this.endIndex,
    required this.onStartChanged,
    required this.onEndChanged,
    required this.onRangeChanged,
  });

  final List<num> x;
  final bool showLabels;
  final int startIndex;
  final int endIndex;
  final ValueChanged<int> onStartChanged;
  final ValueChanged<int> onEndChanged;
  final void Function(int start, int end) onRangeChanged;

  @override
  State<_RangeTimeline> createState() => _RangeTimelineState();
}

enum _TimelineDragMode { start, end, move }

class _TimelineDragSession {
  const _TimelineDragSession({
    required this.mode,
    required this.startIndex,
    required this.endIndex,
    required this.pointerIndex,
  });

  final _TimelineDragMode mode;
  final int startIndex;
  final int endIndex;

  /// Data column the pointer grabbed at drag start; used as the anchor for
  /// whole-window moves so the window tracks the finger without drift.
  final int pointerIndex;
}

class _RangeTimelineState extends State<_RangeTimeline> {
  _TimelineDragSession? _session;

  static const _handleWidth = 11.0;
  static const _handleHeight = 22.0;
  static const _trackHeight = 28.0;

  /// Hit radius around each handle (px). Wider than the visual handle so the
  /// timeline is easy to grab on touch screens.
  static const _grabRadius = 24.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final n = widget.x.length;
    if (n < 2) return const SizedBox.shrink();
    final start = widget.startIndex.clamp(0, n - 1);
    final end = widget.endIndex.clamp(0, n - 1);
    final labelStyle = TextStyle(fontSize: 10, color: scheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showLabels)
          Center(
            child: Text(
              '${_date(widget.x[start])} — ${_date(widget.x[end])}',
              style: TextStyle(fontSize: 11, color: scheme.onSurface),
            ),
          ),
        const SizedBox(height: 5),
        SizedBox(
          height: _trackHeight,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              if (width <= 0) return const SizedBox.shrink();
              final span = n - 1;
              final startX = start / span * width;
              final endX = end / span * width;
              const trackTop = (_trackHeight - 3) / 2;
              final dragging = _session != null;
              return MouseRegion(
                cursor: SystemMouseCursors.resizeLeftRight,
                child: GestureDetector(
                  key: const ValueKey('statsRangeTrack'),
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (details) =>
                      _beginDrag(details.localPosition.dx, width, start, end),
                  onHorizontalDragUpdate: (details) =>
                      _updateDrag(details.localPosition.dx, width),
                  onHorizontalDragEnd: (_) => _endDrag(),
                  onHorizontalDragCancel: _endDrag,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // Full-range track.
                      Positioned(
                        top: trackTop,
                        left: 0,
                        right: 0,
                        child: Container(
                          height: 3,
                          decoration: BoxDecoration(
                            color: scheme.outlineVariant,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      // Selected region (slightly thicker while dragging).
                      Positioned(
                        top: trackTop,
                        left: startX,
                        width: math.max(0, endX - startX),
                        child: Container(
                          height: dragging ? 4 : 3,
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      // Start handle.
                      Positioned(
                        left: startX - _handleWidth / 2,
                        top: (_trackHeight - _handleHeight) / 2,
                        child: _handle(
                          scheme,
                          active:
                              dragging &&
                              _session!.mode == _TimelineDragMode.start,
                        ),
                      ),
                      // End handle.
                      Positioned(
                        left: endX - _handleWidth / 2,
                        top: (_trackHeight - _handleHeight) / 2,
                        child: _handle(
                          scheme,
                          active:
                              dragging &&
                              _session!.mode == _TimelineDragMode.end,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(_date(widget.x.first), style: labelStyle),
            Text(_date(widget.x.last), style: labelStyle),
          ],
        ),
      ],
    );
  }

  /// Maps a pointer x to the nearest data column.
  int _indexForDx(double dx, double width, int n) {
    final span = n - 1;
    final ratio = (dx / width).clamp(0.0, 1.0);
    return (ratio * span).round().clamp(0, n - 1);
  }

  void _beginDrag(double dx, double width, int start, int end) {
    final n = widget.x.length;
    if (n < 2) return;
    final startX = start / (n - 1) * width;
    final endX = end / (n - 1) * width;
    final _TimelineDragMode mode;
    if (dx >= startX - _grabRadius && dx <= startX + _grabRadius) {
      mode = _TimelineDragMode.start;
    } else if (dx >= endX - _grabRadius && dx <= endX + _grabRadius) {
      mode = _TimelineDragMode.end;
    } else if (dx > startX && dx < endX) {
      mode = _TimelineDragMode.move;
    } else {
      mode = dx <= startX ? _TimelineDragMode.start : _TimelineDragMode.end;
    }
    setState(() {
      _session = _TimelineDragSession(
        mode: mode,
        startIndex: start,
        endIndex: end,
        pointerIndex: _indexForDx(dx, width, n),
      );
    });
  }

  void _updateDrag(double dx, double width) {
    final session = _session;
    if (session == null) return;
    final n = widget.x.length;
    final target = _indexForDx(dx, width, n);
    switch (session.mode) {
      case _TimelineDragMode.start:
        widget.onStartChanged(target.clamp(0, session.endIndex - 1));
      case _TimelineDragMode.end:
        widget.onEndChanged(target.clamp(session.startIndex + 1, n - 1));
      case _TimelineDragMode.move:
        final delta = target - session.pointerIndex;
        var newStart = session.startIndex + delta;
        var newEnd = session.endIndex + delta;
        if (newStart < 0) {
          newEnd -= newStart;
          newStart = 0;
        }
        if (newEnd > n - 1) {
          newStart -= newEnd - (n - 1);
          newEnd = n - 1;
        }
        newStart = newStart.clamp(0, n - 2);
        newEnd = newEnd.clamp(1, n - 1);
        if (newEnd <= newStart) return;
        widget.onRangeChanged(newStart, newEnd);
    }
  }

  void _endDrag() {
    if (_session == null) return;
    setState(() => _session = null);
  }

  Widget _handle(ColorScheme scheme, {required bool active}) {
    return Transform.scale(
      scale: active ? 1.12 : 1.0,
      child: Container(
        width: _handleWidth,
        height: _handleHeight,
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: scheme.primary, width: active ? 2.0 : 1.5),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.15),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Center(
          child: Container(
            width: 2,
            height: 10,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(1),
            ),
          ),
        ),
      ),
    );
  }

  String _date(num seconds) {
    return DateFormat(
      'MMM d',
    ).format(DateTime.fromMillisecondsSinceEpoch(seconds.toInt()));
  }
}
