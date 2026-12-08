import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'package:web/web.dart' as web;

class PickedDocumentFile {
  final String name;
  final Uint8List bytes;
  final String? mimeType;

  const PickedDocumentFile({
    required this.name,
    required this.bytes,
    this.mimeType,
  });
}

Future<PickedDocumentFile?> pickUserDocumentFile() async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept =
        '.pdf,.csv,.txt,.md,.json,application/pdf,text/csv,text/plain,text/markdown,application/json';
  // iOS Safari / Chrome Android : l'input doit être dans le DOM pour que le
  // sélecteur s'ouvre et que l'événement « change » soit fiable.
  input.style.display = 'none';
  web.document.body?.append(input);

  final completer = Completer<PickedDocumentFile?>();
  Timer? focusTimer;

  late final web.EventListener onChange;
  late final web.EventListener onCancel;
  late final web.EventListener onFocus;

  void cleanup() {
    focusTimer?.cancel();
    input.removeEventListener('change', onChange);
    input.removeEventListener('cancel', onCancel);
    web.window.removeEventListener('focus', onFocus);
    input.remove();
  }

  Future<void> readSelectedFile(web.File file) async {
    try {
      final buf = await file.arrayBuffer().toDart;
      if (!completer.isCompleted) {
        completer.complete(
          PickedDocumentFile(
            name: file.name,
            bytes: buf.toDart.asUint8List(),
            mimeType: file.type.isNotEmpty ? file.type : null,
          ),
        );
      }
    } catch (_) {
      if (!completer.isCompleted) completer.complete(null);
    }
  }

  onCancel = ((web.Event _) {
    focusTimer?.cancel();
    if (!completer.isCompleted) completer.complete(null);
  }).toJS;

  onFocus = ((web.Event _) {
    focusTimer?.cancel();
    focusTimer = Timer(const Duration(milliseconds: 500), () {
      final files = input.files;
      if (!completer.isCompleted && (files == null || files.length == 0)) {
        completer.complete(null);
      }
    });
  }).toJS;

  onChange = ((web.Event _) {
    focusTimer?.cancel();
    final files = input.files;
    if (files == null || files.length == 0) {
      if (!completer.isCompleted) completer.complete(null);
      return;
    }
    final file = files.item(0);
    if (file == null) {
      if (!completer.isCompleted) completer.complete(null);
      return;
    }
    unawaited(readSelectedFile(file));
  }).toJS;

  input.addEventListener('cancel', onCancel);
  input.addEventListener('change', onChange);
  web.window.addEventListener('focus', onFocus);
  input.click();

  return completer.future
      .timeout(
        const Duration(minutes: 3),
        onTimeout: () => null,
      )
      .whenComplete(cleanup);
}
