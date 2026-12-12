part of 'admin_screen.dart';

/// Sonde live, dialogues et actions d'administration (extraits de l'écran
/// principal). `_update` relaie `setState` de l'état.
extension _AdminScreenActions on _AdminScreenState {
  Future<void> _runLiveProbe() async {
    if (_token.isEmpty || _probing) return;
    _update(() {
      _probing = true;
      _error = null;
    });
    try {
      final freshOverview =
          await widget.apiService.getAdminOverview(_token, liveProbe: true);
      if (!mounted) return;
      _update(() {
        _overview = freshOverview;
        _probing = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Test de connectivité temps réel terminé.'))),
      );
    } catch (e) {
      if (!mounted) return;
      _update(() {
        _probing = false;
        _error = errText(e);
      });
    }
  }

  Future<void> _generateProKeyDialog() async {
    int selectedDays = 30;
    final noteCtrl = TextEditingController();
    final route = DialogRoute<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(tr('Générer une clé PRO unique')),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int>(
                  initialValue: selectedDays,
                  decoration: InputDecoration(labelText: tr('Durée PRO')),
                  items: [
                    DropdownMenuItem(
                        value: 30, child: Text(tr('30 jours (1 mois)'))),
                    DropdownMenuItem(
                        value: 90, child: Text(tr('90 jours (3 mois)'))),
                    DropdownMenuItem(
                        value: 180, child: Text(tr('180 jours (6 mois)'))),
                    DropdownMenuItem(
                        value: 365, child: Text(tr('365 jours (1 an)'))),
                  ],
                  onChanged: (v) =>
                      setDialogState(() => selectedDays = v ?? 30),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noteCtrl,
                  decoration: InputDecoration(
                    labelText: tr('Client / Référence (optionnel)'),
                    hintText: tr('Ex. Coopérative Salamat — reçu #142'),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Annuler')),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Générer')),
            ),
          ],
        ),
      ),
    );
    try {
      final confirmed = await Navigator.of(context).push<bool>(route);
      await route.completed;
      if (confirmed != true || !mounted) return;
      final noteText = noteCtrl.text.trim();
      final created = await widget.apiService.createAdminProKey(
        _token,
        durationDays: selectedDays,
        note: noteText,
      );
      await _loadAll();
      if (!mounted) return;
      final plainKey = created['activation_key']?.toString() ?? '';
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Clé PRO unique générée')),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Copiez et transmettez cette clé au client. Elle ne sera plus affichée en clair et ne pourra être activée que par un seul compte connecté.'),
                  style:
                      TextStyle(fontSize: AppText.body, color: AppColors.muted),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.blueSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(
                    plainKey,
                    style: const TextStyle(
                      fontSize: AppText.title,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.1,
                      color: AppColors.blueDark,
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: plainKey));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('Clé PRO copiée.'))),
                );
              },
              child: Text(tr('Copier')),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Fermer')),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Erreur : {v1}', {'v1': errText(e)}))));
    } finally {
      noteCtrl.dispose();
    }
  }

  Color _statusColor(String status) {
    final s = status.toUpperCase();
    if (s == 'CONNECTED' || s == 'OK' || s == 'FRESH') return AppColors.green;
    if (s == 'CONFIGURED') return AppColors.blue;
    if (s == 'DEGRADED' || s == 'NOT_CONFIGURED' || s == 'AGING') {
      return Colors.orange.shade800;
    }
    if (s == 'UNAVAILABLE' || s == 'ERROR' || s == 'STALE') {
      return AppColors.danger;
    }
    return AppColors.ink;
  }

  Future<void> _showModelCompareDialog(String modelId) async {
    try {
      final res =
          await widget.apiService.compareAdminMlModelVersions(_token, modelId);
      if (!mounted) return;
      final versions = (res['versions'] as List? ?? []).cast<Map>();
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Versions ML — {v1}', {'v1': modelId})),
          content: SizedBox(
            width: 480,
            child: versions.isEmpty
                ? Text(tr('Aucune version enregistrée.'))
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: versions.map((v) {
                        final ev = v['evaluation_metrics'] is Map
                            ? (v['evaluation_metrics'] as Map)
                            : const {};
                        final metricsStr = ev.isEmpty
                            ? tr('Aucune métrique enregistrée')
                            : ev.entries
                                .map((e) => '${e.key}=${e.value}')
                                .join(' · ');
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            tr('v{v1} · {v2} {v3}', {
                              'v1': v['version'],
                              'v2': v['lifecycle_status'],
                              'v3': v['is_active_production'] == true
                                  ? tr('(ACTIF PROD)')
                                  : ''
                            }),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            'Algo: ${v['algorithm'] ?? '—'} · Dataset: ${v['training_dataset_ref'] ?? '—'}\n'
                            'Métriques: $metricsStr\n'
                            'Exécutions: ${v['execution_count'] ?? 0} · Échecs: ${v['failure_count'] ?? 0}',
                          ),
                        );
                      }).toList(),
                    ),
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Fermer')),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errText(e))));
    }
  }

  /// Demande une confirmation explicite avant une action sensible (irréversible ou financière).
  Future<bool> _confirmAction({
    required String title,
    required String message,
    required String confirmLabel,
    bool danger = false,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Annuler')),
          ),
          FilledButton(
            style: danger
                ? FilledButton.styleFrom(backgroundColor: AppColors.danger)
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return ok == true && mounted;
  }

  Future<void> _runAction(
    Future<void> Function() action,
    String okMsg, {
    String? confirmTitle,
    String? confirmMessage,
    String? confirmLabel,
    bool confirmDanger = false,
  }) async {
    if (confirmTitle != null) {
      final ok = await _confirmAction(
        title: confirmTitle,
        message: confirmMessage ?? tr('Confirmer cette action ?'),
        confirmLabel: confirmLabel ?? tr('Confirmer'),
        danger: confirmDanger,
      );
      if (!ok) return;
    }
    try {
      await action();
      await _loadAll();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(okMsg)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errText(e))));
    }
  }

  /// Approuve une demande de paiement. Si le serveur signale un montant inférieur
  /// au tarif (409), l'écart est présenté clairement et doit être confirmé à part.
  Future<void> _approvePayment(Map<String, dynamic> r) async {
    final reqId = r['request_id']?.toString() ?? '';
    if (reqId.isEmpty) return;
    final proceed = await _confirmAction(
      title: tr('Approuver ce paiement ?'),
      message:
          'Montant déclaré : ${r['amount_xaf'] ?? 0} XAF (${r['provider']}, réf. ${r['transaction_ref']}).\n'
          'Utilisateur : ${r['user_id']}.\n\n'
          'Vérifiez le montant reçu avant de confirmer : PRO sera activé pour 30 jours.',
      confirmLabel: tr('Approuver (30 j)'),
      danger: false,
    );
    if (!proceed) return;
    try {
      await widget.apiService.reviewAdminPaymentRequest(
        _token,
        reqId,
        decision: 'approved',
        periodDays: 30,
      );
    } on ApiHttpException catch (e) {
      if (e.statusCode == 409 && e.message.contains(tr('inférieur au tarif'))) {
        final force = await _confirmAction(
          title: tr('Montant inférieur au tarif'),
          message:
              '${e.message}\n\nN’approuvez malgré l’écart que si vous avez bien reçu la somme due '
              '(par exemple un paiement complété hors application).',
          confirmLabel: tr('Approuver malgré l’écart'),
          danger: true,
        );
        if (!force || !mounted) return;
        await _runAction(
          () => widget.apiService.reviewAdminPaymentRequest(
            _token,
            reqId,
            decision: 'approved',
            periodDays: 30,
            confirmAmountMismatch: true,
          ),
          tr('Paiement approuvé malgré l’écart : PRO activé (30 j).'),
        );
        return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errText(e))));
      return;
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errText(e))));
      return;
    }
    await _loadAll();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Paiement approuvé : PRO activé (30 j).'))));
  }

  Future<void> _showActivatePlanDialog({String? prefillUserId}) async {
    final userCtrl = TextEditingController(text: prefillUserId ?? '');
    String planId = 'premium';
    final daysCtrl = TextEditingController(text: '30');
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Activer / Modifier un abonnement')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: userCtrl,
                  decoration: InputDecoration(
                      labelText: tr('Identifiant utilisateur (user_id)')),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: planId,
                  decoration: InputDecoration(labelText: tr('Plan')),
                  items: [
                    DropdownMenuItem(
                        value: 'free', child: Text(tr('Gratuit (free)'))),
                    DropdownMenuItem(
                        value: 'trial', child: Text(tr('Essai PRO (trial)'))),
                    DropdownMenuItem(
                        value: 'premium',
                        child: Text(tr('FreeData PRO (premium)'))),
                  ],
                  onChanged: (v) => planId = v ?? 'premium',
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: daysCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('Durée (jours)')),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('Annuler'))),
            ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('Appliquer'))),
          ],
        ),
      );
      if (ok == true && userCtrl.text.trim().isNotEmpty) {
        final days = int.tryParse(daysCtrl.text.trim()) ?? 30;
        await _runAction(
          () => widget.apiService.activateAdminSubscription(
            _token,
            targetUserId: userCtrl.text.trim(),
            planId: planId,
            periodDays: days,
          ),
          tr('Abonnement mis à jour ({v1}).', {'v1': planId}),
        );
      }
    } finally {
      userCtrl.dispose();
      daysCtrl.dispose();
    }
  }

  Future<void> _rejectAgroProfileDialog(String ownerId, String firmName) async {
    final noteCtrl = TextEditingController(
        text: tr('Numéro d’agrément ou coordonnées officielles incomplets.'));
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Refuser « {v1} »', {'v1': firmName})),
          content: TextField(
            controller: noteCtrl,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: tr('Motif affiché à l’utilisateur'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Annuler')),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Confirmer le refus')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await _runAction(
        () => widget.apiService.reviewAdminAgroProfile(
          _token,
          ownerId,
          status: 'rejected',
          adminNote: noteCtrl.text.trim(),
        ),
        tr('Profil agronome refusé.'),
      );
    } finally {
      noteCtrl.dispose();
    }
  }
}
