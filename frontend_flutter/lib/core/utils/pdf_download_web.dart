import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'package:web/web.dart' as web;

void triggerFileDownload(Uint8List bytes, String filename, String mimeType) {
  final blob = web.Blob(
    <JSUint8Array>[bytes.toJS].toJS,
    web.BlobPropertyBag(type: mimeType),
  );
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = filename;
  anchor.style.display = 'none';
  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  // Allow the browser to begin consuming the Blob before releasing its URL.
  Timer(const Duration(seconds: 1), () => web.URL.revokeObjectURL(url));
}

void triggerPdfDownload(Uint8List bytes, String filename) {
  triggerFileDownload(bytes, filename, 'application/pdf');
}
