import 'package:flutter_test/flutter_test.dart';
import 'package:freedata_ai/screens/forecast_screen.dart';

void main() {
  group('forecast track-record sample evidence', () {
    test('shows paired evaluation points and actual forecast origins', () {
      expect(
        forecastTrackRecordSampleLabel({'n': 140, 'months': 8}),
        'Évaluation sur 140 points appariés, 8 origines temporelles.',
      );
    });

    test('does not invent a sample size when the API omits it', () {
      expect(
        forecastTrackRecordSampleLabel({'months': 8}),
        'Échantillon de validation non communiqué.',
      );
    });
  });

  group('forecast interval calibration wording', () {
    test('legacy calibrated status is not presented as validated', () {
      expect(
        forecastIntervalLabelForStatus('calibrated_80'),
        'Fourchette indicative (calibration non validée)',
      );
      expect(
        forecastIntervalEvidenceForStatus('calibrated_80'),
        contains('ne confirme pas une couverture stable à 80 %'),
      );
    });

    test('reduced intervals are not presented as nominal 80 percent', () {
      expect(
        forecastIntervalLabelForStatus('wide_reduced'),
        'Fourchette indicative élargie (série lacunaire)',
      );
      expect(
        forecastIntervalEvidenceForStatus('wide_reduced'),
        contains('couverture statistique non validée'),
      );
    });

    test('insufficient history is explicitly described as uncalibrated', () {
      expect(
        forecastIntervalLabelForStatus('insufficient_history'),
        'Fourchette indicative (historique insuffisant)',
      );
      expect(
        forecastIntervalEvidenceForStatus('insufficient_history'),
        contains('ne constitue pas un intervalle calibré à 80 %'),
      );
    });

    test('unknown or missing status never implies calibration', () {
      for (final status in ['', 'uncalibrated', 'unknown']) {
        expect(
          forecastIntervalLabelForStatus(status),
          'Fourchette indicative (calibration non confirmée)',
        );
        expect(
          forecastIntervalEvidenceForStatus(status),
          contains('Calibration non confirmée'),
        );
      }
    });
  });
}
