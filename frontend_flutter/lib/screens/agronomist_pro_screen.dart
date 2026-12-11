import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/app_locale.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../core/utils/pdf_download.dart';
import '../services/api_service.dart';
import '../widgets/auth_dialog.dart';
import 'account_screen.dart';
import 'farm_operating_account_screen.dart';
import '../core/utils/error_text.dart';

part 'agronomist_pro_map_painter.dart';
part 'agronomist_pro_result_card.dart';

/// Espace Agronome PRO — Diagnostic de terrain (pré-achat) & Rapport PDF co-brandé.
class AgronomistProScreen extends StatefulWidget {
  final ApiService apiService;
  final List<String> availableHubs;
  final String? initialHub;
  final bool embedded;
  final void Function(String prompt)? onAskAssistant;

  const AgronomistProScreen({
    super.key,
    required this.apiService,
    this.availableHubs = const [
      'Abeche',
      'Ati',
      'Bol',
      'Bongor',
      'Doba',
      'Koumra',
      'Mao',
      'Mongo',
      'Moundou',
      "N'Djamena",
      'Pala',
      'Sarh',
    ],
    this.initialHub,
    this.embedded = false,
    this.onAskAssistant,
  });

  @override
  State<AgronomistProScreen> createState() => _AgronomistProScreenState();
}

class _AgronomistProScreenState extends State<AgronomistProScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  static Map<String, String> get _cropLabels => {
        'millet': tr('Mil'),
        'sorghum': tr('Sorgho rouge'),
        'maize': tr('Maïs blanc'),
        'groundnut_raw': tr('Arachide'),
        'rice_local': tr('Riz local'),
        'sesame': tr('Sésame'),
        'cowpeas': tr('Niébé (Haricot)'),
      };

  static List<Map<String, String>> get _textures => [
        {'id': '', 'label': tr('Non mesurée')},
        {'id': 'sandy', 'label': tr('Sableux')},
        {'id': 'sandy_loam', 'label': tr('Sablo-limoneux')},
        {'id': 'loamy', 'label': tr('Limoneux')},
        {'id': 'clay_loam', 'label': tr('Argilo-limoneux')},
        {'id': 'clay', 'label': tr('Argileux')},
        {'id': 'silty', 'label': tr('Limon fin')},
      ];

  late String _hub;
  String _texture = '';
  final Set<String> _selectedCrops = {
    'millet',
    'sorghum',
    'maize',
    'groundnut_raw',
  };
  final _phCtrl = TextEditingController();
  final _omCtrl = TextEditingController();
  final _nCtrl = TextEditingController();
  final _pCtrl = TextEditingController();
  final _kCtrl = TextEditingController();
  final _areaCtrl = TextEditingController();
  final _latCtrl = TextEditingController();
  final _lonCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _firmCtrl = TextEditingController();
  final _licenseCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();

  bool _submitting = false;
  bool _downloadingPdf = false;
  Map<String, dynamic>? _officialProfile;
  Map<String, dynamic>? _result;
  List<Map<String, dynamic>> _history = const [];
  bool _profileLoading = false;
  bool _historyLoading = false;
  String? _profileError;
  String? _historyError;

  bool get _hasAccess =>
      widget.apiService.isAuthenticated && widget.apiService.can('agro_pro');
  bool get _isOfficialApproved => _officialProfile?['status'] == 'approved';

  @override
  void initState() {
    super.initState();
    final hubs = widget.availableHubs;
    _hub = (widget.initialHub != null && hubs.contains(widget.initialHub))
        ? widget.initialHub!
        : (hubs.contains("N'Djamena") ? "N'Djamena" : hubs.first);
    _firmCtrl.text =
        widget.apiService.authUser?['display_name']?.toString().trim() ?? '';
    _loadSavedBranding();
    if (_hasAccess) {
      _loadOfficialProfile();
      _loadHistory();
    }
  }

  @override
  void didUpdateWidget(covariant AgronomistProScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = widget.initialHub;
    if (incoming != null &&
        incoming != oldWidget.initialHub &&
        widget.availableHubs.contains(incoming)) {
      _hub = incoming;
    }
  }

  Future<void> _loadOfficialProfile() async {
    if (!mounted) return;
    setState(() {
      _profileLoading = true;
      _profileError = null;
    });
    try {
      final prof = await widget.apiService.getMyAgroProfile();
      if (!mounted) return;
      setState(() {
        _officialProfile = prof;
        if (prof != null && prof['status'] == 'approved') {
          _firmCtrl.text = prof['firm_name']?.toString() ?? _firmCtrl.text;
          _licenseCtrl.text =
              prof['license_number']?.toString() ?? _licenseCtrl.text;
          _addressCtrl.text = prof['address']?.toString() ?? _addressCtrl.text;
          _contactCtrl.text = prof['contact']?.toString() ?? _contactCtrl.text;
        }
        _profileLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _profileError = errText(e);
        _profileLoading = false;
      });
    }
  }

  /// Les informations de marque (cabinet, agrément, contact) sont strictement
  /// rattachées au compte connecté : jamais partagées entre deux comptes.
  String get _brandingScope {
    final raw = widget.apiService.authUser?['user_id']?.toString().trim() ?? '';
    return raw.isEmpty ? 'guest' : raw;
  }

  String _brandingKey(String field) => 'agro_firm_${field}__$_brandingScope';

  Future<void> _loadSavedBranding() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Purge des anciennes clés globales (non rattachées à un compte).
      for (final legacy in const [
        'agro_firm_name',
        'agro_firm_license',
        'agro_firm_address',
        'agro_firm_contact',
      ]) {
        if (prefs.containsKey(legacy)) await prefs.remove(legacy);
      }
      final savedName = prefs.getString(_brandingKey('name'))?.trim() ?? '';
      final savedLic = prefs.getString(_brandingKey('license'))?.trim() ?? '';
      final savedAddr = prefs.getString(_brandingKey('address'))?.trim() ?? '';
      final savedContact =
          prefs.getString(_brandingKey('contact'))?.trim() ?? '';
      final prefHub = normalizeAgroHubKey(
          prefs.getString('fd_pref_agro_hub')?.trim() ?? '');
      if (!mounted) return;
      if (widget.initialHub == null &&
          prefHub.isNotEmpty &&
          widget.availableHubs.contains(prefHub)) {
        setState(() => _hub = prefHub);
      }
      if (savedName.isNotEmpty) _firmCtrl.text = savedName;
      if (savedLic.isNotEmpty) _licenseCtrl.text = savedLic;
      if (savedAddr.isNotEmpty) _addressCtrl.text = savedAddr;
      if (savedContact.isNotEmpty) _contactCtrl.text = savedContact;
    } catch (_) {}
  }

  Future<void> _persistBranding() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_brandingKey('name'), _firmCtrl.text.trim());
      await prefs.setString(_brandingKey('license'), _licenseCtrl.text.trim());
      await prefs.setString(_brandingKey('address'), _addressCtrl.text.trim());
      await prefs.setString(_brandingKey('contact'), _contactCtrl.text.trim());
    } catch (_) {}
  }

  @override
  void dispose() {
    _phCtrl.dispose();
    _omCtrl.dispose();
    _nCtrl.dispose();
    _pCtrl.dispose();
    _kCtrl.dispose();
    _areaCtrl.dispose();
    _latCtrl.dispose();
    _lonCtrl.dispose();
    _notesCtrl.dispose();
    _firmCtrl.dispose();
    _licenseCtrl.dispose();
    _addressCtrl.dispose();
    _contactCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    if (!mounted) return;
    setState(() {
      _historyLoading = true;
      _historyError = null;
    });
    try {
      final list = await widget.apiService.listAgroFieldAssessments();
      if (!mounted) return;
      setState(() {
        _history = list;
        _historyLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _historyError = errText(e);
        _historyLoading = false;
      });
    }
  }

  double? _parseOpt(TextEditingController ctrl) {
    final t = ctrl.text.trim().replaceAll(',', '.');
    if (t.isEmpty) return null;
    return double.tryParse(t);
  }

  bool _invalidNumber(TextEditingController ctrl, double min, double max) {
    if (ctrl.text.trim().isEmpty) return false;
    final v = _parseOpt(ctrl);
    return v == null || !v.isFinite || v < min || v > max;
  }

  String? _labInputError() {
    if (_invalidNumber(_phCtrl, 3, 10)) {
      return tr('pH invalide : saisissez une valeur entre 3 et 10.');
    }
    if (_invalidNumber(_omCtrl, 0, 40)) {
      return tr('Matière organique invalide : valeur entre 0 et 40 %.');
    }
    return null;
  }

  static const Map<String, List<double>> _chadHubCoords = {
    "N'Djamena": [12.1348, 15.0557],
    'Moundou': [8.5667, 16.0833],
    'Sarh': [9.1429, 18.3923],
    'Abeche': [13.8292, 20.8324],
    'Bongor': [10.2806, 15.3722],
    'Doba': [8.6500, 16.8500],
    'Koumra': [8.9126, 17.5539],
    'Pala': [9.3642, 14.9046],
    'Mongo': [12.1844, 18.6930],
    'Ati': [13.2154, 18.3353],
    'Mao': [14.1212, 15.3103],
    'Bol': [13.4586, 14.7147],
  };

  Future<void> _openChadMapPicker() async {
    const minLat = 7.4;
    const maxLat = 23.5;
    const minLon = 13.4;
    const maxLon = 24.0;
    double selLat =
        _parseOpt(_latCtrl) ?? (_chadHubCoords[_hub]?[0] ?? 12.1348);
    double selLon =
        _parseOpt(_lonCtrl) ?? (_chadHubCoords[_hub]?[1] ?? 15.0557);

    final picked = await showDialog<List<double>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final availableWidth = MediaQuery.sizeOf(ctx).width - 56;
          final dialogWidth = availableWidth.clamp(240.0, 380.0).toDouble();
          final mapWidth = (dialogWidth - 32).clamp(180.0, 340.0).toDouble();
          final mapHeight = mapWidth * 300 / 340;
          String nearest = _hub;
          double bestD2 = double.infinity;
          _chadHubCoords.forEach((hub, ll) {
            final d2 = (ll[0] - selLat) * (ll[0] - selLat) +
                (ll[1] - selLon) * (ll[1] - selLon);
            if (d2 < bestD2) {
              bestD2 = d2;
              nearest = hub;
            }
          });
          return AlertDialog(
            scrollable: true,
            title: Text(tr('Pointer la parcelle (Carte Tchad — 12 pôles)')),
            content: SizedBox(
              width: dialogWidth,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('Cliquez sur la carte ou sur un pôle pour remplir automatiquement la latitude et la longitude.'),
                    style: TextStyle(
                        fontSize: AppText.body, color: AppColors.muted),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: mapWidth,
                    height: mapHeight,
                    child: Semantics(
                      label: tr(
                          'Carte du Tchad : touchez pour pointer la parcelle'),
                      child: GestureDetector(
                        onTapDown: (details) {
                          final dx =
                              details.localPosition.dx.clamp(0.0, mapWidth);
                          final dy =
                              details.localPosition.dy.clamp(0.0, mapHeight);
                          final lon =
                              minLon + (dx / mapWidth) * (maxLon - minLon);
                          final lat =
                              maxLat - (dy / mapHeight) * (maxLat - minLat);
                          setDlgState(() {
                            selLat = double.parse(lat.toStringAsFixed(4));
                            selLon = double.parse(lon.toStringAsFixed(4));
                          });
                        },
                        child: Container(
                          width: mapWidth,
                          height: mapHeight,
                          decoration: BoxDecoration(
                            color: AppColors.infoSoft,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppColors.infoBorder),
                          ),
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: _ChadHubMapPainter(
                                hubs: _chadHubCoords,
                                selectedLat: selLat,
                                selectedLon: selLon,
                                minLat: minLat,
                                maxLat: maxLat,
                                minLon: minLon,
                                maxLon: maxLon,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    tr('Position : {v1}, {v2} · Pôle proche : {v3}', {
                      'v1': selLat.toStringAsFixed(4),
                      'v2': selLon.toStringAsFixed(4),
                      'v3': nearest
                    }),
                    style: const TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(tr('Annuler')),
              ),
              FilledButton.icon(
                onPressed: () => Navigator.of(ctx).pop([selLat, selLon]),
                icon: const Icon(Icons.my_location, size: 16),
                label: Text(tr('Appliquer ces coordonnées')),
              ),
            ],
          );
        },
      ),
    );
    if (picked != null && picked.length == 2 && mounted) {
      setState(() {
        _latCtrl.text = picked[0].toStringAsFixed(4);
        _lonCtrl.text = picked[1].toStringAsFixed(4);
      });
    }
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!widget.apiService.isAuthenticated) {
      await showDialog<bool>(
        context: context,
        builder: (_) => AuthDialog(apiService: widget.apiService),
      );
      if (!mounted) return;
      setState(() {});
      return;
    }
    if (_selectedCrops.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Sélectionnez au moins une culture.'))),
      );
      return;
    }
    final area = _parseOpt(_areaCtrl);
    if (area == null || !area.isFinite || area <= 0 || area > 500000) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(tr(
                'Saisissez la superficie réelle de la parcelle en hectares (valeur supérieure à 0).'))),
      );
      return;
    }
    final latitude = _parseOpt(_latCtrl);
    final longitude = _parseOpt(_lonCtrl);
    if ((latitude == null) != (longitude == null)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(tr(
                'Pour l’analyse GPS, saisissez latitude et longitude ensemble.'))),
      );
      return;
    }
    if (latitude != null &&
        (!latitude.isFinite ||
            !longitude!.isFinite ||
            latitude < -90 ||
            latitude > 90 ||
            longitude < -180 ||
            longitude > 180)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Coordonnées GPS invalides : latitude entre -90 et 90, longitude entre -180 et 180.'),
          ),
        ),
      );
      return;
    }

    final labError = _labInputError();
    if (labError != null) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.showSnackBar(SnackBar(content: Text(labError)));
      return;
    }

    final lab = <String, dynamic>{};
    final ph = _parseOpt(_phCtrl);
    final om = _parseOpt(_omCtrl);
    final n = _parseOpt(_nCtrl);
    final p = _parseOpt(_pCtrl);
    final k = _parseOpt(_kCtrl);
    if (ph != null) lab['ph'] = ph;
    if (_texture.isNotEmpty) lab['texture'] = _texture;
    if (om != null) lab['organic_matter'] = om;
    if (n != null) lab['nitrogen'] = n;
    if (p != null) lab['phosphorus'] = p;
    if (k != null) lab['potassium'] = k;

    setState(() => _submitting = true);
    try {
      final res = await widget.apiService.createAgroFieldAssessment(
        provinceHub: _hub,
        gpsLat: _parseOpt(_latCtrl),
        gpsLon: _parseOpt(_lonCtrl),
        areaHectares: _parseOpt(_areaCtrl),
        labSoilInputs: lab,
        agronomistFieldNotes: _notesCtrl.text,
        targetCrops: _selectedCrops.toList(),
      );
      if (!mounted) return;
      setState(() {
        _result = res;
      });
      await _loadHistory();
    } catch (e) {
      if (!mounted) return;
      final userError = errText(e);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(userError)));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _openCreditPassportFromAssessment(String assessmentId) async {
    final loanCtrl = TextEditingController();
    String? loanError;
    final loanAmount = await showDialog<double>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('Générer un Passeport Crédit Agro')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: loanCtrl,
                autofocus: true,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: tr('Montant du prêt envisagé (FCFA)'),
                  helperText: tr(
                      'Scénario de simulation saisi par vous, utilisé pour le DSCR et l\'échéancier.'),
                  errorText: loanError,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                tr('Résultat indicatif : il ne constitue ni une décision de crédit ni une promesse de financement.'),
                style: TextStyle(
                    fontSize: AppText.caption, color: AppColors.muted),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Annuler')),
            ),
            FilledButton(
              onPressed: () {
                final v =
                    double.tryParse(loanCtrl.text.trim().replaceAll(',', '.'));
                if (v == null || !v.isFinite || v <= 0) {
                  setLocal(() =>
                      loanError = tr('Saisissez un montant supérieur à 0.'));
                  return;
                }
                Navigator.of(ctx).pop(v);
              },
              child: Text(tr('Calculer')),
            ),
          ],
        ),
      ),
    );
    loanCtrl.dispose();
    if (loanAmount == null || !mounted) return;

    try {
      final cp = await widget.apiService.createAgroCreditPassportFromAssessment(
        assessmentId,
        loanAmountXaf: loanAmount,
      );
      if (!mounted) return;
      final scenarios = (cp['scenarios'] as List?) ?? const [];
      final schedule = (cp['repayment_schedule'] as List?) ?? const [];
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Passeport Crédit · {v1} ({v2})',
              {'v1': cp['label_fr'] ?? '', 'v2': cp['province'] ?? ''})),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('Code dossier : {v1} · Surface : {v2} ha', {
                      'v1': cp['report_verification_code'] ?? assessmentId,
                      'v2': cp['area_hectares']
                    }),
                    style: const TextStyle(
                        fontSize: AppText.body, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  Text(tr('Capacité de remboursement (DSCR) par scénario :'),
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  for (final s in scenarios.whereType<Map>())
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        tr(
                            '• {v1} : CA {v2} FCFA | Couverture prêt (DSCR) {v3}',
                            {
                              'v1': s['description'],
                              'v2': s['estimated_revenue_xaf'] is num
                                  ? formatXaf(s['estimated_revenue_xaf'] as num)
                                  : (s['estimated_revenue_xaf'] ?? '—'),
                              'v3': s['dscr'] ?? '—'
                            }),
                        style: const TextStyle(fontSize: AppText.body),
                      ),
                    ),
                  if (schedule.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(tr('Échéancier saisonnier indicatif :'),
                        style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    for (final step in schedule.whereType<Map>())
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          tr('• {v1} : {v2} FCFA ({v3}%)', {
                            'v1': step['period'],
                            'v2': step['installment_xaf'] is num
                                ? formatXaf(step['installment_xaf'] as num)
                                : (step['installment_xaf'] ?? '—'),
                            'v3': step['share_pct']
                          }),
                          style: const TextStyle(fontSize: AppText.body),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Fermer')),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errText(e))),
      );
    }
  }

  void _openSavedAssessment(Map<String, dynamic> item) {
    final scores = item['computed_scores'] is Map
        ? Map<String, dynamic>.from(item['computed_scores'] as Map)
        : const <String, dynamic>{};
    final area = (item['area_hectares'] as num?)?.toDouble();
    final hasArea = area != null && area > 0;
    setState(() {
      _result = {
        'assessment': item,
        'qa': {
          'can_deliver_pdf': hasArea,
          'blockers': hasArea
              ? const <String>[]
              : <String>[tr('Superficie parcellaire manquante.')],
          'has_lab_measurements': scores['has_lab_measurements'] == true,
        },
      };
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('Diagnostic {v1} ouvert pour lecture.',
            {'v1': item['report_verification_code'] ?? ''})),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _confirmDeleteAssessment(Map<String, dynamic> item) async {
    final code = item['report_verification_code']?.toString() ?? '';
    final id = item['id']?.toString() ?? '';
    if (id.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Supprimer ce diagnostic ?')),
        content: Text(tr(
            'Voulez-vous supprimer définitivement le diagnostic {v1} ({v2}) ?',
            {'v1': code, 'v2': item['province_hub'] ?? ''})),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('Annuler'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('Supprimer')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.apiService.deleteAgroFieldAssessment(id);
      if (!mounted) return;
      setState(() {
        _history = _history.where((e) => e['id']?.toString() != id).toList();
        if (_result?['assessment']?['id']?.toString() == id) {
          _result = null;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Diagnostic {v1} supprimé.', {'v1': code}))),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errText(e))),
      );
    }
  }

  Future<void> _downloadPdf(String assessmentId, String code) async {
    if (_downloadingPdf) return;
    setState(() => _downloadingPdf = true);
    try {
      await _persistBranding();
      final bytes = await widget.apiService.downloadAgroAssessmentPdf(
        assessmentId,
        agronomistName: _firmCtrl.text,
        agronomistLicense: _licenseCtrl.text,
        agronomistAddress: _addressCtrl.text,
        agronomistContact: _contactCtrl.text,
      );
      triggerPdfDownload(bytes, 'freedata_agro_$code.pdf');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content:
                Text(tr('Rapport PDF co-brandé généré ({v1}).', {'v1': code}))),
      );
    } catch (e) {
      if (!mounted) return;
      final userError = errText(e);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(userError)));
    } finally {
      if (mounted) setState(() => _downloadingPdf = false);
    }
  }

  Future<void> _openCompareParcelsDialog() async {
    // Terrain A pré-rempli depuis le formulaire principal ; Terrain B (et C optionnel) saisis manuellement
    final aLabel =
        TextEditingController(text: tr('Terrain A ({v1})', {'v1': _hub}));
    String aHub = _hub;
    final aLat = TextEditingController(text: _latCtrl.text);
    final aLon = TextEditingController(text: _lonCtrl.text);
    final aArea = TextEditingController(text: _areaCtrl.text);
    final aPh = TextEditingController(text: _phCtrl.text);
    String aTex = _texture;
    final aOm = TextEditingController(text: _omCtrl.text);
    final aN = TextEditingController(text: _nCtrl.text);
    final aP = TextEditingController(text: _pCtrl.text);
    final aK = TextEditingController(text: _kCtrl.text);

    final bLabel = TextEditingController(text: tr('Terrain B'));
    String bHub = _hub == 'Moundou' ? 'Sarh' : 'Moundou';
    final bLat = TextEditingController();
    final bLon = TextEditingController();
    final bArea = TextEditingController();
    final bPh = TextEditingController();
    String bTex = '';
    final bOm = TextEditingController();
    final bN = TextEditingController();
    final bP = TextEditingController();
    final bK = TextEditingController();

    bool includeC = false;
    final cLabel = TextEditingController(text: tr('Terrain C'));
    String cHub = 'Bongor';
    final cLat = TextEditingController();
    final cLon = TextEditingController();
    final cArea = TextEditingController();
    final cPh = TextEditingController();
    String cTex = '';
    final cOm = TextEditingController();
    final cN = TextEditingController();
    final cP = TextEditingController();
    final cK = TextEditingController();

    Map<String, dynamic>? cmpData;
    String? cmpErr;
    bool comparing = false;
    bool downloading = false;

    double? pNum(TextEditingController c) =>
        double.tryParse(c.text.trim().replaceAll(',', '.'));

    Map<String, dynamic> buildCand(
      TextEditingController lbl,
      String hub,
      TextEditingController lat,
      TextEditingController lon,
      TextEditingController area,
      TextEditingController ph,
      String tex,
      TextEditingController om,
      TextEditingController n,
      TextEditingController p,
      TextEditingController k,
    ) {
      final lab = <String, dynamic>{};
      if (pNum(ph) != null) lab['ph'] = pNum(ph);
      if (tex.isNotEmpty) lab['texture'] = tex;
      if (pNum(om) != null) lab['organic_matter'] = pNum(om);
      if (pNum(n) != null) lab['nitrogen'] = pNum(n);
      if (pNum(p) != null) lab['phosphorus'] = pNum(p);
      if (pNum(k) != null) lab['potassium'] = pNum(k);
      return {
        'label': lbl.text.trim(),
        'province_hub': hub,
        if (pNum(lat) != null) 'gps_lat': pNum(lat),
        if (pNum(lon) != null) 'gps_lon': pNum(lon),
        if (pNum(area) != null && pNum(area)! > 0) 'area_hectares': pNum(area),
        'lab_soil_inputs': lab,
        'target_crops': _selectedCrops.toList(),
      };
    }

    Widget candForm(
      String title,
      TextEditingController lbl,
      String hub,
      void Function(String) onHub,
      TextEditingController lat,
      TextEditingController lon,
      TextEditingController area,
      TextEditingController ph,
      String tex,
      void Function(String) onTex,
      TextEditingController om,
      TextEditingController n,
      TextEditingController p,
      TextEditingController k,
    ) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.canvas,
          border: Border.all(color: AppColors.borderStrong),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(
                    fontWeight: FontWeight.w700, color: AppColors.blue)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: 170,
                  child: TextField(
                    controller: lbl,
                    decoration: InputDecoration(
                        labelText: tr('Nom du terrain'), isDense: true),
                  ),
                ),
                SizedBox(
                  width: 165,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: hub,
                    decoration:
                        InputDecoration(labelText: tr('Pôle'), isDense: true),
                    items: widget.availableHubs
                        .map((h) => DropdownMenuItem(
                              value: h,
                              child: Text(h, overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) onHub(v);
                    },
                  ),
                ),
                SizedBox(
                  width: 110,
                  child: TextField(
                    controller: area,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                        labelText: tr('Surface (ha)'), isDense: true),
                  ),
                ),
                SizedBox(
                  width: 120,
                  child: TextField(
                    controller: lat,
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true, signed: true),
                    decoration: InputDecoration(
                        labelText: tr('Lat GPS (opt.)'), isDense: true),
                  ),
                ),
                SizedBox(
                  width: 120,
                  child: TextField(
                    controller: lon,
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true, signed: true),
                    decoration: InputDecoration(
                        labelText: tr('Lon GPS (opt.)'), isDense: true),
                  ),
                ),
                SizedBox(
                  width: 95,
                  child: TextField(
                    controller: ph,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                        labelText: tr('pH (opt.)'), isDense: true),
                  ),
                ),
                SizedBox(
                  width: 155,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: tex,
                    decoration: InputDecoration(
                        labelText: tr('Texture (opt.)'), isDense: true),
                    items: _textures
                        .map((t) => DropdownMenuItem(
                              value: t['id']!,
                              child: Text(t['label']!,
                                  overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) => onTex(v ?? ''),
                  ),
                ),
                SizedBox(
                  width: 95,
                  child: TextField(
                    controller: om,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                        labelText: tr('MO % (opt.)'), isDense: true),
                  ),
                ),
                SizedBox(
                  width: 80,
                  child: TextField(
                    controller: n,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration:
                        const InputDecoration(labelText: 'N', isDense: true),
                  ),
                ),
                SizedBox(
                  width: 80,
                  child: TextField(
                    controller: p,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration:
                        const InputDecoration(labelText: 'P', isDense: true),
                  ),
                ),
                SizedBox(
                  width: 80,
                  child: TextField(
                    controller: k,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration:
                        const InputDecoration(labelText: 'K', isDense: true),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    final allCtrls = [
      aLabel,
      aLat,
      aLon,
      aArea,
      aPh,
      aOm,
      aN,
      aP,
      aK,
      bLabel,
      bLat,
      bLon,
      bArea,
      bPh,
      bOm,
      bN,
      bP,
      bK,
      cLabel,
      cLat,
      cLon,
      cArea,
      cPh,
      cOm,
      cN,
      cP,
      cK,
    ];
    final route = DialogRoute<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final tableRows =
              ((cmpData?['comparison_table'] as List?) ?? const [])
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList();
          List<Map<String, dynamic>> currentCandidates() => [
                buildCand(aLabel, aHub, aLat, aLon, aArea, aPh, aTex, aOm, aN,
                    aP, aK),
                buildCand(bLabel, bHub, bLat, bLon, bArea, bPh, bTex, bOm, bN,
                    bP, bK),
                if (includeC)
                  buildCand(cLabel, cHub, cLat, cLon, cArea, cPh, cTex, cOm, cN,
                      cP, cK),
              ];

          return AlertDialog(
            title: Text(tr('Comparaison manuelle de 2 à 3 terrains')),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    candForm(
                      tr('Terrain A (référence)'),
                      aLabel,
                      aHub,
                      (v) => setDlg(() => aHub = v),
                      aLat,
                      aLon,
                      aArea,
                      aPh,
                      aTex,
                      (v) => setDlg(() => aTex = v),
                      aOm,
                      aN,
                      aP,
                      aK,
                    ),
                    candForm(
                      tr('Terrain B (candidat)'),
                      bLabel,
                      bHub,
                      (v) => setDlg(() => bHub = v),
                      bLat,
                      bLon,
                      bArea,
                      bPh,
                      bTex,
                      (v) => setDlg(() => bTex = v),
                      bOm,
                      bN,
                      bP,
                      bK,
                    ),
                    if (includeC)
                      candForm(
                        tr('Terrain C (candidat)'),
                        cLabel,
                        cHub,
                        (v) => setDlg(() => cHub = v),
                        cLat,
                        cLon,
                        cArea,
                        cPh,
                        cTex,
                        (v) => setDlg(() => cTex = v),
                        cOm,
                        cN,
                        cP,
                        cK,
                      ),
                    TextButton.icon(
                      icon: Icon(
                          includeC
                              ? Icons.remove_circle_outline
                              : Icons.add_circle_outline,
                          size: 18),
                      label: Text(includeC
                          ? tr('Retirer le Terrain C')
                          : tr('Ajouter un 3ᵉ terrain (Terrain C)')),
                      onPressed: () => setDlg(() => includeC = !includeC),
                    ),
                    if (cmpErr != null) ...[
                      const SizedBox(height: 8),
                      Text(cmpErr!,
                          style: const TextStyle(color: AppColors.danger)),
                    ],
                    if (tableRows.isNotEmpty) ...[
                      const Divider(height: 20),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          headingRowColor:
                              WidgetStateProperty.all(AppColors.infoSoft),
                          columns: [
                            DataColumn(label: Text(tr('Rang'))),
                            DataColumn(label: Text(tr('Terrain / Pôle'))),
                            DataColumn(label: Text(tr('Score /100'))),
                            DataColumn(label: Text(tr('Dist. marché'))),
                            DataColumn(label: Text(tr('Hum. rac.'))),
                            DataColumn(label: Text(tr('Prix prévu'))),
                            DataColumn(label: Text(tr('CA Central'))),
                          ],
                          rows: tableRows.map((r) {
                            return DataRow(cells: [
                              DataCell(Text(r['rank_label']?.toString() ?? '—',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700))),
                              DataCell(Text(tr('{v1} · {v2}', {
                                'v1': r['label'],
                                'v2': r['region'] ?? '—'
                              }))),
                              DataCell(
                                  Text('${r['score_composite'] ?? '—'}/100')),
                              DataCell(Text(r['distance_hub_km'] != null
                                  ? tr('{v1} km', {'v1': r['distance_hub_km']})
                                  : '—')),
                              DataCell(Text(r['rainy_root_wetness'] != null
                                  ? '${r['rainy_root_wetness']}'
                                  : '—')),
                              DataCell(Text(r['predicted_xaf_kg'] != null
                                  ? tr('{v1} F', {'v1': r['predicted_xaf_kg']})
                                  : '—')),
                              DataCell(Text(r['ca_central_xaf'] is num
                                  ? tr('{v1} F', {
                                      'v1':
                                          formatXaf(r['ca_central_xaf'] as num)
                                    })
                                  : '—')),
                            ]);
                          }).toList(),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(tr('Fermer')),
              ),
              ElevatedButton(
                onPressed: comparing
                    ? null
                    : () async {
                        final areaControllers = [
                          aArea,
                          bArea,
                          if (includeC) cArea,
                        ];
                        final invalidArea = areaControllers.any((controller) {
                          final value = pNum(controller);
                          return value == null ||
                              !value.isFinite ||
                              value <= 0 ||
                              value > 500000;
                        });
                        if (invalidArea) {
                          setDlg(() {
                            cmpErr = tr(
                                'Chaque terrain doit avoir une superficie réelle comprise entre 0 et 500 000 hectares.');
                          });
                          return;
                        }

                        final coordinatePairs = [
                          (aLat, aLon),
                          (bLat, bLon),
                          if (includeC) (cLat, cLon),
                        ];
                        for (final pair in coordinatePairs) {
                          final latText = pair.$1.text.trim();
                          final lonText = pair.$2.text.trim();
                          final latitude = pNum(pair.$1);
                          final longitude = pNum(pair.$2);
                          if ((latText.isEmpty) != (lonText.isEmpty)) {
                            setDlg(() {
                              cmpErr = tr(
                                  'Pour chaque terrain, renseignez les deux coordonnées GPS ou laissez les deux vides.');
                            });
                            return;
                          }
                          if (latText.isNotEmpty &&
                              (latitude == null ||
                                  longitude == null ||
                                  !latitude.isFinite ||
                                  !longitude.isFinite ||
                                  latitude < -90 ||
                                  latitude > 90 ||
                                  longitude < -180 ||
                                  longitude > 180)) {
                            setDlg(() {
                              cmpErr = tr(
                                  'Coordonnées GPS invalides : latitude entre -90 et 90, longitude entre -180 et 180.');
                            });
                            return;
                          }
                        }

                        final candidates = currentCandidates();
                        setDlg(() {
                          comparing = true;
                          cmpErr = null;
                        });
                        try {
                          final res =
                              await widget.apiService.compareAgroAssessments(
                            candidates: candidates,
                            agronomistName: _firmCtrl.text,
                            agronomistLicense: _licenseCtrl.text,
                          );
                          if (!ctx.mounted) return;
                          setDlg(() {
                            cmpData = res;
                            comparing = false;
                          });
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setDlg(() {
                            cmpErr = errText(e);
                            comparing = false;
                          });
                        }
                      },
                child: Text(
                    comparing ? tr('Calcul…') : tr('Lancer la comparaison')),
              ),
              if (cmpData != null)
                ElevatedButton.icon(
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
                  label: Text(downloading
                      ? tr('PDF…')
                      : (_isOfficialApproved
                          ? tr('PDF Comparatif')
                          : tr('PDF (profil à valider)'))),
                  onPressed: (downloading || !_isOfficialApproved)
                      ? null
                      : () async {
                          setDlg(() => downloading = true);
                          try {
                            await _persistBranding();
                            final bytes =
                                await widget.apiService.downloadAgroComparePdf(
                              candidates: currentCandidates(),
                              agronomistName: _firmCtrl.text,
                              agronomistLicense: _licenseCtrl.text,
                              agronomistAddress: _addressCtrl.text,
                              agronomistContact: _contactCtrl.text,
                            );
                            triggerPdfDownload(
                                bytes, 'freedata_comparatif_agro.pdf');
                          } catch (e) {
                            if (!ctx.mounted) return;
                            setDlg(() => cmpErr = errText(e));
                          } finally {
                            if (ctx.mounted) {
                              setDlg(() => downloading = false);
                            }
                          }
                        },
                ),
            ],
          );
        },
      ),
    );
    try {
      await Navigator.of(context).push<void>(route);
      await route.completed;
    } finally {
      for (final c in allCtrls) {
        c.dispose();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final assessment = _result?['assessment'] is Map
        ? Map<String, dynamic>.from(_result!['assessment'] as Map)
        : null;
    final qa = _result?['qa'] is Map
        ? Map<String, dynamic>.from(_result!['qa'] as Map)
        : null;

    final content = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!widget.apiService.isAuthenticated ||
                !widget.apiService.can('agro_pro')) ...[
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FDBadge(
                      label: tr('ESPACE AGRONOME PRO'),
                      color: AppColors.greenDark,
                      backgroundColor: AppColors.greenSoft,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      tr('Diagnostic de terrain (pré-achat) & Rapport PDF co-brandé'),
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr('Saisissez vos mesures de sol laboratoire (pH, texture, NPK, matière organique), croisez-les avec l’humidité zonale NASA POWER et les prix de marché, et générez un rapport PDF signé avec code de vérification unique.'),
                      style: TextStyle(
                        fontSize: AppText.bodyLarge,
                        color: AppColors.muted,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (!widget.apiService.isAuthenticated)
                      FDPrimaryButton(
                        label: tr('Se connecter'),
                        icon: Icons.login_rounded,
                        onPressed: () async {
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (_) =>
                                AuthDialog(apiService: widget.apiService),
                          );
                          if (ok == true &&
                              mounted &&
                              widget.apiService.isAuthenticated) {
                            if (_firmCtrl.text.trim().isEmpty) {
                              _firmCtrl.text = widget
                                      .apiService.authUser?['display_name']
                                      ?.toString()
                                      .trim() ??
                                  '';
                            }
                            setState(() {});
                            if (_hasAccess) {
                              await Future.wait([
                                _loadOfficialProfile(),
                                _loadHistory(),
                              ]);
                            }
                          }
                        },
                      )
                    else
                      Text(
                        tr('Activez l’offre PRO depuis Mon compte → Abonnement & Quotas pour débloquer cet outil.'),
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: AppColors.blue,
                        ),
                      ),
                  ],
                ),
              ),
            ] else ...[
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('1. Pôle régional & parcelle'),
                      style: TextStyle(
                        fontSize: AppText.heading,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr('Sélectionnez le pôle et renseignez les mesures de sol disponibles pour obtenir le diagnostic et les prescriptions adaptées.'),
                      style: TextStyle(
                          fontSize: AppText.body, color: AppColors.muted),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: ValueKey(_hub),
                      initialValue: _hub,
                      decoration:
                          InputDecoration(labelText: tr('Pôle régional')),
                      items: widget.availableHubs
                          .map((h) => DropdownMenuItem(
                              value: h, child: Text(agroHubDisplayLabel(h))))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _hub = v);
                      },
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr('Les deux coordonnées GPS permettent de demander les indicateurs satellitaires au point de la parcelle. Sans GPS, le système utilise les données régionales disponibles et l’indique dans le PDF.'),
                      style: TextStyle(
                          fontSize: AppText.caption, color: AppColors.muted),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      tr('2. Superficie et localisation GPS'),
                      style: TextStyle(
                        fontSize: AppText.bodyLarge,
                        fontWeight: FontWeight.w700,
                        color: AppColors.blue,
                      ),
                    ),
                    const SizedBox(height: 8),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final fieldWidth = constraints.maxWidth >= 620
                            ? (constraints.maxWidth - 20) / 3
                            : (constraints.maxWidth - 10) / 2;
                        return Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            SizedBox(
                              width: fieldWidth,
                              child: TextField(
                                controller: _areaCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: InputDecoration(
                                  labelText: tr('Superficie exacte (ha) *'),
                                  helperText: tr(
                                      'Obligatoire — dimensionne production et revenus'),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: fieldWidth,
                              child: TextField(
                                controller: _latCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true, signed: true),
                                decoration: InputDecoration(
                                  labelText: tr('Latitude GPS (recommandée)'),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: fieldWidth,
                              child: TextField(
                                controller: _lonCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true, signed: true),
                                decoration: InputDecoration(
                                  labelText: tr('Longitude GPS (recommandée)'),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: fieldWidth,
                              child: OutlinedButton.icon(
                                onPressed: _openChadMapPicker,
                                icon: const Icon(Icons.map_outlined, size: 18),
                                label: Text(tr('Choisir sur la carte')),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    Text(
                      tr('3. Mesures de sol laboratoire (optionnel)'),
                      style: TextStyle(
                          fontSize: AppText.bodyLarge,
                          fontWeight: FontWeight.w700,
                          color: AppColors.blue),
                    ),
                    const SizedBox(height: 8),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final fieldWidth = constraints.maxWidth >= 620
                            ? (constraints.maxWidth - 20) / 3
                            : (constraints.maxWidth - 10) / 2;
                        return Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            SizedBox(
                              width: fieldWidth,
                              child: TextField(
                                controller: _phCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: InputDecoration(
                                  labelText: tr('pH du sol (labo)'),
                                  hintText: tr('Ex. 6.2'),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: fieldWidth,
                              child: DropdownButtonFormField<String>(
                                key: ValueKey(_texture),
                                initialValue: _texture,
                                isExpanded: true,
                                decoration: InputDecoration(
                                  labelText: tr('Texture du sol'),
                                ),
                                items: _textures
                                    .map((t) => DropdownMenuItem(
                                        value: t['id'],
                                        child: Text(t['label']!)))
                                    .toList(),
                                onChanged: (v) =>
                                    setState(() => _texture = v ?? ''),
                              ),
                            ),
                            SizedBox(
                              width: fieldWidth,
                              child: TextField(
                                controller: _omCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: InputDecoration(
                                  labelText: tr('Mat. organique (%)'),
                                  hintText: tr('Ex. 1.8'),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    Text(
                      tr('Nutriments NPK — reprenez les unités indiquées sur le bulletin du laboratoire.'),
                      style: TextStyle(
                          fontSize: AppText.bodyLarge,
                          fontWeight: FontWeight.w700,
                          color: AppColors.blue),
                    ),
                    const SizedBox(height: 8),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final fieldWidth = constraints.maxWidth >= 560
                            ? (constraints.maxWidth - 20) / 3
                            : constraints.maxWidth;
                        return Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            SizedBox(
                              width: fieldWidth,
                              child: TextField(
                                controller: _nCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: InputDecoration(
                                    labelText: tr('Azote N (mg/kg / ppm)')),
                              ),
                            ),
                            SizedBox(
                              width: fieldWidth,
                              child: TextField(
                                controller: _pCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: InputDecoration(
                                    labelText: tr('Phosphore P (mg/kg / ppm)')),
                              ),
                            ),
                            SizedBox(
                              width: fieldWidth,
                              child: TextField(
                                controller: _kCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: InputDecoration(
                                    labelText: tr('Potassium K (mg/kg / ppm)')),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    Text(
                      tr('Cultures cibles (Mil, Sorgho rouge, Maïs blanc et Arachide incluent les prévisions de prix)'),
                      style: TextStyle(
                          fontSize: AppText.body,
                          fontWeight: FontWeight.w600,
                          color: AppColors.muted),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _cropLabels.entries.map((e) {
                        final sel = _selectedCrops.contains(e.key);
                        return FilterChip(
                          label: Text(e.value),
                          selected: sel,
                          onSelected: (v) => setState(() {
                            if (v) {
                              _selectedCrops.add(e.key);
                            } else {
                              _selectedCrops.remove(e.key);
                            }
                          }),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      tr('4. Inspection terrain & Co-branding officiel du cabinet'),
                      style: TextStyle(
                          fontSize: AppText.bodyLarge,
                          fontWeight: FontWeight.w700,
                          color: AppColors.blue),
                    ),
                    const SizedBox(height: 8),
                    if (_profileLoading)
                      Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 8),
                            Expanded(
                              child:
                                  Text(tr('Vérification du profil officiel…')),
                            ),
                          ],
                        ),
                      ),
                    if (_profileError != null)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.dangerTint,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                tr('Impossible de vérifier le profil officiel : {v1}',
                                    {'v1': _profileError}),
                                style: const TextStyle(
                                  color: AppColors.danger,
                                  fontSize: AppText.body,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _loadOfficialProfile,
                              child: Text(tr('Réessayer')),
                            ),
                          ],
                        ),
                      ),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: _isOfficialApproved
                            ? AppColors.greenSoft
                            : AppColors.warningSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        _isOfficialApproved
                            ? tr(
                                'Cabinet vérifié : vos informations officielles sont pré-remplies automatiquement sur vos rapports PDF.')
                            : (_officialProfile?['status'] == 'pending'
                                ? tr(
                                    'Profil officiel en cours de vérification. La génération de PDF sera disponible dès validation.')
                                : tr(
                                    'Pour générer des rapports PDF à l’en-tête de votre cabinet, renseignez et soumettez votre profil officiel depuis « Mon compte ».')),
                        style: const TextStyle(
                            fontSize: AppText.body,
                            color: AppColors.ink,
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (_isOfficialApproved) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: _firmCtrl,
                        readOnly: true,
                        decoration: InputDecoration(
                          labelText: tr(
                              'Raison sociale / Nom officiel de l’agronome (en-tête PDF)'),
                        ),
                      ),
                      const SizedBox(height: 10),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final half = constraints.maxWidth >= 560
                              ? (constraints.maxWidth - 10) / 2
                              : constraints.maxWidth;
                          return Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              SizedBox(
                                width: half,
                                child: TextField(
                                  controller: _licenseCtrl,
                                  readOnly: true,
                                  decoration: InputDecoration(
                                    labelText: tr(
                                        'N° d’agrément / Ordre / RCCM (opt.)'),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: half,
                                child: TextField(
                                  controller: _contactCtrl,
                                  readOnly: true,
                                  decoration: InputDecoration(
                                    labelText: tr(
                                        'Téléphone & Email professionnel (opt.)'),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _addressCtrl,
                        readOnly: true,
                        decoration: InputDecoration(
                          labelText: tr(
                              'Adresse officielle du cabinet / ville (opt.)'),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: _notesCtrl,
                      maxLines: 2,
                      decoration: InputDecoration(
                        labelText: tr('Notes d’inspection terrain (opt.)'),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FDPrimaryButton(
                          label: _submitting
                              ? tr('Analyse en cours…')
                              : tr('Calculer le diagnostic'),
                          icon: Icons.science_outlined,
                          onPressed: _submitting ? null : _submit,
                        ),
                        FDSecondaryButton(
                          label: tr('Comparer 2 à 3 terrains'),
                          icon: Icons.compare_arrows_rounded,
                          onPressed: _openCompareParcelsDialog,
                        ),
                        if (!_isOfficialApproved)
                          TextButton.icon(
                            icon: const Icon(Icons.verified_user_outlined,
                                size: 18),
                            label: Text(tr('Mon profil officiel')),
                            onPressed: () {
                              Navigator.of(context)
                                  .push(MaterialPageRoute(
                                      builder: (_) => AccountScreen(
                                          apiService: widget.apiService)))
                                  .then((_) => _loadOfficialProfile());
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (assessment != null) ...[
                const SizedBox(height: 14),
                _buildResultCard(assessment, qa),
              ],
              if (_historyLoading ||
                  _historyError != null ||
                  _history.isNotEmpty ||
                  _history.isEmpty) ...[
                const SizedBox(height: 14),
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Mes diagnostics enregistrés'),
                        style: TextStyle(
                          fontSize: AppText.heading,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (_historyLoading)
                        Row(
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child:
                                  Text(tr('Chargement de votre historique…')),
                            ),
                          ],
                        )
                      else if (_historyError != null) ...[
                        Text(
                          tr('Impossible de charger l’historique : {v1}',
                              {'v1': _historyError}),
                          style: const TextStyle(
                            color: AppColors.danger,
                            fontSize: AppText.body,
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: _loadHistory,
                            icon: const Icon(Icons.refresh_rounded),
                            label: Text(tr('Réessayer')),
                          ),
                        ),
                      ] else if (_history.isEmpty)
                        Text(tr('Aucun diagnostic enregistré pour le moment.'))
                      else
                        ..._history.take(15).map((item) {
                          final code =
                              item['report_verification_code']?.toString() ??
                                  '';
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            onTap: () => _openSavedAssessment(item),
                            title: Text(
                              tr('{v1} · Code {v2}',
                                  {'v1': item['province_hub'], 'v2': code}),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              tr('{v1} ha · {v2}', {
                                'v1': item['area_hectares'] ?? '—',
                                'v2': (item['created_at']?.toString() ?? '')
                                            .length >=
                                        10
                                    ? item['created_at']
                                        .toString()
                                        .substring(0, 10)
                                    : (item['created_at'] ?? '')
                              }),
                              style: const TextStyle(
                                  fontSize: AppText.caption,
                                  color: AppColors.muted),
                            ),
                            trailing: Wrap(
                              spacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                TextButton(
                                  onPressed: () => _openSavedAssessment(item),
                                  child: Text(tr('Ouvrir')),
                                ),
                                Tooltip(
                                  message: _isOfficialApproved
                                      ? tr('Télécharger le rapport PDF')
                                      : tr(
                                          'Profil officiel requis depuis Mon compte'),
                                  child: TextButton(
                                    onPressed: !_isOfficialApproved
                                        ? null
                                        : () => _downloadPdf(
                                            item['id'].toString(), code),
                                    child: const Text('PDF'),
                                  ),
                                ),
                                IconButton(
                                  tooltip: tr('Supprimer ce diagnostic'),
                                  icon: const Icon(Icons.delete_outline_rounded,
                                      size: 19, color: AppColors.danger),
                                  onPressed: () =>
                                      _confirmDeleteAssessment(item),
                                ),
                              ],
                            ),
                          );
                        }),
                    ],
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
    if (widget.embedded) {
      return Container(color: AppColors.canvas, child: content);
    }
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        title: Text(
          tr('Agronome PRO — Diagnostic de terrain'),
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: content,
    );
  }
}
