import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import '../core/deep_thought.dart';
import 'ui.dart';

class DeepThoughtMessage extends StatefulWidget {
  const DeepThoughtMessage({
    super.key,
    required this.content,
    this.deepThinking = false,
    this.showThinking = true,
  });

  final String content;
  final bool deepThinking;
  final bool showThinking;

  @override
  State<DeepThoughtMessage> createState() => _DeepThoughtMessageState();
}

class _DeepThoughtMessageState extends State<DeepThoughtMessage> {
  bool _expanded = true;
  DateTime? _startedAt;
  int _elapsedSeconds = 0;
  Timer? _timer;
  bool _wasThinking = false;
  String _prevContent = '';

  @override
  void initState() {
    super.initState();
    _prevContent = widget.content;
    _syncState();
  }

  @override
  void didUpdateWidget(covariant DeepThoughtMessage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.content != oldWidget.content) {
      if (_prevContent.isNotEmpty && !widget.content.startsWith(_prevContent)) {
        _resetState();
      }
      _prevContent = widget.content;
      _syncState();
    }
  }

  void _resetState() {
    _stopTimer();
    _expanded = true;
    _startedAt = null;
    _elapsedSeconds = 0;
    _wasThinking = false;
  }

  void _syncState() {
    if (!widget.showThinking) {
      _stopTimer();
      return;
    }
    final parsed = parseDeepThought(
      widget.content,
      assumeThinking: widget.deepThinking,
    );
    if (!parsed.hasThinking) return;

    if (parsed.isThinking) {
      if (!_wasThinking) _expanded = true;
      _startTimer();
    } else if (_wasThinking) {
      _updateElapsed();
      _stopTimer();
      _expanded = false;
    } else if (_startedAt == null) {
      _expanded = false;
    }
    _wasThinking = parsed.isThinking;
  }

  void _startTimer() {
    if (_timer != null) return;
    _startedAt ??= DateTime.now();
    _updateElapsed();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(_updateElapsed);
    });
  }

  void _updateElapsed() {
    if (_startedAt == null) return;
    _elapsedSeconds = DateTime.now().difference(_startedAt!).inSeconds;
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _stopTimer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final parsed = parseDeepThought(
      widget.content,
      assumeThinking: widget.deepThinking,
    );
    final showThought = widget.showThinking && parsed.hasThinking;
    final thinkingMd = showThought
        ? normalizeDeepThoughtMarkdown(parsed.thinking)
        : '';
    final answerMd = parsed.hasThinking
        ? normalizeDeepThoughtMarkdown(parsed.answer)
        : parsed.answer;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showThought) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: QingColors.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  key: const ValueKey('deep-thought-toggle'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: parsed.isThinking
                                ? QingColors.teal
                                : QingColors.muted,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          parsed.isThinking ? '正在深度思考' : '已思考',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: QingColors.ink,
                          ),
                        ),
                        if (!parsed.isThinking && _startedAt != null)
                          Text(
                            '（用时 $_elapsedSeconds 秒）',
                            style: const TextStyle(
                              fontSize: 12,
                              color: QingColors.muted,
                            ),
                          ),
                        const Spacer(),
                        Icon(
                          _expanded
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: QingColors.muted,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_expanded && thinkingMd.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: QingColors.line)),
                    ),
                    child: MarkdownBody(
                      data: thinkingMd,
                      selectable: true,
                      styleSheet: MarkdownStyleSheet(
                        p: const TextStyle(
                          fontSize: 12.5,
                          height: 1.65,
                          color: QingColors.muted,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (answerMd.isNotEmpty)
          MarkdownBody(
            data: answerMd,
            selectable: true,
            styleSheet: MarkdownStyleSheet(
              p: const TextStyle(
                fontSize: 14,
                height: 1.75,
                color: QingColors.ink,
              ),
            ),
          ),
      ],
    );
  }
}
