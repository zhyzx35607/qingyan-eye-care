import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingyan_app/core/api.dart';
import 'package:qingyan_app/features/reports_page.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromBytes(
      Uint8List.fromList([37, 80, 68, 70]),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/pdf'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _ExportUiApi extends Api {
  final formats = <String>[];
  Completer<void>? pending;
  Object? failure;

  @override
  Future<void> exportReport(String id, String format) async {
    formats.add('$id:$format');
    if (failure != null) throw failure!;
    if (pending != null) await pending!.future;
  }
}

const _report = <String, dynamic>{
  'id': 'report-42',
  'mode': 'demo',
  'created_at': '2026-11-20T10:00:00Z',
  'markdown': '# 合成报告\n\n记录内容。',
};

Future<void> _openReport(WidgetTester tester, Api api) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showReport(context, api, _report),
            child: const Text('打开报告'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开报告'));
  await tester.pumpAndSettle();
}

void main() {
  test(
    'API downloads PDF, HTML, and Markdown with matching file metadata',
    () async {
      final adapter = _RecordingAdapter();
      final downloads = <(String, String, List<int>)>[];
      final api =
          Api(
              reportDownload: (bytes, name, mime) async {
                downloads.add((name, mime, bytes.toList()));
              },
            )
            ..baseUrl = 'https://example.test'
            ..dio.httpClientAdapter = adapter;

      for (final format in ['pdf', 'html', 'markdown']) {
        await api.exportReport('report-42', format);
      }

      expect(adapter.requests.map((request) => request.uri.path), [
        '/api/reports/report-42/export',
        '/api/reports/report-42/export',
        '/api/reports/report-42/export',
      ]);
      expect(
        adapter.requests.map(
          (request) => request.uri.queryParameters['format'],
        ),
        ['pdf', 'html', 'markdown'],
      );
      expect(downloads.map((item) => item.$1), [
        '清眼报告-report-42.pdf',
        '清眼报告-report-42.html',
        '清眼报告-report-42.md',
      ]);
      expect(downloads.map((item) => item.$2), [
        'application/pdf',
        'text/html',
        'text/markdown',
      ]);
      expect(
        downloads.every((item) => item.$3.join(',') == '37,80,68,70'),
        isTrue,
      );
      api.dio.close(force: true);
    },
  );

  test(
    'unsupported report format is rejected before making a request',
    () async {
      final adapter = _RecordingAdapter();
      final api = Api(reportDownload: (_, _, _) async {})
        ..baseUrl = 'https://example.test'
        ..dio.httpClientAdapter = adapter;

      await expectLater(
        api.exportReport('report-42', 'exe'),
        throwsA(isA<ApiException>()),
      );
      expect(adapter.requests, isEmpty);
      api.dio.close(force: true);
    },
  );

  testWidgets('PDF button requests PDF and prevents overlapping exports', (
    tester,
  ) async {
    final api = _ExportUiApi()..pending = Completer<void>();
    await _openReport(tester, api);

    await tester.tap(find.text('导出 PDF'));
    await tester.pump();
    expect(api.formats, ['report-42:pdf']);
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('report-export-pdf')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('report-export-html')),
          )
          .onPressed,
      isNull,
    );

    api.pending!.complete();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('report-export-pdf')),
          )
          .onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('PDF export errors are shown and allow another attempt', (
    tester,
  ) async {
    final api = _ExportUiApi()..failure = ApiException('PDF 服务暂不可用');
    await _openReport(tester, api);

    await tester.tap(find.text('导出 PDF'));
    await tester.pumpAndSettle();
    expect(find.text('PDF 服务暂不可用'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('report-export-pdf')),
          )
          .onPressed,
      isNotNull,
    );
    expect(api.formats, ['report-42:pdf']);
    expect(tester.takeException(), isNull);
  });
}
