import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freedata_ai/widgets/chat/loading_indicator.dart';

/// Garde-fou d'accessibilité : tout IconButton doit avoir un `tooltip`
/// (libellé pour les lecteurs d'écran et info-bulle pour tous).
void main() {
  test('every IconButton in lib/ has a tooltip', () {
    final missing = <String>[];
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));
    for (final file in files) {
      final src = file.readAsStringSync();
      var from = 0;
      while (true) {
        final i = src.indexOf('IconButton(', from);
        if (i < 0) break;
        from = i + 11;
        // Ignore les déclarations de classe et les variantes (IconButton.filled, etc.).
        if (i > 0 && RegExp(r'[A-Za-z_.]').hasMatch(src[i - 1])) continue;
        var depth = 1;
        var j = from;
        while (depth > 0 && j < src.length) {
          final c = src[j];
          if (c == '(') depth++;
          if (c == ')') depth--;
          j++;
        }
        final body = src.substring(i, j);
        if (!body.contains('tooltip:')) {
          final line = '\n'.allMatches(src.substring(0, i)).length + 1;
          missing.add('${file.path}:$line');
        }
      }
    }
    expect(missing, isEmpty, reason: 'IconButton sans tooltip : $missing');
  });

  testWidgets('chat loading indicator is announced as a live region',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LoadingIndicator())),
    );
    expect(
      find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.liveRegion == true),
      findsOneWidget,
    );
  });
}
