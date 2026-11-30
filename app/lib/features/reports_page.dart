import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import '../core/api.dart';
import '../widgets/ui.dart';

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key, required this.api});
  final Api api;
  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  List<dynamic> _reports = [];
  bool _loading = true;
  String _query = '';
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.api.get('/reports');
      if (mounted) setState(() => _reports = data as List);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(dynamic report) async {
    try {
      final data = await widget.api.get('/reports/${report['id']}');
      if (mounted) {
        await showReport(context, widget.api, Map<String, dynamic>.from(data));
      }
    } catch (e) {
      if (mounted) showNotice(context, '$e');
    }
  }

  Future<void> _delete(dynamic report) async {
    if (!await confirmRemoval(context, '报告') || !mounted) return;
    try {
      await widget.api.delete('/reports/${report['id']}');
      if (mounted) showNotice(context, '报告已删除');
      await _load();
    } catch (e) {
      if (mounted) showNotice(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _reports
        .where(
          (r) => '${r['title']} ${r['patient_name']} ${r['id']}'
              .toLowerCase()
              .contains(_query.toLowerCase()),
        )
        .toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: EdgeInsets.all(
          MediaQuery.sizeOf(context).width < 600 ? 16 : 28,
        ),
        children: [
          PageHeader(
            title: '我的报告',
            subtitle: '每一次咨询与检查，都有迹可循。',
            trailing: IconButton(
              tooltip: '刷新报告',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ),
          SectionCard(
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: QingColors.mint,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.description_outlined,
                    color: QingColors.teal,
                    size: 29,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${_reports.length} 份报告',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 22,
                          color: QingColors.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        '支持详情查看、导出与删除',
                        style: TextStyle(color: QingColors.muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            onChanged: (v) => setState(() => _query = v),
            decoration: const InputDecoration(
              hintText: '搜索患者姓名、报告标题或编号',
              prefixIcon: Icon(Icons.search_rounded),
            ),
          ),
          const SizedBox(height: 20),
          if (_loading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(40),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_error != null)
            InlineNotice(
              text: _error!,
              error: true,
              action: TextButton(onPressed: _load, child: const Text('重试')),
            )
          else if (visible.isEmpty)
            EmptyPanel(
              icon: Icons.folder_open_rounded,
              title: _query.isEmpty ? '还没有生成报告' : '没有匹配的报告',
              message: _query.isEmpty
                  ? '在辅助诊疗中完成资料、图像和补充问诊后，\n生成的报告会保存在这里。'
                  : '试试其他姓名或标题关键词。',
            )
          else
            ...visible.map(
              (r) => Padding(
                padding: const EdgeInsets.only(bottom: 13),
                child: SectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${r['title']}',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: QingColors.ink,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          ModeBadge(mode: '${r['mode']}'),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 18,
                        runSpacing: 5,
                        children: [
                          Text(
                            '患者  ${r['patient_name']}',
                            style: const TextStyle(
                              fontSize: 13,
                              color: QingColors.muted,
                            ),
                          ),
                          Text(
                            formatDate(r['created_at']),
                            style: const TextStyle(
                              fontSize: 13,
                              color: QingColors.muted,
                            ),
                          ),
                        ],
                      ),
                      if ('${r['summary'] ?? ''}'.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Text(
                            '${r['summary']}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              color: QingColors.ink,
                              height: 1.7,
                            ),
                          ),
                        ),
                      const SizedBox(height: 15),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _open(r),
                            icon: const Icon(Icons.article_outlined, size: 17),
                            label: const Text('查看报告'),
                          ),
                          const Spacer(),
                          IconButton(
                            tooltip: '删除报告',
                            onPressed: () => _delete(r),
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              color: QingColors.muted,
                              size: 21,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> showReport(
  BuildContext context,
  Api api,
  Map<String, dynamic> report,
) => showDialog<void>(
  context: context,
  builder: (_) => _ReportDialog(api: api, report: report),
);

class _ReportDialog extends StatefulWidget {
  const _ReportDialog({required this.api, required this.report});
  final Api api;
  final Map<String, dynamic> report;
  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  bool _exporting = false;
  Future<void> _export(String format) async {
    setState(() => _exporting = true);
    try {
      await widget.api.exportReport('${widget.report['id']}', format);
    } catch (e) {
      if (mounted) showNotice(context, '$e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(18),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820, maxHeight: 850),
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '诊疗报告',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: QingColors.ink,
                    ),
                  ),
                ),
                ModeBadge(mode: '${widget.report['mode']}'),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: '关闭报告',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Text(
              '生成于 ${formatDate(widget.report['created_at'])}',
              style: const TextStyle(fontSize: 12, color: QingColors.muted),
            ),
            const SizedBox(height: 18),
            Flexible(
              child: SingleChildScrollView(
                child: MarkdownBody(
                  data:
                      '${widget.report['markdown'] ?? widget.report['summary'] ?? ''}',
                  selectable: true,
                  styleSheet: MarkdownStyleSheet(
                    p: const TextStyle(
                      fontSize: 14,
                      height: 1.8,
                      color: QingColors.ink,
                    ),
                    h1: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: QingColors.ink,
                    ),
                    h2: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                      color: QingColors.teal,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const ValueKey('report-export-html'),
                  onPressed: _exporting ? null : () => _export('html'),
                  icon: const Icon(Icons.download_outlined, size: 18),
                  label: Text(_exporting ? '准备导出…' : '导出可打印报告'),
                ),
                OutlinedButton(
                  key: const ValueKey('report-export-pdf'),
                  onPressed: _exporting ? null : () => _export('pdf'),
                  child: const Text('导出 PDF'),
                ),
                OutlinedButton(
                  key: const ValueKey('report-export-markdown'),
                  onPressed: _exporting ? null : () => _export('markdown'),
                  child: const Text('导出 Markdown'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
