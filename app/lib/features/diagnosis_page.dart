import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../core/api.dart';
import '../core/models.dart';
import '../widgets/ui.dart';
import 'reports_page.dart';
import 'chat_page.dart';
import 'records_page.dart';
import '../widgets/record_review.dart';

class DiagnosisPage extends StatefulWidget {
  const DiagnosisPage({
    super.key,
    required this.api,
    this.initialRecord,
    this.protectRoute = false,
  });
  final Api api;
  final Map<String, dynamic>? initialRecord;
  final bool protectRoute;
  @override
  State<DiagnosisPage> createState() => _DiagnosisPageState();
}

class _DiagnosisPageState extends State<DiagnosisPage> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _age = TextEditingController();
  final _symptoms = TextEditingController();
  final _history = TextEditingController();
  final _examination = TextEditingController();
  final _supplement = TextEditingController();
  final _disease = TextEditingController();
  String _sex = '未知';
  int _step = 0;
  bool _busy = false;
  String? _error;
  String? _caseId;
  String? _caseFingerprint;
  Map<String, dynamic>? _analysis;
  Map<String, dynamic>? _report;
  final List<Map<String, dynamic>> _images = [];
  final _scroll = ScrollController();
  String? _draftId, _savedPayload;
  int? _draftVersion;
  String? _savedAt;
  Map<String, dynamic>? _review;
  bool _restoring = false;
  bool _allowPop = false, _leaving = false;

  Map<String, dynamic> get _draftPayload => {
    'patient_name': _name.text.trim(),
    'age_text': _age.text.trim(),
    'sex': _sex,
    'symptoms': _symptoms.text.trim(),
    'history': _history.text.trim(),
    'examination': _examination.text.trim(),
    'image_ids': _images.map((image) => '${image['id']}').toList(),
    'supplement': _supplement.text.trim(),
    'disease': _disease.text.trim(),
    'step': _step,
    'case_id': _caseId,
  };

  bool get _hasContent =>
      [
        _name,
        _age,
        _symptoms,
        _history,
        _examination,
        _supplement,
        _disease,
      ].any((c) => c.text.isNotEmpty) ||
      _images.isNotEmpty;
  bool get _dirty =>
      (_hasContent || _draftId != null) &&
      jsonEncode(_draftPayload) != _savedPayload;

  @override
  void initState() {
    super.initState();
    for (final controller in [
      _name,
      _age,
      _symptoms,
      _history,
      _examination,
      _supplement,
      _disease,
    ]) {
      controller.addListener(_edited);
    }
    if (widget.initialRecord != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _restore(widget.initialRecord!),
      );
    }
  }

  void _edited() {
    if (_restoring || !mounted) return;
    setState(() {
      _review = null;
      _invalidateChangedAnalysis();
    });
  }

  void _invalidateChangedAnalysis() {
    if (_caseFingerprint == null ||
        _caseFingerprint == jsonEncode(_patient.toJson())) {
      return;
    }
    _caseId = null;
    _caseFingerprint = null;
    _analysis = null;
    _report = null;
    if (_step > 1) _step = 1;
  }

  void _top() {
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _saveDraft({bool asNew = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final payload = _draftPayload;
      final result = _draftId == null || asNew
          ? await widget.api.post('/drafts', payload)
          : await widget.api.patch('/drafts/$_draftId', {
              ...payload,
              'version': _draftVersion,
            });
      if (!mounted) return;
      setState(() {
        _draftId = '${result['id']}';
        _draftVersion = result['version'] as int;
        _savedAt = '${result['updated_at']}';
        _caseId = result['case_id'] as String?;
        _step = result['step'] as int;
        if (_caseId == null) {
          _analysis = null;
          _caseFingerprint = null;
        }
        _savedPayload = jsonEncode(_draftPayload);
      });
      showNotice(context, asNew ? '已另存为新草稿，原草稿保留。' : '草稿已保存，可在患者记录中继续。');
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
      if (mounted && e is ApiException && e.statusCode == 409) {
        // Never overwrite a newer draft silently. Keep the current form intact.
        final saveCopy = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('草稿已有新版本'),
            content: const Text('当前输入仍保留在页面中。可以返回患者记录读取最新版本，或把当前内容另存为新草稿。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('保留当前输入'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('另存为新草稿'),
              ),
            ],
          ),
        );
        if (saveCopy == true && mounted) {
          setState(() => _busy = false);
          await _saveDraft(asNew: true);
        }
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _top();
      }
    }
  }

  Future<bool> _allowReplace({bool leaving = false}) async {
    if (!_dirty) return true;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('当前资料尚未保存'),
            content: Text(
              leaving
                  ? '返回会丢失本次未保存修改。请先保存草稿，或确认放弃修改。'
                  : '恢复记录会替换当前表单。请先保存草稿，或确认放弃本次未保存修改。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('返回保存'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('放弃修改并继续'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _leaveRoute(bool didPop) async {
    if (didPop || _leaving) return;
    if (_busy) {
      showNotice(context, '正在保存或加载资料，请稍候返回。');
      return;
    }
    _leaving = true;
    final allowed = await _allowReplace(leaving: true);
    _leaving = false;
    if (!allowed || !mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context);
    });
  }

  Future<void> _openRecords() async {
    if (_busy) return;
    final selection = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => RecordsPage(api: widget.api)),
    );
    if (!mounted || selection == null || !await _allowReplace() || !mounted) {
      return;
    }
    await _restore(selection);
  }

  Future<void> _restore(Map<String, dynamic> selection) async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final isDraft = selection['kind'] == 'draft';
      final id = selection['record']['id'];
      final record = Map<String, dynamic>.from(
        await widget.api.get('${isDraft ? '/drafts' : '/cases'}/$id'),
      );
      final images = <Map<String, dynamic>>[];
      for (final metadata in record['images'] as List? ?? []) {
        final bytes = await widget.api.imageContent('${metadata['id']}');
        images.add({...Map<String, dynamic>.from(metadata), 'bytes': bytes});
      }
      if (!mounted) return;
      final caseData = isDraft ? record['linked_case'] as Map? : record;
      final reports = !isDraft ? record['reports'] as List? ?? [] : [];
      final latestReport = reports.isNotEmpty
          ? reports.first as Map
          : <String, dynamic>{};
      _restoring = true;
      _name.text = '${record['patient_name'] ?? ''}';
      _age.text = isDraft
          ? '${record['age_text'] ?? ''}'
          : '${record['age'] ?? ''}';
      _symptoms.text = '${record['symptoms'] ?? ''}';
      _history.text = '${record['history'] ?? ''}';
      _examination.text = '${record['examination'] ?? ''}';
      _supplement.text =
          '${(isDraft ? record : latestReport)['supplement'] ?? ''}';
      _disease.text = '${(isDraft ? record : latestReport)['disease'] ?? ''}';
      setState(() {
        _sex = ['男', '女', '未知'].contains(record['sex'])
            ? record['sex'] as String
            : '未知';
        _images
          ..clear()
          ..addAll(images);
        _caseId = caseData?['id'] as String?;
        _caseFingerprint = _caseId == null
            ? null
            : jsonEncode(_patient.toJson());
        _analysis = caseData?['analysis'] is Map
            ? Map<String, dynamic>.from(caseData!['analysis'])
            : null;
        _step = isDraft
            ? (record['step'] as int).clamp(0, _analysis == null ? 1 : 3)
            : (_analysis == null ? 1 : 3);
        _report = null;
        _review = null;
        _draftId = isDraft ? '${record['id']}' : null;
        _draftVersion = isDraft ? record['version'] as int : null;
        _savedAt = isDraft ? '${record['updated_at']}' : null;
        _savedPayload = jsonEncode(_draftPayload);
      });
      showNotice(context, isDraft ? '草稿已恢复，附件与进度已加载。' : '病例资料已加载；已有报告保持原记录。');
    } catch (e) {
      if (mounted) setState(() => _error = '恢复失败，当前资料已保留。$e');
    } finally {
      _restoring = false;
      if (mounted) {
        setState(() => _busy = false);
        _top();
      }
    }
  }

  Future<void> _checkRecord() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.post('/records/review', _draftPayload);
      if (mounted) setState(() => _review = Map<String, dynamic>.from(result));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _top();
      }
    }
  }

  void _editField(String field) {
    setState(() {
      _review = null;
      _step = ['image_ids', 'analysis', 'images'].contains(field)
          ? 1
          : ['supplement', 'disease'].contains(field) && _analysis != null
          ? 3
          : 0;
    });
    _top();
  }

  PatientDraft get _patient => PatientDraft(
    name: _name.text,
    age: int.tryParse(_age.text) ?? 0,
    sex: _sex,
    symptoms: _symptoms.text,
    history: _history.text,
    examination: _examination.text,
    imageIds: _images.map((image) => '${image['id']}').toList(),
  );

  Future<void> _pick(String modality) async {
    if (_images.length >= 8) {
      showNotice(context, '单次诊疗最多上传 8 张图像');
      return;
    }
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 95,
      );
      if (file == null || !mounted) return;
      setState(() {
        _busy = true;
        _error = null;
      });
      final uploaded = await widget.api.upload(file, modality);
      final bytes = await file.readAsBytes();
      if (mounted) {
        setState(() {
          _review = null;
          _images.add({...Map<String, dynamic>.from(uploaded), 'bytes': bytes});
          _invalidateChangedAnalysis();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _analyze() async {
    if (_busy) return;
    final rawAge = _age.text.trim();
    final age = int.tryParse(rawAge);
    if (_name.text.trim().isEmpty ||
        _symptoms.text.trim().length < 2 ||
        !RegExp(r'^[0-9]{1,3}$').hasMatch(rawAge) ||
        age == null ||
        age > 120) {
      setState(() {
        _step = 0;
        _error = '请先完整填写患者姓名、0–120 岁整数年龄及至少 2 个字的主要症状。';
      });
      _top();
      return;
    }
    if (_images.isEmpty) {
      setState(() => _error = '请先上传至少一张眼底或 OCT 图像。');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _review = null;
    });
    try {
      final payload = _patient.toJson();
      final fingerprint = jsonEncode(payload);
      if (_caseId == null || fingerprint != _caseFingerprint) {
        final result = await widget.api.post('/cases', payload);
        _caseId = '${result['id']}';
        _caseFingerprint = fingerprint;
        _analysis = null;
        _report = null;
      }
      final analysis = await widget.api.post('/cases/$_caseId/analyze');
      if (mounted) {
        setState(() {
          _analysis = Map<String, dynamic>.from(analysis);
          _step = 2;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _generate() async {
    if (_busy || _report != null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final report = await widget.api.post('/cases/$_caseId/report', {
        'supplement': _supplement.text.trim(),
        'disease': _disease.text.trim().isEmpty
            ? '待眼科医生进一步评估'
            : _disease.text.trim(),
      });
      if (mounted) setState(() => _report = Map<String, dynamic>.from(report));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _reset() {
    _restoring = true;
    for (final c in [
      _name,
      _age,
      _symptoms,
      _history,
      _examination,
      _supplement,
      _disease,
    ]) {
      c.clear();
    }
    setState(() {
      _step = 0;
      _sex = '未知';
      _images.clear();
      _caseId = null;
      _caseFingerprint = null;
      _analysis = null;
      _report = null;
      _error = null;
      _draftId = null;
      _draftVersion = null;
      _savedPayload = _savedAt = null;
      _review = null;
    });
    _restoring = false;
    _top();
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _age,
      _symptoms,
      _history,
      _examination,
      _supplement,
      _disease,
    ]) {
      c.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop:
        !widget.protectRoute ||
        _allowPop ||
        (!_busy && (!_dirty || _report != null)),
    onPopInvokedWithResult: (didPop, result) {
      if (widget.protectRoute) _leaveRoute(didPop);
    },
    child: _content(context),
  );

  Widget _content(BuildContext context) => ListView(
    controller: _scroll,
    padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 16 : 28),
    children: [
      const PageHeader(title: '辅助诊疗', subtitle: '从资料采集到结果归档，完成一次完整的眼健康评估。'),
      Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: _busy ? null : _openRecords,
            icon: const Icon(Icons.folder_open_outlined),
            label: const Text('患者记录与草稿'),
          ),
          if (_report == null)
            OutlinedButton.icon(
              onPressed: _busy ? null : _saveDraft,
              icon: const Icon(Icons.save_outlined),
              label: const Text('保存草稿'),
            ),
          if (_report == null)
            OutlinedButton.icon(
              onPressed: _busy ? null : _checkRecord,
              icon: const Icon(Icons.fact_check_outlined),
              label: const Text('检查资料'),
            ),
        ],
      ),
      if (_report == null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            _draftId == null
                ? '未保存草稿 · 可先填写部分资料，保存后稍后继续。'
                : '${_dirty ? '有未保存修改' : '已保存'} · 版本 $_draftVersion · ${formatDate(_savedAt)}',
            style: const TextStyle(fontSize: 12, color: QingColors.muted),
          ),
        ),
      if (_busy)
        const Padding(
          padding: EdgeInsets.only(bottom: 14),
          child: LinearProgressIndicator(),
        ),
      if (_review != null && _report == null) ...[
        RecordReviewCard(
          review: _review!,
          onEditField: _busy ? null : _editField,
        ),
        const SizedBox(height: 20),
      ],
      Row(
        children: List.generate(
          4,
          (i) => Expanded(
            child: Padding(
              padding: EdgeInsets.only(right: i == 3 ? 0 : 8),
              child: Column(
                children: [
                  Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: i <= _step ? QingColors.teal : QingColors.line,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(height: 11),
                  Text(
                    '${i + 1}  ${['患者资料', '检查图像', '分析结果', '问诊报告'][i]}',
                    style: TextStyle(
                      fontSize: 11,
                      color: i == _step ? QingColors.teal : QingColors.muted,
                      fontWeight: i == _step
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 26),
      if (_error != null) ...[
        InlineNotice(text: _error!, error: true),
        const SizedBox(height: 16),
      ],
      if (_report != null)
        _success()
      else ...[
        if (_step == 0)
          KeyedSubtree(
            key: const ValueKey('patient-form'),
            child: _patientForm(),
          ),
        if (_step == 1)
          KeyedSubtree(key: const ValueKey('image-form'), child: _imageForm()),
        if (_step == 2)
          KeyedSubtree(
            key: const ValueKey('analysis-view'),
            child: _analysisView(),
          ),
        if (_step == 3)
          KeyedSubtree(
            key: const ValueKey('followup-form'),
            child: _followupForm(),
          ),
        const SizedBox(height: 22),
        Row(
          children: [
            if (_step > 0)
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _step--;
                        _error = null;
                      }),
                icon: const Icon(Icons.arrow_back, size: 17),
                label: const Text('上一步'),
              ),
            const Spacer(),
            FilledButton.icon(
              onPressed: _busy
                  ? null
                  : () {
                      if (_step == 0) {
                        if (_form.currentState!.validate()) {
                          setState(() {
                            _step = 1;
                            _error = null;
                          });
                        }
                      } else if (_step == 1) {
                        _analyze();
                      } else if (_step == 2) {
                        setState(() {
                          _step = 3;
                          _error = null;
                        });
                      } else {
                        _generate();
                      }
                    },
              icon: _busy
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      _step == 3
                          ? Icons.description_outlined
                          : Icons.arrow_forward,
                      size: 18,
                    ),
              label: Text(
                _busy ? '正在处理…' : ['下一步', '提交并分析', '补充问诊', '生成报告'][_step],
              ),
            ),
          ],
        ),
      ],
      const SizedBox(height: 24),
      const Text(
        '分析与建议作为辅助参考，最终诊断由专业医生结合临床检查确认。',
        style: TextStyle(color: QingColors.muted, fontSize: 11, height: 1.7),
      ),
    ],
  );

  Widget _patientForm() => SectionCard(
    child: Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '建立本次诊疗资料',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: QingColors.ink,
            ),
          ),
          const SizedBox(height: 7),
          const Text(
            '标有 * 的信息为必填项。请使用演示资料完成功能测试。',
            style: TextStyle(
              fontSize: 12,
              color: QingColors.muted,
              height: 1.7,
            ),
          ),
          const SizedBox(height: 22),
          TextFormField(
            controller: _name,
            enabled: !_busy,
            maxLength: 50,
            decoration: const InputDecoration(
              labelText: '患者姓名 *',
              hintText: '例如：演示患者',
            ),
            validator: (v) => (v ?? '').trim().isEmpty ? '请输入患者姓名' : null,
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextFormField(
                  controller: _age,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '年龄 *',
                    suffixText: '岁',
                  ),
                  validator: (v) {
                    final age = int.tryParse(v ?? '');
                    return age == null || age < 0 || age > 120
                        ? '请输入 0–120 的整数'
                        : null;
                  },
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey(_sex),
                  initialValue: _sex,
                  decoration: const InputDecoration(labelText: '性别'),
                  items: ['男', '女', '未知']
                      .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                      .toList(),
                  onChanged: _busy
                      ? null
                      : (v) => setState(() {
                          _sex = v!;
                          _review = null;
                          _invalidateChangedAnalysis();
                        }),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          TextFormField(
            controller: _symptoms,
            enabled: !_busy,
            minLines: 3,
            maxLines: 5,
            maxLength: 2000,
            decoration: const InputDecoration(
              labelText: '主要症状 *',
              hintText: '不适部位、出现时间、持续时长、是否影响视力…',
              alignLabelWithHint: true,
            ),
            validator: (v) =>
                (v ?? '').trim().length < 2 ? '请至少填写 2 个字描述症状' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _history,
            enabled: !_busy,
            minLines: 2,
            maxLines: 4,
            maxLength: 2000,
            decoration: const InputDecoration(
              labelText: '既往病史与用药',
              hintText: '既往眼病、手术、慢性病、药物或过敏情况',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _examination,
            enabled: !_busy,
            minLines: 2,
            maxLines: 4,
            maxLength: 2000,
            decoration: const InputDecoration(
              labelText: '相关检查信息',
              hintText: '已有视力、眼压或其他检查结果，可暂不填写',
              alignLabelWithHint: true,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _imageForm() => SectionCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '上传眼部检查图像',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: QingColors.ink,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          '支持 JPEG、PNG；每张不超过 10 MB。选择与图像相符的类型。',
          style: TextStyle(color: QingColors.muted, fontSize: 12, height: 1.7),
        ),
        const SizedBox(height: 22),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _pick('fundus'),
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('上传眼底图像'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _pick('oct'),
              icon: const Icon(Icons.layers_outlined),
              label: const Text('上传 OCT 图像'),
            ),
          ],
        ),
        const SizedBox(height: 20),
        if (_images.isEmpty)
          const EmptyPanel(
            icon: Icons.image_search_outlined,
            title: '等待添加检查图像',
            message: '图像会随患者资料提交并保存，\n用于展示分析结果和生成诊疗报告。',
          )
        else
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: _images
                .map(
                  (img) => SizedBox(
                    width: 165,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.memory(
                                img['bytes'] as Uint8List,
                                width: 165,
                                height: 130,
                                fit: BoxFit.cover,
                              ),
                            ),
                            Positioned(
                              top: 4,
                              right: 4,
                              child: IconButton.filledTonal(
                                tooltip: '移除此图像',
                                onPressed: _busy
                                    ? null
                                    : () => setState(() {
                                        _images.remove(img);
                                        _review = null;
                                        _invalidateChangedAnalysis();
                                      }),
                                icon: const Icon(Icons.close, size: 17),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          img['modality'] == 'oct' ? 'OCT 图像' : '眼底图像',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: QingColors.ink,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          '${img['width']} × ${img['height']}',
                          style: const TextStyle(
                            color: QingColors.muted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.only(top: 20),
            child: BusyLabel('正在上传或分析图像…'),
          ),
        const SizedBox(height: 18),
        if (widget.api.health['image_configured'] != true)
          const InlineNotice(
            text: '当前图像服务为演示模式：图像尺寸与格式校验真实执行，疾病分类和病灶分割仅展示示例，不构成诊断。',
          ),
      ],
    ),
  );

  Widget _analysisView() {
    final analysis = _analysis ?? {};
    final classifications = analysis['classification'] is List
        ? analysis['classification'] as List
        : [];
    final quality = analysis['quality'];
    final segmentation = analysis['segmentation'];
    String describe(dynamic value) {
      if (value is Map) {
        return value.entries.map((e) => '${e.key}: ${e.value}').join('\n');
      }
      if (value is List) return value.map(describe).join('\n');
      return '$value';
    }

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '图像分析结果',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: QingColors.ink,
                  ),
                ),
              ),
              ModeBadge(mode: '${analysis['mode']}'),
            ],
          ),
          const SizedBox(height: 20),
          InlineNotice(text: '${analysis['summary'] ?? '请结合患者信息阅读分析结果。'}'),
          const SizedBox(height: 24),
          const Text(
            '01  图像质量',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: QingColors.teal,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            describe(quality),
            style: const TextStyle(color: QingColors.ink, height: 1.7),
          ),
          const SizedBox(height: 24),
          const Text(
            '02  分类结果',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: QingColors.teal,
            ),
          ),
          const SizedBox(height: 12),
          ...classifications.map((item) {
            final score = double.tryParse('${item['score']}') ?? 0;
            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${item['label']}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      Text(
                        '${(score * 100).toStringAsFixed(1)}%',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: QingColors.teal,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: score.clamp(0, 1),
                    minHeight: 7,
                    borderRadius: BorderRadius.circular(5),
                    backgroundColor: QingColors.line,
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 12),
          const Text(
            '03  病灶分割',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: QingColors.teal,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            segmentation is Map
                ? '${segmentation['description'] ?? segmentation['status']}'
                : describe(segmentation),
            style: const TextStyle(color: QingColors.ink, height: 1.7),
          ),
          if (segmentation is Map && segmentation['mask_base64'] != null) ...[
            const SizedBox(height: 16),
            SegmentationPreview(maskBase64: segmentation['mask_base64']),
          ],
        ],
      ),
    );
  }

  Widget _followupForm() => SectionCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '补充问诊与结果整理',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: QingColors.ink,
          ),
        ),
        const SizedBox(height: 16),
        InlineNotice(
          text:
              '根据已填写资料，建议进一步确认：\n${_patient.followupQuestions.asMap().entries.map((e) => '${e.key + 1}. ${e.value}').join('\n')}',
        ),
        const SizedBox(height: 22),
        OutlinedButton.icon(
          onPressed: _busy ? null : _professionalConsultation,
          icon: const Icon(Icons.forum_outlined, size: 19),
          label: const Text('进入多轮补充问诊'),
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _supplement,
          enabled: !_busy,
          minLines: 4,
          maxLines: 7,
          maxLength: 2000,
          decoration: const InputDecoration(
            labelText: '补充问诊记录',
            hintText: '按患者实际回答补充，没有相关情况可写“无”。',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _disease,
          enabled: !_busy,
          maxLength: 100,
          decoration: const InputDecoration(
            labelText: '关注疾病或评估方向',
            hintText: '可填写检查关注方向，未确定时留空',
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children:
              [
                    '待医生评估',
                    ...AnalysisResult.fromJson(
                      _analysis ?? {},
                    ).classifications.map((c) => c.label),
                  ]
                  .map(
                    (text) => ActionChip(
                      label: Text(text, style: const TextStyle(fontSize: 12)),
                      onPressed: _busy ? null : () => _disease.text = text,
                    ),
                  )
                  .toList(),
        ),
        const SizedBox(height: 22),
        Text(
          '本次报告将关联患者 ${_name.text} 的资料、${_images.length} 张图像及分析结果，并保存到“我的报告”。',
          style: const TextStyle(
            color: QingColors.muted,
            height: 1.7,
            fontSize: 12,
          ),
        ),
      ],
    ),
  );

  Future<void> _professionalConsultation() async {
    String? transcript;
    final analysis = AnalysisResult.fromJson(_analysis ?? {});
    String excerpt(String value) => value.isEmpty
        ? '未提供'
        : (value.length > 900 ? '${value.substring(0, 900)}（资料节选）' : value);
    final prompt =
        '请根据以下本次眼科诊疗资料进行补充问诊，每轮只问一到两个必要问题。不要直接确诊，也不要把演示分类当成医学证据。\n'
        '年龄：${_patient.age}；性别：${_patient.sex}；主诉：${excerpt(_patient.symptoms)}；病史：${excerpt(_patient.history)}；检查：${excerpt(_patient.examination)}。\n'
        '图像分析模式：${analysis.mode}；摘要：${excerpt(analysis.summary)}。';
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (routeContext) => Scaffold(
          appBar: AppBar(
            title: const Text('专业补充问诊'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(routeContext),
                child: const Text('完成并引用'),
              ),
            ],
          ),
          body: ChatPage(
            api: widget.api,
            initialPrompt: prompt,
            onTranscriptChanged: (value) => transcript = value,
          ),
        ),
      ),
    );
    if (!mounted || transcript == null || transcript!.trim().isEmpty) return;
    final content = '${_supplement.text.trim()}\n\n多轮补充问诊记录：\n$transcript'
        .trim();
    _supplement.text = content.length > 2000
        ? content.substring(content.length - 2000)
        : content;
    showNotice(context, '已引用完成的问诊记录，请核对后生成报告。');
  }

  Widget _success() => SectionCard(
    child: Column(
      children: [
        const SizedBox(height: 16),
        const CircleAvatar(
          radius: 34,
          backgroundColor: QingColors.mint,
          child: Icon(Icons.check_rounded, color: QingColors.teal, size: 36),
        ),
        const SizedBox(height: 22),
        const Text(
          '本次报告已生成',
          style: TextStyle(
            fontSize: 23,
            fontWeight: FontWeight.bold,
            color: QingColors.ink,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          '${_report!['title']}\n报告已保存，可以随时查看与导出。',
          textAlign: TextAlign.center,
          style: const TextStyle(color: QingColors.muted, height: 1.8),
        ),
        const SizedBox(height: 22),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: () => showReport(context, widget.api, _report!),
              icon: const Icon(Icons.article_outlined),
              label: const Text('查看完整报告'),
            ),
            OutlinedButton(onPressed: _reset, child: const Text('开始新的诊疗')),
          ],
        ),
        const SizedBox(height: 20),
      ],
    ),
  );
}

class SegmentationPreview extends StatelessWidget {
  const SegmentationPreview({super.key, required this.maskBase64});
  final dynamic maskBase64;
  @override
  Widget build(BuildContext context) {
    final bytes = decodeSegmentationMask(maskBase64);
    if (bytes == null) {
      return const InlineNotice(text: '分割掩膜格式无效或超出大小限制，未显示图像。', error: true);
    }
    Widget mask() => Image.memory(
      bytes,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) =>
          const InlineNotice(text: '分割掩膜无法解码，请检查图像服务返回结果。', error: true),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '病灶分割掩膜',
          style: TextStyle(fontWeight: FontWeight.w600, color: QingColors.ink),
        ),
        const SizedBox(height: 10),
        InkWell(
          key: const ValueKey('segmentation-preview'),
          onTap: () => showDialog<void>(
            context: context,
            builder: (dialogContext) => Dialog(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        const Expanded(child: Text('病灶分割掩膜 · 可缩放查看')),
                        IconButton(
                          tooltip: '关闭掩膜',
                          onPressed: () => Navigator.pop(dialogContext),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    Flexible(
                      child: InteractiveViewer(
                        minScale: .5,
                        maxScale: 6,
                        child: mask(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          child: Container(
            height: 220,
            width: double.infinity,
            decoration: BoxDecoration(
              color: QingColors.canvas,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: QingColors.line),
            ),
            padding: const EdgeInsets.all(10),
            child: mask(),
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          '点击放大 · 仅显示图像服务返回的 PNG 掩膜',
          style: TextStyle(fontSize: 11, color: QingColors.muted),
        ),
      ],
    );
  }
}
