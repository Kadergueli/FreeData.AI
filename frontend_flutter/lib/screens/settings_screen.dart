import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../l10n/app_locale.dart';
import '../widgets/language_selector.dart';
import '../services/api_service.dart';
import '../services/session_logout.dart';
import '../widgets/auth_dialog.dart';
import 'account_screen.dart';

class SettingsScreen extends StatefulWidget {
  final ApiService apiService;
  final Future<void> Function()? onConfigureKey;
  final VoidCallback? onSessionChanged;
  final VoidCallback? onPreferencesSaved;

  const SettingsScreen({
    super.key,
    required this.apiService,
    this.onConfigureKey,
    this.onSessionChanged,
    this.onPreferencesSaved,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static List<Map<String, String>> get _domainOptions => [
        {'id': 'auto', 'label': tr('Détection automatique (Tchad)')},
        {
          'id': 'markets_and_prices',
          'label': tr('Marchés et prix des produits (données actives)')
        },
        {'id': 'agriculture', 'label': tr('Agriculture (données actives)')},
        {'id': 'economy', 'label': tr('Économie (en préparation)')},
        {'id': 'health', 'label': tr('Santé (en préparation)')},
        {'id': 'population', 'label': tr('Population (en préparation)')},
        {'id': 'environment', 'label': tr('Environnement (en préparation)')},
        {
          'id': 'infrastructure',
          'label': tr('Infrastructures (en préparation)')
        },
        {'id': 'transport', 'label': tr('Transport (en préparation)')},
      ];

  static const List<String> _agroHubOptions = [
    "N'Djamena",
    'Abeche',
    'Ati',
    'Bol',
    'Bongor',
    'Doba',
    'Koumra',
    'Mao',
    'Mongo',
    'Moundou',
    'Pala',
    'Sarh',
  ];

  String _defaultDomain = 'auto';
  String _defaultAgroHub = "N'Djamena";
  bool _saving = false;
  bool _loggingOut = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final stored = prefs.getString('fd_pref_domain') ?? 'auto';
    final validDomain =
        _domainOptions.any((d) => d['id'] == stored) ? stored : 'auto';
    final storedHub = prefs.getString('fd_pref_agro_hub') ?? "N'Djamena";
    final validHub =
        _agroHubOptions.contains(storedHub) ? storedHub : "N'Djamena";
    setState(() {
      _defaultDomain = validDomain;
      _defaultAgroHub = validHub;
    });
  }

  Future<void> _openAuth({bool register = false}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AuthDialog(
          apiService: widget.apiService, initialRegisterMode: register),
    );
    if (ok == true && mounted) {
      widget.onSessionChanged?.call();
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Connecté : {v1}', {
            'v1': (widget.apiService.authUser?['email'] ?? tr('compte actif'))
                .toString()
          })),
        ),
      );
    }
  }

  Future<void> _logout() async {
    if (_loggingOut) return;
    setState(() => _loggingOut = true);
    try {
      final result = await SessionLogout.perform(apiService: widget.apiService);
      widget.onSessionChanged?.call();
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.cacheCleared
                ? tr('Déconnexion effectuée.')
                : tr(
                    'Déconnexion effectuée. Le cache local n’a pas pu être entièrement effacé.'),
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Déconnexion impossible. Votre session est conservée ; réessayez.'),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('fd_pref_domain', _defaultDomain);
      await prefs.setString('fd_pref_agro_hub', _defaultAgroHub);
      widget.onPreferencesSaved?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Préférences enregistrées.'))),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Impossible d’enregistrer les préférences. Vos modifications ne sont pas confirmées.'),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.apiService.authUser;
    final loggedIn = widget.apiService.isAuthenticated;
    final isPro = widget.apiService.hasPremiumKey;
    final displayName = user?['display_name']?.toString().trim() ?? '';
    final email = user?['email']?.toString().trim() ?? '';

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        title: Text(
          tr('Préférences'),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Langue de l’interface'),
                      style: const TextStyle(
                        fontSize: AppText.heading,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 10),
                    const LanguageSelector(),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr('Compte FreeData.AI'),
                            style: TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                        if (loggedIn)
                          FDBadge(
                            label: isPro
                                ? tr('ABONNEMENT PRO')
                                : tr('PLAN GRATUIT'),
                            color: isPro ? AppColors.greenDark : AppColors.blue,
                            backgroundColor: isPro
                                ? AppColors.greenSoft
                                : AppColors.blueSoft,
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (loggedIn) ...[
                      Text(
                        displayName.isNotEmpty
                            ? '$displayName · $email'
                            : (email.isNotEmpty ? email : tr('Compte actif')),
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isPro
                            ? tr(
                                'Votre espace, vos projets et vos avantages PRO sont synchronisés sur tous vos appareils.')
                            : tr(
                                'Votre espace, vos discussions et vos documents privés sont synchronisés sur tous vos appareils.'),
                        style: const TextStyle(
                          fontSize: AppText.body,
                          color: AppColors.muted,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FDPrimaryButton(
                            label: tr('Gérer mon compte'),
                            icon: Icons.person_outline_rounded,
                            onPressed: () {
                              Navigator.of(context)
                                  .push(
                                MaterialPageRoute(
                                  builder: (_) => AccountScreen(
                                    apiService: widget.apiService,
                                    onConfigureKey: widget.onConfigureKey,
                                    onSessionChanged: () {
                                      widget.onSessionChanged?.call();
                                      if (mounted) setState(() {});
                                    },
                                  ),
                                ),
                              )
                                  .then((_) {
                                if (mounted) setState(() {});
                              });
                            },
                          ),
                          FDSecondaryButton(
                            label: _loggingOut
                                ? tr('Déconnexion…')
                                : 'Se déconnecter',
                            icon: Icons.logout_rounded,
                            onPressed: _loggingOut ? null : _logout,
                          ),
                        ],
                      ),
                    ] else ...[
                      Text(
                        tr('Connectez-vous ou créez un compte gratuit pour synchroniser vos discussions, vos projets, vos documents privés et votre abonnement PRO.'),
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
                            label: 'Se connecter',
                            icon: Icons.login_rounded,
                            onPressed: () => _openAuth(register: false),
                          ),
                          FDSecondaryButton(
                            label: tr('Créer un compte'),
                            icon: Icons.person_add_alt_1_rounded,
                            onPressed: () => _openAuth(register: true),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              FDCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Assistant IA — Préférences d’analyse'),
                      style: TextStyle(
                        fontSize: AppText.heading,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr('Choisissez le domaine prioritaire appliqué à l’ouverture d’une nouvelle discussion sur le Tchad.'),
                      style: TextStyle(
                        fontSize: AppText.body,
                        color: AppColors.muted,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      key: ValueKey(_defaultDomain),
                      initialValue: _defaultDomain,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: tr('Domaine par défaut du chat'),
                        helperText:
                            tr('Recommandé : Détection automatique (Tchad).'),
                      ),
                      items: _domainOptions
                          .map(
                            (d) => DropdownMenuItem<String>(
                              value: d['id'],
                              child: Text(d['label']!),
                            ),
                          )
                          .toList(),
                      onChanged: (v) =>
                          setState(() => _defaultDomain = v ?? 'auto'),
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      key: ValueKey(_defaultAgroHub),
                      initialValue: _defaultAgroHub,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: tr('Pôle agro-climatique favori'),
                        helperText: tr(
                            'Utilisé par défaut pour vos pré-diagnostics et audits agricoles.'),
                      ),
                      items: _agroHubOptions
                          .map(
                            (h) => DropdownMenuItem<String>(
                              value: h,
                              child: Text(h),
                            ),
                          )
                          .toList(),
                      onChanged: (v) =>
                          setState(() => _defaultAgroHub = v ?? "N'Djamena"),
                    ),
                    const SizedBox(height: 16),
                    FDPrimaryButton(
                      label: _saving ? 'Enregistrement…' : 'Enregistrer',
                      icon: Icons.save_outlined,
                      onPressed: _saving ? null : _save,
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
