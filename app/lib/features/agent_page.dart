import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/agent_models.dart';
import '../core/api.dart';
import '../widgets/ui.dart';
import 'records_page.dart';
import 'reports_page.dart';

/// The UI advances one server-owned tool at a time. Leaving this route only
/// stops automatic advancement; already accepted work remains on the server.
class AgentPage extends StatefulWidget {
  const AgentPage({super.key, required this.api, this.initialRunId});
  final Api api;
  final String? initialRunId;

  @override
  State<AgentPage> createState() => _AgentPageState();
}

class _AgentPageState extends State<AgentPage> {
  final _scroll = ScrollController();
  final _goal = TextEditingController(text: '整理眼科就诊资料，核对缺项并生成可回看的病历草稿');
  static const _recordLabels = {
    'patient_name': '姓名',
    'age_text': '年龄',
    'sex': '性别',
    'symptoms': '主诉与症状',
    'present_illness': '现病史详情',
    'history': '既往情况',
    'personal_marital_history': '个人史与婚育史',
    'allergy_medication_history': '过敏与用药史',
    'examination': '眼科专科检查（视力/眼压/屈光）',
    'auxiliary_examination': '辅助检查与影像摘要',
    'treatment_medical_orders': '治疗方案与医嘱建议',
    'follow_up_plan': '随访计划',
    'supplement': '补充说明',
  };
  late final _fields = {
    for (final key in _recordLabels.keys) key: TextEditingController(),
  };
  late final _sections = {
    for (final key in agentSectionLabels.keys) key: TextEditingController(),
  };
  late final _sectionAnchors = {
    for (final key in agentSectionLabels.keys) key: GlobalKey(),
  };
  Map<String, dynamic> _record = agentRecord({});
  AgentRun? _run;
  List<AgentRun> _history = [];
  bool _historyView = false, _historyLoading = false, _busy = false;
  bool _auto = false, _conflict = false, _draftDirty = false;
  Set<String> _confirmedConflicts = {};
  String? _focusedSection;
  String? _error, _historyError, _loadFailedId;
  int _epoch = 0;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _setRecord(_record);
    _loadHistory();
    if (widget.initialRunId != null) _loadRun(widget.initialRunId!);
  }

  @override
  void dispose() {
    _epoch++;
    _auto = false;
    _poll?.cancel();
    _goal.dispose();
    _scroll.dispose();
    for (final c in [..._fields.values, ..._sections.values]) {
      c.dispose();
    }
    super.dispose();
  }

  bool _valid(int epoch) => mounted && epoch == _epoch;
  void _setRecord(Map<String, dynamic> value) {
    _record = agentRecord(value);
    for (final entry in _fields.entries) {
      entry.value.text = '${_record[entry.key] ?? ''}';
    }
  }

  Map<String, dynamic> _input() => {
    ..._record,
    for (final entry in _fields.entries) entry.key: entry.value.text.trim(),
  };

  void _accept(AgentRun run, {bool preserveEdits = false}) {
    final statusChanged = _run?.status != run.status;
    setState(() {
      _run = run;
      _historyView = false;
      _conflict = false;
      _loadFailedId = null;
      if (!preserveEdits ||
          !['waiting_input', 'waiting_review'].contains(run.status)) {
        _setRecord(run.record);
        for (final entry in _sections.entries) {
          entry.value.text = '${run.sections[entry.key] ?? ''}';
        }
        _confirmedConflicts = {
          for (final item in run.conflicts)
            if (item['confirmed'] == true && '${item['id']}'.isNotEmpty)
              '${item['id']}',
        };
        _draftDirty = false;
      } else if (run.status == 'waiting_review') {
        _draftDirty = true;
      }
    });
    if (statusChanged) _scrollToTop();
    _poll?.cancel();
    // A request from another page or a prior interrupted HTTP request can still
    // be running. Poll read-only; do not start another tool while it is running.
    if (run.status == 'running' && !_auto) {
      final epoch = _epoch;
      _poll = Timer(const Duration(seconds: 2), () => _pollRun(run.id, epoch));
    }
  }

  Future<void> _pollRun(String id, int epoch) async {
    try {
      final value = AgentRun.fromJson(
        agentMap(await widget.api.get('/agent/runs/$id')),
      );
      if (!_valid(epoch) || _run?.id != id) return;
      _accept(value);
    } catch (e) {
      if (_valid(epoch)) setState(() => _error = '状态读取失败：$e。可重新读取任务。');
    }
  }

  Future<void> _loadHistory() async {
    if (_historyLoading) return;
    setState(() {
      _historyLoading = true;
      _historyError = null;
    });
    try {
      final value = agentRows(await widget.api.get('/agent/runs'));
      if (mounted) {
        setState(() => _history = value.map(AgentRun.fromJson).toList());
      }
    } catch (e) {
      if (mounted) setState(() => _historyError = '$e');
    } finally {
      if (mounted) setState(() => _historyLoading = false);
    }
  }

  Future<void> _loadRun(String id, {bool preserveEdits = false}) async {
    final epoch = ++_epoch;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _auto = false;
      _error = null;
    });
    try {
      final value = AgentRun.fromJson(
        agentMap(await widget.api.get('/agent/runs/$id')),
      );
      if (_valid(epoch)) _accept(value, preserveEdits: preserveEdits);
    } catch (e) {
      if (_valid(epoch)) {
        setState(() {
          _loadFailedId = id;
          _error = '任务读取失败，已有输入已保留：$e';
        });
      }
    } finally {
      if (_valid(epoch)) setState(() => _busy = false);
    }
  }

  void _fail(Object e) {
    setState(() {
      _auto = false;
      _conflict = e is ApiException && e.statusCode == 409;
      _error = _conflict ? '任务已被更新，本地输入已保留。请读取最新版本，核对后再保存。' : '$e';
    });
    _scrollToTop();
  }

  void _scrollToTop() {
    // A focused multiline field can request another reveal after the keyboard
    // or route changes. Release it before placing the workflow status in view.
    FocusManager.instance.primaryFocus?.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  Future<void> _create() async {
    if (_busy) return;
    if (_goal.text.trim().isEmpty) {
      setState(() => _error = '请填写整理目标。');
      return;
    }
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final value = AgentRun.fromJson(
        agentMap(
          await widget.api.post('/agent/runs', {
            'goal': _goal.text.trim(),
            'record': _input(),
          }),
        ),
      );
      if (_valid(epoch)) _accept(value);
    } catch (e) {
      if (_valid(epoch)) _fail(e);
    } finally {
      if (_valid(epoch)) setState(() => _busy = false);
    }
  }

  Future<void> _advance({required bool automatic}) async {
    if (_busy || _conflict || _run?.canAdvance != true) return;
    final epoch = ++_epoch;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _auto = automatic;
      _error = null;
    });
    try {
      do {
        final current = _run!;
        final value = AgentRun.fromJson(
          agentMap(
            await widget.api.post('/agent/runs/${current.id}/advance', {
              'version': current.version,
            }),
          ),
        );
        if (!_valid(epoch)) return;
        _accept(value);
        if (!_auto || !value.canAdvance) break;
      } while (_valid(epoch));
    } catch (e) {
      if (_valid(epoch)) _fail(e);
    } finally {
      if (_valid(epoch)) {
        setState(() {
          _busy = false;
          _auto = false;
        });
        if (_run?.status == 'running') _accept(_run!);
      }
    }
  }

  Future<void> _mutate(
    String action,
    Map<String, dynamic> data, {
    bool patch = false,
  }) async {
    if (_busy || _conflict || _run == null) return;
    final epoch = ++_epoch;
    final current = _run!;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final path = '/agent/runs/${current.id}/$action';
      final payload = {'version': current.version, ...data};
      final response = patch
          ? await widget.api.patch(path, payload)
          : await widget.api.post(path, payload);
      if (_valid(epoch)) _accept(AgentRun.fromJson(agentMap(response)));
    } catch (e) {
      if (_valid(epoch)) _fail(e);
    } finally {
      if (_valid(epoch)) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    final current = _run;
    if (current == null || current.terminal) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('取消这次任务？'),
        content: const Text('已记录的步骤会保留，正在返回的结果不再用于生成草稿。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('返回'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认取消'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    final epoch = ++_epoch;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _auto = false;
      _error = null;
    });
    try {
      final latest = AgentRun.fromJson(
        agentMap(await widget.api.get('/agent/runs/${current.id}')),
      );
      if (!_valid(epoch)) return;
      final value = AgentRun.fromJson(
        agentMap(
          await widget.api.post('/agent/runs/${current.id}/cancel', {
            'version': latest.version,
          }),
        ),
      );
      if (_valid(epoch)) _accept(value);
    } catch (e) {
      if (_valid(epoch)) _fail(e);
    } finally {
      if (_valid(epoch)) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    if (_busy || _draftDirty || _conflict) return;
    final conflicts = _run?.conflicts ?? [];
    final unconfirmed = conflicts
        .where((c) => !_confirmedConflicts.contains('${c['id']}'))
        .toList();
    if (unconfirmed.isNotEmpty) {
      setState(
        () => _error =
            '尚有 ${unconfirmed.length} 项矛盾提示未经医生逐条确认，请先勾选确认或修改草稿并保存后再归档。',
      );
      _scrollToTop();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认归档当前草稿'),
        content: const Text(
          '请确认已核对十段式病历内容、资料来源和矛盾质控项。归档后保存当前内容快照，可从报告档案回看和导出。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('继续核对'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('已核对，归档'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) {
      await _mutate('confirm', {
        'draft_hash': _run!.draftHash,
        'confirmed_conflicts': _confirmedConflicts.toList(),
      });
    }
  }

  Future<void> _import() async {
    final value = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => RecordsPage(api: widget.api)),
    );
    if (!mounted || value == null) return;
    setState(() {
      _setRecord(
        agentRecord(agentMap(value['record']), isCase: value['kind'] == 'case'),
      );
      _error = null;
    });
  }

  Future<void> _showReport() async {
    if (_busy || _run?.reportId.isEmpty != false) return;
    setState(() => _busy = true);
    try {
      final report = agentMap(
        await widget.api.get('/reports/${_run!.reportId}'),
      );
      if (mounted) {
        setState(() => _busy = false);
        await showReport(context, widget.api, report);
      }
    } catch (e) {
      if (mounted) _fail(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _newTask() async {
    if (_busy) return;
    if (_draftDirty) {
      final leave = await _discardDialog();
      if (!mounted || !leave) return;
    }
    _epoch++;
    _poll?.cancel();
    setState(() {
      _run = null;
      _historyView = false;
      _error = null;
      _conflict = false;
      _loadFailedId = null;
      _draftDirty = false;
      _setRecord(agentRecord({}));
    });
  }

  Future<bool> _discardDialog() async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('草稿修改尚未保存'),
          content: const Text('离开会丢弃本地修改，服务端已保存的任务与草稿会保留。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('继续编辑'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('放弃本地修改'),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_draftDirty,
    onPopInvokedWithResult: (didPop, result) async {
      if (didPop) return;
      if (await _discardDialog() && context.mounted) {
        setState(() => _draftDirty = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) Navigator.pop(context);
        });
      }
    },
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Agent 资料助手'),
        actions: [
          IconButton(
            tooltip: '新建任务',
            onPressed: _busy ? null : _newTask,
            icon: const Icon(Icons.add),
          ),
          IconButton(
            tooltip: '历史任务',
            onPressed: _busy || _draftDirty
                ? null
                : () {
                    _epoch++;
                    _poll?.cancel();
                    setState(() {
                      _historyView = true;
                      _error = null;
                    });
                    _loadHistory();
                  },
            icon: const Icon(Icons.history),
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1140),
          child: ListView(
            key: const ValueKey('agent-scroll'),
            controller: _scroll,
            padding: const EdgeInsets.all(20),
            children: [
              // Keep one stable sliver child. Inserting/removing a busy row
              // among lazily laid-out, tall form sections otherwise changes
              // their indices and can leave the status outside the viewport.
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 16),
                      child: LinearProgressIndicator(),
                    ),
                  if (_error != null) ...[
                    InlineNotice(text: _error!, error: true),
                    const SizedBox(height: 10),
                    if (_run != null || _loadFailedId != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton(
                          key: const ValueKey('agent-reload'),
                          onPressed: _busy
                              ? null
                              : () => _loadRun(
                                  _loadFailedId ?? _run!.id,
                                  preserveEdits: _conflict,
                                ),
                          child: Text(_conflict ? '读取最新版本并保留输入' : '重新读取任务'),
                        ),
                      ),
                    const SizedBox(height: 12),
                  ],
                  if (_historyView)
                    _historyPanel()
                  else if (_run == null && _loadFailedId != null)
                    const Text('请重新读取任务，或使用右上角加号创建其他任务。')
                  else if (_run == null)
                    _createPanel()
                  else
                    ..._runPanels(),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _historyPanel() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const PageHeader(title: '历史任务', subtitle: '回看执行记录；未完成的任务可在读取后继续。'),
      if (_historyLoading) const LinearProgressIndicator(),
      if (_historyError != null)
        InlineNotice(text: _historyError!, error: true),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _historyLoading ? null : _loadHistory,
          icon: const Icon(Icons.refresh),
          label: const Text('刷新任务列表'),
        ),
      ),
      if (_history.isEmpty && !_historyLoading)
        const Text('还没有任务。点击右上角加号开始整理资料。'),
      for (final run in _history)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Card(
            child: ListTile(
              key: ValueKey('agent-history-${run.id}'),
              title: Text(
                run.goal,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${agentStatusLabel(run.status)} · ${formatDate(run.updatedAt)}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _busy ? null : () => _loadRun(run.id),
            ),
          ),
        ),
    ],
  );

  Widget _createPanel() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const PageHeader(
        title: '让资料整理有据可查',
        subtitle: '提出整理目标，助手检查资料、调用工具并生成草稿。每一步都有记录，归档由你确认。',
      ),
      const InlineNotice(text: '未接入模型时使用规则演示规划；配置自建模型后使用受控模型规划。运行页面会显示实际来源。'),
      const SizedBox(height: 18),
      SectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('agent-goal'),
              controller: _goal,
              enabled: !_busy,
              maxLength: 500,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(labelText: '这次想整理什么'),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('agent-import'),
                onPressed: _busy ? null : _import,
                icon: const Icon(Icons.folder_open),
                label: const Text('导入已有病例或草稿'),
              ),
            ),
            const SizedBox(height: 12),
            _recordForm(),
            const SizedBox(height: 18),
            FilledButton.icon(
              key: const ValueKey('agent-create'),
              onPressed: _busy ? null : _create,
              icon: const Icon(Icons.play_arrow),
              label: const Text('创建整理任务'),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _recordForm() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LayoutBuilder(
        builder: (context, constraints) => Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            for (final entry in _recordLabels.entries)
              SizedBox(
                width:
                    constraints.maxWidth > 680 &&
                        ['patient_name', 'age_text', 'sex'].contains(entry.key)
                    ? (constraints.maxWidth - 28) / 3
                    : constraints.maxWidth,
                child: TextField(
                  key: ValueKey('agent-input-${entry.key}'),
                  controller: _fields[entry.key],
                  enabled: !_busy,
                  keyboardType: entry.key == 'age_text'
                      ? TextInputType.number
                      : TextInputType.multiline,
                  minLines:
                      [
                        'symptoms',
                        'history',
                        'examination',
                        'supplement',
                      ].contains(entry.key)
                      ? 2
                      : 1,
                  maxLines: 5,
                  decoration: InputDecoration(
                    labelText: entry.value,
                    helperText: entry.key == 'history'
                        ? '不清楚可填写“待补充”，不要把未知写成“无”。'
                        : null,
                  ),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Text(
        '已关联 ${(_record['image_ids'] as List).length} 张图像${_record['case_id'] == null ? '' : ' · 已关联病例'}',
        style: const TextStyle(color: QingColors.muted),
      ),
    ],
  );

  List<Widget> _runPanels() {
    final run = _run!;
    return [
      PageHeader(title: agentStatusLabel(run.status), subtitle: run.goal),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          Chip(label: Text(run.plannerMode == 'model' ? '模型规划' : '规则演示规划')),
          Chip(
            label: Text(switch (run.mode) {
              'live' => '真实服务模式',
              'mixed' => '混合来源，逐项核对',
              _ => '演示资料整理',
            }),
          ),
          Chip(label: Text('版本 ${run.version}')),
        ],
      ),
      const SizedBox(height: 12),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('输入资料快照'),
        subtitle: Text(
          '${run.record['patient_name']} · ${run.record['age_text']} 岁 · ${run.record['sex']}',
        ),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in _recordLabels.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '${entry.value}：${run.record[entry.key].toString().isEmpty ? '待补充' : run.record[entry.key]}',
              ),
            ),
          Text('关联图像：${(run.record['image_ids'] as List).length} 张'),
          const SizedBox(height: 12),
        ],
      ),
      if (run.error.isNotEmpty) ...[
        InlineNotice(text: run.error, error: true),
        const SizedBox(height: 12),
      ],
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          if (run.canAdvance) ...[
            FilledButton.icon(
              key: const ValueKey('agent-auto'),
              onPressed: _busy || _conflict
                  ? null
                  : () => _advance(automatic: true),
              icon: const Icon(Icons.play_arrow),
              label: const Text('继续自动执行'),
            ),
            OutlinedButton(
              key: const ValueKey('agent-step'),
              onPressed: _busy || _conflict
                  ? null
                  : () => _advance(automatic: false),
              child: const Text('执行下一步'),
            ),
          ],
          if (_auto)
            OutlinedButton(
              key: const ValueKey('agent-pause'),
              onPressed: () => setState(() => _auto = false),
              child: const Text('暂停后续步骤'),
            ),
          if (run.status == 'failed')
            FilledButton(
              key: const ValueKey('agent-retry'),
              onPressed: _busy || _conflict ? null : () => _mutate('retry', {}),
              child: const Text('重试任务'),
            ),
          if (!run.terminal)
            TextButton(
              key: const ValueKey('agent-cancel'),
              onPressed: _cancel,
              child: const Text('取消任务'),
            ),
          if (run.status == 'completed' && run.reportId.isNotEmpty)
            FilledButton.icon(
              key: const ValueKey('agent-report'),
              onPressed: _busy ? null : _showReport,
              icon: const Icon(Icons.article_outlined),
              label: const Text('查看并导出归档报告'),
            ),
        ],
      ),
      if (_busy || run.status == 'running')
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('当前工具执行完后会保存记录。暂停只停止后续步骤；重新打开任务可继续。'),
        ),
      const SizedBox(height: 18),
      SectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '执行计划',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            for (final item in run.plan)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    Icon(
                      item['status'] == 'completed'
                          ? Icons.check_circle_outline
                          : item['status'] == 'failed'
                          ? Icons.error_outline
                          : Icons.radio_button_unchecked,
                      size: 20,
                      color: QingColors.teal,
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text('${item['title'] ?? item['tool']}')),
                    const SizedBox(width: 8),
                    Text(
                      agentStepLabel('${item['status']}'),
                      style: const TextStyle(color: QingColors.muted),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      if (run.status == 'waiting_input') ...[
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '请补充以下资料',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              for (final q in run.questions)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('• ${q['question'] ?? q['label']}'),
                ),
              const SizedBox(height: 18),
              _recordForm(),
              const SizedBox(height: 18),
              FilledButton(
                key: const ValueKey('agent-submit-input'),
                onPressed: _busy || _conflict
                    ? null
                    : () => _mutate('input', {'record': _input()}),
                child: const Text('保存补充资料'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
      ],
      if (run.artifact.isNotEmpty) ...[
        _artifactPanel(run),
        const SizedBox(height: 18),
      ],
      SectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '执行记录',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const Text(
              '这里只展示工具调用与资料摘要，便于核对过程。',
              style: TextStyle(color: QingColors.muted),
            ),
            for (final event in run.events.reversed)
              ExpansionTile(
                key: ValueKey('agent-event-${event['seq']}'),
                tilePadding: EdgeInsets.zero,
                title: Text(
                  '${event['seq']}. ${event['title'] ?? event['type']}',
                ),
                subtitle: Text(
                  '${event['tool'] ?? ''} · ${agentEventLabel(event)}',
                ),
                childrenPadding: const EdgeInsets.only(bottom: 16),
                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('输入：${_summary(event['input_summary'])}'),
                  const SizedBox(height: 8),
                  Text('输出：${_summary(event['output_summary'])}'),
                  const SizedBox(height: 8),
                  Text(
                    formatDate(event['created_at']),
                    style: const TextStyle(color: QingColors.muted),
                  ),
                ],
              ),
          ],
        ),
      ),
    ];
  }

  String _summary(dynamic value) => value == null || value == ''
      ? '—'
      : value is String
      ? value
      : const JsonEncoder.withIndent('  ').convert(value);

  Future<void> _showPhenotype(
    Map<String, dynamic> phenotype,
  ) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const ValueKey('agent-phenotype-dialog'),
      title: Text('${phenotype['label'] ?? 'HPO 表型'}'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('中文名称：${phenotype['label'] ?? '未提供'}'),
            Text('English: ${phenotype['english_name'] ?? '未提供'}'),
            const SizedBox(height: 10),
            SelectableText('HPO: ${phenotype['hpo_id'] ?? '未提供编码'}'),
            if ('${phenotype['category'] ?? ''}'.isNotEmpty)
              Text('专科分类：${phenotype['category']}'),
            if ('${phenotype['matched_term'] ?? ''}'.isNotEmpty)
              Text('原文匹配：${phenotype['matched_term']}'),
            if ('${phenotype['check_points'] ?? ''}'.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('资料核对：${phenotype['check_points']}'),
            ],
            const SizedBox(height: 10),
            Text(
              '来源：${phenotype['source'] ?? 'Human Phenotype Ontology (HPO)'}',
            ),
            SelectableText(
              '${phenotype['source_url'] ?? 'https://hpo.jax.org/'}',
              key: const ValueKey('agent-phenotype-source-url'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );

  List<Map<String, String>> _conflictLocations(Map<String, dynamic> conflict) {
    String? normalizeSection(dynamic value) {
      var section = '$value'.trim();
      if (section.startsWith('sections.')) {
        section = section.substring('sections.'.length);
      }
      if (agentSectionLabels.containsKey(section)) return section;
      return switch (section) {
        'symptoms' => 'chief_complaint',
        'examination' => 'ophthalmic_examination',
        'history' => 'past_history',
        'disease' => 'preliminary_diagnosis',
        _ => null,
      };
    }

    final rawLocations = conflict['locations'];
    final candidates = <Map<String, dynamic>>[];
    if (rawLocations is List) {
      candidates.addAll(
        rawLocations.whereType<Map>().map(
          (item) => Map<String, dynamic>.from(item),
        ),
      );
    }
    if (candidates.isEmpty && conflict['fields'] is List) {
      candidates.addAll(
        (conflict['fields'] as List).map(
          (field) => <String, dynamic>{'field_path': field},
        ),
      );
    }
    if (candidates.isEmpty) candidates.add(conflict);

    final locations = <String, Map<String, String>>{};
    for (final candidate in candidates) {
      final section =
          normalizeSection(candidate['section']) ??
          normalizeSection(candidate['field_path'] ?? candidate['field']);
      if (section == null) continue;
      locations.putIfAbsent(
        section,
        () => {
          'section': section,
          'label': '${candidate['field_label'] ?? agentSectionLabels[section]}',
        },
      );
    }
    return locations.values.toList();
  }

  Future<void> _locateConflict(
    Map<String, dynamic> conflict, {
    String? targetSection,
  }) async {
    final locations = _conflictLocations(conflict);
    final section =
        targetSection ??
        (locations.isEmpty ? null : locations.first['section']);
    if (section == null) return;
    final target = _sectionAnchors[section]?.currentContext;
    if (target == null) return;
    setState(() => _focusedSection = section);
    await Scrollable.ensureVisible(
      target,
      alignment: 0.12,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOut,
    );
  }

  Widget _artifactPanel(AgentRun run) {
    final editable = run.status == 'waiting_review' && !_busy;
    final missing = (run.quality['missing'] as List? ?? [])
        .map((e) => '$e')
        .toList();
    final warnings = (run.quality['warnings'] as List? ?? [])
        .map((e) => '$e')
        .toList();
    final conflicts = run.conflicts;
    final hasUnconfirmedConflicts = conflicts.any(
      (c) => !_confirmedConflicts.contains('${c['id']}'),
    );
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '十段式眼科病历草稿',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            run.status == 'completed'
                ? '已保存人工确认时的内容快照。'
                : '请核对十段内容与矛盾提示后再确认；自动整理的草稿不会直接归档。',
          ),
          if (run.phenotypes.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: run.phenotypes
                  .map(
                    (p) => ActionChip(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _showPhenotype(p),
                      label: Text(
                        '${p['label']} (${p['hpo_id']})',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: 16),
          for (final entry in agentSectionLabels.entries)
            Padding(
              key: _sectionAnchors[entry.key],
              padding: const EdgeInsets.only(bottom: 16),
              child: TextField(
                key: ValueKey('agent-section-${entry.key}'),
                controller: _sections[entry.key],
                readOnly: !editable,
                minLines: 2,
                maxLines: 10,
                onChanged: (_) => setState(() => _draftDirty = true),
                decoration: InputDecoration(
                  labelText: entry.value,
                  filled: _focusedSection == entry.key,
                  fillColor: _focusedSection == entry.key
                      ? const Color(0xFFFFF2C9)
                      : null,
                ),
              ),
            ),
          const Text(
            '资料核对与矛盾质控',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          Text(
            _draftDirty
                ? '内容已修改，保存后更新核对结果。'
                : missing.isEmpty
                ? '未发现待补充资料项。'
                : '待补充：${missing.join('、')}',
          ),
          for (final warning in warnings) Text('• $warning'),
          if (conflicts.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text(
              '前后一致性矛盾提示（归档前须逐条确认）',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: Color(0xFF9D4934),
              ),
            ),
            const SizedBox(height: 6),
            for (final c in conflicts)
              Builder(
                builder: (context) {
                  final locations = _conflictLocations(c);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        CheckboxListTile(
                          key: ValueKey('agent-conflict-${c['id']}'),
                          contentPadding: EdgeInsets.zero,
                          value: _confirmedConflicts.contains('${c['id']}'),
                          onChanged: editable
                              ? (checked) => setState(() {
                                  final id = '${c['id']}';
                                  if (checked == true) {
                                    _confirmedConflicts.add(id);
                                  } else {
                                    _confirmedConflicts.remove(id);
                                  }
                                })
                              : null,
                          title: Text(
                            '${c['severity'] ?? 'Warning'} · ${c['title'] ?? '一致性提示'}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '${c['detail'] ?? ''}'
                            '${c['suggestion'] == null ? '' : '\n建议修订：${c['suggestion']}'}',
                          ),
                        ),
                        if (locations.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(left: 12, bottom: 4),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final location in locations)
                                  TextButton.icon(
                                    key: ValueKey(
                                      'agent-conflict-locate-${c['id']}-${location['section']}',
                                    ),
                                    onPressed: () => _locateConflict(
                                      c,
                                      targetSection: location['section'],
                                    ),
                                    icon: const Icon(
                                      Icons.my_location_outlined,
                                      size: 16,
                                    ),
                                    label: Text('定位：${location['label']}'),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
          ],
          const SizedBox(height: 18),
          const Text(
            '资料来源与循证检索',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          if (run.referenceSummary.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 6),
              child: InlineNotice(text: run.referenceSummary),
            ),
          if (run.sources.isEmpty) const Text('没有外部资料来源；请根据原始输入核对。'),
          for (final source in run.sources)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${source['title'] ?? source['id']}${source['evidence_grade'] != null ? ' · 证据等级：${source['evidence_grade']}' : ''}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text('${source['detail'] ?? ''}'),
                  if ('${source['url'] ?? ''}'.isNotEmpty)
                    SelectableText(
                      '${source['url']}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: QingColors.teal,
                      ),
                    ),
                ],
              ),
            ),
          if (run.status == 'waiting_review') ...[
            const SizedBox(height: 20),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('agent-save-draft'),
                  onPressed: _busy || _conflict || !_draftDirty
                      ? null
                      : () => _mutate('draft', {
                          'sections': {
                            for (final e in _sections.entries)
                              e.key: e.value.text,
                          },
                          'confirmed_conflicts': _confirmedConflicts.toList(),
                        }, patch: true),
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('保存草稿修改'),
                ),
                FilledButton.icon(
                  key: const ValueKey('agent-confirm'),
                  onPressed:
                      _busy ||
                          _conflict ||
                          _draftDirty ||
                          hasUnconfirmedConflicts
                      ? null
                      : _confirm,
                  icon: const Icon(Icons.task_alt),
                  label: const Text('人工确认归档'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
