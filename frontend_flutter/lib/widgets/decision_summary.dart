import 'package:flutter/material.dart';
import '../l10n/app_locale.dart';

import '../core/theme/app_theme.dart';

enum DecisionLevel { solid, fragile, negative, incomplete }

/// Lecture en clair d'un résultat chiffré : verdict, marge de sécurité,
/// ce qui peut faire basculer la décision et ce qu'il faut vérifier.
class DecisionSummary {
  final DecisionLevel level;
  final String title;
  final String headline;
  final List<MapEntry<String, String>> facts;
  final List<String> risks;
  final List<String> checks;

  const DecisionSummary({
    required this.level,
    required this.title,
    required this.headline,
    this.facts = const [],
    this.risks = const [],
    this.checks = const [],
  });
}

String fmtDecisionXaf(num v) {
  final s = v.round().abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(' ');
    buf.write(s[i]);
  }
  return '${v < 0 ? '−' : ''}$buf FCFA';
}

num? _n(dynamic v) => v is num ? v : null;

/// Investissement commercial (achat → stockage → revente).
DecisionSummary? campaignDecision(Map<String, dynamic>? rec) {
  if (rec == null) return null;
  final scs = (rec['scenarios'] as List? ?? const []).whereType<Map>().toList();
  if (scs.length < 2) return null;
  final prudent = scs.first;
  final central = scs[1];
  final breakeven = _n(rec['breakeven_price_xaf_kg']);
  final centralPx = _n(central['sell_price_xaf_kg']);
  final prudentPx = _n(prudent['sell_price_xaf_kg']);
  final centralNet = _n(central['net_profit_xaf']);
  final prudentNet = _n(prudent['net_profit_xaf']);
  final invested = _n(rec['invested_xaf']);
  final mape = _n(rec['historical_mape_pct']);
  if (breakeven == null ||
      centralPx == null ||
      centralNet == null ||
      prudentNet == null) {
    return null;
  }
  final margin =
      centralPx > 0 ? (centralPx - breakeven) / centralPx * 100 : 0.0;
  final facts = <MapEntry<String, String>>[
    MapEntry(tr('Prix de vente minimal pour ne pas perdre'),
        '${breakeven.round()} F/kg'),
    MapEntry(
        tr('Marge de sécurité (scénario central)'),
        tr('{v1} % de baisse de prix possible',
            {'v1': margin.toStringAsFixed(0)})),
    if (invested != null)
      MapEntry(tr('Capital engagé'), fmtDecisionXaf(invested)),
    MapEntry(
        tr('Si le marché reste au plancher historique'),
        prudentNet >= 0
            ? tr('gain {v1}', {'v1': fmtDecisionXaf(prudentNet)})
            : tr('perte {v1}', {'v1': fmtDecisionXaf(prudentNet.abs())})),
  ];
  final risks = <String>[];
  if (mape != null && centralNet > 0 && margin < mape) {
    risks.add(tr(
        'Votre marge de sécurité ({v1} %) est inférieure à l’erreur habituelle de la prévision ({v2} %) : un écart ordinaire peut effacer le gain.',
        {'v1': margin.toStringAsFixed(0), 'v2': mape.toStringAsFixed(0)}));
  }
  if (rec['used_national_fallback'] == true) {
    risks.add(tr(
        'Les prix ne viennent pas de votre province : le prix réel d’achat ou de vente peut différer.'));
  }
  if (rec['timing_signal'] == 'pic_eleve') {
    risks.add(tr('Vous achetez à un niveau de prix historiquement élevé.'));
  }
  final checks = [
    tr('Demandez le prix du jour à 2 ou 3 vendeurs avant d’acheter.'),
    tr('Confirmez le coût réel du transport, du stockage et des pertes.'),
    tr('Assurez-vous d’avoir un acheteur à la date de sortie prévue.'),
  ];
  if (centralNet <= 0) {
    return DecisionSummary(
      level: DecisionLevel.negative,
      title: tr('Pas rentable avec ces hypothèses'),
      headline: tr(
          'Même dans le scénario central, vous perdez {v1}. Changez de produit, de période ou de capital avant d’engager de l’argent.',
          {'v1': fmtDecisionXaf(centralNet.abs())}),
      facts: facts,
      risks: risks,
      checks: checks,
    );
  }
  if (prudentNet >= 0) {
    return DecisionSummary(
      level: DecisionLevel.solid,
      title: tr('Résiste à un marché défavorable'),
      headline: tr(
          'Gain central {v1}, et vos coûts restent couverts même au prix plancher observé.',
          {'v1': fmtDecisionXaf(centralNet)}),
      facts: facts,
      risks: risks,
      checks: checks,
    );
  }
  return DecisionSummary(
    level: DecisionLevel.fragile,
    title: tr('Rentable seulement si le prix se maintient'),
    headline: tr(
        'Gain central {v1}, mais perte de {v2} si le prix retombe à {v3} F/kg. N’engagez que ce que vous pouvez perdre.',
        {
          'v1': fmtDecisionXaf(centralNet),
          'v2': fmtDecisionXaf(prudentNet.abs()),
          'v3': prudentPx?.round() ?? '—'
        }),
    facts: facts,
    risks: risks,
    checks: checks,
  );
}

/// Compte d'exploitation agricole.
DecisionSummary? farmDecision(Map<String, dynamic>? res) {
  if (res == null) return null;
  final opex = _n(res['opex_total_xaf']) ?? 0;
  if (opex <= 0) {
    return DecisionSummary(
      level: DecisionLevel.incomplete,
      title: tr('Coûts à compléter'),
      headline: tr(
          'Aucune charge n’est saisie : le résultat affiché est trop optimiste pour décider. Renseignez semences, engrais, main-d’œuvre et transport.'),
    );
  }
  final scs = (res['scenarios'] as List? ?? const []).whereType<Map>().toList();
  if (scs.isEmpty) return null;
  final sorted = [...scs]..sort((a, b) => (_n(a['farmgate_price_xaf_kg']) ?? 0)
      .compareTo(_n(b['farmgate_price_xaf_kg']) ?? 0));
  final low = sorted.first;
  final central = scs.length > 1 ? scs[1] : sorted.first;
  final lowNet = _n(low['net_profit_after_capex_xaf']);
  final centralNet = _n(central['net_profit_after_capex_xaf']);
  final centralPx = _n(central['farmgate_price_xaf_kg']);
  final be = _n(res['breakeven_price_opex_xaf_kg']);
  final yieldKg = _n(res['yield_kg_ha']);
  final beYield = _n(res['breakeven_yield_kg_ha']);
  if (lowNet == null || centralNet == null) return null;

  final facts = <MapEntry<String, String>>[];
  if (be != null && centralPx != null && centralPx > 0) {
    final m = (centralPx - be) / centralPx * 100;
    facts.add(MapEntry(
        tr('Prix minimal pour couvrir les charges'), '${be.round()} F/kg'));
    facts.add(MapEntry(
        tr('Baisse de prix supportable'), '${m.toStringAsFixed(0)} %'));
  }
  if (yieldKg != null && beYield != null && yieldKg > 0) {
    final y = (yieldKg - beYield) / yieldKg * 100;
    facts.add(MapEntry(
        tr('Baisse de rendement supportable'), '${y.toStringAsFixed(0)} %'));
  }
  final dscr = _n(central['dscr']);
  if (dscr != null)
    facts.add(MapEntry(
        tr('Capacité de remboursement (DSCR)'), dscr.toStringAsFixed(2)));

  final risks = <String>[];
  if (dscr != null && dscr < 1.2) {
    risks.add(tr(
        'Le revenu couvre mal les échéances de prêt (DSCR sous 1,2) : les banques le jugent risqué.'));
  }
  if (yieldKg != null &&
      beYield != null &&
      yieldKg > 0 &&
      (yieldKg - beYield) / yieldKg < 0.15) {
    risks.add(tr(
        'Une mauvaise saison (pluies, ravageurs) fait basculer le résultat : le rendement est proche du seuil de perte.'));
  }
  final breakdown =
      (res['opex_breakdown'] as List? ?? const []).whereType<Map>().toList();
  if (breakdown.isNotEmpty) {
    breakdown.sort(
        (a, b) => (_n(b['total_xaf']) ?? 0).compareTo(_n(a['total_xaf']) ?? 0));
    final top = breakdown.first;
    final share = (_n(top['total_xaf']) ?? 0) / opex * 100;
    if (share >= 40) {
      risks.add(tr(
          '{v1} représente {v2} % des charges : c’est le poste à négocier ou à surveiller en premier.',
          {'v1': top['category'], 'v2': share.toStringAsFixed(0)}));
    }
  }
  final checks = [
    tr('Comparez vos coûts aux devis réels des fournisseurs de votre zone.'),
    tr('Vérifiez le prix bord-champ auprès d’acheteurs locaux avant la récolte.'),
    tr('Prévoyez de quoi tenir jusqu’à la vente (trésorerie), pas seulement le résultat final.'),
  ];
  if (centralNet <= 0) {
    return DecisionSummary(
      level: DecisionLevel.negative,
      title: tr('Perte probable avec ces hypothèses'),
      headline: tr(
          'Le scénario central donne {v1}. Revoyez les coûts, la surface ou la culture avant d’investir.',
          {'v1': fmtDecisionXaf(centralNet)}),
      facts: facts,
      risks: risks,
      checks: checks,
    );
  }
  if (lowNet >= 0) {
    return DecisionSummary(
      level: DecisionLevel.solid,
      title: tr('Résiste aux trois scénarios de prix'),
      headline: tr(
          'Résultat central {v1} ; toujours positif au prix bas ({v2}).',
          {'v1': fmtDecisionXaf(centralNet), 'v2': fmtDecisionXaf(lowNet)}),
      facts: facts,
      risks: risks,
      checks: checks,
    );
  }
  return DecisionSummary(
    level: DecisionLevel.fragile,
    title: tr('Rentable, mais fragile si le prix baisse'),
    headline: tr(
        'Résultat central {v1} ; perte de {v2} au scénario bas. Sécurisez la vente (contrat, stockage) avant de dépenser.',
        {'v1': fmtDecisionXaf(centralNet), 'v2': fmtDecisionXaf(lowNet.abs())}),
    facts: facts,
    risks: risks,
    checks: checks,
  );
}

class DecisionSummaryCard extends StatelessWidget {
  final DecisionSummary summary;
  const DecisionSummaryCard({super.key, required this.summary});

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color border, Color fg, IconData icon) =
        switch (summary.level) {
      DecisionLevel.solid => (
          AppColors.greenSoft,
          AppColors.greenBorder,
          AppColors.greenDark,
          Icons.verified_outlined
        ),
      DecisionLevel.fragile => (
          AppColors.warning.withValues(alpha: 0.10),
          AppColors.warning.withValues(alpha: 0.4),
          AppColors.warningDark,
          Icons.balance_outlined
        ),
      DecisionLevel.negative => (
          AppColors.dangerSoft,
          AppColors.dangerBorder,
          AppColors.dangerDark,
          Icons.trending_down
        ),
      DecisionLevel.incomplete => (
          AppColors.blueSoft,
          AppColors.line,
          AppColors.blueDark,
          Icons.edit_note_outlined
        ),
    };
    Widget section(String t, List<String> items, {String bullet = '•'}) =>
        items.isEmpty
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t,
                          style: const TextStyle(
                              fontSize: AppText.body,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink)),
                      const SizedBox(height: 3),
                      for (final i in items)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Text('$bullet $i',
                              style: const TextStyle(
                                  fontSize: AppText.caption,
                                  color: AppColors.body)),
                        ),
                    ]),
              );
    return Container(
      key: const ValueKey('decision-summary'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: bg,
          border: Border.all(color: border),
          borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: fg, size: 20),
          const SizedBox(width: 8),
          Expanded(
              child: Text(summary.title,
                  style: TextStyle(
                      fontSize: AppText.heading,
                      fontWeight: FontWeight.w800,
                      color: fg))),
        ]),
        const SizedBox(height: 6),
        Text(summary.headline,
            style: const TextStyle(
                fontSize: AppText.body, color: AppColors.inkSoft)),
        if (summary.facts.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final f in summary.facts)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                    child: Text(f.key,
                        style: const TextStyle(
                            fontSize: AppText.caption,
                            color: AppColors.muted))),
                const SizedBox(width: 8),
                Flexible(
                    child: Text(f.value,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                            fontSize: AppText.caption,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink))),
              ]),
            ),
        ],
        section(tr('Ce qui peut faire basculer la décision'), summary.risks,
            bullet: '⚠'),
        section(tr('À vérifier avant de vous engager'), summary.checks,
            bullet: '☐'),
        const SizedBox(height: 8),
        Text(tr('Aide à la réflexion basée sur vos hypothèses et les prix observés — pas une garantie de gain.'),
            style:
                TextStyle(fontSize: AppText.caption, color: AppColors.subtle)),
      ]),
    );
  }
}
