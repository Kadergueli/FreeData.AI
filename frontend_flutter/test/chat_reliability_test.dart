import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:freedata_ai/core/utils/document_limits.dart';
import 'package:freedata_ai/core/models/chat_models.dart';
import 'package:freedata_ai/widgets/chat/assistant_message.dart';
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

  testWidgets('SourceCard est cliquable seulement avec un lien http(s) valide',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SourceCard(source: {'name': 'Source A', 'url': 'https://x.io/a'}),
              SourceCard(source: {'name': 'Source B', 'url': 'javascript:1'}),
              SourceCard(source: {'name': 'Source C'}),
            ],
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('source-link')), findsOneWidget);
  });

  testWidgets('Régénérer et avis : actions disponibles et avis envoyé une fois',
      (tester) async {
    var regenerated = 0;
    final ratings = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AssistantMessage(
              message: ChatMessage.assistant(text: 'Réponse de test'),
              onRegenerate: () async => regenerated++,
              onFeedback: (r) async => ratings.add(r),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('regenerate-answer')));
    await tester.pump();
    expect(regenerated, 1);

    await tester.tap(find.byKey(const ValueKey('feedback-up')));
    await tester.pumpAndSettle();
    expect(ratings, [5]);
    expect(find.text('Merci pour votre retour.'), findsOneWidget);
    // Un seul avis par réponse : les pouces sont ensuite inactifs.
    await tester.tap(find.byKey(const ValueKey('feedback-down')),
        warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(ratings, [5]);
  });

  testWidgets('Un échec d\'envoi de l\'avis reste calme et réessayable',
      (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AssistantMessage(
              message: ChatMessage.assistant(text: 'Réponse de test'),
              onFeedback: (r) async {
                calls++;
                throw Exception('500 Internal Server Error');
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('feedback-down')));
    await tester.pumpAndSettle();
    expect(find.textContaining('n’a pas pu être envoyé'), findsOneWidget);
    expect(find.textContaining('500'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.byKey(const ValueKey('feedback-down')));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });
}
