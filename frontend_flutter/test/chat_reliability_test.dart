import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:freedata_ai/core/utils/document_limits.dart';
import 'package:freedata_ai/widgets/chat/source_card.dart';

void main() {
  testWidgets('SourceCard ne prétend jamais qu\'une source est « Vérifiée »',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SourceCard(
            source: {'name': 'WFP VAM', 'details': 'Prix de marché FEWS NET'},
          ),
        ),
      ),
    );
    expect(find.text('WFP VAM'), findsOneWidget);
    expect(find.text('Prix de marché FEWS NET'), findsOneWidget);
    expect(find.text('Vérifiée'), findsNothing);
    expect(find.byIcon(Icons.verified_outlined), findsNothing);
  });

  test('documentSizeProblem accepte jusqu\'à 25 Mo et refuse au-delà', () {
    expect(documentSizeProblem('a.pdf', 1024), isNull);
    expect(documentSizeProblem('a.pdf', kMaxClientDocumentBytes), isNull);
    final message = documentSizeProblem('gros.pdf', 30 * 1024 * 1024);
    expect(message, contains('gros.pdf'));
    expect(message, contains('30.0 Mo'));
    expect(message, contains('25 Mo maximum'));
  });
}
