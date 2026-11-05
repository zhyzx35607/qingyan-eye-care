import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import '../core/api.dart';
import '../widgets/ui.dart';

class ResourcesPage extends StatefulWidget {
  const ResourcesPage({super.key, required this.api});
  final Api api;
  @override
  State<ResourcesPage> createState() => _ResourcesPageState();
}

class _ResourcesPageState extends State<ResourcesPage> {
  final _question = TextEditingController();
  int _tab = 0;
  bool _busy = false;
  bool _loading = true;
  String? _error;
  String? _reportId;
  List<dynamic> _reports = [];
  List<dynamic> _risks = [];
  List<dynamic> _treatments = [];
  Map<String, dynamic>? _risk;
  Map<String, dynamic>? _treatment;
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
      final responses = await Future.wait([
        widget.api.get('/reports'),
        widget.api.get('/risk'),
        widget.api.get('/treatments'),
      ]);
      if (mounted) {
        setState(() {
          _reports = responses[0] as List;
          _risks = responses[1] as List;
          _treatments = responses[2] as List;
          if (!_reports.any((r) => '${r['id']}' == _reportId)) _reportId = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _analyzeRisk() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.post('/risk', {
        if (_reportId != null) 'report_id': _reportId,
      });
      if (mounted) {
        setState(() {
          _risk = Map<String, dynamic>.from(result);
          _risks.insert(0, result);
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _askTreatment() async {
    if (_question.text.trim().length < 2) {
      setState(() => _error = '请至少输入 2 个字描述你想了解的问题。');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.post('/treatments', {
        'question': _question.text.trim(),
      });
      if (mounted) {
        setState(() {
          _treatment = Map<String, dynamic>.from(result);
          _treatments.insert(0, result);
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _load,
    child: ListView(
      padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 16 : 28),
      children: [
        PageHeader(
          title: '健康洞察',
          subtitle: '了解相关风险，整理适合就诊时讨论的问题。',
          trailing: IconButton(
            tooltip: '刷新记录',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(
              value: 0,
              icon: Icon(Icons.visibility_outlined, size: 19),
              label: Text('眼观全身'),
            ),
            ButtonSegment(
              value: 1,
              icon: Icon(Icons.medical_information_outlined, size: 19),
              label: Text('治疗建议'),
            ),
          ],
          selected: {_tab},
          onSelectionChanged: (s) => setState(() {
            _tab = s.first;
            _error = null;
          }),
        ),
        const SizedBox(height: 24),
        if (_error != null) ...[
          InlineNotice(text: _error!, error: true),
          const SizedBox(height: 16),
        ],
        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(42),
              child: CircularProgressIndicator(),
            ),
          )
        else if (_tab == 0)
          ..._riskSection()
        else
          ..._treatmentSection(),
      ],
    ),
  );

  List<Widget> _riskSection() => [
    SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '从眼部资料了解全身风险',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: QingColors.ink,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            '选择一份诊疗报告，查看服务返回的关联风险提示。风险提示需要结合临床检查进一步确认。',
            style: TextStyle(
              fontSize: 13,
              color: QingColors.muted,
              height: 1.8,
            ),
          ),
          const SizedBox(height: 20),
          DropdownButtonFormField<String>(
            key: ValueKey(_reports.length),
            initialValue: _reportId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '关联诊疗报告'),
            items: [
              const DropdownMenuItem<String>(
                value: null,
                child: Text('不关联报告 · 查看演示流程'),
              ),
              ..._reports.map(
                (r) => DropdownMenuItem(
                  value: '${r['id']}',
                  child: Text(
                    '${r['patient_name']} · ${r['title']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
            onChanged: _busy ? null : (v) => setState(() => _reportId = v),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _busy ? null : _analyzeRisk,
            icon: const Icon(Icons.insights_rounded, size: 19),
            label: Text(_busy ? '正在分析…' : '查看风险分析'),
          ),
        ],
      ),
    ),
    if (_risk != null) ...[const SizedBox(height: 20), _riskResult(_risk!)],
    const SizedBox(height: 26),
    _historyTitle('风险分析记录', _risks.length),
    if (_risks.isEmpty)
      const EmptyPanel(
        icon: Icons.insights_outlined,
        title: '暂无分析记录',
        message: '完成一次分析后，可在这里重新查看。',
      )
    else
      ..._risks.map(
        (r) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SectionCard(
            padding: const EdgeInsets.all(4),
            child: ListTile(
              leading: const Icon(
                Icons.visibility_outlined,
                color: QingColors.teal,
              ),
              title: const Text('眼观全身风险分析', style: TextStyle(fontSize: 14)),
              subtitle: Text(
                formatDate(r['created_at']),
                style: const TextStyle(fontSize: 11),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showDialog<void>(
                context: context,
                builder: (_) => Dialog(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 700),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          _riskResult(Map<String, dynamic>.from(r)),
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('关闭'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
  ];

  Widget _riskResult(Map<String, dynamic> risk) => SectionCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                '风险结果',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                  color: QingColors.ink,
                ),
              ),
            ),
            ModeBadge(mode: '${risk['mode']}'),
          ],
        ),
        const SizedBox(height: 16),
        InlineNotice(text: '${risk['summary'] ?? ''}'),
        const SizedBox(height: 18),
        ...(risk['items'] is List ? risk['items'] as List : []).map(
          (item) => Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: QingColors.canvas,
                borderRadius: BorderRadius.circular(13),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${item['name']}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: QingColors.ink,
                          ),
                        ),
                      ),
                      Text(
                        '${item['level']}',
                        style: const TextStyle(
                          color: QingColors.teal,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${item['description']}',
                    style: const TextStyle(
                      color: QingColors.muted,
                      fontSize: 12,
                      height: 1.7,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );

  List<Widget> _treatmentSection() => [
    SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '查询治疗与日常管理建议',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: QingColors.ink,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            '描述你关注的疾病或症状，获取就医沟通和健康管理参考。',
            style: TextStyle(
              fontSize: 13,
              color: QingColors.muted,
              height: 1.8,
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _question,
            minLines: 3,
            maxLines: 5,
            maxLength: 2000,
            decoration: const InputDecoration(
              hintText: '例如：眼睛干涩时，复诊需要向医生说明哪些情况？',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _askTreatment,
            icon: const Icon(Icons.auto_awesome_outlined, size: 18),
            label: Text(_busy ? '正在整理…' : '查询建议'),
          ),
        ],
      ),
    ),
    if (_treatment != null) ...[
      const SizedBox(height: 20),
      _treatmentResult(_treatment!),
    ],
    const SizedBox(height: 26),
    _historyTitle('历史查询', _treatments.length),
    if (_treatments.isEmpty)
      const EmptyPanel(
        icon: Icons.library_books_outlined,
        title: '暂无查询记录',
        message: '查询结果会自动保存，方便后续回顾。',
      )
    else
      ..._treatments.map(
        (t) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SectionCard(
            padding: const EdgeInsets.all(4),
            child: ExpansionTile(
              shape: const Border(),
              collapsedShape: const Border(),
              leading: const Icon(
                Icons.medical_information_outlined,
                color: QingColors.teal,
              ),
              title: Text(
                '${t['question']}',
                style: const TextStyle(fontSize: 14),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                formatDate(t['created_at']),
                style: const TextStyle(fontSize: 11),
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: _treatmentResult(Map<String, dynamic>.from(t)),
                ),
              ],
            ),
          ),
        ),
      ),
  ];

  Widget _treatmentResult(Map<String, dynamic> treatment) => SectionCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                '参考建议',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: QingColors.ink,
                ),
              ),
            ),
            ModeBadge(mode: '${treatment['mode']}'),
          ],
        ),
        const SizedBox(height: 14),
        MarkdownBody(
          data: '${treatment['answer']}',
          selectable: true,
          styleSheet: MarkdownStyleSheet(
            p: const TextStyle(
              fontSize: 14,
              height: 1.8,
              color: QingColors.ink,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _historyTitle(String title, int count) => Padding(
    padding: const EdgeInsets.only(bottom: 15),
    child: Row(
      children: [
        Text(
          title,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 18,
            color: QingColors.ink,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '$count',
          style: const TextStyle(color: QingColors.muted, fontSize: 13),
        ),
      ],
    ),
  );
}
