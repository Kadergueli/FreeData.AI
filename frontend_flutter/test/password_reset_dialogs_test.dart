import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freedata_ai/services/api_service.dart';
import 'package:freedata_ai/widgets/password_reset_dialogs.dart';

class _ResetApi extends ApiService {
  _ResetApi({this.forgotError, this.resetError});

  final Object? forgotError;
  final Object? resetError;
  String? emailSent;
  String? tokenUsed;
  String? passwordUsed;

  @override
  Future<void> requestPasswordReset(String email) async {
    if (forgotError != null) throw forgotError!;
    emailSent = email;
  }

  @override
  Future<void> resetPassword({
    required String token,
    required String newPassword,
  }) async {
    if (resetError != null) throw resetError!;
    tokenUsed = token;
    passwordUsed = newPassword;
  }
}

Future<void> _open(WidgetTester tester, Widget dialog) async {
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () =>
              showDialog<void>(context: context, builder: (_) => dialog),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('forgot password: confirmation neutre après envoi',
      (tester) async {
    final api = _ResetApi();
    await _open(tester, ForgotPasswordDialog(apiService: api));
    await tester.enterText(
        find.byKey(const ValueKey('forgot-email')), 'a@example.td');
    await tester.tap(find.byKey(const ValueKey('forgot-submit')));
    await tester.pumpAndSettle();
    expect(api.emailSent, 'a@example.td');
    expect(find.byKey(const ValueKey('forgot-sent')), findsOneWidget);
    expect(find.textContaining('Si un compte existe'), findsOneWidget);
  });

  testWidgets('forgot password: e-mail invalide refusé sans appel',
      (tester) async {
    final api = _ResetApi();
    await _open(tester, ForgotPasswordDialog(apiService: api));
    await tester.enterText(find.byKey(const ValueKey('forgot-email')), 'nope');
    await tester.tap(find.byKey(const ValueKey('forgot-submit')));
    await tester.pumpAndSettle();
    expect(api.emailSent, isNull);
    expect(find.byKey(const ValueKey('forgot-error')), findsOneWidget);
  });

  testWidgets('forgot password: service indisponible → message calme',
      (tester) async {
    final api = _ResetApi(
        forgotError:
            const ApiHttpException(503, 'Envoi d’e-mail indisponible'));
    await _open(tester, ForgotPasswordDialog(apiService: api));
    await tester.enterText(
        find.byKey(const ValueKey('forgot-email')), 'a@example.td');
    await tester.tap(find.byKey(const ValueKey('forgot-submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('forgot-error')), findsOneWidget);
    expect(find.textContaining('503'), findsNothing);
    expect(find.textContaining('Exception'), findsNothing);
  });

  testWidgets('reset: mots de passe différents ou trop courts refusés',
      (tester) async {
    final api = _ResetApi();
    await _open(tester, ResetPasswordDialog(apiService: api, token: 'tok'));
    await tester.enterText(
        find.byKey(const ValueKey('reset-password')), 'short');
    await tester.enterText(
        find.byKey(const ValueKey('reset-confirm')), 'short');
    await tester.tap(find.byKey(const ValueKey('reset-submit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('au moins 8'), findsWidgets);
    await tester.enterText(
        find.byKey(const ValueKey('reset-password')), 'LongEnough123');
    await tester.enterText(
        find.byKey(const ValueKey('reset-confirm')), 'Different123');
    await tester.tap(find.byKey(const ValueKey('reset-submit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('pas identiques'), findsOneWidget);
    expect(api.tokenUsed, isNull);
  });

  testWidgets('reset: succès envoie le jeton et ferme', (tester) async {
    final api = _ResetApi();
    await _open(tester, ResetPasswordDialog(apiService: api, token: 'tok'));
    await tester.enterText(
        find.byKey(const ValueKey('reset-password')), 'LongEnough123');
    await tester.enterText(
        find.byKey(const ValueKey('reset-confirm')), 'LongEnough123');
    await tester.tap(find.byKey(const ValueKey('reset-submit')));
    await tester.pumpAndSettle();
    expect(api.tokenUsed, 'tok');
    expect(api.passwordUsed, 'LongEnough123');
    expect(find.text('Nouveau mot de passe'), findsNothing);
  });

  testWidgets('reset: lien expiré → message affiché, dialogue reste ouvert',
      (tester) async {
    final api = _ResetApi(
        resetError: const ApiHttpException(400, 'Lien invalide ou expiré'));
    await _open(tester, ResetPasswordDialog(apiService: api, token: 'bad'));
    await tester.enterText(
        find.byKey(const ValueKey('reset-password')), 'LongEnough123');
    await tester.enterText(
        find.byKey(const ValueKey('reset-confirm')), 'LongEnough123');
    await tester.tap(find.byKey(const ValueKey('reset-submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reset-error')), findsOneWidget);
    expect(find.textContaining('expiré'), findsOneWidget);
  });
}
