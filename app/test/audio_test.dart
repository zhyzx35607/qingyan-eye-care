import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingyan_app/services/speech_input.dart';

void main() {
  test('PCM export contains correct mono 16kHz WAV header and samples', () {
    final pcm = Uint8List.fromList([0, 0, 255, 127, 0, 128]);
    final wav = SpeechInput.wavFromPcm(pcm);
    final h = ByteData.sublistView(wav);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
    expect(h.getUint16(22, Endian.little), 1);
    expect(h.getUint32(24, Endian.little), 16000);
    expect(h.getUint32(28, Endian.little), 32000);
    expect(h.getUint16(34, Endian.little), 16);
    expect(h.getUint32(40, Endian.little), 6);
    expect(wav.sublist(44), pcm);
  });
  test('Incomplete last sample is excluded from the WAV payload', () {
    final wav = SpeechInput.wavFromPcm(Uint8List.fromList([1, 2, 3]));
    expect(wav.length, 46);
    expect(wav.sublist(44), [1, 2]);
  });
}
