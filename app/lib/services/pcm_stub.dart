import 'dart:typed_data';

class WebPcmCapture {
  Future<void> start(void Function(Uint8List) onData) async =>
      throw UnsupportedError('Web microphone is only available in a browser.');
  Future<void> stop() async {}
}
