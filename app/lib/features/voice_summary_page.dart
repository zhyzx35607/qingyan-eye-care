import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/agent_models.dart';
import '../core/api.dart';
import '../widgets/ui.dart';
import 'agent_page.dart';
import 'diagnosis_page.dart';

class VoiceSummaryPage extends StatefulWidget {
  const VoiceSummaryPage({super.key, required this.api});
  final Api api;

  @override
  State<VoiceSummaryPage> createState() => _VoiceSummaryPageState();
}

class _VoiceSummaryPageState extends State<VoiceSummaryPage> {
  final _name = TextEditingController();
  final _age = TextEditingController();
  final _complaint = TextEditingController();
  final _utterance = TextEditingController();
  final List<Map<String, dynamic>> _segments = [];
  List<Map<String, dynamic>> _history = [];
  Map<String, dynamic>? _summary;
  String _selectedRole = 'patient';
  String _sex = '未知';
  bool _busy = false;
  bool _loadingHistory = false;
  String? _error;

  static const _roles = {
    'doctor': '医生',
    'patient': '患者',
    'family': '家属/陪诊',
  };

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    _name.dispose();
    _age.dispose();
    _complaint.dispose();
    _utterance.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    setState(() => _loadingHistory = true);
    try {
      final rows = await widget.api.get('/consultations');
      if (mounted && rows is List) {
        setState(
          () => _history = rows
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList(),
        );
      }
    } catch (_) {
      // History is optional on first load.
    } finally {
      if (mounted) setState(() => _loadingHistory = false);
    }
  }

  void _addSegment() {
    final text = _utterance.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _segments.add({
        'speaker': _selectedRole,
        'role': _selectedRole,
        'text': text,
        'begin_ms': _segments.length * 4000,
        'end_ms': (_segments.length + 1) * 4000,
      });
      _utterance.clear();
      _error = null;
    });
  }

  void _loadDemoDialogue() {
    _name.text = '合成演示患者';
    _age.text = '62';
    setState(() {
      _sex = '男';
      _complaint.text = '左眼视物变形伴模糊一周';
      _segments
        ..clear()
        ..addAll([
          {
            'speaker': 'doctor',
            'role': 'doctor',
            'text': '请问左眼看门框直线变形有多久了？测过眼压和黄斑OCT吗？',
            'begin_ms': 0,
            'end_ms': 3800,
          },
          {
            'speaker': 'patient',
            'role': 'patient',
            'text': '大概三四天，我一直有看手机习惯，没有糖尿病。',
            'begin_ms': 4000,
            'end_ms': 7800,
          },
          {
            'speaker': 'family',
            'role': 'family',
            'text': '不对，他记错了！去年体检血糖偏高还偷偷停了药，最近还总说眼前有黑影飘，我不同意拖着不查眼底。',
            'begin_ms': 8000,
            'end_ms': 13200,
          },
        ]);
      _error = null;
    });
  }

  Future<void> _summarize() async {
    if (_segments.isEmpty && _utterance.text.trim().isEmpty) {
      setState(() => _error = '请先添加至少一条多角色问诊对话（或点击“载入多角色演示对话”）。');
      return;
    }
    if (_utterance.text.trim().isNotEmpty) {
      _addSegment();
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.post('/consultations/summarize', {
        'patient': {
          'patient_name': _name.text.trim(),
          'age_text': _age.text.trim(),
          'sex': _sex,
          'chief_complaint': _complaint.text.trim(),
        },
        'segments': _segments,
      });
      if (!mounted) return;
      setState(() => _summary = Map<String, dynamic>.from(result as Map));
      await _loadHistory();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSaved(String id) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final doc = await widget.api.get('/consultations/$id');
      if (mounted) {
        setState(() => _summary = Map<String, dynamic>.from(doc as Map));
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendToDraft() async {
    final draft = Map<String, dynamic>.from(
      (_summary?['suggested_draft'] as Map?) ?? {},
    );
    if (draft.isEmpty) return;
    setState(() => _busy = true);
    try {
      final saved = await widget.api.post('/drafts', draft);
      if (!mounted) return;
      showNotice(context, '已生成十段式病历草稿，正在打开诊疗工作台');
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('语音总结转十段式病历')),
            body: DiagnosisPage(
              api: widget.api,
              initialRecord: {'kind': 'draft', 'record': saved},
              protectRoute: true,
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendToAgent() async {
    final draft = Map<String, dynamic>.from(
      (_summary?['suggested_draft'] as Map?) ?? {},
    );
    if (draft.isEmpty) return;
    setState(() => _busy = true);
    try {
      final run = await widget.api.post('/agent/runs', {
        'goal': '基于多角色问诊语音总结整理十段式病历草稿并核对异议与矛盾',
        'record': agentRecord(draft),
      });
      if (!mounted) return;
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => AgentPage(api: widget.api, initialRunId: '${run['id']}'),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    final keywords = summary?['keywords'] is List
        ? (summary!['keywords'] as List).whereType<Map>().toList()
        : <Map>[];
    final todos = summary?['to_do_items'] is List
        ? (summary!['to_do_items'] as List).map((e) => '$e').toList()
        : <String>[];
    final roleSummary = summary?['role_summary'] is Map
        ? summary!['role_summary'] as Map
        : <String, dynamic>{};

    return Scaffold(
      appBar: AppBar(
        title: const Text('多角色问诊语音总结'),
        actions: [
          TextButton.icon(
            key: const ValueKey('voice-summary-demo-btn'),
            onPressed: _busy ? null : _loadDemoDialogue,
            icon: const Icon(Icons.auto_fix_high_outlined, size: 18),
            label: const Text('载入演示对话'),
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const PageHeader(
                title: '多角色问诊转写与结构化总结',
                subtitle: '支持医生 / 患者 / 家属第三角色补充与异议识别、医学关键词高亮，并一键转入十段式病历草稿。',
              ),
              if (_error != null) ...[
                InlineNotice(text: _error!, error: true),
                const SizedBox(height: 14),
              ],
              SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      '患者上下文与多角色对话分段',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        SizedBox(
                          width: 200,
                          child: TextField(
                            controller: _name,
                            decoration: const InputDecoration(labelText: '患者姓名'),
                          ),
                        ),
                        SizedBox(
                          width: 120,
                          child: TextField(
                            controller: _age,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: '年龄'),
                          ),
                        ),
                        SizedBox(
                          width: 120,
                          child: DropdownButtonFormField<String>(
                            initialValue: _sex,
                            decoration: const InputDecoration(labelText: '性别'),
                            items: ['男', '女', '未知']
                                .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                                .toList(),
                            onChanged: (v) => setState(() => _sex = v ?? '未知'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _complaint,
                      decoration: const InputDecoration(labelText: '主诉摘要（可选）'),
                    ),
                    const SizedBox(height: 16),
                    SegmentedButton<String>(
                      segments: _roles.entries
                          .map((e) => ButtonSegment(value: e.key, label: Text(e.value)))
                          .toList(),
                      selected: {_selectedRole},
                      onSelectionChanged: (s) => setState(() => _selectedRole = s.first),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('voice-summary-utterance'),
                            controller: _utterance,
                            minLines: 1,
                            maxLines: 3,
                            decoration: InputDecoration(
                              labelText: '输入「${_roles[_selectedRole]}」发言',
                              hintText: '例如：家属补充“不对，他去年血糖就偏高…”',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton.icon(
                          key: const ValueKey('voice-summary-add-segment'),
                          onPressed: _busy ? null : _addSegment,
                          icon: const Icon(Icons.add),
                          label: const Text('添加分段'),
                        ),
                      ],
                    ),
                    if (_segments.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      for (var i = 0; i < _segments.length; i++)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Chip(
                            label: Text(
                              _roles[_segments[i]['role']] ?? '说话人',
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                          title: Text('${_segments[i]['text']}'),
                          trailing: IconButton(
                            tooltip: '移除',
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: _busy
                                ? null
                                : () => setState(() => _segments.removeAt(i)),
                          ),
                        ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      key: const ValueKey('voice-summary-submit'),
                      onPressed: _busy ? null : _summarize,
                      icon: const Icon(Icons.summarize_outlined),
                      label: Text(_busy ? '正在提炼总结…' : '生成多角色问诊总结'),
                    ),
                  ],
                ),
              ),
              if (summary != null) ...[
                const SizedBox(height: 20),
                SectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${summary['title'] ?? '问诊总结'}',
                              style: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          ModeBadge(mode: '${summary['mode'] ?? 'demo'}'),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (roleSummary['dissent_count'] != null &&
                          (roleSummary['dissent_count'] as num) > 0)
                        InlineNotice(
                          text:
                              '检测到 ${roleSummary['dissent_count']} 处多角色补充或不同意见，病历核对时请重点复核时间线与依从性。',
                          error: true,
                        ),
                      if (keywords.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        const Text(
                          '医学关键词高亮提取',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: keywords
                              .map(
                                (k) => Chip(
                                  visualDensity: VisualDensity.compact,
                                  backgroundColor: k['category'] == 'red_flag'
                                      ? const Color(0xFFFFEBE6)
                                      : QingColors.mint,
                                  label: Text(
                                    k['hpo_id'] != null
                                        ? '${k['term']} · ${k['hpo_id']}'
                                        : '${k['term']}',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ],
                      const SizedBox(height: 14),
                      const Text('讨论要点', style: TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      SelectableText('${summary['discussion'] ?? ''}'),
                      const SizedBox(height: 14),
                      const Text('初步结论', style: TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      SelectableText('${summary['conclusions'] ?? ''}'),
                      const SizedBox(height: 14),
                      const Text('待办事项', style: TextStyle(fontWeight: FontWeight.bold)),
                      for (final item in todos)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text('• $item'),
                        ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          FilledButton.icon(
                            key: const ValueKey('voice-summary-to-draft'),
                            onPressed: _busy ? null : _sendToDraft,
                            icon: const Icon(Icons.note_add_outlined),
                            label: const Text('一键转入十段式病历草稿'),
                          ),
                          OutlinedButton.icon(
                            key: const ValueKey('voice-summary-to-agent'),
                            onPressed: _busy ? null : _sendToAgent,
                            icon: const Icon(Icons.account_tree_outlined),
                            label: const Text('带入 Agent 核对流程'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              final text =
                                  '讨论要点：\n${summary['discussion']}\n\n初步结论：\n${summary['conclusions']}\n\n待办事项：\n${todos.map((e) => '- $e').join('\n')}';
                              Clipboard.setData(ClipboardData(text: text));
                              showNotice(context, '已复制问诊总结');
                            },
                            icon: const Icon(Icons.copy_outlined),
                            label: const Text('复制总结'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              if (_history.isNotEmpty || _loadingHistory) ...[
                const SizedBox(height: 22),
                SectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '历史语音总结记录',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                      if (_loadingHistory) const LinearProgressIndicator(),
                      for (final item in _history)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('${item['title'] ?? '问诊总结'}'),
                          subtitle: Text(
                            '分段 ${item['segment_count'] ?? 0} · 关键词 ${item['keyword_count'] ?? 0}${item['has_dissent'] == true ? ' · 含角色异议' : ''}',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _busy ? null : () => _openSaved('${item['id']}'),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
