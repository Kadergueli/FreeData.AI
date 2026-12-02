import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';

/// Choix de la langue de l'interface (français / English).
class LanguageSelector extends StatelessWidget {
  const LanguageSelector({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: AppLocale.notifier,
      builder: (context, code, _) => SegmentedButton<String>(
        key: const ValueKey('language-selector'),
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: 'fr', label: Text('Français')),
          ButtonSegment(value: 'en', label: Text('English')),
        ],
        selected: {code},
        onSelectionChanged: (s) => AppLocale.set(s.first),
      ),
    );
  }
}
