import 'package:flutter/material.dart';

import 'ui.dart';

/// Returns only adjacent recorded point pairs, so a missing visit breaks a line.
List<(int, int)> ophthalmicTrendLineSegments(List<double?> values) => [
  for (var index = 1; index < values.length; index++)
    if (values[index - 1] != null && values[index] != null) (index - 1, index),
];

/// Displays only explicitly labelled measurements saved in visit notes.
class OphthalmicTrendCard extends StatelessWidget {
  const OphthalmicTrendCard({
    super.key,
    required this.patientName,
    required this.visits,
    this.notice = '',
  });

  final String patientName;
  final List<Map<String, dynamic>> visits;
  final String notice;

  @override
  Widget build(BuildContext context) {
    final orderedVisits = [...visits]
      ..sort(
        (a, b) =>
            '${a['created_at'] ?? ''}'.compareTo('${b['created_at'] ?? ''}'),
      );
    final charts = <_MetricChart>[];
    for (final metric in _metrics) {
      final series = <_TrendSeries>[];
      for (final side in _sides) {
        final values = <double?>[];
        for (final visit in orderedVisits) {
          final measurements = _map(visit['measurements']);
          final reading = _map(measurements[metric.key])[side.key];
          values.add(
            reading is num &&
                    reading.isFinite &&
                    reading >= metric.minimum &&
                    reading <= metric.maximum
                ? reading.toDouble()
                : null,
          );
        }
        if (values.any((value) => value != null)) {
          series.add(
            _TrendSeries(
              label: '${side.label}（${metric.unit}）',
              color: side.color,
              values: values,
            ),
          );
        }
      }
      if (series.isNotEmpty) {
        charts.add(_MetricChart(metric: metric, series: series));
      }
    }

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$patientName · 随访趋势',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          const Text(
            '按记录日期展示眼压与视力数值，不做诊断或趋势分级。',
            style: TextStyle(fontSize: 12, color: QingColors.muted),
          ),
          const SizedBox(height: 12),
          if (charts.isEmpty)
            const Text('尚无可绘制的明确标注数值。')
          else
            for (var index = 0; index < charts.length; index++) ...[
              if (index > 0) const Divider(height: 24),
              _MetricTrend(chart: charts[index], visits: orderedVisits),
            ],
          if (notice.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              notice,
              style: const TextStyle(fontSize: 11, color: QingColors.muted),
            ),
          ],
        ],
      ),
    );
  }

  static Map<String, dynamic> _map(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : {};
}

class _MetricTrend extends StatelessWidget {
  const _MetricTrend({required this.chart, required this.visits});

  final _MetricChart chart;
  final List<Map<String, dynamic>> visits;

  @override
  Widget build(BuildContext context) {
    final dates = visits
        .map((visit) => _TrendPainter.dateLabel(visit['created_at']))
        .where((date) => date.isNotEmpty)
        .join('、');
    final values = chart.series
        .map(
          (item) =>
              '${item.label}：${item.values.whereType<double>().map((value) => value.toStringAsFixed(chart.metric.decimals)).join(', ')}',
        )
        .join(', ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${chart.metric.label}（${chart.metric.unit}）',
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Semantics(
          key: ValueKey('ophthalmic-trend-${chart.metric.key}'),
          label:
              '${chart.metric.label}纵向趋势图，${chart.metric.unit}，记录值：$values，日期：$dates',
          child: SizedBox(
            height: 172,
            child: CustomPaint(
              painter: _TrendPainter(visits: visits, chart: chart),
              child: const SizedBox.expand(),
            ),
          ),
        ),
        const SizedBox(height: 5),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            for (final item in chart.series)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: item.color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(item.label, style: const TextStyle(fontSize: 11)),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

class _MetricDefinition {
  const _MetricDefinition({
    required this.key,
    required this.label,
    required this.unit,
    required this.minimum,
    required this.maximum,
    required this.decimals,
  });

  final String key;
  final String label;
  final String unit;
  final double minimum;
  final double maximum;
  final int decimals;
}

class _EyeSide {
  const _EyeSide({required this.key, required this.label, required this.color});

  final String key;
  final String label;
  final Color color;
}

const _metrics = [
  _MetricDefinition(
    key: 'iop_mm_hg',
    label: '眼压',
    unit: 'mmHg',
    minimum: 1,
    maximum: 80,
    decimals: 1,
  ),
  _MetricDefinition(
    key: 'visual_acuity_decimal',
    label: '视力',
    unit: '小数记录',
    minimum: 0.01,
    maximum: 2.5,
    decimals: 2,
  ),
];

const _sides = [
  _EyeSide(key: 'right', label: '右眼', color: Color(0xFF167D70)),
  _EyeSide(key: 'left', label: '左眼', color: Color(0xFFE39A42)),
];

class _MetricChart {
  const _MetricChart({required this.metric, required this.series});

  final _MetricDefinition metric;
  final List<_TrendSeries> series;
}

class _TrendSeries {
  const _TrendSeries({
    required this.label,
    required this.color,
    required this.values,
  });

  final String label;
  final Color color;
  final List<double?> values;
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter({required this.visits, required this.chart});

  final List<Map<String, dynamic>> visits;
  final _MetricChart chart;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 38.0;
    const top = 14.0;
    const right = 10.0;
    const bottom = 27.0;
    final plot = Rect.fromLTRB(
      left,
      top,
      size.width - right,
      size.height - bottom,
    );
    if (plot.width <= 0 || plot.height <= 0) return;

    final allValues = chart.series
        .expand((item) => item.values)
        .whereType<double>()
        .toList();
    if (allValues.isEmpty) return;
    var minValue = allValues.reduce((a, b) => a < b ? a : b);
    var maxValue = allValues.reduce((a, b) => a > b ? a : b);
    final span = maxValue - minValue;
    if (span < 0.000001) {
      final padding = chart.metric.key == 'iop_mm_hg' ? 1.0 : 0.1;
      minValue = (minValue - padding).clamp(0, double.infinity);
      maxValue += padding;
    } else {
      final padding = span * 0.12;
      minValue = (minValue - padding).clamp(0, double.infinity);
      maxValue += padding;
    }
    final range = maxValue - minValue;
    if (range <= 0) return;

    final gridPaint = Paint()
      ..color = const Color(0xFFE1EAE5)
      ..strokeWidth = 1;
    for (var row = 0; row <= 3; row++) {
      final fraction = row / 3;
      final y = plot.top + plot.height * fraction;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
      _paintText(
        canvas,
        (maxValue - range * fraction).toStringAsFixed(chart.metric.decimals),
        Offset.zero.translate(0, y - 6),
        maxWidth: left - 5,
        align: TextAlign.right,
        color: QingColors.muted,
        fontSize: 9,
      );
    }

    for (final item in chart.series) {
      final linePaint = Paint()
        ..color = item.color
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      final points = <Offset?>[];
      for (var index = 0; index < item.values.length; index++) {
        final value = item.values[index];
        if (value == null) {
          points.add(null);
          continue;
        }
        final x = visits.length <= 1
            ? plot.center.dx
            : plot.left + plot.width * index / (visits.length - 1);
        final y = plot.bottom - (value - minValue) / range * plot.height;
        points.add(Offset(x, y));
      }
      for (final (beforeIndex, currentIndex) in ophthalmicTrendLineSegments(
        item.values,
      )) {
        final before = points[beforeIndex];
        final current = points[currentIndex];
        if (before != null && current != null) {
          canvas.drawLine(before, current, linePaint);
        }
      }
      for (var index = 0; index < points.length; index++) {
        final point = points[index];
        final value = item.values[index];
        if (point == null || value == null) continue;
        canvas.drawCircle(point, 4, Paint()..color = item.color);
        _paintText(
          canvas,
          value.toStringAsFixed(chart.metric.decimals),
          Offset(point.dx - 27, point.dy - 19),
          maxWidth: 54,
          align: TextAlign.center,
          color: item.color,
          fontSize: 10,
        );
      }
    }

    final dateIndexes = visits.length <= 3
        ? [for (var index = 0; index < visits.length; index++) index]
        : [0, visits.length ~/ 2, visits.length - 1];
    for (final index in dateIndexes.toSet()) {
      final x = visits.length <= 1
          ? plot.center.dx
          : plot.left + plot.width * index / (visits.length - 1);
      final alignment = index == 0
          ? TextAlign.left
          : index == visits.length - 1
          ? TextAlign.right
          : TextAlign.center;
      _paintText(
        canvas,
        dateLabel(visits[index]['created_at']),
        Offset(
          alignment == TextAlign.right
              ? x - 90
              : alignment == TextAlign.center
              ? x - 45
              : x,
          plot.bottom + 7,
        ),
        maxWidth: 90,
        align: alignment,
        color: QingColors.muted,
        fontSize: 9,
      );
    }
  }

  static String dateLabel(dynamic value) {
    if (value == null) return '';
    final text = '$value';
    return text.length >= 10 ? text.substring(0, 10) : text;
  }

  static void _paintText(
    Canvas canvas,
    String text,
    Offset offset, {
    required double maxWidth,
    required TextAlign align,
    required Color color,
    required double fontSize,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: color, fontSize: fontSize),
      ),
      textDirection: TextDirection.ltr,
      textAlign: align,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant _TrendPainter oldDelegate) =>
      oldDelegate.visits != visits || oldDelegate.chart != chart;
}
