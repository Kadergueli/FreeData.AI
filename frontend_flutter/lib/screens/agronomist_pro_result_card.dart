part of 'agronomist_pro_screen.dart';

/// Carte de résultat du diagnostic et lignes du bulletin (extraite de l'écran
/// principal pour garder le fichier lisible ; mêmes membres privés de l'état).
extension _AgronomistProResultCard on _AgronomistProScreenState {
  Widget _buildResultCard(
      Map<String, dynamic> assessment, Map<String, dynamic>? qa) {
    final scores = assessment['computed_scores'] is Map
        ? Map<String, dynamic>.from(assessment['computed_scores'] as Map)
        : const <String, dynamic>{};
    final crops = ((scores['crop_assessments'] as List?) ?? const [])
        .whereType<Map>()
        .map((c) => Map<String, dynamic>.from(c))
        .toList();
    final canPdf = qa?['can_deliver_pdf'] == true;
    final blockers = ((qa?['blockers'] as List?) ?? const [])
        .map((e) => e.toString())
        .toList();
    final code = assessment['report_verification_code']?.toString() ?? '';
    final ws = scores['weighted_score'] is Map
        ? Map<String, dynamic>.from(scores['weighted_score'] as Map)
        : const <String, dynamic>{};
    final bd = ws['breakdown'] is Map
        ? Map<String, dynamic>.from(ws['breakdown'] as Map)
        : const <String, dynamic>{};
    final gps = scores['gps_logistics'] is Map
        ? Map<String, dynamic>.from(scores['gps_logistics'] as Map)
        : const <String, dynamic>{};
    final pointSatellite = scores['point_satellite_data'] is Map
        ? Map<String, dynamic>.from(scores['point_satellite_data'] as Map)
        : const <String, dynamic>{};
    final pointProvenance = pointSatellite['provenance'] is Map
        ? Map<String, dynamic>.from(pointSatellite['provenance'] as Map)
        : const <String, dynamic>{};
    final pointSeason = pointSatellite['growing_season'] is Map
        ? Map<String, dynamic>.from(pointSatellite['growing_season'] as Map)
        : const <String, dynamic>{};
    final precipitationText = pointSeason['precipitation_mean'] == null
        ? '—'
        : tr('{v1} mm/jour', {'v1': pointSeason['precipitation_mean']});
    final temperatureText = pointSeason['temperature_mean_c'] == null
        ? '—'
        : '${pointSeason['temperature_mean_c']} °C';
    final siteContext = scores['site_context'] is Map
        ? Map<String, dynamic>.from(scores['site_context'] as Map)
        : const <String, dynamic>{};
    final econ = scores['verified_economics'] is Map
        ? Map<String, dynamic>.from(scores['verified_economics'] as Map)
        : const <String, dynamic>{};
    final bulletin = scores['bulletin'] is Map
        ? Map<String, dynamic>.from(scores['bulletin'] as Map)
        : const <String, dynamic>{};
    final labParams = ((bulletin['lab_parameters'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final prescriptions = ((bulletin['prescriptions'] as List?) ?? const [])
        .map((e) => e.toString())
        .toList();
    final hasLab = scores['has_lab_measurements'] == true;
    final dateStr = (assessment['created_at']?.toString() ?? '').length >= 10
        ? assessment['created_at'].toString().substring(0, 10)
        : '—';
    final gpsStr = gps['gps_provided'] == true
        ? '${gps['gps_lat']}, ${gps['gps_lon']}'
        : tr('Non fournies');
    final idwHubs = ((gps['idw_hubs'] as List?) ?? const [])
        .whereType<Map>()
        .where((h) => ((h['weight_pct'] as num?) ?? 0) > 0)
        .map((h) =>
            '${h['hub']} (${h['road_distance_km']} km · ${h['weight_pct']}%)')
        .join(' · ');

    return FDCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FDBadge(
                label: scores['confidence_level']?.toString() ?? tr('Bulletin'),
                color: hasLab ? AppColors.greenDark : AppColors.warningInk,
                backgroundColor:
                    hasLab ? AppColors.greenSoft : AppColors.warningSoft,
              ),
              if (code.isNotEmpty)
                FDBadge(
                  label: tr('Réf. {v1}', {'v1': code}),
                  color: AppColors.blue,
                  backgroundColor: AppColors.blueSoft,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            scores['title']?.toString() ??
                tr('Bulletin d’Analyse Agronomique & Pédologique'),
            style: const TextStyle(
              fontSize: AppText.heading,
              fontWeight: FontWeight.w800,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 12),

          // 1. Fiche d'Identification Parcellaire & Localisation GPS
          _bulletinSectionTitle(
              tr('1. Fiche d’Identification Parcellaire & Localisation GPS')),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: AppColors.borderStrong),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              children: [
                _kvRow(
                    tr('Référence Dossier'),
                    tr('{v1} · Date : {v2} · Cabinet : {v3}', {
                      'v1': code,
                      'v2': dateStr,
                      'v3': _firmCtrl.text.trim().isNotEmpty
                          ? _firmCtrl.text.trim()
                          : '—'
                    }),
                    shaded: true),
                _kvRow(
                    tr('Coordonnées GPS & Surface'),
                    tr('GPS : {v1} · Surface : {v2}{v3}', {
                      'v1': gpsStr,
                      'v2': assessment['area_hectares'] ?? tr('Non renseignée'),
                      'v3': assessment['area_hectares'] != null ? ' ha' : ''
                    })),
                _kvRow(
                    tr('Zone & Logistique'),
                    tr(
                        'Pôle : {v1} ({v2} km) · N’Djamena : {v3} km · Décote : -{v4}%{v5}',
                        {
                          'v1': gps['selected_hub'] ??
                              assessment['province_hub'] ??
                              '—',
                          'v2': gps['distance_hub_km'] ?? '—',
                          'v3': gps['distance_ndjamena_km'] ?? '—',
                          'v4': gps['farmgate_discount_pct'] ?? 8,
                          'v5': idwHubs.isNotEmpty
                              ? '\nPôles proches : $idwHubs'
                              : ''
                        }),
                    shaded: true),
                _kvRow(
                    tr('Score Unifié & Confiance'),
                    tr(
                        '{v1}/100 ({v2}) [Eau {v3}/50 + Sol {v4}/30 + Marché {v5}/20]',
                        {
                          'v1': ws['total_score'] ?? '—',
                          'v2': ws['verdict'] ?? '—',
                          'v3': bd['hydric_security']?['score'] ?? '—',
                          'v4': bd['soil_quality']?['score'] ?? '—',
                          'v5': bd['market_logistics']?['score'] ?? '—'
                        })),
              ],
            ),
          ),

          if (siteContext.isNotEmpty || pointSatellite.isNotEmpty) ...[
            const SizedBox(height: 14),
            _bulletinSectionTitle(
                tr('Données spatiales et provenance des sources')),
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: AppColors.borderStrong),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                children: [
                  _kvRow(
                    tr('Superficie déclarée'),
                    siteContext['area_hectares'] == null
                        ? tr('Non renseignée')
                        : '${siteContext['area_hectares']} ha · ${siteContext['area_m2'] ?? '—'} m²',
                    shaded: true,
                  ),
                  _kvRow(
                    tr('Méthode climatique'),
                    siteContext['climate_method']?.toString() ??
                        tr('Données régionales du pôle'),
                  ),
                  _kvRow(
                    tr('Méthode pédologique'),
                    siteContext['soil_method']?.toString() ??
                        tr('Non documentée'),
                    shaded: true,
                  ),
                  if (pointSatellite.isNotEmpty) ...[
                    _kvRow(
                      tr('Source au point GPS'),
                      pointSatellite['source']?.toString() ?? 'NASA POWER',
                    ),
                    _kvRow(
                      tr('Période de référence'),
                      pointProvenance['reference_period']?.toString() ??
                          pointSatellite['reference_period']?.toString() ??
                          tr('Non précisée'),
                      shaded: true,
                    ),
                    _kvRow(
                      tr('Récupération UTC'),
                      pointProvenance['retrieved_at_utc']?.toString() ??
                          pointSatellite['retrieved_at_utc']?.toString() ??
                          '—',
                    ),
                    _kvRow(
                      tr('Humidité racinaire / surface'),
                      tr('{v1} / {v2} (fraction 0–1)', {
                        'v1': pointSeason['root_zone_wetness_mean'] ?? '—',
                        'v2': pointSeason['surface_wetness_mean'] ?? '—'
                      }),
                      shaded: true,
                    ),
                    _kvRow(
                      tr('Précipitations / température'),
                      '$precipitationText / $temperatureText',
                    ),
                    _kvRow(
                      tr('Résolution annoncée'),
                      pointProvenance['resolution']?.toString() ??
                          pointSatellite['spatial_resolution']?.toString() ??
                          tr('Variable selon le paramètre'),
                      shaded: true,
                    ),
                    _kvRow(
                      tr('Portée spatiale'),
                      tr('Valeurs au point GPS, pas une moyenne de toute la parcelle. Une géométrie de parcelle est nécessaire pour une extraction zonale.'),
                      shaded: true,
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (labParams.isNotEmpty) ...[
            const SizedBox(height: 14),
            _bulletinSectionTitle(
                tr('2. Bulletin Pédologique & Agro-Climatique')),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: AppColors.borderStrong),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: DataTable(
                  headingRowColor: WidgetStateProperty.all(AppColors.infoSoft),
                  columnSpacing: 16,
                  horizontalMargin: 12,
                  columns: [
                    DataColumn(label: Text(tr('Paramètre'))),
                    DataColumn(label: Text(tr('Valeur Parcelle'))),
                    DataColumn(label: Text(tr('Norme / Seuil'))),
                    DataColumn(label: Text(tr('Statut'))),
                    DataColumn(label: Text(tr('Source & Maille'))),
                  ],
                  rows: labParams.map((p) {
                    final st = p['status']?.toString() ?? '—';
                    final isOk = st == 'Bon' ||
                        st == 'Mesuré' ||
                        st == 'Good' ||
                        st == 'Measured';
                    final isBad = st == 'Déficit' ||
                        st == 'Attention' ||
                        st == 'Deficit' ||
                        st == 'Caution';
                    return DataRow(cells: [
                      DataCell(Text(p['parameter']?.toString() ?? '—',
                          style: const TextStyle(fontWeight: FontWeight.w600))),
                      DataCell(Text(p['value']?.toString() ?? '—')),
                      DataCell(Text(p['optimal']?.toString() ?? '—')),
                      DataCell(FDBadge(
                        label: st,
                        color: isOk
                            ? AppColors.greenDark
                            : (isBad ? AppColors.danger : AppColors.warningInk),
                        backgroundColor: isOk
                            ? AppColors.greenSoft
                            : (isBad
                                ? AppColors.dangerTint
                                : AppColors.warningSoft),
                      )),
                      DataCell(Text(p['source']?.toString() ?? '—',
                          style: const TextStyle(
                              fontSize: AppText.caption,
                              color: AppColors.muted))),
                    ]);
                  }).toList(),
                ),
              ),
            ),
          ],

          const SizedBox(height: 14),
          _bulletinSectionTitle(
              tr('3. Matrice Comparative d’Aptitude Culturale & Rentabilité')),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: AppColors.borderStrong),
                borderRadius: BorderRadius.circular(8),
              ),
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(AppColors.infoSoft),
                columnSpacing: 16,
                horizontalMargin: 12,
                columns: [
                  DataColumn(label: Text(tr('Culture'))),
                  DataColumn(label: Text(tr('Score /100'))),
                  DataColumn(label: Text(tr('Eau/50 + Sol/30 + Marché/20'))),
                  DataColumn(label: Text(tr('Prix Bord-Champ'))),
                  DataColumn(label: Text(tr('CA Brut Estimé'))),
                  DataColumn(label: Text(tr('Verdict'))),
                ],
                rows: crops.map((c) {
                  final sc = (c['suitability_score'] as num?)?.toInt() ?? 0;
                  final cecon = c['verified_economics'] is Map
                      ? c['verified_economics'] as Map
                      : const {};
                  final fg = cecon['farmgate_price_central_xaf_kg'];
                  final rev = c['indicative_gross_revenue_xaf'];
                  return DataRow(cells: [
                    DataCell(Text(c['label_fr']?.toString() ?? '—',
                        style: const TextStyle(fontWeight: FontWeight.w700))),
                    DataCell(Text(tr('{v1} / 100', {'v1': sc}),
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: sc >= 70
                              ? AppColors.greenDark
                              : (sc >= 45
                                  ? AppColors.warning
                                  : AppColors.danger),
                        ))),
                    DataCell(Text(
                        '${c['water_score'] ?? '—'} + ${c['soil_score'] ?? '—'} + ${c['market_score'] ?? '—'}')),
                    DataCell(
                        Text(fg != null ? tr('{v1} F/kg', {'v1': fg}) : 'N/A')),
                    DataCell(Text(rev is num
                        ? tr('{v1} F', {'v1': formatXaf(rev)})
                        : '—')),
                    DataCell(Text(c['suitability_label']?.toString() ?? '—')),
                  ]);
                }).toList(),
              ),
            ),
          ),
          if ((econ['formula_text']?.toString() ?? '').isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.canvas,
                border: Border.all(color: AppColors.borderStrong),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                tr('Formule vérifiable : {v1}{v2}', {
                  'v1': econ['formula_text'],
                  'v2': econ['ca_stress_xaf'] is num
                      ? '\nPlancher Stress 2024–2026 : ${formatXaf(econ['ca_stress_xaf'] as num)} FCFA · Incertitude ±${econ['mape_pct'] ?? '—'}%'
                      : ''
                }),
                style: const TextStyle(
                    fontSize: AppText.caption,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink),
              ),
            ),
          ],

          if (prescriptions.isNotEmpty) ...[
            const SizedBox(height: 14),
            _bulletinSectionTitle(tr(
                '4. Diagnostic des Facteurs Limitants & Prescriptions Techniques')),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: AppColors.borderStrong),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: prescriptions
                    .map((rx) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text('• $rx',
                              style: const TextStyle(
                                  fontSize: AppText.body,
                                  color: AppColors.ink)),
                        ))
                    .toList(),
              ),
            ),
          ],

          if (!canPdf && blockers.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.warningSoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                tr('Conditions requises pour le PDF : {v1}',
                    {'v1': blockers.join(' ')}),
                style: const TextStyle(
                    fontSize: AppText.body, color: AppColors.ink),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FDPrimaryButton(
                label: _downloadingPdf
                    ? tr('Génération PDF…')
                    : (_isOfficialApproved
                        ? tr('Télécharger le rapport PDF co-brandé')
                        : tr('PDF (profil officiel requis)')),
                icon: Icons.picture_as_pdf_outlined,
                onPressed: (!canPdf || _downloadingPdf || !_isOfficialApproved)
                    ? null
                    : () => _downloadPdf(assessment['id'].toString(), code),
              ),
              FDSecondaryButton(
                label: tr('Comparer 2 à 3 terrains'),
                icon: Icons.compare_arrows_rounded,
                onPressed: _openCompareParcelsDialog,
              ),
              FDSecondaryButton(
                label: tr('Créer Credit Passport'),
                icon: Icons.account_balance_outlined,
                onPressed: () => _openCreditPassportFromAssessment(
                    assessment['id'].toString()),
              ),
              FDSecondaryButton(
                label: tr('Compte d’Exploitation'),
                icon: Icons.assessment_outlined,
                onPressed: () {
                  final prov = assessment['province']?.toString() ??
                      assessment['province_hub']?.toString() ??
                      _hub;
                  final topId = crops.isNotEmpty
                      ? crops.first['crop_id']?.toString()
                      : null;
                  // Pas de valeur de repli inventée : si le diagnostic n'a pas
                  // de superficie ou de décote, le champ reste vide et l'utilisateur le renseigne.
                  final areaVal =
                      (assessment['area_hectares'] as num?)?.toDouble();
                  final discVal =
                      (gps['farmgate_discount_pct'] as num?)?.toDouble();
                  showDialog<void>(
                    context: context,
                    builder: (ctx) => Dialog(
                      insetPadding: const EdgeInsets.all(16),
                      child: ConstrainedBox(
                        constraints:
                            const BoxConstraints(maxWidth: 960, maxHeight: 760),
                        child: Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      tr('Simulateur Compte d’Exploitation (OPEX / CAPEX)'),
                                      style: TextStyle(
                                          fontSize: AppText.heading,
                                          fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: tr('Fermer'),
                                    onPressed: () => Navigator.of(ctx).pop(),
                                    icon: const Icon(Icons.close_rounded),
                                  ),
                                ],
                              ),
                            ),
                            const Divider(height: 1),
                            Expanded(
                              child: FarmOperatingAccountScreen(
                                apiService: widget.apiService,
                                initialProvince: prov,
                                initialCropId: topId,
                                initialAreaHectares: areaVal,
                                initialDiscountPct: discVal,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
              if (widget.onAskAssistant != null)
                FDSecondaryButton(
                  label: tr('Discuter avec l’Assistant IA'),
                  icon: Icons.chat_bubble_outline_rounded,
                  onPressed: () {
                    final hub =
                        gps['selected_hub'] ?? assessment['province_hub'] ?? '';
                    final topCrop = crops.isNotEmpty
                        ? '${crops.first['label_fr']} (${crops.first['suitability_score']}/100)'
                        : '';
                    widget.onAskAssistant!(
                      tr(
                          'Analyse ce bulletin agronomique pour {v1} (Réf. {v2}, score global {v3}/100, meilleure culture : {v4}) et propose un plan d’action concret.',
                          {
                            'v1': hub,
                            'v2': code,
                            'v3': ws['total_score'] ?? '—',
                            'v4': topCrop
                          }),
                    );
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _bulletinSectionTitle(String title) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          title,
          style: const TextStyle(
            fontSize: AppText.body,
            fontWeight: FontWeight.w800,
            color: AppColors.info,
          ),
        ),
      );

  Widget _kvRow(String label, String value, {bool shaded = false}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: shaded ? AppColors.infoSoft : Colors.white,
          border: const Border(
              bottom: BorderSide(color: AppColors.line, width: 0.8)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 150,
              child: Text(
                label,
                style: const TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                value,
                style: const TextStyle(
                    fontSize: AppText.body, color: AppColors.ink),
              ),
            ),
          ],
        ),
      );
}
