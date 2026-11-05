import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../core/api.dart';
import 'speech_input.dart';

enum VoiceStatus {
  idle,
  checking,
  connecting,
  listening,
  thinking,
  speaking,
  failed,
}

/// Audio crosses the backend proxy only; provider credentials remain server-side.
class VoiceService extends ChangeNotifier {
  VoiceService(this.api);
  final Api api;
  final PcmCapture _capture = PcmCapture();
  final FlutterSoundPlayer _player = FlutterSoundPlayer();
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _socketSubscription;
  Completer<void>? _sessionReady;
  final Queue<Uint8List> _playback = Queue<Uint8List>();
  Future<void>? _starting;
  Future<void>? _stopping;
  Future<void> _playerOperation = Future.value();
  bool _playerOpen = false;
  bool _playerStreaming = false;
  bool _pumping = false;
  bool _responseDone = false;
  bool _responseActive = false;
  bool _closed = false;
  bool _acceptAudio = true;
  int _epoch = 0;
  int _audioEpoch = 0;
  int _pendingBytes = 0;
  int _eventCounter = 0;
  DateTime _lastLevelUpdate = DateTime(2000);
  VoiceStatus status = VoiceStatus.idle;
  String? error;
  String? checkResult;
  String userTranscript = '';
  String assistantTranscript = '';
  bool muted = false;
  double level = 0;
  bool get active => _channel != null && status != VoiceStatus.connecting;
  bool get busy =>
      status == VoiceStatus.connecting ||
      status == VoiceStatus.checking ||
      _starting != null ||
      _stopping != null;

  void _notify() {
    if (!_closed) notifyListeners();
  }

  Future<void> checkConnection() async {
    if (busy || active) return;
    status = VoiceStatus.checking;
    error = null;
    _notify();
    await api.refreshHealth();
    if (_closed) return;
    checkResult = api.health['status'] == 'offline'
        ? '服务连接失败，请检查后端服务和设置中的服务地址。'
        : api.health['voice_configured'] == true
        ? '后端连接正常，已配置实时语音。点击开始通话可进一步验证模型连接。'
        : '后端连接正常；实时语音未配置，请在后端配置 QWEN_REALTIME_URL 和 AI_API_KEY。';
    status = VoiceStatus.idle;
    _notify();
  }

  Future<void> checkMicrophone() async {
    if (busy || active) return;
    status = VoiceStatus.checking;
    error = null;
    level = 0;
    _notify();
    final epoch = ++_epoch;
    var received = 0;
    try {
      await _capture.start((bytes) {
        received += bytes.length;
        _measure(bytes);
      });
      await Future<void>.delayed(const Duration(seconds: 2));
      await _capture.stop();
      if (_closed || epoch != _epoch) return;
      checkResult = received > 0 ? '麦克风检查通过，已采集音频。检查录音未上传。' : '未采集到音频，请检查输入设备。';
      status = VoiceStatus.idle;
    } catch (e) {
      if (_closed || epoch != _epoch) return;
      error = e.toString();
      status = VoiceStatus.failed;
    }
    level = 0;
    _notify();
  }

  Future<void> start() async {
    if (busy || active || _closed) return;
    final operation = _start();
    _starting = operation;
    try {
      await operation;
    } finally {
      _starting = null;
      _notify();
    }
  }

  Future<void> _start() async {
    final epoch = ++_epoch;
    status = VoiceStatus.connecting;
    error = null;
    checkResult = null;
    muted = false;
    _acceptAudio = true;
    userTranscript = '';
    assistantTranscript = '';
    _notify();
    try {
      await api.refreshHealth();
      if (_closed || epoch != _epoch) return;
      if (api.health['status'] == 'offline') {
        throw ApiException('无法连接后端服务，请检查服务地址。');
      }
      if (api.health['voice_configured'] != true) {
        throw ApiException(
          '实时语音服务尚未配置。请在后端设置 QWEN_REALTIME_URL 和 AI_API_KEY 后重试；麦克风检查仍可使用。',
        );
      }
      if (api.token == null) throw ApiException('登录已失效，请重新登录。');
      final channel = WebSocketChannel.connect(api.wsUri('/ws/voice'));
      _channel = channel;
      await channel.ready.timeout(const Duration(seconds: 12));
      if (_closed || epoch != _epoch) return;
      final sessionReady = Completer<void>();
      _sessionReady = sessionReady;
      // Attach the timeout listener before socket events can complete with errors.
      final ready = sessionReady.future.timeout(const Duration(seconds: 15));
      _socketSubscription = channel.stream.listen(
        _onEvent,
        onError: (_) => _fail('语音连接发生错误，请检查网络和后端配置。'),
        onDone: () {
          if (!_closed && epoch == _epoch) _fail('语音连接已断开，请重新开始通话。');
        },
      );
      _send({
        'type': 'session.update',
        'session': {
          'modalities': ['text', 'audio'],
          'input_audio_format': 'pcm16',
          'output_audio_format': 'pcm16',
          'input_audio_transcription': {'model': 'gummy-realtime-v1'},
          'turn_detection': {
            'type': 'server_vad',
            'threshold': 0.5,
            'silence_duration_ms': 700,
          },
        },
      });
      await ready;
      if (_closed || epoch != _epoch) return;
      await _player.openPlayer();
      _playerOpen = true;
      if (_closed || epoch != _epoch) return;
      await _restartPlayer();
      if (_closed || epoch != _epoch) return;
      await _capture.start((bytes) {
        if (_closed || epoch != _epoch || muted) return;
        _measure(bytes);
        _send({
          'type': 'input_audio_buffer.append',
          'audio': base64Encode(bytes),
        });
      });
      if (_closed || epoch != _epoch) return;
      status = VoiceStatus.listening;
      _notify();
    } catch (e) {
      if (_closed || epoch != _epoch) return;
      error = e is TimeoutException ? '语音服务连接超时，请确认模型地址和网络可用。' : e.toString();
      status = VoiceStatus.failed;
      await _cleanup();
      _notify();
    }
  }

  void _send(Map<String, dynamic> event) {
    if (_closed || _channel == null) return;
    try {
      _channel!.sink.add(
        jsonEncode({
          'event_id':
              'qingyan_${DateTime.now().microsecondsSinceEpoch}_${_eventCounter++}',
          ...event,
        }),
      );
    } catch (_) {
      _fail('语音发送失败，请重新连接。');
    }
  }

  void _onEvent(dynamic raw) {
    if (_closed || _channel == null) return;
    try {
      final event =
          jsonDecode(raw is String ? raw : utf8.decode(raw as List<int>))
              as Map<String, dynamic>;
      switch (event['type']) {
        case 'session.updated':
          if (!(_sessionReady?.isCompleted ?? true)) _sessionReady!.complete();
        case 'error':
          final detail = event['error'];
          final message =
              (detail is Map ? detail['message'] : event['message'])
                  ?.toString() ??
              '语音服务返回错误。';
          _fail(message);
        case 'input_audio_buffer.speech_started':
          unawaited(interrupt());
          status = VoiceStatus.listening;
          _notify();
        case 'input_audio_buffer.speech_stopped':
          status = VoiceStatus.thinking;
          _notify();
        case 'conversation.item.input_audio_transcription.completed':
          userTranscript = event['transcript']?.toString() ?? '';
          _notify();
        case 'conversation.item.input_audio_transcription.failed':
          error = '本轮语音识别失败，请重说一次。';
          _notify();
        case 'response.created':
          _responseActive = true;
          _acceptAudio = true;
          _responseDone = false;
          assistantTranscript = '';
          _notify();
        case 'response.audio.delta':
        case 'response.output_audio.delta':
          if (_acceptAudio) _enqueue(base64Decode(event['delta'] as String));
        case 'response.audio_transcript.delta':
        case 'response.text.delta':
        case 'response.output_audio_transcript.delta':
          if (_acceptAudio) {
            assistantTranscript += event['delta']?.toString() ?? '';
            _notify();
          }
        case 'response.done':
          _responseActive = false;
          _responseDone = true;
          if (_playback.isEmpty && !_pumping) {
            status = VoiceStatus.listening;
            _notify();
          }
      }
    } catch (_) {
      _fail('收到无法解析的语音数据，请检查语音服务协议。');
    }
  }

  void _fail(String message) {
    if (_closed || status == VoiceStatus.failed) return;
    error = message;
    status = VoiceStatus.failed;
    if (!(_sessionReady?.isCompleted ?? true)) {
      _sessionReady!.completeError(ApiException(message));
    }
    unawaited(hangup(keepError: true));
    _notify();
  }

  void _enqueue(Uint8List audio) {
    if (_pendingBytes + audio.length > 24000 * 2 * 30) {
      _fail('语音播放缓冲过长，请重新连接。');
      return;
    }
    // Small writes plus awaiting native backpressure keep interruption responsive.
    for (var i = 0; i < audio.length; i += 1920) {
      final chunk = Uint8List.fromList(
        audio.sublist(i, math.min(i + 1920, audio.length)),
      );
      _playback.add(chunk);
      _pendingBytes += chunk.length;
    }
    status = VoiceStatus.speaking;
    _notify();
    unawaited(_pump());
  }

  Future<void> _pump() async {
    if (_pumping || _closed) return;
    _pumping = true;
    final epoch = _audioEpoch;
    try {
      await _playerOperation;
      while (!_closed &&
          epoch == _audioEpoch &&
          _playerStreaming &&
          _playback.isNotEmpty) {
        final chunk = _playback.removeFirst();
        _pendingBytes -= chunk.length;
        await _player
            .feedUint8FromStream(chunk)
            .timeout(const Duration(seconds: 5));
      }
    } catch (_) {
      if (!_closed && epoch == _audioEpoch) _fail('音频播放失败，请检查扬声器后重新连接。');
    } finally {
      _pumping = false;
      if (!_closed && _playback.isNotEmpty && _playerStreaming) {
        unawaited(_pump());
      }
    }
  }

  Future<void> _restartPlayer() {
    _playerOperation = _playerOperation.catchError((_) {}).then((_) async {
      if (_playerStreaming) {
        _playerStreaming = false;
        await _player.stopPlayer();
      }
      if (_closed || _channel == null || !_playerOpen) return;
      await _player.startPlayerFromStream(
        codec: Codec.pcm16,
        interleaved: true,
        numChannels: 1,
        sampleRate: 24000,
        bufferSize: 8192,
        onBufferUnderflow: () {
          if (_responseDone &&
              _playback.isEmpty &&
              !_closed &&
              _channel != null) {
            status = VoiceStatus.listening;
            _notify();
          }
        },
      );
      _playerStreaming = true;
    });
    return _playerOperation;
  }

  Future<void> interrupt() async {
    if (!active) return;
    final responding = _responseActive;
    _acceptAudio = false;
    _audioEpoch++;
    _playback.clear();
    _pendingBytes = 0;
    if (responding) _send({'type': 'response.cancel'});
    _responseActive = false;
    try {
      await _restartPlayer();
    } catch (_) {
      _fail('无法停止当前语音，请挂断后重试。');
    }
    if (_channel != null && !_closed) {
      status = VoiceStatus.listening;
      _notify();
    }
  }

  void toggleMute() {
    if (!active) return;
    muted = !muted;
    level = 0;
    _send({'type': 'input_audio_buffer.clear'});
    _notify();
  }

  void _measure(Uint8List bytes) {
    final now = DateTime.now();
    if (now.difference(_lastLevelUpdate).inMilliseconds < 100) return;
    _lastLevelUpdate = now;
    final samples = ByteData.sublistView(bytes);
    var sum = 0.0;
    for (var i = 0; i + 1 < bytes.length; i += 2) {
      final sample = samples.getInt16(i, Endian.little) / 32768;
      sum += sample * sample;
    }
    level = bytes.length < 2
        ? 0
        : (math.sqrt(sum / (bytes.length ~/ 2)) * 5).clamp(0, 1);
    _notify();
  }

  Future<void> hangup({bool keepError = false}) {
    if (_stopping != null) return _stopping!;
    ++_epoch;
    if (!(_sessionReady?.isCompleted ?? true)) _sessionReady!.complete();
    _stopping =
        (() async {
          await _cleanup();
          try {
            await _starting;
          } catch (_) {}
          await _cleanup();
          if (!keepError) {
            status = VoiceStatus.idle;
            error = null;
          }
          level = 0;
          muted = false;
        })().whenComplete(() {
          _stopping = null;
          _notify();
        });
    return _stopping!;
  }

  Future<void> _cleanup() async {
    ++_audioEpoch;
    _playback.clear();
    _pendingBytes = 0;
    final channel = _channel;
    _channel = null;
    final subscription = _socketSubscription;
    _socketSubscription = null;
    // Do not let a slow WebSocket close handshake delay stopping the speaker.
    final disconnected = channel?.sink
        .close()
        .timeout(const Duration(seconds: 3))
        .catchError((_) {});
    try {
      await _playerOperation;
    } catch (_) {}
    if (_playerOpen) {
      try {
        await _player.stopPlayer();
      } catch (_) {}
      _playerStreaming = false;
      try {
        await _player.closePlayer();
      } catch (_) {}
      _playerOpen = false;
    }
    try {
      await _capture.stop();
    } catch (_) {}
    await subscription?.cancel();
    await disconnected;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await hangup();
    try {
      await _capture.dispose();
    } catch (_) {}
    super.dispose();
  }
}
