import 'package:flutter_test/flutter_test.dart';
import 'package:freedata_ai/screens/forecast_screen.dart';

void main() {
  group('forecast track-record evidence', () {
    test('shows the number of comparisons and forecast origins', () {
      expect(
        forecastTrackRecordSampleLabel({'n': 140, 'months': 8}),
        'Évaluation sur 140 comparaisons issues de 8 origines.',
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
    test('calibrated intervals are identified explicitly', () {
      expect(
        forecastIntervalLabelForStatus('calibrated_80'),
        'Intervalle prévisionnel 80 % (calibré)',
      );
      expect(
        forecastIntervalEvidenceForStatus('calibrated_80'),
        contains('hors échantillon'),
      );
    });

    test('reduced intervals are not presented as nominal 80 percent', () {
      expect(
        forecastIntervalLabelForStatus('wide_reduced'),
        'Intervalle élargi (série lacunaire)',
      );
      expect(
        forecastIntervalEvidenceForStatus('wide_reduced'),
        contains('élargi'),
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
          'Intervalle indicatif (calibration non confirmée)',
        );
        expect(
          forecastIntervalEvidenceForStatus(status),
          contains('Calibration non confirmée'),
        );
      }
    });
  });
}
