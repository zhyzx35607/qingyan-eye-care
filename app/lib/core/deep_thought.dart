class DeepThoughtParseResult {
  const DeepThoughtParseResult({
    required this.thinking,
    required this.answer,
    required this.hasThinking,
    required this.isThinking,
  });

  final String thinking;
  final String answer;
  final bool hasThinking;
  final bool isThinking;
}

String _appendSection(String current, String addition) {
  if (addition.isEmpty) return current;
  if (current.isEmpty) return addition;
  return '$current\n\n$addition';
}

bool _looksLikeThinking(String content) => RegExp(
  r'^(?:嗯[，,]|用户问|我们?需要|我(?:需要|们|先|应该)|好的|首先[，,]\s*我)',
).hasMatch(content.trim());

int _findPlanningBoundary(String content) {
  final headingMatch = RegExp(
    r'#{2,6}[ \t]*[\u4e00-\u9fff\d*]',
  ).firstMatch(content);
  final searchLimit = headingMatch?.start ?? content.length;
  final sentencePattern = RegExp(r'[^。！？\n]+[。！？]?');
  final planningPatterns = [
    RegExp(r'确保[^。！？\n]*(?:准确|无误|全面|完整|清晰)'),
    RegExp(r'回答[^。！？\n]*(?:结构|清晰|简洁|分点|列出)'),
    RegExp(r'(?:最后|总结一下|总结下来)[^。！？\n]*(?:提醒|建议|回答|列出|确保|就医)'),
  ];
  var boundary = -1;
  for (final match in sentencePattern.allMatches(content)) {
    if (match.start >= searchLimit) break;
    final sentence = match.group(0) ?? '';
    if (planningPatterns.any((p) => p.hasMatch(sentence))) {
      boundary = match.end;
    }
  }
  return boundary;
}

DeepThoughtParseResult? _parseUntaggedThought(
  String text,
  bool assumeThinking,
) {
  if (text.trim().isEmpty) return null;
  final boundary = _findPlanningBoundary(text);
  final thinking = boundary > 0 ? text.substring(0, boundary).trim() : '';
  final answer = boundary > 0 ? text.substring(boundary).trim() : '';
  if (thinking.length >= 40 &&
      answer.isNotEmpty &&
      (assumeThinking || _looksLikeThinking(thinking))) {
    return DeepThoughtParseResult(
      thinking: thinking,
      answer: answer,
      hasThinking: true,
      isThinking: false,
    );
  }
  if (assumeThinking) {
    return DeepThoughtParseResult(
      thinking: text.trim(),
      answer: '',
      hasThinking: true,
      isThinking: true,
    );
  }
  return null;
}

DeepThoughtParseResult parseDeepThought(
  String content, {
  bool assumeThinking = false,
}) {
  final tagPattern = RegExp(
    r'<\s*\/?\s*(?:think|thinking)\s*>',
    caseSensitive: false,
  );
  var cursor = 0;
  var inThinking = false;
  var hasThinking = false;
  var thinking = '';
  var answer = '';

  for (final match in tagPattern.allMatches(content)) {
    final chunk = content.substring(cursor, match.start);
    final rawTag = match.group(0) ?? '';
    final isClosing = RegExp(r'^<\s*\/').hasMatch(rawTag);

    if (inThinking || (isClosing && !hasThinking)) {
      thinking = _appendSection(thinking, chunk);
      hasThinking = true;
    } else {
      answer = _appendSection(answer, chunk);
    }

    inThinking = !isClosing;
    if (!isClosing) hasThinking = true;
    cursor = match.end;
  }

  if (!hasThinking) {
    return _parseUntaggedThought(content, assumeThinking) ??
        DeepThoughtParseResult(
          thinking: '',
          answer: content,
          hasThinking: false,
          isThinking: false,
        );
  }

  final tail = content.substring(cursor);
  if (inThinking) {
    thinking = _appendSection(thinking, tail);
  } else {
    answer = _appendSection(answer, tail);
  }

  return DeepThoughtParseResult(
    thinking: thinking.trim(),
    answer: answer.trim(),
    hasThinking: true,
    isThinking: inThinking,
  );
}

String _indentNestedListItems(String content) {
  var orderedIndent = '';
  return content
      .split('\n')
      .map((line) {
        final orderedMatch = RegExp(
          r'^(\d{1,3}[.)])([ \t]+)',
        ).firstMatch(line);
        if (orderedMatch != null) {
          orderedIndent =
              ' ' *
              ((orderedMatch.group(1)?.length ?? 0) +
                  (orderedMatch.group(2)?.length ?? 0));
          return line;
        }
        if (RegExp(r'^#{1,6}[ \t]+').hasMatch(line)) orderedIndent = '';
        if (orderedIndent.isNotEmpty && RegExp(r'^[-+*][ \t]+').hasMatch(line)) {
          return '$orderedIndent$line';
        }
        return line;
      })
      .join('\n');
}

String _normalizeMarkdownSegment(String segment) {
  final normalized = segment
      .replaceAll(RegExp(r'[ \t]*(?:-{3,}|—|–)[ \t]*(?=#{1,6}[ \t]*)'), '\n\n')
      .replaceAllMapped(
        RegExp(r'([^\n#])[ \t]*(#{1,6}[ \t]+)(?=\S)'),
        (m) => '${m[1]}\n\n${m[2]}',
      )
      .replaceAllMapped(
        RegExp(r'([^\n#])[ \t]*(#{2,6})(?=[\u4e00-\u9fff\d*])'),
        (m) => '${m[1]}\n\n${m[2]} ',
      )
      .replaceAllMapped(
        RegExp(r'(^|\n)(#{2,6})(?=[\u4e00-\u9fff\d*])'),
        (m) => '${m[1]}${m[2]} ',
      )
      .replaceAllMapped(
        RegExp(r'(\d{1,3}[.)][ \t]+)[-+*][ \t]+(?=\*\*)'),
        (m) => '${m[1]}',
      )
      .replaceAllMapped(
        RegExp(
          r'^(#{1,6}[ \t]+[^\n]*?)[ \t]*([-+*])[ \t]+(?=\S)',
          multiLine: true,
        ),
        (m) => '${m[1]}\n\n${m[2]} ',
      )
      .replaceAllMapped(
        RegExp(
          r'^(#{1,6}[ \t]+[^\n]*?)[ \t]+(\d{1,3}[.)][ \t]+(?=\S))',
          multiLine: true,
        ),
        (m) => '${m[1]}\n\n${m[2]}',
      )
      .replaceAllMapped(
        RegExp(r'^(#{1,6}[ \t]+)(\d{1,3}[.)])(?=\S)', multiLine: true),
        (m) => '${m[1]}${m[2]} ',
      )
      .replaceAllMapped(
        RegExp(r'[ \t]+([-+*][ \t]+\*\*)'),
        (m) => '\n${m[1]}',
      )
      .replaceAllMapped(
        RegExp(r'[ \t]+(\d{1,3}[.)][ \t]+\*\*)'),
        (m) => '\n${m[1]}',
      )
      .replaceAllMapped(
        RegExp(r'([。！？；])(\d{1,3}[.)][ \t]+\*\*)'),
        (m) => '${m[1]}\n${m[2]}',
      )
      .replaceAllMapped(
        RegExp(r'([。！？；.!?;])[ \t]+((?:[-+*]|\d{1,3}[.)])[ \t]+(?=\S))'),
        (m) => '${m[1]}\n${m[2]}',
      );
  return _indentNestedListItems(normalized);
}

String normalizeDeepThoughtMarkdown(String content) {
  final codePattern = RegExp(
    r'(`{3,}[\s\S]*?(?:`{3,}|$)|~{3,}[\s\S]*?(?:~{3,}|$)|`[^`\n]*`)',
  );
  final buffer = StringBuffer();
  var last = 0;
  for (final match in codePattern.allMatches(content)) {
    if (match.start > last) {
      buffer.write(
        _normalizeMarkdownSegment(content.substring(last, match.start)),
      );
    }
    buffer.write(match.group(0));
    last = match.end;
  }
  if (last < content.length) {
    buffer.write(_normalizeMarkdownSegment(content.substring(last)));
  }
  return buffer.toString();
}
