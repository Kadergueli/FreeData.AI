part of 'forecast_screen.dart';

/// Taille réelle de l'échantillon apparié et nombre d'origines évaluées.
String forecastTrackRecordSampleLabel(Map<String, dynamic> trackRecord) {
  final comparisons = parseNum(trackRecord['n'])?.toInt() ?? 0;
  final origins = parseNum(trackRecord['months'])?.toInt() ?? 0;
  if (comparisons <= 0) {
    return tr('Échantillon de validation non communiqué.');
  }
  if (origins > 0) {
    return tr(
      'Évaluation sur {v1} points appariés, {v2} origines temporelles.',
      {'v1': comparisons, 'v2': origins},
    );
  }
  return tr('Évaluation sur {v1} points appariés.', {'v1': comparisons});
}

/// KPI de prévision et libellés d'anomalies (extraits de l'écran principal).
extension _ForecastScreenHelpers on _ForecastScreenState {
  Widget _buildForecastKpis() {
    final prices = _items
        .whereType<Map>()
        .map((r) => parseNum(r['forecast_t1'])?.toDouble())
        .whereType<double>()
        .toList()
      ..sort();
    if (prices.isEmpty) return const SizedBox.shrink();
    final mid = prices.length ~/ 2;
    final medianFc = prices.length.isOdd
        ? prices[mid]
        : (prices[mid - 1] + prices[mid]) / 2.0;
    final spread = prices.last - prices.first;

    final chartData = <String, num>{};
    for (final raw in _items.whereType<Map>().take(6)) {
      final name = raw['market_name']?.toString().trim() ?? '';
      final fc = parseNum(raw['forecast_t1'])?.toDouble();
      if (name.isNotEmpty && fc != null) {
        chartData[name] = fc.round();
      }
    }

    final lastPrices = _items
        .whereType<Map>()
        .map((r) => parseNum(r['last_observed_price'])?.toDouble())
        .whereType<double>()
        .toList()
      ..sort();
    final medianLast = lastPrices.isNotEmpty
        ? (lastPrices.length.isOdd
            ? lastPrices[lastPrices.length ~/ 2]
            : (lastPrices[lastPrices.length ~/ 2 - 1] +
                    lastPrices[lastPrices.length ~/ 2]) /
                2.0)
        : medianFc;
    final trendPct =
        medianLast > 0 ? ((medianFc - medianLast) / medianLast) * 100.0 : 0.0;
    final trendLabel = trendPct > 1.5
        ? tr('Hausse attendue (+{v1}%)', {'v1': trendPct.toStringAsFixed(1)})
        : (trendPct < -1.5
            ? tr('Baisse attendue ({v1}%)', {'v1': trendPct.toStringAsFixed(1)})
            : tr('Prix stables ({v1}{v2}%)', {
                'v1': trendPct >= 0 ? '+' : '',
                'v2': trendPct.toStringAsFixed(1)
              }));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FDCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(
                trendPct > 1.5
                    ? Icons.trending_up_rounded
                    : (trendPct < -1.5
                        ? Icons.trending_down_rounded
                        : Icons.trending_flat_rounded),
                color: trendPct > 1.5
                    ? FDTheme.blue
                    : (trendPct < -1.5 ? FDTheme.green : FDTheme.muted),
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr(
                      'Verdict rapide · {v1} ({v2}) : {v3} · Sac 100 kg ≈ {v4} XAF',
                      {
                        'v1': commodityLabelFr(_selectedCommodity ?? 'Millet'),
                        'v2': _selectedProvince ?? '',
                        'v3': trendLabel,
                        'v4': formatXaf(medianFc * 100)
                      }),
                  style: const TextStyle(
                      color: FDTheme.ink,
                      fontSize: AppText.bodyLarge,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            FDMetricCard(
              label: tr('Médiane prévue'),
              value: '${formatXaf(medianFc)} XAF/kg',
              icon: Icons.show_chart_rounded,
            ),
            FDMetricCard(
              label: tr('Sac 100 kg (médian)'),
              value: '${formatXaf(medianFc * 100)} XAF',
              icon: Icons.inventory_2_outlined,
            ),
            FDMetricCard(
              label: tr('Écart Min–Max'),
              value: '${formatXaf(spread)} XAF/kg',
              icon: Icons.swap_vert_rounded,
            ),
          ],
        ),
        if (chartData.length >= 2) ChartCard(data: chartData),
      ],
    );
  }

  String _formatMarketTitle(String market, String province) {
    if (province.isEmpty ||
        market.toLowerCase().contains(province.toLowerCase())) {
      return market;
    }
    return '$market ($province)';
  }

  String _anomalyKindLabel(String kind) {
    switch (kind) {
      case 'divergence':
        return tr('Écart inter-marchés');
      case 'jump+divergence':
        return tr('Saut & Écart');
      case 'regional':
        return tr('Épisode régional');
      case 'jump':
        return tr('Saut brusque');
      case 'stale':
        return tr('Prix figé');
      case 'stopped':
        return tr('Collecte arrêtée');
      default:
        return kind;
    }
  }

  String _anomalyB2bInsight(
    String kind,
    double changePct,
    double score,
    double value,
    String source,
  ) {
    final srcPrefix = source.isNotEmpty && source != 'multi'
        ? tr('Source {v1}', {'v1': source})
        : tr('Collecte');
    switch (kind) {
      case 'stopped':
        return tr(
            '{v1} interrompue depuis {v2} mois : appuyez-vous sur les prévisions actives (FEWS NET) ou vérifiez le cours sur place avant contrat.',
            {'v1': srcPrefix, 'v2': score.toStringAsFixed(0)});
      case 'stale':
        return tr(
            '{v1} figée à {v2} XAF/kg depuis {v3} mois : ne pas engager de chiffrage sur cette seule série.',
            {
              'v1': srcPrefix,
              'v2': formatXaf(value),
              'v3': score.toStringAsFixed(0)
            });
      case 'regional':
        return tr(
            'Choc provincial coordonné : vérifiez l’état des routes, la logistique et l’offre régionale.');
      case 'divergence':
      case 'jump+divergence':
        if (changePct <= -15) {
          return tr(
              'Décote locale marquée par rapport aux marchés pairs : piste potentielle d’approvisionnement B2B (à confirmer sur place).');
        }
        if (changePct >= 15) {
          return tr(
              'Prime locale marquée par rapport aux marchés pairs : tension d’offre ou débouché vendeur potentiel.');
        }
        return tr(
            'Décrochage par rapport aux marchés pairs : vérifiez les conditions locales d’offre et de transport.');
      default:
        return tr(
            'Variation mensuelle atypique : confirmez s’il s’agit d’un choc d’offre ou d’une anomalie de relevé.');
    }
  }
}
