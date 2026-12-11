import 'package:flutter/material.dart';
import '../l10n/app_locale.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';

class DocsScreen extends StatefulWidget {
  const DocsScreen({super.key});

  @override
  State<DocsScreen> createState() => _DocsScreenState();
}

class _DocsScreenState extends State<DocsScreen> {
  String _query = '';
  String _selectedCategory = 'all';

  static List<Map<String, String>> get _categories => [
        {'id': 'all', 'label': tr('Toutes')},
        {'id': 'catalog', 'label': tr('Catalogue des données')},
        {'id': 'private_docs', 'label': tr('Documents privés')},
        {'id': 'methodology', 'label': tr('Méthodologie')},
        {'id': 'faq', 'label': 'FAQ'},
      ];

  static List<Map<String, String>> get _entries => [
        {
          'categoryId': 'catalog',
          'category': tr('Catalogue des données'),
          'title': tr('Les domaines d’analyse dédiés au Tchad'),
          'body': tr(
              'FreeData.AI couvre activement les marchés et prix des produits ainsi que l’agriculture et la météorologie satellitaire au Tchad, avec une extension progressive vers d’autres secteurs (économie, santé, transport).'),
        },
        {
          'categoryId': 'catalog',
          'category': tr('Catalogue des données'),
          'title': tr('Sources primaires, normalisation et prévisions'),
          'body': tr(
              'Les relevés de prix proviennent des marchés tchadiens (PAM-WFP et partenaires locaux), normalisés en XAF/kg. Les indicateurs de tendance, les prévisions mensuelles, le Passeport Crédit et la détection d’anomalies sont calculés automatiquement à partir de ces séries normalisées.'),
        },
        {
          'categoryId': 'private_docs',
          'category': tr('Documents privés'),
          'title': tr('Analyser vos propres fichiers (PDF, CSV, TXT)'),
          'body': tr(
              'Depuis le chat, vous pouvez joindre vos rapports, tableaux ou notes. Chaque document est indexé pour vos questions dans l’espace de travail et reste strictement privé sur votre compte. Vous pouvez consulter ou supprimer vos documents à tout moment dans Mon compte.'),
        },
        {
          'categoryId': 'methodology',
          'category': tr('Méthodologie'),
          'title': tr('Allocation indicative du capital commercial'),
          'body': tr(
              'Allocation par défaut : 80 % fonds de roulement, 8 % équipement et 12 % réserve de sécurité (ou 88 % / 12 % sans investissement matériel). Le seuil de rentabilité est calculé sur la base des coûts saisis.'),
        },
        {
          'categoryId': 'methodology',
          'category': tr('Méthodologie'),
          'title': tr('Contrôle qualité des rapports PDF PRO'),
          'body': tr(
              'Chaque étude de marché PRO est vérifiée automatiquement (qualité des données, cohérence financière, traçabilité des sources et complétude) avant la génération du document PDF.'),
        },
        {
          'categoryId': 'faq',
          'category': 'FAQ',
          'title': tr('Périmètre des indicateurs mesurés'),
          'body': tr(
              'FreeData.AI s’appuie exclusivement sur des relevés de marché et données climatiques datées et sourcées. Les indicateurs hors périmètre (volumes de demande des ménages, parts de marché des concurrents) sont distingués explicitement afin de garantir la traçabilité de chaque chiffre.'),
        },
        {
          'categoryId': 'faq',
          'category': 'FAQ',
          'title': tr(
              'Comment ajuster un budget ou exclure une section en cours de discussion ?'),
          'body': tr(
              'Écrivez simplement « Finalement budget 1 200 000 XAF », « fonds de roulement constant » ou « Exclure projection financière 6 mois ». Le contexte de votre étude est mis à jour immédiatement sans avoir à tout ressaisir. Cette projection est financière (hypothèses saisies) ; les prévisions de prix portent sur le mois suivant.'),
        },
      ];

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filtered = _entries.where((e) {
      final matchCat =
          _selectedCategory == 'all' || e['categoryId'] == _selectedCategory;
      if (!matchCat) return false;
      if (q.isEmpty) return true;
      return e['title']!.toLowerCase().contains(q) ||
          e['body']!.toLowerCase().contains(q) ||
          e['category']!.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        title: Text(
          tr('Documentation & Méthodologie'),
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                child: TextField(
                  decoration: InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: tr(
                        'Rechercher (Tchad, documents privés, formules, FAQ)...'),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              SizedBox(
                height: 38,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  scrollDirection: Axis.horizontal,
                  itemCount: _categories.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final cat = _categories[i];
                    final id = cat['id']!;
                    final selected = id == _selectedCategory;
                    return ChoiceChip(
                      label: Text(cat['label']!),
                      selected: selected,
                      onSelected: (_) => setState(() => _selectedCategory = id),
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: FDCard(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.search_off_rounded,
                                    size: 32, color: AppColors.muted),
                                const SizedBox(height: 8),
                                Text(
                                  tr('Aucun article ne correspond à « {v1} ».',
                                      {'v1': _query}),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: AppText.bodyLarge,
                                    color: AppColors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (_, i) {
                          final item = filtered[i];
                          return FDCard(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                FDBadge(
                                  label: item['category']!,
                                  color: AppColors.blue,
                                  backgroundColor: AppColors.blueSoft,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  item['title']!,
                                  style: const TextStyle(
                                    fontSize: AppText.heading,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.ink,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  item['body']!,
                                  style: const TextStyle(
                                    fontSize: AppText.bodyLarge,
                                    height: 1.5,
                                    color: AppColors.body,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
