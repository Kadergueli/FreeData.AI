part of 'forecast_screen.dart';

class _TrackRecordBanner extends StatelessWidget {
  final String commodityLabel;
  final Map<String, dynamic> trackRecord;

  const _TrackRecordBanner({
    required this.commodityLabel,
    required this.trackRecord,
  });

  @override
  Widget build(BuildContext context) {
    final verdict = trackRecord['verdict']?.toString() ?? 'equivalent';
    final vsNaive = parseNum(trackRecord['vs_naive_pct'])?.toDouble() ?? 0.0;
    final months = parseNum(trackRecord['months'])?.toInt() ?? 12;
    final sampleNote = forecastTrackRecordSampleLabel(trackRecord);

    final Color bg;
    final Color border;
    final Color fg;
    final IconData icon;
    final String title;
    final String subtitle;

    if (verdict == 'better') {
      bg = FDTheme.greenSoft;
      border = FDTheme.greenBorder;
      fg = FDTheme.greenDark;
      icon = Icons.verified_outlined;
      title = tr(
          'Fiabilité vérifiée ({v1} mois · {v2}) : +{v3} % plus précis que le prix du mois précédent',
          {
            'v1': months,
            'v2': commodityLabel,
            'v3': vsNaive.abs().toStringAsFixed(0)
          });
      subtitle = tr(
          'Exploitable pour calibrer vos achats, stocks et besoins de trésorerie B2B.');
    } else if (verdict == 'worse') {
      bg = FDTheme.warning.withValues(alpha: 0.10);
      border = FDTheme.warning.withValues(alpha: 0.35);
      fg = FDTheme.warningDark;
      icon = Icons.info_outline_rounded;
      title = tr(
          'Prudence ({v1} mois · {v2}) : écart supérieur de {v3} % au prix du mois précédent',
          {
            'v1': months,
            'v2': commodityLabel,
            'v3': vsNaive.abs().toStringAsFixed(0)
          });
      subtitle = tr(
          'Privilégiez des engagements courts et croisez avec les cours locaux.');
    } else {
      bg = FDTheme.blueSoft;
      border = FDTheme.blue.withValues(alpha: 0.25);
      fg = FDTheme.blueDark;
      icon = Icons.balance_outlined;
      title = tr(
          'Fiabilité ({v1} mois · {v2}) : précision équivalente au prix du mois précédent',
          {'v1': months, 'v2': commodityLabel});
      subtitle = tr(
          'Croisez la prévision avec les écarts inter-marchés et la saisonnalité.');
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$subtitle $sampleNote',
                  style: TextStyle(
                    fontSize: AppText.caption,
                    color: fg.withValues(alpha: 0.85),
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PriceValue extends StatelessWidget {
  final String label;
  final String value;
  const _PriceValue({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: AppText.caption, color: FDTheme.muted)),
          const SizedBox(height: 3),
          Text(
            value,
            style: const TextStyle(
              fontSize: AppText.title,
              fontWeight: FontWeight.w800,
              color: FDTheme.ink,
            ),
          ),
        ],
      );
}

class _ChangeBadge extends StatelessWidget {
  final String text;
  final bool positive;
  const _ChangeBadge({required this.text, required this.positive});

  @override
  Widget build(BuildContext context) {
    final color = positive ? FDTheme.green : const Color(0xFFB54745);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Text(
        text,
        style: TextStyle(
            color: color,
            fontWeight: FontWeight.w800,
            fontSize: AppText.caption),
      ),
    );
  }
}

class _StateMessage extends StatelessWidget {
  final String text;
  final VoidCallback? onRetry;
  const _StateMessage({required this.text, this.onRetry});

  @override
  Widget build(BuildContext context) => FDCard(
        child: Column(
          children: [
            const Icon(Icons.query_stats, size: 30, color: FDTheme.muted),
            const SizedBox(height: 10),
            Text(text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: FDTheme.muted)),
            if (onRetry != null)
              TextButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: Text(tr('Réessayer')),
              ),
          ],
        ),
      );
}
