import 'dart:typed_data';
import 'dart:convert';
import '../l10n/app_locale.dart';

import 'package:flutter/material.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/pdf_download.dart';
import '../services/api_service.dart';
import '../services/auth_token_storage.dart';
import '../services/conversation_storage.dart';
import '../services/session_logout.dart';
import '../widgets/auth_dialog.dart';
import 'subscription_screen.dart';
import '../core/utils/error_text.dart';

class _AccountLoadError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _AccountLoadError({
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: AppColors.danger,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: AppText.body,
                color: AppColors.danger,
              ),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            child: Text(tr('Réessayer')),
          ),
        ],
      ),
    );
  }
}

class AccountScreen extends StatefulWidget {
  final ApiService apiService;
  final Future<void> Function()? onConfigureKey;
  final VoidCallback? onSessionChanged;

  const AccountScreen({
    super.key,
    required this.apiService,
    this.onConfigureKey,
    this.onSessionChanged,
  });

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  Map<String, dynamic>? _billing;
  Map<String, dynamic>? _agroProfile;
  List<Map<String, dynamic>> _myDocs = const [];
  bool _loadingBilling = false;
  String? _billingError;
  String? _documentsError;
  String? _agroProfileError;
  bool _savingProfile = false;
  bool _savingAgroProfile = false;
  bool _changingPass = false;
  bool _syncing = false;
  bool _loggingOut = false;

  @override
  void initState() {
    super.initState();
    if (widget.apiService.isAuthenticated) {
      _billing = widget.apiService.cachedMyBilling;
      final cachedDocs = widget.apiService.cachedUserDocuments();
      if (cachedDocs != null) _myDocs = cachedDocs;
      final cachedAgro = widget.apiService.cachedMyAgroProfile;
      if (cachedAgro != null) _agroProfile = cachedAgro;
      _loadingBilling =
          _billing == null && _myDocs.isEmpty && _agroProfile == null;
    }
    _loadBilling();
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _loadBilling() async {
    if (!widget.apiService.isAuthenticated) return;
    if (mounted) {
      setState(() {
        _loadingBilling = true;
        _billingError = null;
        _documentsError = null;
        _agroProfileError = null;
      });
    }

    String? billingError;
    String? documentsError;
    String? agroProfileError;
    final results = await Future.wait<Object?>([
      widget.apiService.getMyBilling().then<Map<String, dynamic>?>(
        (value) => value,
        onError: (Object error) {
          billingError = errText(error);
          return null;
        },
      ),
      widget.apiService.listUserDocuments().then<List<Map<String, dynamic>>>(
        (value) => value,
        onError: (Object error) {
          documentsError = errText(error);
          return const <Map<String, dynamic>>[];
        },
      ),
      widget.apiService.getMyAgroProfile().then<Map<String, dynamic>?>(
        (value) => value,
        onError: (Object error) {
          agroProfileError = errText(error);
          return null;
        },
      ),
      if (widget.apiService.authUser == null)
        widget.apiService
            .getAuthMe(refreshEntitlements: false)
            .then<Object?>((v) => v, onError: (_) => null),
    ]);

    if (!mounted) return;
    setState(() {
      if (billingError == null) {
        _billing = results[0] as Map<String, dynamic>?;
      }
      if (documentsError == null) {
        _myDocs = results[1] as List<Map<String, dynamic>>;
      }
      if (agroProfileError == null) {
        _agroProfile = results[2] as Map<String, dynamic>?;
      }
      _billingError = billingError;
      _documentsError = documentsError;
      _agroProfileError = agroProfileError;
      _loadingBilling = false;
    });
  }

  Future<void> _deleteDoc(String docId, String filename) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Supprimer ce document ?')),
        content: Text(
          tr('Le document « {v1} » et ses segments d’indexation seront définitivement supprimés de votre compte.',
              {'v1': filename}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Annuler')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Supprimer')),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      await widget.apiService.deleteUserDocument(docId);
      if (!mounted) return;
      setState(() {
        _myDocs = _myDocs.where((d) => d['doc_id'] != docId).toList();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                tr('Document privé « {v1} » supprimé.', {'v1': filename}))),
      );
    } catch (e) {
      if (!mounted) return;
      final userError = tr('Suppression impossible : {v1}', {'v1': errText(e)});
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(userError)));
    }
  }

  Future<void> _openAuth({bool register = false}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AuthDialog(
          apiService: widget.apiService, initialRegisterMode: register),
    );
    if (ok == true && mounted) {
      widget.onSessionChanged?.call();
      await _loadBilling();
      if (mounted) setState(() {});
    }
  }

  Future<void> _openEditNameDialog() async {
    if (_savingProfile) return;
    final currentName =
        widget.apiService.authUser?['display_name']?.toString() ?? '';
    final ctrl = TextEditingController(text: currentName);
    String? errorText;
    try {
      final route = DialogRoute<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(tr('Modifier le nom')),
            content: SizedBox(
              width: 380,
              child: TextField(
                controller: ctrl,
                autofocus: true,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: tr('Nom ou organisation affichée'),
                  errorText: errorText,
                ),
                onSubmitted: (_) {
                  final v = ctrl.text.trim();
                  if (v.length < 2) {
                    setDialogState(
                        () => errorText = tr('Minimum 2 caractères.'));
                    return;
                  }
                  Navigator.pop(ctx, v);
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(tr('Annuler')),
              ),
              ElevatedButton(
                onPressed: () {
                  final v = ctrl.text.trim();
                  if (v.length < 2) {
                    setDialogState(
                        () => errorText = tr('Minimum 2 caractères.'));
                    return;
                  }
                  Navigator.pop(ctx, v);
                },
                child: Text(tr('Enregistrer')),
              ),
            ],
          ),
        ),
      );
      final newName = await Navigator.of(context).push<String>(route);
      await route.completed;
      if (newName == null || !mounted) return;
      setState(() => _savingProfile = true);
      try {
        await widget.apiService.updateProfile(displayName: newName);
        widget.onSessionChanged?.call();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Nom mis à jour.'))),
        );
        setState(() {});
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr('Erreur : {v1}', {'v1': errText(e)}))));
      } finally {
        if (mounted) setState(() => _savingProfile = false);
      }
    } finally {
      ctrl.dispose();
    }
  }

  Future<void> _openChangePasswordDialog() async {
    if (_changingPass) return;
    final curCtrl = TextEditingController();
    final nextCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    var obscureCur = true;
    var obscureNext = true;
    var obscureConfirm = true;
    String? errorText;
    try {
      final route = DialogRoute<Map<String, String>>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(tr('Changer le mot de passe')),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: curCtrl,
                    obscureText: obscureCur,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: tr('Mot de passe actuel'),
                      suffixIcon: IconButton(
                        tooltip: tr('Afficher / masquer'),
                        icon: Icon(obscureCur
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined),
                        onPressed: () =>
                            setDialogState(() => obscureCur = !obscureCur),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nextCtrl,
                    obscureText: obscureNext,
                    decoration: InputDecoration(
                      labelText: tr('Nouveau mot de passe'),
                      helperText: tr('Minimum 8 caractères'),
                      suffixIcon: IconButton(
                        tooltip: tr('Afficher / masquer'),
                        icon: Icon(obscureNext
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined),
                        onPressed: () =>
                            setDialogState(() => obscureNext = !obscureNext),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: confirmCtrl,
                    obscureText: obscureConfirm,
                    decoration: InputDecoration(
                      labelText: tr('Confirmer le nouveau mot de passe'),
                      errorText: errorText,
                      suffixIcon: IconButton(
                        tooltip: tr('Afficher / masquer'),
                        icon: Icon(obscureConfirm
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined),
                        onPressed: () => setDialogState(
                            () => obscureConfirm = !obscureConfirm),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(tr('Annuler')),
              ),
              ElevatedButton(
                onPressed: () {
                  final cur = curCtrl.text;
                  final next = nextCtrl.text;
                  final conf = confirmCtrl.text;
                  if (cur.isEmpty || next.length < 8) {
                    setDialogState(() => errorText = tr(
                        'Mot de passe actuel requis et 8 caractères minimum.'));
                    return;
                  }
                  if (next != conf) {
                    setDialogState(() => errorText =
                        tr('Les nouveaux mots de passe diffèrent.'));
                    return;
                  }
                  Navigator.pop(ctx, {'cur': cur, 'next': next});
                },
                child: Text(tr('Mettre à jour')),
              ),
            ],
          ),
        ),
      );
      final result =
          await Navigator.of(context).push<Map<String, String>>(route);
      await route.completed;
      if (result == null || !mounted) return;
      setState(() => _changingPass = true);
      try {
        await widget.apiService.changePassword(
          currentPassword: result['cur']!,
          newPassword: result['next']!,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Mot de passe modifié avec succès.'))),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errText(e))));
      } finally {
        if (mounted) setState(() => _changingPass = false);
      }
    } finally {
      curCtrl.dispose();
      nextCtrl.dispose();
      confirmCtrl.dispose();
    }
  }

  Future<void> _syncNow() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final list = await LocalConversationStorage.instance
          .syncWithCloud(widget.apiService);
      widget.onSessionChanged?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(tr('Synchronisation terminée ({v1} conversation(s)).',
                {'v1': list.length}))),
      );
    } catch (e) {
      if (!mounted) return;
      final userError = tr('Synchro impossible : {v1}', {'v1': errText(e)});
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(userError)));
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _exportData() async {
    try {
      final data = await widget.apiService.exportMyPrivacyData();
      final jsonStr = const JsonEncoder.withIndent('  ').convert(data);
      triggerFileDownload(
        Uint8List.fromList(utf8.encode(jsonStr)),
        'freedata_rgpd_export.json',
        'application/json',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                tr('Export RGPD téléchargé (freedata_rgpd_export.json).'))),
      );
    } catch (e) {
      if (!mounted) return;
      final userError = tr('Export impossible : {v1}', {'v1': errText(e)});
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(userError)));
    }
  }

  Future<void> _logout() async {
    if (_loggingOut) return;
    setState(() => _loggingOut = true);
    try {
      final result = await SessionLogout.perform(apiService: widget.apiService);
      widget.onSessionChanged?.call();
      if (!mounted) return;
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
      Navigator.of(context).pop();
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

  Future<void> _confirmDeleteAccount() async {
    final passCtrl = TextEditingController();
    String? deleteErr;
    try {
      final route = DialogRoute<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(tr('Supprimer définitivement mon compte ?')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Cette action supprime définitivement votre compte, vos projets et vos conversations cloud.'),
                  style:
                      TextStyle(fontSize: AppText.body, color: AppColors.muted),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: passCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: tr('Confirmez votre mot de passe'),
                    errorText: deleteErr,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(tr('Annuler'))),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.danger,
                    foregroundColor: Colors.white),
                onPressed: () {
                  if (passCtrl.text.isEmpty) {
                    setDlg(
                        () => deleteErr = tr('Saisissez votre mot de passe.'));
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: Text(tr('Supprimer')),
              ),
            ],
          ),
        ),
      );
      final ok = await Navigator.of(context).push<bool>(route);
      await route.completed;
      if (ok != true || passCtrl.text.isEmpty) return;
      final conversationStorage = LocalConversationStorage.instance;
      final accountCacheKey = conversationStorage.activeStorageKey;
      await widget.apiService.deleteAccount(password: passCtrl.text);
      await conversationStorage.clearStorageKey(accountCacheKey);
      await AuthTokenStorage.delete();
      widget.onSessionChanged?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('Compte supprimé.'))));
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      final userError = errText(e);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(userError)));
    } finally {
      passCtrl.dispose();
    }
  }

  static String _initials(String name, String email) {
    final src = name.trim().isNotEmpty ? name.trim() : email.trim();
    if (src.isEmpty) return 'FD';
    final parts =
        src.split(RegExp(r'[\s@._-]+')).where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return src.substring(0, src.length >= 2 ? 2 : 1).toUpperCase();
  }

  Widget _buildAgroOfficialProfileCard() {
    final prof = _agroProfile;
    final status = prof?['status']?.toString() ?? 'unsubmitted';
    final isApproved = status == 'approved';
    final isPending = status == 'pending';
    final isRejected = status == 'rejected';
    final badgeLabel = isApproved
        ? tr('PROFIL VÉRIFIÉ')
        : (isPending
            ? tr('EN ATTENTE DE VALIDATION')
            : (isRejected ? tr('REFUSÉ') : tr('OPTIONNEL')));
    final badgeColor = isApproved
        ? AppColors.greenDark
        : (isRejected ? AppColors.danger : AppColors.blue);
    final badgeBg = isApproved
        ? AppColors.greenSoft
        : (isRejected ? AppColors.dangerTint : AppColors.blueSoft);

    return FDCard(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        initiallyExpanded: prof != null || isRejected,
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        title: Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              tr('Profil officiel Agronome / Cabinet (PDF)'),
              style: TextStyle(
                fontSize: AppText.heading,
                fontWeight: FontWeight.w700,
                color: AppColors.ink,
              ),
            ),
            FDBadge(
              label: badgeLabel,
              color: badgeColor,
              backgroundColor: badgeBg,
            ),
          ],
        ),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 4),
              Text(
                tr('Réservé aux agronomes et cabinets : une fois vérifiées, vos informations officielles apparaissent sur vos rapports PDF.'),
                style:
                    TextStyle(fontSize: AppText.body, color: AppColors.muted),
              ),
              if (prof != null) ...[
                const SizedBox(height: 10),
                Text(
                  tr('{v1} · Agrément : {v2}',
                      {'v1': prof['firm_name'], 'v2': prof['license_number']}),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
                if ((prof['address']?.toString() ?? '').isNotEmpty ||
                    (prof['contact']?.toString() ?? '').isNotEmpty)
                  Text(
                    '${prof['address'] ?? ''}${(prof['address']?.toString().isNotEmpty ?? false) && (prof['contact']?.toString().isNotEmpty ?? false) ? ' · ' : ''}${prof['contact'] ?? ''}',
                    style: const TextStyle(
                        fontSize: AppText.body, color: AppColors.muted),
                  ),
                if (isRejected &&
                    (prof['admin_note']?.toString().isNotEmpty ?? false))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      tr('Motif : {v1}', {'v1': prof['admin_note']}),
                      style: const TextStyle(
                        fontSize: AppText.body,
                        color: AppColors.danger,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
              const SizedBox(height: 12),
              FDSecondaryButton(
                label: _savingAgroProfile
                    ? tr('Envoi…')
                    : (prof == null
                        ? tr('Renseigner mon profil officiel')
                        : tr('Mettre à jour mes informations officielles')),
                icon: Icons.verified_user_outlined,
                onPressed:
                    _savingAgroProfile ? null : _openSubmitAgroProfileDialog,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openSubmitAgroProfileDialog() async {
    final firmCtrl = TextEditingController(
        text: _agroProfile?['firm_name']?.toString() ?? '');
    final licCtrl = TextEditingController(
        text: _agroProfile?['license_number']?.toString() ?? '');
    final addrCtrl =
        TextEditingController(text: _agroProfile?['address']?.toString() ?? '');
    final contactCtrl =
        TextEditingController(text: _agroProfile?['contact']?.toString() ?? '');
    String? err;

    try {
      final route = DialogRoute<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: Text(tr('Informations officielles Agronome / Cabinet')),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: firmCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Raison sociale / Nom officiel *'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: licCtrl,
                      decoration: InputDecoration(
                        labelText: tr('N° d’agrément / Ordre / RCCM *'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: addrCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Adresse officielle / Ville'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: contactCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Téléphone & Email professionnel'),
                      ),
                    ),
                    if (err != null) ...[
                      const SizedBox(height: 8),
                      Text(err!,
                          style: const TextStyle(color: AppColors.danger)),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('Annuler')),
              ),
              ElevatedButton(
                onPressed: () {
                  if (firmCtrl.text.trim().length < 2 ||
                      licCtrl.text.trim().length < 2) {
                    setDlg(() => err = tr(
                        'Nom officiel et numéro d’agrément requis (min. 2 caractères).'));
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: Text(tr('Soumettre pour validation')),
              ),
            ],
          ),
        ),
      );
      final submitted = await Navigator.of(context).push<bool>(route);
      await route.completed;
      if (submitted != true || !mounted) return;
      setState(() => _savingAgroProfile = true);
      try {
        final updated = await widget.apiService.submitMyAgroProfile(
          firmName: firmCtrl.text,
          licenseNumber: licCtrl.text,
          address: addrCtrl.text,
          contact: contactCtrl.text,
        );
        if (!mounted) return;
        setState(() => _agroProfile = updated);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('Profil officiel envoyé pour validation.')),
          ),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errText(e))));
      } finally {
        if (mounted) setState(() => _savingAgroProfile = false);
      }
    } finally {
      firmCtrl.dispose();
      licCtrl.dispose();
      addrCtrl.dispose();
      contactCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = widget.apiService.isAuthenticated;
    final user = widget.apiService.authUser;
    final name = user?['display_name']?.toString() ?? '';
    final email = user?['email']?.toString() ?? '';
    final sub = _billing?['subscription'] is Map
        ? _billing!['subscription'] as Map
        : const {};
    final planId = sub['effective_plan_id']?.toString() ??
        (widget.apiService.hasPremiumKey ? 'premium' : 'free');
    final isPro = planId == 'premium' ||
        planId == 'trial' ||
        widget.apiService.hasPremiumKey;

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
          title: Text(tr('Mon compte'),
              style: const TextStyle(fontWeight: FontWeight.w700))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (!loggedIn) ...[
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Connectez-vous à votre espace FreeData.AI'),
                        style: TextStyle(
                            fontSize: AppText.title,
                            fontWeight: FontWeight.w800,
                            color: AppColors.ink),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        tr('Créez un compte gratuit pour discuter avec l’assistant IA, synchroniser vos conversations entre mobile et ordinateur, et gérer votre abonnement PRO.'),
                        style: TextStyle(
                            fontSize: AppText.bodyLarge,
                            color: AppColors.muted,
                            height: 1.45),
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FDPrimaryButton(
                            label: tr('Se connecter'),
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
                  ),
                ),
              ] else ...[
                // Carte identité & plan (responsive 375px+ sans débordement)
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 26,
                            backgroundColor: AppColors.blue,
                            child: Text(
                              _initials(name, email),
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: AppText.title),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name.isNotEmpty ? name : email,
                                  style: const TextStyle(
                                      fontSize: AppText.title,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.ink),
                                ),
                                if (name.isNotEmpty)
                                  Text(email,
                                      style: const TextStyle(
                                          fontSize: AppText.body,
                                          color: AppColors.muted)),
                                const SizedBox(height: 6),
                                FDBadge(
                                  label: isPro
                                      ? tr('OFFRE PRO')
                                      : tr('PLAN STANDARD'),
                                  color: isPro
                                      ? AppColors.greenDark
                                      : AppColors.blue,
                                  backgroundColor: isPro
                                      ? AppColors.greenSoft
                                      : AppColors.blueSoft,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_billing?['usage'] is Map) ...[
                        Builder(builder: (_) {
                          final usage = _billing!['usage'] as Map;
                          final chatUsed = usage['daily_chat_used'] ?? 0;
                          final chatLimit =
                              usage['daily_chat_limit'] ?? (isPro ? 500 : 30);
                          return Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FDBadge(
                                label: tr('Messages IA : {v1} / {v2}',
                                    {'v1': chatUsed, 'v2': chatLimit}),
                                color: AppColors.ink,
                                backgroundColor: AppColors.canvas,
                              ),
                              FDBadge(
                                label: tr('Documents privés : {v1}',
                                    {'v1': _myDocs.length}),
                                color: AppColors.blue,
                                backgroundColor: AppColors.blueSoft,
                              ),
                            ],
                          );
                        }),
                        const SizedBox(height: 12),
                      ],
                      FDSecondaryButton(
                        label: isPro
                            ? tr('Gérer mon abonnement & quotas')
                            : tr('Passer à PRO'),
                        icon: Icons.workspace_premium_outlined,
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => SubscriptionScreen(
                              apiService: widget.apiService,
                              onSessionChanged: widget.onSessionChanged,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                if (_agroProfileError != null)
                  _AccountLoadError(
                    message: tr('Profil agronome indisponible : {v1}',
                        {'v1': _agroProfileError}),
                    onRetry: _loadBilling,
                  ),
                _buildAgroOfficialProfileCard(),
                const SizedBox(height: 14),
                // Informations personnelles (lecture seule + modal sur action, style Google / ChatGPT)
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Informations personnelles'),
                          style: TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink)),
                      const SizedBox(height: 8),
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          tr('Nom affiché'),
                          style: TextStyle(
                              fontSize: AppText.body, color: AppColors.muted),
                        ),
                        subtitle: Text(
                          name.isNotEmpty ? name : tr('Non renseigné'),
                          style: const TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w600,
                              color: AppColors.ink),
                        ),
                        trailing: TextButton(
                          key: const ValueKey('edit-name-btn'),
                          onPressed:
                              _savingProfile ? null : _openEditNameDialog,
                          child: Text(_savingProfile
                              ? tr('Enregistrement…')
                              : tr('Modifier')),
                        ),
                      ),
                      const Divider(height: 12),
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          tr('Adresse e-mail'),
                          style: const TextStyle(
                              fontSize: AppText.body, color: AppColors.muted),
                        ),
                        subtitle: Text(
                          email,
                          style: const TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w600,
                              color: AppColors.ink),
                        ),
                        trailing: const Icon(
                          Icons.lock_outline_rounded,
                          size: 18,
                          color: AppColors.subtle,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // Sécurité & mot de passe (lecture seule + modal dédiée)
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Sécurité du compte'),
                          style: TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink)),
                      const SizedBox(height: 8),
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          tr('Mot de passe'),
                          style: TextStyle(
                              fontSize: AppText.body, color: AppColors.muted),
                        ),
                        subtitle: const Text(
                          '••••••••••••',
                          style: TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.5,
                              color: AppColors.ink),
                        ),
                        trailing: TextButton(
                          key: const ValueKey('edit-password-btn'),
                          onPressed:
                              _changingPass ? null : _openChangePasswordDialog,
                          child: Text(_changingPass
                              ? tr('Mise à jour…')
                              : tr('Modifier')),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // Coffre-fort de documents privés (Jina + Groq)
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Coffre-fort de documents privés'),
                        style: TextStyle(
                            fontSize: AppText.heading,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        tr('Vos fichiers (PDF, CSV, TXT, MD, JSON) joints depuis le chat restent strictement privés et accessibles uniquement depuis votre compte.'),
                        style: TextStyle(
                            fontSize: AppText.body, color: AppColors.muted),
                      ),
                      const SizedBox(height: 10),
                      if (_documentsError != null)
                        _AccountLoadError(
                          message: tr(
                              'Impossible de charger les documents : {v1}',
                              {'v1': _documentsError}),
                          onRetry: _loadBilling,
                        )
                      else if (_loadingBilling && _myDocs.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: LinearProgressIndicator(minHeight: 2),
                        )
                      else if (_myDocs.isEmpty)
                        Text(
                          tr('Aucun document privé téléversé pour le moment.'),
                          style: TextStyle(
                              fontSize: AppText.body, color: AppColors.subtle),
                        )
                      else
                        ..._myDocs.map((d) {
                          final docId = d['doc_id']?.toString() ?? '';
                          final fname =
                              d['filename']?.toString() ?? tr('Document');
                          final chunks = d['chunks_count'] ?? 1;
                          final idxStatus =
                              d['indexing_status']?.toString() ?? 'complete';
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.description_outlined,
                                color: AppColors.blue, size: 20),
                            title: Text(fname,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.ink)),
                            subtitle: Text(
                                tr('{v1} extrait(s) · Statut : {v2}', {
                                  'v1': chunks,
                                  'v2': idxStatus == 'complete'
                                      ? tr('Prêt')
                                      : tr('Partiel')
                                }),
                                style: const TextStyle(
                                    fontSize: AppText.caption,
                                    color: AppColors.muted)),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline_rounded,
                                  color: AppColors.danger, size: 19),
                              tooltip: tr('Supprimer ce document'),
                              onPressed: () => _deleteDoc(docId, fname),
                            ),
                          );
                        }),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // Synchro cloud & RGPD
                FDCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Synchronisation & Données (RGPD)'),
                          style: TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink)),
                      const SizedBox(height: 6),
                      if (_loadingBilling)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: LinearProgressIndicator(minHeight: 3),
                        ),
                      if (_billingError != null)
                        _AccountLoadError(
                          message: tr(
                              'Informations de facturation non actualisées : {v1}',
                              {'v1': _billingError}),
                          onRetry: _loadBilling,
                        )
                      else
                        Text(
                          tr('Vos conversations, projets et préférences sont associés à votre compte sécurisé.'),
                          style: TextStyle(
                              fontSize: AppText.body, color: AppColors.muted),
                        ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FDSecondaryButton(
                            label: _syncing
                                ? tr('Synchro…')
                                : tr('Synchroniser mes discussions'),
                            icon: Icons.cloud_sync_outlined,
                            onPressed: _syncing ? null : _syncNow,
                          ),
                          FDSecondaryButton(
                            label: tr('Exporter mes données (JSON)'),
                            icon: Icons.download_outlined,
                            onPressed: _exportData,
                          ),
                          FDSecondaryButton(
                            label: tr('Se déconnecter'),
                            icon: Icons.logout_rounded,
                            onPressed: _logout,
                          ),
                        ],
                      ),
                      const Divider(height: 28),
                      TextButton.icon(
                        onPressed: _confirmDeleteAccount,
                        icon: const Icon(Icons.delete_forever_outlined,
                            color: AppColors.danger),
                        label: Text(
                          tr('Supprimer définitivement mon compte'),
                          style: TextStyle(
                              color: AppColors.danger,
                              fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
