import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'en_strings.dart';

/// Langue de l'interface : français (par défaut, langue source) ou anglais.
///
/// Les textes sont écrits en français dans le code ; [tr] renvoie la
/// traduction anglaise lorsque la langue active est `en`, et retombe sur le
/// français si une traduction manque (jamais de clé brute affichée).
class AppLocale {
  AppLocale._();

  static const supported = ['fr', 'en'];
  static const _prefKey = 'fd_locale';

  static final ValueNotifier<String> notifier = ValueNotifier<String>('fr');

  static String get code => notifier.value;
  static bool get isEnglish => code == 'en';
  static Locale get locale => Locale(code);

  /// Choix mémorisé, sinon langue de l'appareil (anglais si `en`, français sinon).
  static Future<void> init() async {
    String? saved;
    try {
      saved = (await SharedPreferences.getInstance()).getString(_prefKey);
    } catch (_) {}
    if (saved != null && supported.contains(saved)) {
      notifier.value = saved;
      return;
    }
    final device = ui.PlatformDispatcher.instance.locale.languageCode;
    notifier.value = device == 'en' ? 'en' : 'fr';
  }

  static Future<void> set(String languageCode) async {
    if (!supported.contains(languageCode) || languageCode == code) return;
    notifier.value = languageCode;
    try {
      await (await SharedPreferences.getInstance())
          .setString(_prefKey, languageCode);
    } catch (_) {}
    // Les textes passent par une fonction globale : on redessine tout l'arbre
    // sans perdre l'état des écrans (conversation en cours, formulaires…).
    void rebuild(Element e) {
      e.markNeedsBuild();
      e.visitChildren(rebuild);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(rebuild);
  }

  @visibleForTesting
  static void setForTest(String languageCode) => notifier.value = languageCode;
}

/// Traduit un texte source français. Les variables s'écrivent `{nom}`.
String tr(String fr, [Map<String, Object?> args = const {}]) {
  var text = AppLocale.isEnglish ? (enStrings[fr] ?? fr) : fr;
  args.forEach((k, v) => text = text.replaceAll('{$k}', '${v ?? ''}'));
  return text;
}

/// Vrai si le titre est le titre par défaut, quelle que soit la langue dans laquelle il a été créé.
bool isDefaultConversationTitle(String title) =>
    title == 'Nouvelle conversation' || title == 'New conversation';
