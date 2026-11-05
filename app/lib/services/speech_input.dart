import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/api.dart';
import 'pcm_stub.dart' if (dart.library.js_interop) 'pcm_web.dart';

/// Shared microphone boundary: mono, signed 16-bit PCM at 16 kHz.
class PcmCapture {
  final FlutterSoundRecorder _recorder = FlutterSoundRecorder();
  final WebPcmCapture _web = WebPcmCapture();
  StreamController<Uint8List>? _controller;
  StreamSubscription<Uint8List>? _subscription;
  Future<void>? _starting;
  Future<void>? _stopping;
  bool _opened = false;
  bool _closed = false;
  int _generation = 0;
  bool recording = false;

  Future<void> start(void Function(Uint8List) onData) {
    if (_closed) throw ApiException('录音器已关闭，请重新打开语音页面。');
    if (_starting != null || _stopping != null || recording) {
      throw ApiException('录音正在进行，请先结束当前录音。');
    }
    final operation = _start(onData, ++_generation);
    _starting = operation;
    return operation.whenComplete(() => _starting = null);
  }

  Future<void> _start(void Function(Uint8List) onData, int generation) async {
    if (kIsWeb) {
      try {
        await _web.start(onData);
        if (_closed || generation != _generation) {
          await _web.stop();
          return;
        }
        recording = true;
        return;
      } catch (_) {
        throw ApiException(
          '无法开启麦克风。请使用 HTTPS 或 localhost，允许浏览器麦克风权限，并检查设备是否被占用。',
        );
      }
    } else {
      final permission = await Permission.microphone.request();
      if (!permission.isGranted) {
        throw ApiException(
          permission.isPermanentlyDenied
              ? '麦克风权限已关闭，请在系统设置中允许清眼使用麦克风。'
              : '未获得麦克风权限，请允许后重试。',
        );
      }
    }
    if (_closed || generation != _generation) return;
    if (!_opened) {
      await _recorder.openRecorder();
      _opened = true;
    }
    if (_closed || generation != _generation) return;
    _controller = StreamController<Uint8List>();
    _subscription = _controller!.stream.listen(onData);
    try {
      await _recorder.startRecorder(
        toStream: _controller!.sink,
        codec: Codec.pcm16,
        sampleRate: 16000,
        numChannels: 1,
        bufferSize: 2048,
        audioSource: AudioSource.voice_communication,
        enableEchoCancellation: true,
        enableNoiseSuppression: true,
      );
      recording = true;
    } catch (_) {
      await _subscription?.cancel();
      await _controller?.close();
      _subscription = null;
      _controller = null;
      throw ApiException(
        kIsWeb
            ? '无法开启麦克风。请使用 HTTPS 或 localhost，允许浏览器麦克风权限，并检查设备是否被占用。'
            : '无法开启麦克风，请检查系统权限和录音设备。',
      );
    }
  }

  Future<void> stop() {
    if (_stopping != null) return _stopping!;
    ++_generation;
    _stopping = _stop().whenComplete(() => _stopping = null);
    return _stopping!;
  }

  Future<void> _stop() async {
    if (kIsWeb) {
      // Invalidate permission requests without waiting for the browser prompt.
      await _web.stop();
      recording = false;
      return;
    }
    try {
      await _starting;
    } catch (_) {}
    if (_opened && recording) {
      try {
        await _recorder.stopRecorder();
      } catch (_) {
      } finally {
        recording = false;
      }
    }
    await _subscription?.cancel();
    await _controller?.close();
    _subscription = null;
    _controller = null;
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    try {
      await stop();
    } finally {
      if (_opened) await _recorder.closeRecorder();
      _opened = false;
    }
  }
}

/// Records a bounded WAV in memory, then calls the configured transcription API.
class SpeechInput {
  SpeechInput(this.api);
  final Api api;
  final PcmCapture _capture = PcmCapture();
  final BytesBuilder _audio = BytesBuilder(copy: true);
  bool _disposed = false;
  bool get recording => _capture.recording;
  static const maxSeconds = 60;

  Future<void> start() async {
    _audio.clear();
    await _capture.start((data) {
      if (_disposed || _audio.length >= 32000 * maxSeconds) return;
      final remaining = 32000 * maxSeconds - _audio.length;
      _audio.add(data.length > remaining ? data.sublist(0, remaining) : data);
    });
  }

  Future<String> stopAndTranscribe() async {
    await _capture.stop();
    if (_disposed) throw ApiException('录音已取消。');
    final pcm = _audio.takeBytes();
    if (pcm.length < 3200) throw ApiException('录音太短，请说完一句话后再识别。');
    final text = (await api.transcribe(wavFromPcm(pcm))).trim();
    if (text.isEmpty) throw ApiException('未识别到文字，请靠近麦克风后重试。');
    return text;
  }

  Future<void> cancel() async {
    await _capture.stop();
    _audio.clear();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await _capture.dispose();
    } catch (_) {}
    _audio.clear();
  }

  static Uint8List wavFromPcm(Uint8List pcm) {
    final size = pcm.length - pcm.length % 2;
    final result = Uint8List(44 + size);
    final header = ByteData.sublistView(result);
    void ascii(int offset, String value) =>
        result.setRange(offset, offset + value.length, value.codeUnits);
    ascii(0, 'RIFF');
    header.setUint32(4, 36 + size, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little);
    header.setUint16(22, 1, Endian.little);
    header.setUint32(24, 16000, Endian.little);
    header.setUint32(28, 32000, Endian.little);
    header.setUint16(32, 2, Endian.little);
    header.setUint16(34, 16, Endian.little);
    ascii(36, 'data');
    header.setUint32(40, size, Endian.little);
    result.setRange(44, 44 + size, pcm);
    return result;
  }
}
