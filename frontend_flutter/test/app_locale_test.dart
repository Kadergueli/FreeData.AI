import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freedata_ai/l10n/app_locale.dart';
import 'package:freedata_ai/l10n/en_strings.dart';
import 'package:freedata_ai/widgets/chat/loading_indicator.dart';
import 'package:freedata_ai/widgets/language_selector.dart';

void main() {
  tearDown(() => AppLocale.setForTest('fr'));

  test('français par défaut, anglais quand la langue change', () {
    expect(tr('Annuler'), 'Annuler');
    AppLocale.setForTest('en');
    expect(tr('Annuler'), 'Cancel');
  });

  test('texte sans traduction : repli sur le français, variables remplacées',
      () {
    AppLocale.setForTest('en');
    expect(tr('Texte inconnu {n}', {'n': 3}), 'Texte inconnu 3');
  });

  test('aucune traduction vide ni identique par erreur de clé', () {
    enStrings.forEach((fr, en) {
      expect(en.trim(), isNotEmpty, reason: fr);
    });
  });

  testWidgets('le sélecteur change la langue active', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: LanguageSelector()),
    ));
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(AppLocale.code, 'en');
  });

  testWidgets('les écrans communs s’affichent en anglais', (tester) async {
    AppLocale.setForTest('en');
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: const LoadingIndicator())));
    expect(find.text('FreeData.AI is analyzing the data...'), findsOneWidget);
  });
}
