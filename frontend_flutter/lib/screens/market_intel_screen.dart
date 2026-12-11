import 'dart:math' as math;
import '../l10n/app_locale.dart';

import 'package:flutter/material.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/error_text.dart';
import '../services/api_service.dart';

List<List<String>> get _kProducts => [
      ['millet', tr('Mil')],
      ['sorghum', tr('Sorgho rouge')],
      ['maize', tr('Maïs blanc')],
      ['groundnut', tr('Arachide')],
      ['rice_local', tr('Riz local')],
      ['rice_imported', tr('Riz importé')],
      ['sesame', tr('Sésame')],
      ['cowpea', tr('Niébé')],
      ['onion', tr('Oignon rouge')],
      ['sugar', tr('Sucre')],
      ['wheat_flour', tr('Farine de blé')],
    ];

Map<String, dynamic> _asMap(dynamic value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  return <String, dynamic>{};
}

List<Map<String, dynamic>> _asList(dynamic value) {
  if (value is! List) return <Map<String, dynamic>>[];
  final out = <Map<String, dynamic>>[];
  for (final item in value) {
    if (item is Map) out.add(Map<String, dynamic>.from(item));
  }
  return out;
}

/// Texte sûr : une valeur absente s'affiche « — », jamais « null ».
String _txt(dynamic value, [String suffix = '']) {
  if (value == null) return '—';
  final text = value.toString().trim();
  if (text.isEmpty || text == 'null') return '—';
  return '$text$suffix';
}

String _pct(dynamic value) {
  if (value is! num) return '—';
  final sign = value > 0 ? '+' : '';
  return '$sign${value.toStringAsFixed(1)} %';
}

String _xaf(dynamic value) {
  if (value is! num) return '—';
  final digits = value.round().abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write(' ');
    buf.write(digits[i]);
  }
  return '$buf XAF/kg';
}

Widget _sectionTitle(String text) {
  return Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 8),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: AppText.heading,
        fontWeight: FontWeight.w800,
        color: AppColors.ink,
      ),
    ),
  );
}

Widget _note(String text) {
  return Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: AppText.body,
        color: AppColors.muted,
        height: 1.4,
      ),
    ),
  );
}

Widget _bullets(List<dynamic> items) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final item in items)
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Text(
            '• $item',
            style: const TextStyle(
              fontSize: AppText.body,
              color: AppColors.body,
              height: 1.4,
            ),
          ),
        ),
    ],
  );
}

Widget _statTile(String label, String value) {
  return ConstrainedBox(
    constraints: const BoxConstraints(minWidth: 136, maxWidth: 185),
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.canvasSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
                fontSize: AppText.caption, color: AppColors.subtle),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: const TextStyle(
              fontSize: AppText.heading,
              fontWeight: FontWeight.w800,
              color: AppColors.ink,
            ),
          ),
        ],
      ),
    ),
  );
}

Widget _row(String left, String right, {Color? rightColor}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            left,
            style:
                const TextStyle(fontSize: AppText.body, color: AppColors.body),
          ),
        ),
        Text(
          right,
          style: TextStyle(
            fontSize: AppText.body,
            fontWeight: FontWeight.w700,
            color: rightColor ?? AppColors.ink,
          ),
        ),
      ],
    ),
  );
}

Widget _spark(List<Map<String, dynamic>> series) {
  final values = <double>[];
  for (final point in series) {
    final v = point['value'];
    if (v is num) values.add(v.toDouble());
  }
  if (values.length < 2) return const SizedBox.shrink();
  final lo = values.reduce(math.min);
  final hi = values.reduce(math.max);
  final span = hi > lo ? hi - lo : 1.0;
  return SizedBox(
    height: 60,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final v in values)
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 1),
              height: 8 + 50 * (v - lo) / span,
              color: AppColors.blue,
            ),
          ),
      ],
    ),
  );
}

/// Intelligence marché : comprendre un marché avant de s'y engager.
/// Fiche produit (Standard) ; brief d'entrée, comparateur, pouls, panier,
/// contexte mondial et alertes (PRO).
class MarketIntelScreen extends StatefulWidget {
  final ApiService apiService;
  final VoidCallback? onRequestPro;
  final VoidCallback? onOpenSurveillance;

  const MarketIntelScreen({
    super.key,
    required this.apiService,
    this.onRequestPro,
    this.onOpenSurveillance,
  });

  @override
  State<MarketIntelScreen> createState() => _MarketIntelScreenState();
}

class _MarketIntelScreenState extends State<MarketIntelScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  String _product = 'millet';
  bool _loading = true;
  bool _loadingProSections = false;
  final Set<String> _retryingBlocks = {};
  bool _alertBusy = false;
  int _loadToken = 0;
  String? _error;
  Map<String, dynamic>? _brief;
  Map<String, dynamic>? _entry;
  Map<String, dynamic>? _basket;
  Map<String, dynamic>? _world;
  Map<String, dynamic>? _alerts;

  String _alertKind = 'threshold';
  String _alertDirection = 'above';
  final _alertValueCtrl = TextEditingController();
  final _alertMarketCtrl = TextEditingController();
  String? _alertError;

  bool get _isPro => widget.apiService.can('market_intel');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _alertValueCtrl.dispose();
    _alertMarketCtrl.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>?> _safe(
    Future<Map<String, dynamic>> request,
  ) async {
    try {
      return await request;
    } catch (_) {
      return null;
    }
  }

  /// Bloc PRO indisponible ou en cours de nouvelle tentative : message discret + « Réessayer ».
  List<Widget> _unavailableBlock(String title, String block) {
    final retrying = _retryingBlocks.contains(block);
    return [
      _sectionTitle(title),
      FDSoftNotice(
        message: retrying
            ? tr('Nouvelle tentative…')
            : tr(
                'Ce bloc est momentanément indisponible. Le reste de la fiche reste consultable.'),
        onRetry: retrying ? null : () => _reloadBlock(block),
      ),
    ];
  }

  Future<void> _reloadBlock(String block) async {
    final token = _loadToken;
    final api = widget.apiService;
    api.invalidateMarketIntelBlock(block, _product);
    setState(() => _retryingBlocks.add(block));
    Map<String, dynamic>? value;
    switch (block) {
      case 'entry':
        value = await _safe(api.getMarketIntelEntryBrief(_product));
        break;
      case 'basket':
        value = await _safe(api.getMarketIntelBasket());
        break;
      case 'world':
        value = await _safe(api.getMarketIntelWorld(_product));
        break;
      case 'alerts':
        value = await _safe(api.getMarketIntelAlerts());
        break;
    }
    if (!mounted || token != _loadToken) return;
    setState(() {
      _retryingBlocks.remove(block);
      switch (block) {
        case 'entry':
          _entry = value;
          break;
        case 'basket':
          _basket = value;
          break;
        case 'world':
          _world = value;
          break;
        case 'alerts':
          _alerts = value;
          break;
      }
    });
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final api = widget.apiService;
    final cachedBrief = api.cachedMarketIntelProduct(_product);
    final cachedEntry = _isPro ? api.cachedMarketIntelEntry(_product) : null;
    final cachedWorld = _isPro ? api.cachedMarketIntelWorld(_product) : null;
    final cachedBasket =
        _isPro ? (api.cachedMarketIntelBasket ?? _basket) : null;
    final cachedAlerts = _isPro ? api.cachedMarketIntelAlerts : null;
    if (cachedBrief != null) {
      _brief = cachedBrief;
    }
    final keepVisibleData = _brief != null;
    setState(() {
      _loading = !keepVisibleData;
      _loadingProSections = _isPro &&
          (cachedEntry == null ||
              cachedWorld == null ||
              cachedBasket == null ||
              cachedAlerts == null);
      _retryingBlocks.clear();
      _error = null;
      if (_isPro) {
        _entry = cachedEntry;
        _world = cachedWorld;
        _basket = cachedBasket;
        _alerts = cachedAlerts;
      } else {
        _entry = null;
        _basket = null;
        _world = null;
        _alerts = null;
      }
    });
    try {
      // La fiche principale est prioritaire : l'utilisateur n'attend plus les blocs PRO.
      final brief = await api.getMarketIntelProduct(_product);
      if (!mounted || token != _loadToken) return;
      setState(() {
        _brief = brief;
        _loading = false;
      });

      if (!_isPro) {
        if (mounted && token == _loadToken) {
          setState(() => _loadingProSections = false);
        }
        return;
      }

      // Les quatre blocs complémentaires sont indépendants : les charger en parallèle
      // réduit le temps total sans retarder l'affichage de la fiche produit.
      Future<Map<String, dynamic>?> publish(
        Future<Map<String, dynamic>?> request,
        void Function(Map<String, dynamic>?) assign,
      ) async {
        final value = await request;
        if (mounted && token == _loadToken) {
          setState(() => assign(value));
        }
        return value;
      }

      await Future.wait([
        if (_entry == null)
          publish(
            _safe(api.getMarketIntelEntryBrief(_product)),
            (value) => _entry = value,
          ),
        if (_basket == null)
          publish(
            _safe(api.getMarketIntelBasket()),
            (value) => _basket = value,
          ),
        if (_world == null)
          publish(
            _safe(api.getMarketIntelWorld(_product)),
            (value) => _world = value,
          ),
        if (_alerts == null)
          publish(
            _safe(api.getMarketIntelAlerts()),
            (value) => _alerts = value,
          ),
      ]);
      if (!mounted || token != _loadToken) return;
      setState(() => _loadingProSections = false);
    } catch (e) {
      if (!mounted || token != _loadToken) return;
      // Jamais de détail d'infrastructure à l'écran : message calme pour une indisponibilité serveur.
      final message = (e is ApiHttpException && e.statusCode >= 500)
          ? tr(
              'Les prix ne sont pas disponibles pour le moment. Réessayez dans un instant.')
          : errText(e);
      setState(() {
        _error = message;
        _loading = false;
        _loadingProSections = false;
      });
    }
  }

  Future<void> _createAlert() async {
    if (_alertBusy) return;
    final value = double.tryParse(_alertValueCtrl.text.replaceAll(',', '.'));
    final needsValue = _alertKind != 'new_data';
    if (needsValue && (value == null || value <= 0)) {
      setState(() => _alertError = tr('Saisissez une valeur positive.'));
      return;
    }
    setState(() {
      _alertError = null;
      _alertBusy = true;
    });
    try {
      await widget.apiService.createMarketIntelAlert(
        kind: _alertKind,
        productId: _product,
        value: value ?? 0,
        direction: _alertDirection,
        marketName: _alertMarketCtrl.text,
      );
      _alertValueCtrl.clear();
      final alerts = await widget.apiService.getMarketIntelAlerts();
      if (!mounted) return;
      setState(() {
        _alerts = alerts;
        _alertBusy = false;
      });
    } catch (e) {
      if (!mounted) return;
      final message = errText(e);
      setState(() {
        _alertError = message;
        _alertBusy = false;
      });
    }
  }

  Future<bool> _confirmDeleteAlert() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Supprimer cette alerte ?')),
        content: Text(
          tr('Elle ne sera plus évaluée. Vous pourrez en créer une nouvelle à tout moment.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Annuler')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Supprimer')),
          ),
        ],
      ),
    );
    return ok == true && mounted;
  }

  Future<void> _alertAction(Future<void> Function() action) async {
    if (_alertBusy) return;
    setState(() => _alertBusy = true);
    try {
      await action();
      final alerts = await widget.apiService.getMarketIntelAlerts();
      if (!mounted) return;
      setState(() {
        _alerts = alerts;
        _alertBusy = false;
      });
    } catch (e) {
      if (!mounted) return;
      final message = errText(e);
      setState(() {
        _alertError = message;
        _alertBusy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Container(
      color: AppColors.canvas,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1040),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _content(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _content() {
    return [
      Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [AppColors.blueSoft, AppColors.surface],
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: const Icon(
                    Icons.query_stats_rounded,
                    color: AppColors.blue,
                    size: 23,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Intelligence des marchés'),
                        style: const TextStyle(
                          fontSize: AppText.display,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        tr('Comprendre les prix observés avant de prendre une décision.'),
                        style: const TextStyle(
                          fontSize: AppText.body,
                          color: AppColors.muted,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.surface.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline_rounded,
                      size: 17, color: AppColors.blue),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tr('Prix de détail observés à titre informatif.'),
                      style: const TextStyle(
                        fontSize: AppText.caption,
                        color: AppColors.body,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _productChips(),
          ],
        ),
      ),
      const SizedBox(height: 14),
      if (_loading)
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (_error != null)
        _errorCard(_error!)
      else ...[
        ..._briefSection(),
        if (_isPro) ..._proSections() else _proLock(),
        if (_loadingProSections)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 10),
                Text(tr('Chargement des analyses complémentaires…')),
              ],
            ),
          ),
      ],
    ];
  }

  Widget _productChips() {
    return DropdownButtonFormField<String>(
      key: ValueKey(_product),
      initialValue: _product,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: tr('Produit agricole'),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
      ),
      items: [
        for (final product in _kProducts)
          DropdownMenuItem<String>(
            value: product[0],
            child: Text(
              product[1],
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (value) {
        if (value == null || value == _product) return;
        setState(() {
          _product = value;
          _brief = null;
        });
        _load();
      },
    );
  }

  Widget _errorCard(String message) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: FDCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline_rounded,
                    size: 18, color: AppColors.subtle),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    message,
                    style: const TextStyle(
                      color: AppColors.muted,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FDPrimaryButton(
              label: tr('Réessayer'),
              icon: Icons.refresh_rounded,
              onPressed: _load,
            ),
          ],
        ),
      ),
    );
  }

  Widget _proLock() {
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: FDProLockCard(
        title: tr('Intelligence marché PRO'),
        description: tr(
            'Brief d’entrée marché (où, quand, risques), panier, contexte mondial et alertes.'),
        preview: [
          FDPreviewRow(tr('Prix médian (exemple)'), '285 FCFA/kg'),
          FDPreviewRow(tr('Variation 3 mois (exemple)'), '+ 6 %'),
          FDPreviewRow(tr('Mois favorable (exemple)'), tr('Octobre')),
        ],
        onUnlock: widget.onRequestPro,
      ),
    );
  }

  List<Widget> _briefSection() {
    final b = _brief ?? <String, dynamic>{};
    if (b['status'] != 'ok') {
      return [
        _sectionTitle(tr('Fiche produit')),
        _note(tr('Données insuffisantes pour ce produit.')),
        _bullets(b['limits'] is List ? b['limits'] as List : const []),
      ];
    }
    final vol = _asMap(b['volatility']);
    final range = _asMap(b['range_12m']);
    return [
      _sectionTitle(tr('Fiche produit · {v1} ({v2})',
          {'v1': b['label_fr'], 'v2': b['as_of']})),
      FDCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _statTile(tr('Prix médian'), _xaf(b['national_median_xaf_kg'])),
                _statTile(tr('Sur 1 mois'), _pct(b['mom_pct'])),
                _statTile(tr('Sur 3 mois'), _pct(b['three_month_pct'])),
                _statTile(tr('Sur 1 an'), _pct(b['yoy_pct'])),
                _statTile(tr('Marchés observés'), _txt(b['n_markets'])),
              ],
            ),
            const SizedBox(height: 12),
            _spark(_asList(b['series'])),
            _row(tr('Tendance'), _txt(b['direction'])),
            _row(tr('Mouvement du mois'), _txt(vol['label'])),
            _row(
              tr('Variation mensuelle typique'),
              vol['typical_monthly_move_pct'] == null
                  ? '—'
                  : '± ${vol['typical_monthly_move_pct']} %',
            ),
            _row(
              tr('Fourchette 12 mois'),
              '${_xaf(range['min'])} – ${_xaf(range['max'])}',
            ),
            _row(
              tr('Position dans l’historique'),
              _txt(b['percentile_vs_history'], ' %'),
            ),
            const SizedBox(height: 8),
            _bullets(b['limits'] is List ? b['limits'] as List : const []),
          ],
        ),
      ),
    ];
  }

  List<Widget> _proSections() {
    return [
      _collapsibleProSection(
        title: tr('Brief d’entrée marché'),
        icon: Icons.storefront_outlined,
        content: _entrySection(),
      ),
      _collapsibleProSection(
        title: tr('Panier de matières premières'),
        icon: Icons.shopping_basket_outlined,
        content: _basketSection(),
      ),
      _collapsibleProSection(
        title: tr('Contexte mondial et intrants'),
        icon: Icons.public_outlined,
        content: _worldSection(),
      ),
      _collapsibleProSection(
        title: tr('Alertes sur prix observés'),
        icon: Icons.notifications_active_outlined,
        content: _alertsSection(),
      ),
    ];
  }

  Widget _collapsibleProSection({
    required String title,
    required IconData icon,
    required List<Widget> content,
  }) {
    // Les titres sont portés par ExpansionTile : on évite de les répéter
    // dans le contenu et les blocs détaillés restent accessibles à la demande.
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey<String>('market-intel-$title'),
        initiallyExpanded: false,
        maintainState: true,
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        leading: Icon(icon, color: AppColors.blue, size: 20),
        title: Text(
          title,
          style: const TextStyle(
            fontSize: AppText.body,
            fontWeight: FontWeight.w700,
            color: AppColors.ink,
          ),
        ),
        children: [
          if (content.length > 1) ...content.skip(1),
        ],
      ),
    );
  }

  List<Widget> _entrySection() {
    final e = _entry;
    if (e == null) {
      return _loadingProSections
          ? const []
          : _unavailableBlock(tr('Brief d’entrée marché'), 'entry');
    }
    if (e['status'] != 'ok') {
      return [
        _sectionTitle(tr('Brief d’entrée marché')),
        _note(
            tr('Données insuffisantes pour établir un brief sur ce produit.')),
      ];
    }
    final where = _asMap(e['where']);
    final when = _asMap(e['when']);
    final spread = _asMap(where['spread']);
    final arbitrage = _asList(e['arbitrage']);
    return [
      _sectionTitle(tr('Brief d’entrée marché')),
      FDCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (where['reference_month'] != null)
              _note(tr(
                'Prix du mois {v1} · {v2} marchés comparés',
                {
                  'v1': '${where['reference_month']}',
                  'v2': '${where['n_markets_compared'] ?? 0}',
                },
              )),
            if (((where['n_excluded_no_reference_month'] as num?) ?? 0) > 0)
              _note(tr(
                '{v1} marché(s) sans relevé ce mois-ci, exclus de la comparaison',
                {'v1': '${where['n_excluded_no_reference_month']}'},
              )),
            Text(
              tr('Où acheter le moins cher'),
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            for (final m in _asList(where['cheapest']))
              _row(
                '${m['market']} (${m['province']})',
                _xaf(m['price_xaf_kg']),
              ),
            const SizedBox(height: 10),
            Text(
              tr('Où le prix est le plus haut'),
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            for (final m in _asList(where['dearest']))
              _row(
                '${m['market']} (${m['province']})',
                _xaf(m['price_xaf_kg']),
              ),
            if (spread.isNotEmpty) ...[
              _row(tr('Écart brut entre marchés'),
                  _pct(spread['gross_gap_pct'])),
              if (spread['note'] != null &&
                  spread['note'].toString().trim().isNotEmpty)
                _note(_txt(spread['note'])),
            ],
            const SizedBox(height: 10),
            Text(
              tr('Quand (étude saisonnière)'),
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            if (when['status'] == 'ok') ...[
              _row(tr('Mois moins chers'),
                  '${(when['buy_months'] as List).join(', ')}'),
              _row(tr('Mois plus chers'),
                  '${(when['sell_months'] as List).join(', ')}'),
              if (when['reliable'] != true)
                _note(tr(
                    'Moins de 3 années observées : une tendance, pas une règle.')),
              if (when['backtest'] is Map)
                _note(
                  tr(
                      'Sur {v1} ans, {v2} % des cycles ont été gagnants (brut, avant coûts).',
                      {
                        'v1': _asMap(when['backtest'])['n_years'],
                        'v2': _asMap(when['backtest'])['hit_rate_pct']
                      }),
                ),
              if (when['details'] != null &&
                  when['details'].toString().trim().isNotEmpty)
                _note(_txt(when['details'])),
            ] else if (when['message'] != null &&
                when['message'].toString().trim().isNotEmpty)
              _note(_txt(when['message'])),
            if (arbitrage.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                tr('Écarts entre provinces (prévus, bruts)'),
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              for (final a in arbitrage)
                _row(
                  '${a['origin_province']} → ${a['dest_province']}',
                  '${_pct(a['spread_pct'])}',
                ),
              _note(tr(
                  'Écart brut hors transport et pertes (voir Agriculture → Marchés & crédit pour la marge nette).')),
            ],
            const SizedBox(height: 10),
            Text(
              tr('Risques à surveiller'),
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            _bullets(e['risks'] is List ? e['risks'] as List : const []),
            const SizedBox(height: 10),
            Text(
              tr('Questions à vous poser avant de vous engager'),
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            _bullets(
              e['questions_before_committing'] is List
                  ? e['questions_before_committing'] as List
                  : const [],
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _basketSection() {
    final b = _basket;
    if (b == null) {
      return _loadingProSections
          ? const []
          : _unavailableBlock(tr('Panier de matières premières'), 'basket');
    }
    if (b['status'] != 'ok') {
      return [
        _sectionTitle(tr('Panier de matières premières')),
        _note(tr('Données insuffisantes pour calculer le panier.')),
      ];
    }
    return [
      _sectionTitle(tr('Panier de matières premières')),
      FDCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row(tr('Indice (base 100)'), '${b['index']}'),
            _row(tr('Sur 1 mois'), _pct(b['mom_pct'])),
            _row(tr('Sur 1 an'), _pct(b['yoy_pct'])),
            _spark(_asList(b['series'])),
            for (final c in _asList(b['components']))
              _row(
                '${c['label_fr']}',
                tr('{v1} sur 12 mois', {'v1': _pct(c['change_12m_pct'])}),
              ),
            if (b['note'] != null && b['note'].toString().trim().isNotEmpty)
              _note(_txt(b['note'])),
          ],
        ),
      ),
    ];
  }

  List<Widget> _worldSection() {
    final w = _world;
    if (w == null) {
      return _loadingProSections
          ? const []
          : _unavailableBlock(tr('Contexte mondial et intrants'), 'world');
    }
    if (w['status'] != 'ok') {
      return [
        _sectionTitle(tr('Contexte mondial et intrants')),
        _note('${w['reason'] ?? tr('Indisponible pour le moment.')}'),
      ];
    }
    final inputs = _asMap(w['inputs']);
    final product = _asMap(w['product']);
    final world = _asMap(product['world']);
    return [
      _sectionTitle(tr('Contexte mondial et intrants')),
      FDCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (world.isNotEmpty)
              _row(
                tr('Prix mondial du produit'),
                '${_txt(world['value'])} ${_txt(world['unit'], '')} (${_pct(world['yoy_pct'])})',
              ),
            if (product['message'] != null) _note('${product['message']}'),
            for (final key in inputs.keys)
              _row(
                key == 'dap'
                    ? tr('Engrais DAP')
                    : (key == 'urea' ? tr('Engrais urée') : tr('Pétrole brut')),
                '${_txt(_asMap(inputs[key])['value'])} '
                '(${_pct(_asMap(inputs[key])['yoy_pct'])})',
              ),
            if (w['note'] != null && w['note'].toString().trim().isNotEmpty)
              _note(_txt(w['note'])),
          ],
        ),
      ),
    ];
  }

  List<Widget> _alertsSection() {
    final a = _alerts;
    final rules = a == null ? <Map<String, dynamic>>[] : _asList(a['rules']);
    return [
      _sectionTitle(tr('Alertes sur prix observés')),
      if (a == null && !_loadingProSections)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: FDSoftNotice(
            message: _retryingBlocks.contains('alerts')
                ? tr('Nouvelle tentative…')
                : tr(
                    'Vos alertes ne peuvent pas être chargées pour le moment.'),
            onRetry: _retryingBlocks.contains('alerts')
                ? null
                : () => _reloadBlock('alerts'),
          ),
        ),
      FDCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _note(
              tr('Ces règles sont évaluées sur les prix observés dans l’historique : seuil, variation, écart à la médiane ou nouvelle donnée. Elles ne surveillent pas le prix prévisionnel.'),
            ),
            if (widget.onOpenSurveillance != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: widget.onOpenSurveillance,
                  icon: const Icon(Icons.notifications_active_outlined),
                  label:
                      Text(tr('Voir toutes mes alertes (onglet Surveillance)')),
                ),
              ),
            if (rules.isEmpty)
              _note(tr('Aucune alerte personnalisée pour le moment.')),
            for (final r in rules) _alertRow(r),
            const Divider(height: 24),
            _alertForm(),
          ],
        ),
      ),
    ];
  }

  Widget _alertRow(Map<String, dynamic> rule) {
    final triggered = rule['triggered'] == true;
    final id = '${rule['rule_id']}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            triggered
                ? Icons.notifications_active_rounded
                : Icons.notifications_none_rounded,
            size: 18,
            color: triggered ? AppColors.warningDark : AppColors.subtle,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${rule['message']}',
              style: const TextStyle(
                  fontSize: AppText.body, color: AppColors.body),
            ),
          ),
          if (triggered && rule['kind'] == 'new_data')
            IconButton(
              tooltip: tr('Marquer comme lu'),
              icon: const Icon(Icons.done_rounded, size: 18),
              onPressed: () {
                _alertAction(() => widget.apiService.ackMarketIntelAlert(id));
              },
            ),
          IconButton(
            tooltip: tr('Supprimer'),
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            onPressed: () async {
              if (!await _confirmDeleteAlert()) return;
              await _alertAction(
                () => widget.apiService.deleteMarketIntelAlert(id),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _alertForm() {
    final isPriceKind = _alertKind == 'threshold' || _alertKind == 'gap';
    final directions = isPriceKind ? ['above', 'below'] : ['up', 'down', 'any'];
    if (_alertKind == 'new_data') {
      _alertDirection = 'any';
    } else if (!directions.contains(_alertDirection)) {
      _alertDirection = directions.first;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('Nouvelle règle sur les prix observés'),
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            DropdownButton<String>(
              value: _alertKind,
              items: [
                DropdownMenuItem(value: 'threshold', child: Text(tr('Seuil'))),
                DropdownMenuItem(
                    value: 'variation', child: Text(tr('Variation %'))),
                DropdownMenuItem(
                    value: 'gap', child: Text(tr('Écart médiane %'))),
                DropdownMenuItem(
                    value: 'new_data', child: Text(tr('Nouveau mois'))),
              ],
              onChanged: (v) => setState(() => _alertKind = v ?? 'threshold'),
            ),
            if (_alertKind != 'new_data')
              DropdownButton<String>(
                value: _alertDirection,
                items: [
                  for (final d in directions)
                    DropdownMenuItem(value: d, child: Text(_directionLabel(d))),
                ],
                onChanged: (v) {
                  setState(() => _alertDirection = v ?? directions.first);
                },
              ),
            if (_alertKind != 'new_data')
              SizedBox(
                width: 130,
                child: TextField(
                  controller: _alertValueCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: isPriceKind && _alertKind == 'threshold'
                        ? 'XAF/kg'
                        : '%',
                  ),
                ),
              ),
            if (_alertKind == 'gap')
              SizedBox(
                width: 180,
                child: TextField(
                  controller: _alertMarketCtrl,
                  decoration: InputDecoration(labelText: tr('Marché')),
                ),
              ),
          ],
        ),
        if (_alertError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _alertError!,
              style: const TextStyle(color: AppColors.dangerDark),
            ),
          ),
        const SizedBox(height: 10),
        FDPrimaryButton(
          label: tr('Créer l’alerte'),
          icon: Icons.add_alert_outlined,
          onPressed: _alertBusy ? null : _createAlert,
        ),
      ],
    );
  }

  String _directionLabel(String direction) {
    switch (direction) {
      case 'above':
        return tr('au-dessus');
      case 'below':
        return tr('en dessous');
      case 'up':
        return tr('hausse');
      case 'down':
        return tr('baisse');
      default:
        return tr('les deux');
    }
  }
}
