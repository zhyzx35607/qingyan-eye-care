import 'dart:async';
import 'package:flutter/material.dart';
import '../core/api.dart';
import '../services/voice_service.dart';

class VoicePage extends StatefulWidget {
  const VoicePage({super.key, required this.api});
  final Api api;
  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> with WidgetsBindingObserver {
  late final VoiceService _voice = VoiceService(widget.api)
    ..addListener(_changed);
  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_voice.hangup());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _voice.removeListener(_changed);
    unawaited(_voice.close());
    super.dispose();
  }

  String get _status => switch (_voice.status) {
    VoiceStatus.idle => '准备好后，开始说话',
    VoiceStatus.checking => '正在检查设备与连接',
    VoiceStatus.connecting => '正在连接语音服务',
    VoiceStatus.listening => _voice.muted ? '已静音，暂停发送音频' : '正在聆听，请描述你的问题',
    VoiceStatus.thinking => '正在整理回答',
    VoiceStatus.speaking => '清眼正在回答',
    VoiceStatus.failed => '暂时无法开始通话',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF3F8F7),
    appBar: AppBar(title: const Text('实时语音问答')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Text(
              '让交流更自然',
              style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            const Text(
              '说出眼部症状或护眼问题，清眼将以语音回答。',
              style: TextStyle(color: Color(0xFF637572)),
            ),
            const SizedBox(height: 28),
            Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 126 + _voice.level * 40,
                height: 126 + _voice.level * 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF117C75),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF117C75).withValues(alpha: .12),
                      blurRadius: 30,
                      spreadRadius: 10 + _voice.level * 10,
                    ),
                  ],
                ),
                child: Icon(
                  _voice.muted
                      ? Icons.mic_off_rounded
                      : Icons.graphic_eq_rounded,
                  size: 52,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 32),
            Text(
              _status,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            if (_voice.busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: LinearProgressIndicator(),
              ),
            if (_voice.error != null) _notice(_voice.error!, true),
            if (_voice.checkResult != null) _notice(_voice.checkResult!, false),
            const SizedBox(height: 24),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                if (!_voice.active)
                  FilledButton.icon(
                    onPressed: _voice.busy ? null : _voice.start,
                    icon: const Icon(Icons.call),
                    label: const Text('开始通话'),
                  ),
                if (_voice.active) ...[
                  OutlinedButton.icon(
                    onPressed: _voice.toggleMute,
                    icon: Icon(_voice.muted ? Icons.mic : Icons.mic_off),
                    label: Text(_voice.muted ? '取消静音' : '静音'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _voice.interrupt,
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('打断回答'),
                  ),
                ],
                if (_voice.active || _voice.status == VoiceStatus.connecting)
                  FilledButton.icon(
                    onPressed: () => _voice.hangup(),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFC75252),
                    ),
                    icon: const Icon(Icons.call_end),
                    label: const Text('挂断'),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _voice.busy || _voice.active
                      ? null
                      : _voice.checkMicrophone,
                  icon: const Icon(Icons.mic_external_on),
                  label: const Text('麦克风检查'),
                ),
                TextButton.icon(
                  onPressed: _voice.busy || _voice.active
                      ? null
                      : _voice.checkConnection,
                  icon: const Icon(Icons.wifi_tethering),
                  label: const Text('连接检查'),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _transcript('你说的话', _voice.userTranscript, '通话中的识别文字会显示在这里。'),
            const SizedBox(height: 12),
            _transcript('清眼的回答', _voice.assistantTranscript, '收到语音服务回复后显示文字。'),
            const SizedBox(height: 20),
            const Text(
              '建议佩戴耳机。通话音频会发送到你配置的语音服务；离开页面会停止录音和播放。麦克风检查仅在本地采集两秒音频，不上传。',
              style: TextStyle(fontSize: 12, color: Color(0xFF637572)),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _notice(String text, bool error) => Container(
    margin: const EdgeInsets.only(top: 16),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: error ? const Color(0xFFFFEDED) : Colors.white,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: error ? const Color(0xFFAD3939) : const Color(0xFF345C56),
      ),
    ),
  );

  Widget _transcript(String label, String text, String empty) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            color: Color(0xFF117C75),
          ),
        ),
        const SizedBox(height: 10),
        SelectableText(
          text.isEmpty ? empty : text,
          style: TextStyle(
            height: 1.6,
            color: text.isEmpty ? Colors.grey : const Color(0xFF203F3B),
          ),
        ),
      ],
    ),
  );
}
