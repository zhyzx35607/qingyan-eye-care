import 'dart:js_interop';
import 'dart:typed_data';
import 'package:web/web.dart' as web;

/// Owns the MediaStream so stop() actually releases the browser microphone.
class WebPcmCapture {
  web.MediaStream? _stream;
  web.AudioContext? _context;
  web.MediaStreamAudioSourceNode? _source;
  web.AudioWorkletNode? _node;
  int _generation = 0;

  Future<void> start(void Function(Uint8List) onData) async {
    final generation = ++_generation;
    final context = web.AudioContext(
      web.AudioContextOptions(sampleRate: 16000),
    );
    _context = context;
    // Resume in the button gesture before waiting for microphone permission.
    final resume = context.resume().toDart;
    try {
      final stream = await web.window.navigator.mediaDevices
          .getUserMedia(
            web.MediaStreamConstraints(audio: true.toJS, video: false.toJS),
          )
          .toDart;
      if (generation != _generation) {
        for (final track in stream.getTracks().toDart) {
          track.stop();
        }
        return;
      }
      _stream = stream;
      final script = web.Blob(
        [_processor.toJS].toJS,
        web.BlobPropertyBag(type: 'application/javascript'),
      );
      final url = web.URL.createObjectURL(script);
      try {
        await context.audioWorklet.addModule(url).toDart;
      } finally {
        web.URL.revokeObjectURL(url);
      }
      if (generation != _generation) return;
      await resume;
      final node = web.AudioWorkletNode(
        context,
        'qingyan-pcm',
        web.AudioWorkletNodeOptions(
          numberOfInputs: 1,
          numberOfOutputs: 0,
          channelCount: 1,
        ),
      );
      _node = node;
      node.port.onmessage = ((web.MessageEvent event) {
        if (generation != _generation) return;
        final samples = (event.data as JSFloat32Array).toDart;
        final pcm = Uint8List(samples.length * 2);
        final view = ByteData.sublistView(pcm);
        for (var i = 0; i < samples.length; i++) {
          view.setInt16(
            i * 2,
            (samples[i].clamp(-1, 1) * 32767).round(),
            Endian.little,
          );
        }
        onData(pcm);
      }).toJS;
      _source = context.createMediaStreamSource(stream)..connect(node);
    } catch (_) {
      await stop();
      rethrow;
    }
  }

  Future<void> stop() async {
    ++_generation;
    final stream = _stream;
    _stream = null;
    if (stream != null) {
      for (final track in stream.getTracks().toDart) {
        track.stop();
      }
    }
    _node?.port.onmessage = null;
    _node?.disconnect();
    _node = null;
    _source?.disconnect();
    _source = null;
    final context = _context;
    _context = null;
    if (context != null && context.state != 'closed') {
      await context.close().toDart;
    }
  }

  static const _processor = '''
class QingyanPcm extends AudioWorkletProcessor {
  constructor() { super(); this.buffer = new Float32Array(1024); this.offset = 0; }
  process(inputs) {
    const input = inputs[0] && inputs[0][0];
    if (input) for (const sample of input) {
      this.buffer[this.offset++] = sample;
      if (this.offset === 1024) {
        this.port.postMessage(this.buffer, [this.buffer.buffer]);
        this.buffer = new Float32Array(1024); this.offset = 0;
      }
    }
    return true;
  }
}
registerProcessor('qingyan-pcm', QingyanPcm);
''';
}
