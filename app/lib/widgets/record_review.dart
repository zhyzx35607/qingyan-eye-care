import 'package:flutter/material.dart';
import 'ui.dart';

/// Displays recorded information and its provenance, never medical accuracy.
class RecordReviewCard extends StatelessWidget {
  const RecordReviewCard({super.key, required this.review, this.onEditField});

  final Map<String, dynamic> review;
  final ValueChanged<String>? onEditField;

  @override
  Widget build(BuildContext context) {
    final items = _maps(review['items']);
    final conflicts = _maps(review['conflicts']);
    final evidence = _maps(review['evidence']);
    return SectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '资料完整性检查',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            '已记录 ${review['complete_count'] ?? 0}/${review['total_count'] ?? items.length} 项，不代表诊断准确率',
            style: const TextStyle(color: QingColors.muted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          for (final item in items) _reviewItem(item),
          if (conflicts.isNotEmpty) ...[
            const Divider(height: 28),
            Text(
              '前后一致性矛盾提示（${conflicts.length} 项）',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: Color(0xFF9D4934),
              ),
            ),
            const SizedBox(height: 8),
            for (final c in conflicts)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InlineNotice(
                  text: '${c['title'] ?? '矛盾提示'}：${c['detail'] ?? ''}',
                  error: true,
                ),
              ),
          ],
          if (evidence.isNotEmpty) ...[
            const Divider(height: 28),
            const Text('资料来源', style: TextStyle(fontWeight: FontWeight.w700)),
            for (final item in evidence)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${item['label'] ?? '资料'} · ${_modeLabel(item['mode'])}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text('来源：${_sourceLabel(item['source'])}'),
                    if (_text(item['detail']).isNotEmpty)
                      Text(
                        _text(item['detail']),
                        style: const TextStyle(
                          fontSize: 12,
                          color: QingColors.muted,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _reviewItem(Map<String, dynamic> item) {
    final recorded = item['status'] == 'recorded';
    final status = recorded
        ? '已记录'
        : item['status'] == 'missing'
        ? '待补充'
        : '待处理';
    final field = _text(item['field']);
    final canEdit = !recorded && field.isNotEmpty && onEditField != null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: InkWell(
        key: ValueKey('review-field-$field'),
        borderRadius: BorderRadius.circular(8),
        onTap: canEdit ? () => onEditField!(field) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                recorded ? Icons.check_circle_outline : Icons.info_outline,
                color: recorded ? QingColors.teal : QingColors.muted,
                size: 20,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${item['label'] ?? field} · $status'),
                    if (_text(item['message']).isNotEmpty)
                      Text(
                        _text(item['message']),
                        style: const TextStyle(
                          color: QingColors.muted,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
              if (canEdit) const Icon(Icons.chevron_right, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

String _text(dynamic value, [String fallback = '']) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

List<Map<String, dynamic>> _maps(dynamic value) => value is List
    ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : [];

String _modeLabel(dynamic mode) => switch (_text(mode)) {
  'recorded' => '已记录',
  'missing' => '待补充',
  'none' => '尚未获得结果',
  'unknown' => '处理方式未知',
  'demo' => '演示数据',
  'live' => 'AI 服务结果',
  'manual' || 'user' || 'patient' => '人工录入',
  'rule' || 'rules' || 'local' => '本地规则检查',
  'not_configured' => '尚未配置',
  'pending' || 'not_performed' => '尚未执行',
  '' => '未标注处理方式',
  final value => value,
};

String _sourceLabel(dynamic source) => switch (_text(source)) {
  'user_input' => '用户录入',
  'uploaded_files' => '上传附件',
  'local_demo' => '本地演示',
  'image_service' => '图像服务',
  'text_model' => '文本模型',
  'local_template' => '本地模板',
  'none' => '未获得来源',
  '' || 'unknown' => '未标注来源',
  final value => value,
};
