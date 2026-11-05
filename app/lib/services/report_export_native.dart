import 'dart:typed_data';
import 'package:share_plus/share_plus.dart';

Future<void> saveReport(Uint8List bytes, String name, String mime) async {
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: mime)],
      fileNameOverrides: [name],
    ),
  );
}
