import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_locale.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../core/utils/open_url.dart';
import '../services/api_service.dart';
import '../widgets/auth_dialog.dart';
import '../core/utils/error_text.dart';

class SubscriptionScreen extends StatefulWidget {
  final ApiService apiService;
  final Future<void> Function()? onConfigureKey;
  final VoidCallback? onSessionChanged;

  const SubscriptionScreen({
    super.key,
    required this.apiService,
    this.onConfigureKey,
    this.onSessionChanged,
  });

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  Map<String, dynamic>? _me;
  List<Map<String, dynamic>> _plans = [];
  Map<String, dynamic>? _paymentMethods;
  List<Map<String, dynamic>> _myRequests = [];
  bool _loading = true;
  bool _refreshing = false;
  bool _submittingPayment = false;
  bool _redeemingKey = false;
  String? _error;
  String? _paymentMethodsError;
  String? _billingError;
  String? _requestsError;

  String _selectedProvider = 'airtel_money';
  final _phoneCtrl = TextEditingController();
  final _txCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  final _activationKeyCtrl = TextEditingController();
  final _activationKeySectionKey = GlobalKey();

  String _lastLoadedKey = '';

  void _scrollToActivationKey() {
    final ctx = _activationKeySectionKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _lastLoadedKey = widget.apiService.activePremiumKey;
    _hydrateFromCache();
    _load(silent: !_loading);
  }

  void _hydrateFromCache() {
    final cachedPlans = widget.apiService.cachedBillingPlans;
    final cachedMethods = widget.apiService.cachedPaymentMethods;
    final cachedMe = widget.apiService.cachedMyBilling;
    final cachedReqs = widget.apiService.cachedMyPaymentRequests;
    if (cachedPlans != null) {
      _plans = ((cachedPlans['plans'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    if (cachedMethods != null) {
      _paymentMethods = cachedMethods;
      final defaultPrice = cachedMethods['premium_price_xaf_month'];
      if (_amountCtrl.text.isEmpty && defaultPrice is num && defaultPrice > 0) {
        _amountCtrl.text = defaultPrice.toInt().toString();
      }
    }
    if (widget.apiService.isAuthenticated ||
        widget.apiService.hasExplicitPremiumKey) {
      if (cachedMe != null) _me = cachedMe;
      if (cachedReqs != null) _myRequests = cachedReqs;
    }
    if (_plans.isNotEmpty || _me != null || _paymentMethods != null) {
      _loading = false;
    }
  }

  @override
  void didUpdateWidget(covariant SubscriptionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_lastLoadedKey != widget.apiService.activePremiumKey) {
      _lastLoadedKey = widget.apiService.activePremiumKey;
      _load(silent: !_loading);
    }
  }

  @override
  void dispose() {
    _phoneCtrl.dispose();
    _txCtrl.dispose();
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    _activationKeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (silent) {
      if (mounted) {
        setState(() {
          _refreshing = true;
          _error = null;
        });
      }
    } else {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    String? paymentMethodsError;
    String? billingError;
    String? requestsError;
    try {
      final canReadPrivate = widget.apiService.isAuthenticated ||
          widget.apiService.hasExplicitPremiumKey;
      final plansFuture = widget.apiService.getBillingPlans();
      final methodsFuture = widget.apiService
          .getPaymentMethods()
          .then<Map<String, dynamic>?>((v) => v)
          .catchError((Object error) {
        paymentMethodsError = errText(error);
        return null;
      });
      final meFuture = canReadPrivate
          ? widget.apiService
              .getMyBilling()
              .then<Map<String, dynamic>?>((v) => v)
              .catchError((Object error) {
              billingError = errText(error);
              return null;
            })
          : Future<Map<String, dynamic>?>.value(null);
      final reqsFuture = canReadPrivate
          ? widget.apiService
              .listMyPaymentRequests()
              .catchError((Object error) {
              requestsError = errText(error);
              return const <Map<String, dynamic>>[];
            })
          : Future<List<Map<String, dynamic>>>.value(
              const <Map<String, dynamic>>[]);

      final results = await Future.wait<Object?>([
        plansFuture,
        methodsFuture,
        meFuture,
        reqsFuture,
      ]);
      final plansRes = results[0] as Map<String, dynamic>;
      final methods = results[1] as Map<String, dynamic>?;
      final me = results[2] as Map<String, dynamic>?;
      final reqs = results[3] as List<Map<String, dynamic>>;
      if (!mounted) return;
      final defaultPrice = methods?['premium_price_xaf_month'];
      if (_amountCtrl.text.isEmpty && defaultPrice is num && defaultPrice > 0) {
        _amountCtrl.text = defaultPrice.toInt().toString();
      }
      setState(() {
        _me = me;
        _plans =
            ((plansRes['plans'] as List?) ?? []).cast<Map<String, dynamic>>();
        _paymentMethods = methods;
        _myRequests = reqs;
        _paymentMethodsError = paymentMethodsError;
        _billingError = billingError;
        _requestsError = requestsError;
        _loading = false;
        _refreshing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (_plans.isEmpty && _me == null) {
          _error = errText(e);
        }
        _loading = false;
        _refreshing = false;
      });
    }
  }

  Future<void> _openAuth({bool register = false}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AuthDialog(
        apiService: widget.apiService,
        initialRegisterMode: register,
      ),
    );
    if (ok == true && mounted) {
      widget.onSessionChanged?.call();
      await _load();
    }
  }

  Future<void> _redeemActivationKey() async {
    if (_redeemingKey) return;
    if (!widget.apiService.isAuthenticated) {
      await _openAuth(register: false);
      return;
    }
    final key = _activationKeyCtrl.text.trim();
    if (key.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr(
              'Saisissez une clé d’activation valide (ex. FDPRO-XXXX-XXXX-XXXX).')),
        ),
      );
      return;
    }
    setState(() => _redeemingKey = true);
    try {
      final res = await widget.apiService.redeemProActivationKey(key);
      if (!mounted) return;
      _activationKeyCtrl.clear();
      widget.onSessionChanged?.call();
      await _load();
      if (!mounted) return;
      final days = res['duration_days'] ?? 30;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr(
              'Abonnement PRO activé sur votre compte pour {v1} jours !',
              {'v1': days})),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errText(e))),
      );
    } finally {
      if (mounted) setState(() => _redeemingKey = false);
    }
  }

  Future<void> _submitPaymentRequest() async {
    if (_submittingPayment) return;
    if (!widget.apiService.isAuthenticated) {
      await _openAuth(register: false);
      return;
    }
    final phone = _phoneCtrl.text.trim();
    final tx = _txCtrl.text.trim();
    if (phone.length < 3 || tx.length < 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr(
              'Renseignez votre numéro/identifiant payeur et la référence de transaction (min. 3 car.).')),
        ),
      );
      return;
    }
    final amount =
        int.tryParse(_amountCtrl.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Saisissez un montant valide supérieur à 0 XAF.')),
        ),
      );
      return;
    }
    setState(() => _submittingPayment = true);
    try {
      await widget.apiService.createPaymentRequest(
        provider: _selectedProvider,
        phoneOrRef: phone,
        transactionRef: tx,
        amountXaf: amount,
        note: _noteCtrl.text.trim(),
      );
      if (!mounted) return;
      _phoneCtrl.clear();
      _txCtrl.clear();
      _noteCtrl.clear();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr(
              'Demande d’activation PRO envoyée. Validation sous 24 h ouvrées.')),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(tr('Envoi impossible : {v1}', {'v1': errText(e)}))),
      );
    } finally {
      if (mounted) setState(() => _submittingPayment = false);
    }
  }

  static String _quotaLabel(String key) {
    switch (key) {
      case 'daily_chat':
        return tr('Messages IA / jour');
      case 'monthly_pdf':
        return tr('Rapports PDF / mois');
      case 'daily_document_ingest':
        return tr('Nouveaux documents indexés / jour');
      case 'daily_rag':
        return tr('Recherches documentaires / jour');
      default:
        return key;
    }
  }

  /// Moyens de paiement réellement proposés par le serveur (jamais une liste figée).
  static String _paymentTitleMethods(List<Map<String, dynamic>> methods) {
    final labels = methods
        .map((m) => m['label']?.toString() ?? '')
        .where((l) => l.isNotEmpty)
        .toList();
    return labels.isEmpty
        ? tr('moyens de paiement indisponibles')
        : labels.join(' / ');
  }

  static String _planLabel(String planId) {
    switch (planId.toLowerCase()) {
      case 'premium':
      case 'pro':
        return tr('FreeData PRO');
      case 'trial':
        return tr('Essai PRO');
      default:
        return tr('Standard (Gratuit)');
    }
  }

  static String _subStatusLabel(String status) {
    switch (status.toLowerCase()) {
      case 'active':
        return tr('Actif');
      case 'trialing':
        return tr('En essai');
      case 'expired':
        return tr('Expiré');
      case 'cancelled':
      case 'canceled':
        return tr('Annulé');
      default:
        return tr('Statut inconnu');
    }
  }

  static String _providerLabel(String provider) {
    switch (provider) {
      case 'airtel_money':
        return 'Airtel Money';
      case 'moov_money':
        return 'Moov Money';
      case 'bank_transfer':
        return tr('Virement / B2B');
      case 'stripe':
        return tr('Carte bancaire (Stripe)');
      default:
        return provider;
    }
  }

  static String _statusLabel(String status) {
    switch (status) {
      case 'approved':
        return tr('Approuvée');
      case 'rejected':
        return tr('Refusée');
      default:
        return tr('En attente');
    }
  }

  Widget _sectionLoadWarning(String message) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: AppColors.orangeSoft,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.orangeBorder),
        ),
        child: Row(
          children: [
            const Icon(Icons.warning_amber_rounded,
                size: 18, color: AppColors.warning),
            const SizedBox(width: 8),
            Expanded(
              child: Text(message,
                  style: const TextStyle(
                      fontSize: AppText.body, color: AppColors.ink)),
            ),
            IconButton(
              tooltip: tr('Réessayer'),
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              onPressed: () => _load(silent: true),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isAuthenticated = widget.apiService.isAuthenticated;
    final hasPartnerKey = widget.apiService.hasExplicitPremiumKey;
    final hasAccessContext = isAuthenticated || hasPartnerKey;
    final sub =
        _me?['subscription'] is Map ? _me!['subscription'] as Map : const {};
    final quotas = _me?['quotas'] is Map ? _me!['quotas'] as Map : const {};
    final effectivePlanId = sub['effective_plan_id']?.toString() ??
        (hasPartnerKey ? 'premium' : 'free');
    final isPro = effectivePlanId == 'premium' ||
        effectivePlanId == 'trial' ||
        widget.apiService.hasPremiumKey;
    final subStatus = _subStatusLabel(sub['status']?.toString() ?? 'active');

    final methods = ((_paymentMethods?['methods'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
    Map<String, dynamic>? findMethod(String provider) {
      for (final m in methods) {
        if (m['provider'] == provider) return m;
      }
      return null;
    }

    final stripeMethod = findMethod('stripe');
    final selectedMeta = findMethod(_selectedProvider);
    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: canPop
          ? AppBar(
              title: Text(tr('Abonnement & Quotas'),
                  style: const TextStyle(fontWeight: FontWeight.w700)))
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: FDCard(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.cloud_off_rounded,
                                size: 32, color: AppColors.danger),
                            const SizedBox(height: 10),
                            Text(
                              _error!.contains('TimeoutException')
                                  ? tr(
                                      'Le service met un peu plus de temps que prévu. Réessayez dans un instant.')
                                  : _error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: AppText.bodyLarge,
                                  color: AppColors.ink),
                            ),
                            const SizedBox(height: 14),
                            FDPrimaryButton(
                              label: tr('Réessayer'),
                              icon: Icons.refresh_rounded,
                              onPressed: _load,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                )
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        if (_refreshing)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 10),
                            child: LinearProgressIndicator(minHeight: 2),
                          ),
                        if (_billingError != null)
                          _sectionLoadWarning(tr(
                              'Impossible de charger votre abonnement et vos quotas : {v1}',
                              {'v1': _billingError})),
                        if (!hasAccessContext) ...[
                          FDCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tr('Passez à FreeData.AI PRO'),
                                  style: TextStyle(
                                    fontSize: AppText.title,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.ink,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  tr('Connectez-vous ou créez un compte gratuit pour suivre vos quotas en temps réel, activer l’offre PRO et retrouver votre abonnement sur tous vos appareils.'),
                                  style: TextStyle(
                                    fontSize: AppText.body,
                                    color: AppColors.muted,
                                    height: 1.45,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  children: [
                                    FDPrimaryButton(
                                      label: tr('Se connecter'),
                                      icon: Icons.login_rounded,
                                      onPressed: () =>
                                          _openAuth(register: false),
                                    ),
                                    FDSecondaryButton(
                                      label: tr('Créer un compte'),
                                      icon: Icons.person_add_alt_1_rounded,
                                      onPressed: () =>
                                          _openAuth(register: true),
                                    ),
                                    FDSecondaryButton(
                                      label: widget.onConfigureKey != null
                                          ? tr('J’ai une clé partenaire')
                                          : tr('Activer une clé PRO'),
                                      icon: Icons.vpn_key_outlined,
                                      onPressed: widget.onConfigureKey != null
                                          ? () async {
                                              await widget.onConfigureKey!();
                                              if (mounted) {
                                                _lastLoadedKey = widget
                                                    .apiService
                                                    .activePremiumKey;
                                                await _load();
                                              }
                                            }
                                          : _scrollToActivationKey,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ] else ...[
                          FDCard(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            _planLabel(effectivePlanId),
                                            style: const TextStyle(
                                              fontSize: AppText.title,
                                              fontWeight: FontWeight.w800,
                                              color: AppColors.ink,
                                            ),
                                          ),
                                          FDBadge(
                                            label: subStatus.toUpperCase(),
                                            color: isPro
                                                ? AppColors.greenDark
                                                : AppColors.blue,
                                            backgroundColor: isPro
                                                ? AppColors.greenSoft
                                                : AppColors.blueSoft,
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        sub['current_period_end'] != null
                                            ? tr('Échéance : {v1}', {
                                                'v1': sub['current_period_end']
                                              })
                                            : (isPro
                                                ? tr(
                                                    'Accès complet aux rapports PDF, études avancées et gestion de projets.')
                                                : tr(
                                                    'Activez PRO par Mobile Money (Tchad), virement bancaire ou clé partenaire.')),
                                        style: const TextStyle(
                                          fontSize: AppText.body,
                                          color: AppColors.muted,
                                          height: 1.4,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                FDSecondaryButton(
                                  label: widget.onConfigureKey != null
                                      ? tr('Clé partenaire')
                                      : tr('Activer une clé PRO'),
                                  icon: Icons.vpn_key_outlined,
                                  onPressed: widget.onConfigureKey != null
                                      ? () async {
                                          await widget.onConfigureKey!();
                                          if (mounted) {
                                            _lastLoadedKey = widget
                                                .apiService.activePremiumKey;
                                            await _load();
                                          }
                                        }
                                      : _scrollToActivationKey,
                                ),
                              ],
                            ),
                          ),
                          if (quotas.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Text(
                              tr('Utilisation & quotas restants'),
                              style: TextStyle(
                                fontSize: AppText.heading,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                              ),
                            ),
                            const SizedBox(height: 8),
                            ...quotas.entries
                                .where((e) => e.value is Map)
                                .map((e) {
                              final q = e.value as Map;
                              final used = (q['used'] as num?)?.toInt() ?? 0;
                              final limit = (q['limit'] as num?)?.toInt() ?? 0;
                              final pct = limit > 0
                                  ? (used / limit).clamp(0.0, 1.0)
                                  : 0.0;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: FDCard(
                                  padding: const EdgeInsets.all(14),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                            child: Text(
                                              _quotaLabel(e.key.toString()),
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.ink,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            '$used / $limit',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.blue,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(99),
                                        child: LinearProgressIndicator(
                                          value: pct,
                                          minHeight: 7,
                                          backgroundColor: AppColors.canvasSoft,
                                          color: pct > 0.85
                                              ? AppColors.warning
                                              : AppColors.blue,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }),
                          ],
                        ],
                        const SizedBox(height: 16),
                        Text(
                          tr('Nos offres'),
                          style: TextStyle(
                            fontSize: AppText.heading,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 8),
                        ..._plans.map((p) {
                          final pid = p['plan_id']?.toString() ?? '';
                          final isCurrent =
                              hasAccessContext && pid == effectivePlanId;
                          final price = p['price_xaf_month'];
                          final priceText = (price is num && price > 0)
                              ? tr('{v1} XAF / mois', {'v1': formatXaf(price)})
                              : (pid == 'free'
                                  ? tr('Gratuit')
                                  : tr('Sur devis'));
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: FDCard(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${p['label'] ?? _planLabel(pid)} — $priceText',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.ink,
                                          ),
                                        ),
                                      ),
                                      if (isCurrent)
                                        FDBadge(
                                          label: tr('OFFRE ACTUELLE'),
                                          color: AppColors.greenDark,
                                          backgroundColor: AppColors.greenSoft,
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    tr(
                                        'Messages IA/jour : {v1} · PDF/mois : {v2} · Recherches documentaires/jour : {v3} · Nouveaux documents/jour : {v4} · Projets max : {v5}',
                                        {
                                          'v1': p['daily_chat_limit'],
                                          'v2': p['monthly_pdf_limit'],
                                          'v3': p['daily_rag_limit'],
                                          'v4':
                                              p['daily_document_ingest_limit'],
                                          'v5': p['max_projects']
                                        }),
                                    style: const TextStyle(
                                      fontSize: AppText.body,
                                      color: AppColors.muted,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                        const SizedBox(height: 14),
                        Text(
                          isPro
                              ? tr(
                                  'Renouveler ou prolonger votre abonnement PRO')
                              : tr('Activer PRO — {v1}', {
                                  'v1': _paymentTitleMethods(methods),
                                }),
                          style: const TextStyle(
                            fontSize: AppText.heading,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 8),
                        FDCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_paymentMethodsError != null)
                                _sectionLoadWarning(tr(
                                    'Les moyens de paiement sont indisponibles : {v1}',
                                    {'v1': _paymentMethodsError})),
                              if (_paymentMethods?['premium_price_xaf_month']
                                  is num) ...[
                                Text(
                                  tr('Tarif mensuel PRO : {v1} XAF / mois', {
                                    'v1': formatXaf(_paymentMethods![
                                        'premium_price_xaf_month'] as num)
                                  }),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.blue,
                                  ),
                                ),
                                const SizedBox(height: 10),
                              ],
                              if (!isAuthenticated) ...[
                                Text(
                                  tr('Connectez-vous à votre compte FreeData.AI pour soumettre votre preuve de paiement (Airtel Money, Moov Money ou virement) et activer votre abonnement en toute sécurité.'),
                                  style: TextStyle(
                                    fontSize: AppText.body,
                                    color: AppColors.muted,
                                    height: 1.45,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                FDPrimaryButton(
                                  label: tr('Se connecter pour activer PRO'),
                                  icon: Icons.login_rounded,
                                  onPressed: () => _openAuth(register: false),
                                ),
                              ] else ...[
                                Builder(
                                  builder: (_) {
                                    final selectableMethods = methods
                                        .where((m) =>
                                            m['provider'] != null &&
                                            m['provider'].toString() !=
                                                'stripe' &&
                                            m['provider'].toString() !=
                                                'stripe_card')
                                        .toList();
                                    final dropdownItems = selectableMethods
                                            .isNotEmpty
                                        ? selectableMethods.map((m) {
                                            final p = m['provider'].toString();
                                            final label =
                                                m['label']?.toString().trim();
                                            return DropdownMenuItem<String>(
                                              value: p,
                                              child: Text((label != null &&
                                                      label.isNotEmpty)
                                                  ? label
                                                  : _providerLabel(p)),
                                            );
                                          }).toList()
                                        : [
                                            DropdownMenuItem<String>(
                                              value: 'airtel_money',
                                              child: Text(
                                                  tr('Airtel Money (Tchad)')),
                                            ),
                                            DropdownMenuItem<String>(
                                              value: 'moov_money',
                                              child: Text(
                                                  tr('Moov Money (Tchad)')),
                                            ),
                                            DropdownMenuItem<String>(
                                              value: 'bank_transfer',
                                              child: Text(tr(
                                                  'Virement bancaire / Facture B2B')),
                                            ),
                                          ];
                                    final currentProvider = dropdownItems.any(
                                            (it) =>
                                                it.value == _selectedProvider)
                                        ? _selectedProvider
                                        : dropdownItems.first.value!;
                                    return DropdownButtonFormField<String>(
                                      key: ValueKey(currentProvider),
                                      initialValue: currentProvider,
                                      isExpanded: true,
                                      decoration: InputDecoration(
                                        labelText: tr('Moyen de paiement'),
                                      ),
                                      items: dropdownItems,
                                      onChanged: (v) => setState(() =>
                                          _selectedProvider =
                                              v ?? currentProvider),
                                    );
                                  },
                                ),
                                if (selectedMeta?['instructions'] != null) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    selectedMeta!['instructions'].toString(),
                                    style: const TextStyle(
                                      fontSize: AppText.body,
                                      color: AppColors.muted,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _phoneCtrl,
                                  decoration: InputDecoration(
                                    labelText:
                                        tr('Numéro payeur ou référence compte'),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _txCtrl,
                                  decoration: InputDecoration(
                                    labelText: tr(
                                        'Référence de transaction (SMS / reçu)'),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _amountCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                    labelText: tr('Montant envoyé (XAF)'),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _noteCtrl,
                                  decoration: InputDecoration(
                                    labelText:
                                        tr('Note / Organisation (optionnel)'),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  children: [
                                    FDPrimaryButton(
                                      label: _submittingPayment
                                          ? tr('Envoi en cours…')
                                          : tr(
                                              'Soumettre la preuve de paiement'),
                                      icon: Icons.payments_outlined,
                                      onPressed: _submittingPayment
                                          ? null
                                          : _submitPaymentRequest,
                                    ),
                                    if (stripeMethod?['checkout_url'] != null)
                                      FDSecondaryButton(
                                        label: tr('Payer par carte (Stripe)'),
                                        icon: Icons.credit_card_rounded,
                                        onPressed: () {
                                          final url =
                                              stripeMethod!['checkout_url']
                                                  .toString();
                                          if (!openExternalUrl(url)) {
                                            Clipboard.setData(
                                              ClipboardData(text: url),
                                            );
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(tr(
                                                    'Lien de paiement carte copié.')),
                                              ),
                                            );
                                          }
                                        },
                                      ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (_requestsError != null ||
                            _myRequests.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Text(
                            tr('Mes demandes d’activation'),
                            style: TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (_requestsError != null)
                            _sectionLoadWarning(tr(
                                'Impossible de charger vos demandes : {v1}',
                                {'v1': _requestsError})),
                          ..._myRequests.map((r) {
                            final st = r['status']?.toString() ?? 'pending';
                            final color = st == 'approved'
                                ? AppColors.greenDark
                                : (st == 'rejected'
                                    ? AppColors.danger
                                    : AppColors.warning);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: FDCard(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                child: ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    tr('{v1} · Réf. {v2}', {
                                      'v1': _providerLabel(
                                          r['provider']?.toString() ?? ''),
                                      'v2': r['transaction_ref']
                                    }),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.ink,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${formatXaf((r['amount_xaf'] as num?) ?? 0)} XAF · ${r['created_at'] ?? ''}',
                                    style: const TextStyle(
                                      fontSize: AppText.caption,
                                      color: AppColors.muted,
                                    ),
                                  ),
                                  trailing: Text(
                                    _statusLabel(st),
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: color,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                        ],
                        const SizedBox(height: 16),
                        Container(
                          key: _activationKeySectionKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tr('Vous avez une clé d’activation PRO ?'),
                                style: const TextStyle(
                                  fontSize: AppText.heading,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink,
                                ),
                              ),
                              const SizedBox(height: 8),
                              FDCard(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      tr('Si vous avez reçu une clé d’activation unique (ex. FDPRO-XXXX-XXXX-XXXX), liez-la à votre compte personnel.'),
                                      style: const TextStyle(
                                        fontSize: AppText.body,
                                        color: AppColors.muted,
                                        height: 1.4,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    if (!isAuthenticated)
                                      FDSecondaryButton(
                                        label: tr(
                                            'Se connecter pour activer une clé'),
                                        icon: Icons.login_rounded,
                                        onPressed: () =>
                                            _openAuth(register: false),
                                      )
                                    else ...[
                                      TextField(
                                        controller: _activationKeyCtrl,
                                        textCapitalization:
                                            TextCapitalization.characters,
                                        decoration: InputDecoration(
                                          labelText: tr('Clé d’activation PRO'),
                                          hintText: 'FDPRO-XXXX-XXXX-XXXX',
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      FDPrimaryButton(
                                        label: _redeemingKey
                                            ? tr('Activation…')
                                            : tr('Activer la clé PRO'),
                                        icon: Icons.verified_outlined,
                                        onPressed: _redeemingKey
                                            ? null
                                            : _redeemActivationKey,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
    );
  }
}
