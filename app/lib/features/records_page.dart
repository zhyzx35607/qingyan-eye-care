import 'package:flutter/material.dart';
import '../core/api.dart';
import '../widgets/record_review.dart';
import '../widgets/ophthalmic_trend.dart';
import '../widgets/ui.dart';
import 'reports_page.dart';

class RecordsPage extends StatefulWidget {
  const RecordsPage({super.key, required this.api});
  final Api api;

  @override
  State<RecordsPage> createState() => _RecordsPageState();
}

class _RecordsPageState extends State<RecordsPage> {
  final _records = <List<Map<String, dynamic>>>[[], []];
  final _loading = [false, false];
  final List<String?> _errors = [null, null];
  int _selected = 0;
  String _query = '';
  bool _busy = false;
  bool _requesting = false;

  @override
  void initState() {
    super.initState();
    _load(0);
    _load(1);
  }

  Future<void> _load(int tab) async {
    if (_loading[tab]) return;
    setState(() {
      _loading[tab] = true;
      _errors[tab] = null;
    });
    try {
      final data = await widget.api.get(tab == 0 ? '/drafts' : '/cases');
      final records = (data as List)
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
      if (mounted) setState(() => _records[tab] = records);
    } catch (e) {
      if (mounted) setState(() => _errors[tab] = '$e');
    } finally {
      if (mounted) setState(() => _loading[tab] = false);
    }
  }

  Future<void> _resumeDraft(Map<String, dynamic> draft) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _requesting = true;
    });
    try {
      final data = Map<String, dynamic>.from(
        await widget.api.get('/drafts/${draft['id']}'),
      );
      if (mounted) Navigator.pop(context, {'kind': 'draft', 'record': data});
    } catch (e) {
      if (mounted) showNotice(context, '$e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _requesting = false;
        });
      }
    }
  }

  Future<void> _deleteDraft(Map<String, dynamic> draft) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!await confirmRemoval(context, '草稿') || !mounted) return;
      setState(() => _requesting = true);
      await widget.api.delete('/drafts/${draft['id']}');
      if (!mounted) return;
      setState(() => _records[0].removeWhere((r) => r['id'] == draft['id']));
      showNotice(context, '草稿已删除');
    } catch (e) {
      if (mounted) showNotice(context, '$e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _requesting = false;
        });
      }
    }
  }

  Future<void> _openCase(Map<String, dynamic> record) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _requesting = true;
    });
    try {
      final data = Map<String, dynamic>.from(
        await widget.api.get('/cases/${record['id']}'),
      );
      if (!mounted) return;
      setState(() => _requesting = false);
      final resume = await showDialog<bool>(
        context: context,
        builder: (_) => _CaseDialog(api: widget.api, record: data),
      );
      if (resume == true && mounted) {
        Navigator.pop(context, {'kind': 'case', 'record': data});
      }
    } catch (e) {
      if (mounted) showNotice(context, '$e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _requesting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _records[_selected].where((r) {
      final text = '${r['patient_name'] ?? ''} ${r['symptoms'] ?? ''}';
      return text.toLowerCase().contains(_query.trim().toLowerCase());
    }).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('患者记录与草稿'),
        actions: [
          IconButton(
            tooltip: '刷新记录',
            onPressed: _loading[_selected] || _busy
                ? null
                : () => _load(_selected),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('草稿')),
                    ButtonSegment(value: 1, label: Text('患者病例')),
                  ],
                  selected: {_selected},
                  onSelectionChanged: (values) =>
                      setState(() => _selected = values.first),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('records-search'),
                  onChanged: (value) => setState(() => _query = value),
                  decoration: const InputDecoration(
                    hintText: '搜索患者姓名或症状',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
              ],
            ),
          ),
          if (_requesting) const LinearProgressIndicator(),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                if (!_busy) await _load(_selected);
              },
              child: ListView(
                key: ValueKey('records-list-$_selected'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                children: [
                  if (_loading[_selected])
                    const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_errors[_selected] != null)
                    InlineNotice(
                      text: _errors[_selected]!,
                      error: true,
                      action: TextButton(
                        onPressed: _busy ? null : () => _load(_selected),
                        child: const Text('重试'),
                      ),
                    )
                  else if (visible.isEmpty)
                    EmptyPanel(
                      icon: Icons.folder_open,
                      title: _query.trim().isNotEmpty
                          ? '没有匹配的记录'
                          : _selected == 0
                          ? '暂无诊疗草稿'
                          : '暂无患者病例',
                      message: _query.trim().isNotEmpty
                          ? '试试其他姓名或症状关键词。'
                          : _selected == 0
                          ? '在辅助诊疗中保存草稿后，可在这里继续编辑。'
                          : '提交诊疗资料后，可在这里查看病例与报告。',
                    )
                  else
                    ...visible.map(_recordCard),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _recordCard(Map<String, dynamic> record) {
    final draft = _selected == 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SectionCard(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _value(record['patient_name'], '未命名患者'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              _value(record['symptoms'], '尚未填写症状'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            Text(
              '${draft ? '更新于' : '创建于'} ${formatDate(draft ? record['updated_at'] : record['created_at'])}',
              style: const TextStyle(fontSize: 12, color: QingColors.muted),
            ),
            if (draft) ...[
              const SizedBox(height: 6),
              Text(
                '步骤：${_stepLabel(record['step'])} · 版本 ${record['version'] ?? 1}',
                style: const TextStyle(fontSize: 12, color: QingColors.muted),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => draft ? _resumeDraft(record) : _openCase(record),
                  icon: Icon(
                    draft ? Icons.edit_outlined : Icons.folder_outlined,
                  ),
                  label: Text(draft ? '继续编辑' : '查看病例'),
                ),
                if (draft)
                  IconButton(
                    tooltip: '删除草稿',
                    onPressed: _busy ? null : () => _deleteDraft(record),
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CaseDialog extends StatefulWidget {
  const _CaseDialog({required this.api, required this.record});
  final Api api;
  final Map<String, dynamic> record;

  @override
  State<_CaseDialog> createState() => _CaseDialogState();
}

class _CaseDialogState extends State<_CaseDialog> {
  bool _busy = false;
  bool _requesting = false;
  String? _error;

  Future<void> _openReport(Map<String, dynamic> report) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _requesting = true;
      _error = null;
    });
    try {
      final data = Map<String, dynamic>.from(
        await widget.api.get('/reports/${report['id']}'),
      );
      if (mounted) {
        setState(() => _requesting = false);
        await showReport(context, widget.api, data);
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _requesting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final images = _maps(record['images']);
    final reports = _maps(record['reports']);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '患者病例详情',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭病例',
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              if (_requesting) const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Flexible(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final leftColumn = <Widget>[
                      _detail('患者', _value(record['patient_name'], '未命名患者')),
                      _detail(
                        '年龄 / 性别',
                        '${_value(record['age'], '未记录')} / ${_value(record['sex'], '未记录')}',
                      ),
                      _detail('主要症状', _value(record['symptoms'], '未记录')),
                      _detail('既往史', _value(record['history'], '未记录')),
                      _detail('检查记录', _value(record['examination'], '未记录')),
                      if (_value(record['supplement']).isNotEmpty)
                        _detail('补充问诊', _value(record['supplement'])),
                      const Divider(height: 28),
                      Text(
                        '检查附件（${images.length}）',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      if (images.isEmpty) const Text('暂无检查附件'),
                      for (final image in images)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            '${_value(image['name'], '未命名图像')}\n${_modality(image['modality'])} · ${image['width'] ?? '?'} × ${image['height'] ?? '?'} 像素',
                          ),
                        ),
                    ];
                    final timeline = record['timeline'];
                    final visits = timeline is Map
                        ? _maps(timeline['visits'])
                        : <Map<String, dynamic>>[];
                    final rightColumn = <Widget>[
                      if (visits.isNotEmpty)
                        OphthalmicTrendCard(
                          key: const ValueKey('case-detail-trend'),
                          patientName: _value(record['patient_name'], '患者'),
                          visits: visits,
                          notice: _value(record['timeline_notice']),
                        ),
                      if (record['review'] is Map) ...[
                        const SizedBox(height: 20),
                        RecordReviewCard(
                          review: Map<String, dynamic>.from(record['review']),
                        ),
                      ],
                      const Divider(height: 28),
                      Text(
                        '已有报告（${reports.length}）',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      if (reports.isEmpty) const Text('尚未生成报告'),
                      for (final report in reports)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: OutlinedButton(
                            onPressed: _busy ? null : () => _openReport(report),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '查看报告：${_value(report['title'], '诊疗报告')}',
                              ),
                            ),
                          ),
                        ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        InlineNotice(text: _error!, error: true),
                      ],
                    ];
                    final wide = constraints.maxWidth >= 720;
                    return SingleChildScrollView(
                      key: const ValueKey('case-detail-scroll'),
                      child: wide
                          ? Row(
                              key: const ValueKey('case-detail-wide-layout'),
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: leftColumn,
                                  ),
                                ),
                                const SizedBox(width: 20),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: rightColumn,
                                  ),
                                ),
                              ],
                            )
                          : Column(
                              key: const ValueKey('case-detail-narrow-layout'),
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [...leftColumn, ...rightColumn],
                            ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _busy ? null : () => Navigator.pop(context, true),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('继续诊疗'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: QingColors.muted, fontSize: 12),
        ),
        const SizedBox(height: 4),
        SelectableText(value),
      ],
    ),
  );
}

String _value(dynamic value, [String fallback = '']) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

List<Map<String, dynamic>> _maps(dynamic value) => value is List
    ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : [];

String _stepLabel(dynamic value) => switch (value) {
  0 => '患者资料',
  1 => '检查图像',
  2 => '分析结果',
  3 => '问诊报告',
  _ => '待继续',
};

String _modality(dynamic value) => switch (value) {
  'fundus' => '眼底图像',
  'oct' || 'OCT' => 'OCT',
  _ => _value(value, '未标注类型'),
};
