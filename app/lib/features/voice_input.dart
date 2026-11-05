import 'dart:async';
import 'package:flutter/material.dart';
import '../core/api.dart';
import '../services/speech_input.dart';

Future<String?> recordTranscription(BuildContext context, Api api) =>
    showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _VoiceInputDialog(api: api),
    );

class _VoiceInputDialog extends StatefulWidget {
  const _VoiceInputDialog({required this.api});
  final Api api;
  @override
  State<_VoiceInputDialog> createState() => _VoiceInputDialogState();
}

class _VoiceInputDialogState extends State<_VoiceInputDialog> {
  late final SpeechInput _speech = SpeechInput(widget.api);
  Timer? _timer;
  int _seconds = 0;
  bool _busy = false;
  bool _recording = false;
  String? _error;

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = null;
      _seconds = 0;
    });
    try {
      await _speech.start();
      if (!mounted) return;
      setState(() => _recording = true);
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _seconds++);
        if (_seconds >= SpeechInput.maxSeconds) unawaited(_finish());
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finish() async {
    if (_busy) return;
    _timer?.cancel();
    setState(() {
      _busy = true;
      _recording = false;
    });
    try {
      final text = await _speech.stopAndTranscribe();
      if (mounted) Navigator.pop(context, text);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_speech.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('语音输入'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _recording ? Icons.mic : Icons.mic_none,
            size: 48,
            color: _recording ? Colors.redAccent : const Color(0xFF137C78),
          ),
          const SizedBox(height: 16),
          Text(
            _recording
                ? '正在录音 · $_seconds / 60 秒'
                : _busy
                ? '正在处理，请稍候…'
                : '点击开始录音，说出你的问题。',
          ),
          const SizedBox(height: 12),
          const Text(
            '录音结束后提交识别，识别文字将填入输入框，可检查后再发送。',
            style: TextStyle(fontSize: 13, color: Colors.grey),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _busy
            ? null
            : _recording
            ? _finish
            : _start,
        child: Text(
          _recording
              ? '结束并识别'
              : _error == null
              ? '开始录音'
              : '重新录音',
        ),
      ),
    ],
  );
}
