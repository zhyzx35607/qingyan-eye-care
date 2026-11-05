import 'dart:convert';
import 'dart:typed_data';

/// Only bounded inline PNG masks are accepted. Remote image URLs are not used.
Uint8List? decodeSegmentationMask(dynamic value) {
  if (value is! String || value.isEmpty || value.length > 7 * 1024 * 1024) {
    return null;
  }
  try {
    final bytes = base64Decode(value);
    const signature = [137, 80, 78, 71, 13, 10, 26, 10];
    if (bytes.length < 24 || bytes.length > 5 * 1024 * 1024) return null;
    for (var i = 0; i < signature.length; i++) {
      if (bytes[i] != signature[i]) return null;
    }
    final data = ByteData.sublistView(bytes);
    final width = data.getUint32(16);
    final height = data.getUint32(20);
    if (width == 0 || height == 0 || width * height > 16000000) return null;
    return bytes;
  } on FormatException {
    return null;
  }
}

/// Validated patient information passed between the form and service layer.
class PatientDraft {
  const PatientDraft({
    required this.name,
    required this.age,
    required this.sex,
    required this.symptoms,
    required this.history,
    required this.examination,
    required this.imageIds,
  });
  final String name;
  final int age;
  final String sex;
  final String symptoms;
  final String history;
  final String examination;
  final List<String> imageIds;

  Map<String, dynamic> toJson() => {
    'patient_name': name.trim(),
    'age': age,
    'sex': sex,
    'symptoms': symptoms.trim(),
    'history': history.trim(),
    'examination': examination.trim(),
    'image_ids': imageIds,
  };

  List<String> get followupQuestions => [
    '症状发生在左眼、右眼，还是双眼？',
    if (!RegExp(r'天|周|月|年|小时|分钟').hasMatch(symptoms)) '不适从什么时候开始，是否持续或反复出现？',
    if (!symptoms.contains('视力')) '有无突然视力下降、视野遮挡或明显视物变形？',
    if (history.trim().isEmpty) '是否有眼部手术、外伤、慢性病或正在使用的药物？',
    if (examination.trim().isEmpty) '是否做过视力、眼压或其他眼科检查？如有请补充结果。',
    '什么情况下症状加重或缓解？',
  ];
}

class ClassificationScore {
  const ClassificationScore({required this.label, required this.score});
  final String label;
  final double score;
  factory ClassificationScore.fromJson(Map<String, dynamic> json) =>
      ClassificationScore(
        label: '${json['label'] ?? ''}',
        score: (double.tryParse('${json['score']}') ?? 0).clamp(0, 1),
      );
}

class AnalysisResult {
  const AnalysisResult({
    required this.mode,
    required this.quality,
    required this.classifications,
    required this.segmentationStatus,
    required this.segmentationDescription,
    required this.summary,
  });
  final String mode;
  final String quality;
  final List<ClassificationScore> classifications;
  final String segmentationStatus;
  final String segmentationDescription;
  final String summary;
  factory AnalysisResult.fromJson(Map<String, dynamic> json) {
    final segmentation = json['segmentation'] is Map
        ? json['segmentation'] as Map
        : {};
    return AnalysisResult(
      mode: '${json['mode'] ?? 'demo'}',
      quality: '${json['quality'] ?? '未提供质量结果'}',
      classifications:
          (json['classification'] is List ? json['classification'] as List : [])
              .whereType<Map>()
              .map(
                (item) => ClassificationScore.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList(),
      segmentationStatus: '${segmentation['status'] ?? 'not_performed'}',
      segmentationDescription: '${segmentation['description'] ?? '未执行病灶分割'}',
      summary: '${json['summary'] ?? ''}',
    );
  }
}

class ReportRecord {
  const ReportRecord({
    required this.id,
    required this.title,
    required this.patientName,
    required this.createdAt,
    required this.mode,
    required this.summary,
    required this.markdown,
  });
  final String id;
  final String title;
  final String patientName;
  final DateTime? createdAt;
  final String mode;
  final String summary;
  final String markdown;
  factory ReportRecord.fromJson(Map<String, dynamic> json) => ReportRecord(
    id: '${json['id']}',
    title: '${json['title']}',
    patientName: '${json['patient_name']}',
    createdAt: DateTime.tryParse('${json['created_at']}'),
    mode: '${json['mode'] ?? 'demo'}',
    summary: '${json['summary'] ?? ''}',
    markdown: '${json['markdown'] ?? ''}',
  );
}
