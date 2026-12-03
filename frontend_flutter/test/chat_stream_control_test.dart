import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freedata_ai/screens/chat_screen.dart';
import 'package:freedata_ai/services/api_service.dart';
import 'package:freedata_ai/services/auth_token_storage.dart';
import 'package:freedata_ai/services/conversation_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/memory_auth_token_storage.dart';

class _ControlledChatApi extends ApiService {
  final Stream<Map<String, dynamic>> Function() builder;
  int calls = 0;

  _ControlledChatApi(this.builder);

  @override
  Future<Map<String, dynamic>> getMetadata() async => {};

  @override
  Stream<Map<String, dynamic>> streamChatMessage(
    String message, {
    List<Map<String, String>> history = const [],
    String tier = 'free',
    Map<String, dynamic>? studyContext,
    String? projectId,
  }) {
    calls++;
    return builder();
  }
}

Future<void> _pumpChat(WidgetTester tester, ApiService api) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: ChatScreen(apiService: api)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    AuthTokenStorage.setBackendForTesting(MemoryAuthTokenStorage());
    SharedPreferences.setMockInitialValues({});
    LocalConversationStorage.instance.attachCloudApi(null);
  });

  testWidgets('Stop keeps the partial answer and does not replay the request',
      (tester) async {
    final controller = StreamController<Map<String, dynamic>>();
    addTearDown(controller.close);
    final api = _ControlledChatApi(() => controller.stream);

    await _pumpChat(tester, api);
    await tester.enterText(find.byType(TextField), 'Prix du mil ?');
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();

    controller.add({
      'event': 'delta',
      'data': {'text': 'Le mil est stable'},
    });
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Le mil est stable'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.stop_rounded));
    await tester.pumpAndSettle();

    expect(find.textContaining('Le mil est stable'), findsOneWidget);
    expect(find.text('Réponse arrêtée'), findsOneWidget);
    expect(find.byIcon(Icons.stop_rounded), findsNothing);
    expect(api.calls, 1);
  });

  testWidgets('Server failure shows a calm message without technical details',
      (tester) async {
    final api = _ControlledChatApi(
      () => Stream<Map<String, dynamic>>.error(
        const ApiHttpException(500, 'Internal Server Error 500 at https://x'),
      ),
    );

    await _pumpChat(tester, api);
    await tester.enterText(find.byType(TextField), 'Prix du mil ?');
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();

    expect(find.text('La réponse n’a pas pu aboutir'), findsOneWidget);
    expect(
      find.text(
          'Le service est momentanément indisponible. Réessayez dans un instant.'),
      findsOneWidget,
    );
    expect(find.textContaining('500'), findsNothing);
    expect(find.textContaining('https://'), findsNothing);
    expect(find.text('Réessayer'), findsOneWidget);
  });

  testWidgets('Retry does not duplicate the user question', (tester) async {
    var attempt = 0;
    final api = _ControlledChatApi(() {
      attempt++;
      if (attempt == 1) {
        return Stream<Map<String, dynamic>>.error(
          const ApiHttpException(500, 'boom'),
        );
      }
      return Stream<Map<String, dynamic>>.fromIterable([
        {
          'event': 'done',
          'data': {'reply': 'Voici la réponse', 'sources': []},
        },
      ]);
    });

    await _pumpChat(tester, api);
    await tester.enterText(find.byType(TextField), 'Prix du mil ?');
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();

    expect(find.text('Voici la réponse'), findsOneWidget);
    expect(find.text('Prix du mil ?'), findsOneWidget);
    expect(find.text('La réponse n’a pas pu aboutir'), findsNothing);
  });

  testWidgets('A stream cut after some text keeps it and is flagged incomplete',
      (tester) async {
    final api = _ControlledChatApi(() async* {
      yield {
        'event': 'delta',
        'data': {'text': 'Début de réponse'},
      };
      throw const ApiHttpException(500, 'coupure');
    });

    await _pumpChat(tester, api);
    await tester.enterText(find.byType(TextField), 'Prix du mil ?');
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();

    expect(find.textContaining('Début de réponse'), findsOneWidget);
    expect(
      find.textContaining('Réponse interrompue'),
      findsOneWidget,
    );
    expect(api.calls, 1);
  });
}
