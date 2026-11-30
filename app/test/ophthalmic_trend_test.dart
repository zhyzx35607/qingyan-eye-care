import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingyan_app/core/api.dart';
import 'package:qingyan_app/features/shell.dart';
import 'package:qingyan_app/widgets/ophthalmic_trend.dart';

List<Map<String, dynamic>> sampleVisits() => [
  {
    'case_id': 'visit-2',
    'created_at': '2026-02-02T09:00:00Z',
    'measurements': {
      'iop_mm_hg': {'right': 16.0, 'left': 18.0},
      'visual_acuity_decimal': {'right': 1.0, 'left': 0.8},
    },
  },
  {
    'case_id': 'visit-1',
    'created_at': '2026-01-02T09:00:00Z',
    'measurements': {
      'iop_mm_hg': {'right': 19.0, 'left': 20.0},
      'visual_acuity_decimal': {'right': 0.8, 'left': 0.7},
    },
  },
];

class TrendHomeApi extends Api {
  TrendHomeApi({this.hasTimeline = true});

  final bool hasTimeline;
  final requested = <String>[];

  @override
  Future<dynamic> get(String path) async {
    requested.add(path);
    return switch (path) {
      '/reports' => <dynamic>[],
      '/conversations' => <dynamic>[],
      '/cases' => <dynamic>[],
      '/timeline' => {
        'notice': '仅显示明确记录的测量值。',
        'patients': hasTimeline
            ? [
                {'patient_name': '工作台合成病例', 'visits': sampleVisits()},
              ]
            : <dynamic>[],
      },
      _ => throw StateError('Unexpected request $path'),
    };
  }
}

void setScreen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  test('missing visit readings break the trend line into local segments', () {
    expect(ophthalmicTrendLineSegments([17, null, 19, 20, null, 18]), [(2, 3)]);
    expect(ophthalmicTrendLineSegments([17, null, 19]), isEmpty);
    expect(ophthalmicTrendLineSegments([17, 18, 19]), [(0, 1), (1, 2)]);
  });

  testWidgets('IOP and visual acuity use separate labelled charts and units', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: OphthalmicTrendCard(
              patientName: '合成患者',
              visits: sampleVisits(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('眼压（mmHg）'), findsOneWidget);
    expect(find.text('视力（小数记录）'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('ophthalmic-trend-iop_mm_hg')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('ophthalmic-trend-visual_acuity_decimal')),
      findsOneWidget,
    );
    expect(find.text('右眼（mmHg）'), findsOneWidget);
    expect(find.text('左眼（小数记录）'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'trend data is displayed chronologically without mutating input',
    (tester) async {
      final visits = sampleVisits();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OphthalmicTrendCard(patientName: '合成患者', visits: visits),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final semantics = tester.widget<Semantics>(
        find.byKey(const ValueKey('ophthalmic-trend-iop_mm_hg')),
      );
      expect(semantics.properties.label, contains('日期：2026-01-02、2026-02-02'));
      expect(semantics.properties.label, contains('19.0, 16.0'));
      expect(visits.first['case_id'], 'visit-2');
    },
  );

  testWidgets(
    'partial eye readings retain visit gaps and omit invented values',
    (tester) async {
      final visits = [
        {
          'created_at': '2026-01-01',
          'measurements': {
            'iop_mm_hg': {'right': 17},
          },
        },
        {'created_at': '2026-01-15', 'measurements': <String, dynamic>{}},
        {
          'created_at': '2026-02-01',
          'measurements': {
            'iop_mm_hg': {'right': 19},
          },
        },
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OphthalmicTrendCard(patientName: '合成患者', visits: visits),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final label = tester
          .widget<Semantics>(
            find.byKey(const ValueKey('ophthalmic-trend-iop_mm_hg')),
          )
          .properties
          .label!;
      expect(label, contains('17.0, 19.0'));
      expect(label, isNot(contains('18.0')));
      expect(
        find.byKey(const ValueKey('ophthalmic-trend-iop_mm_hg')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'implausible or unlabeled values show a clear empty chart state',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OphthalmicTrendCard(
              patientName: '合成患者',
              visits: [
                {
                  'created_at': '2026-01-01',
                  'measurements': {
                    'iop_mm_hg': {'right': 120},
                    'visual_acuity_decimal': {'left': 0},
                  },
                },
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('尚无可绘制的明确标注数值。'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('ophthalmic-trend-iop_mm_hg')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('ophthalmic-trend-visual_acuity_decimal')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('single-eye single-visit data shows only its available metric', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OphthalmicTrendCard(
            patientName: '合成患者',
            visits: [
              {
                'created_at': '2026-03-01T09:30:00Z',
                'measurements': {
                  'iop_mm_hg': {'left': 18},
                },
              },
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('眼压（mmHg）'), findsOneWidget);
    expect(find.text('左眼（mmHg）'), findsOneWidget);
    expect(find.text('右眼（mmHg）'), findsNothing);
    expect(
      find.byKey(const ValueKey('ophthalmic-trend-visual_acuity_decimal')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('non-finite readings are omitted rather than painted', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OphthalmicTrendCard(
            patientName: '合成患者',
            visits: [
              {
                'created_at': '2026-03-01',
                'measurements': {
                  'iop_mm_hg': {'right': double.nan},
                  'visual_acuity_decimal': {'left': double.infinity},
                },
              },
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('尚无可绘制的明确标注数值。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dense follow-up history remains readable on a narrow screen', (
    tester,
  ) async {
    setScreen(tester, const Size(320, 760));
    final visits = [
      for (var index = 0; index < 12; index++)
        {
          'created_at': '2026-${(index + 1).toString().padLeft(2, '0')}-01',
          'measurements': {
            'iop_mm_hg': {'right': 14 + index.toDouble()},
            'visual_acuity_decimal': {'right': 0.5 + index / 100},
          },
        },
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: OphthalmicTrendCard(patientName: '合成患者', visits: visits),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('ophthalmic-trend-iop_mm_hg')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'trend card remains laid out on phone, tablet, and desktop widths',
    (tester) async {
      for (final size in [
        const Size(320, 800),
        const Size(800, 900),
        const Size(1440, 1000),
      ]) {
        setScreen(tester, size);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: OphthalmicTrendCard(
                  patientName: '合成患者',
                  visits: sampleVisits(),
                  notice: '仅显示明确记录的测量值。',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ophthalmic-trend-iop_mm_hg')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ophthalmic-trend-visual_acuity_decimal')),
          findsOneWidget,
        );
        expect(find.text('仅显示明确记录的测量值。'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('home requests and renders recent patient follow-up trend', (
    tester,
  ) async {
    setScreen(tester, const Size(1200, 1000));
    final api = TrendHomeApi();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(api: api, onNavigate: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(api.requested, [
      '/reports',
      '/conversations',
      '/cases',
      '/timeline',
    ]);
    expect(find.byKey(const ValueKey('home-trend-card')), findsOneWidget);
    expect(find.text('工作台合成病例 · 随访趋势'), findsOneWidget);
    expect(find.text('仅显示明确记录的测量值。'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('刷新工作台'));
    await tester.pumpAndSettle();
    expect(api.requested.where((path) => path == '/timeline'), hasLength(2));
  });

  testWidgets('home remains usable when no patient timeline is available', (
    tester,
  ) async {
    setScreen(tester, const Size(1200, 900));
    final api = TrendHomeApi(hasTimeline: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(api: api, onNavigate: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('home-trend-card')), findsNothing);
    expect(find.text('常用服务'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
