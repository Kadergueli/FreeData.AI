part of 'projects_screen.dart';

/// Espace de travail d'un projet et corps de la liste (extraits de l'écran
/// principal). `_update` relaie `setState` de l'état.
extension _ProjectsScreenViews on _ProjectsScreenState {
  Widget _buildProjectWorkspace(Map<String, dynamic> proj) {
    final name = proj['name']?.toString() ?? tr('Projet PRO');
    final desc = proj['description']?.toString().trim() ?? '';
    final ctx = proj['study_context'] is Map
        ? Map<String, dynamic>.from(proj['study_context'] as Map)
        : const <String, dynamic>{};
    final studies = (proj['studies'] as List? ?? [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();

    final summaryChips = <String>[];
    final prod = ctx['product_activity'];
    if (prod is Map &&
        (prod['commodity']?.toString().trim().isNotEmpty ?? false)) {
      summaryChips.add(commodityLabelFr(prod['commodity'].toString()));
    }
    final geo = ctx['geography'];
    if (geo is Map) {
      final o = geo['origin_province']?.toString().trim() ?? '';
      final d = geo['dest_province']?.toString().trim() ?? '';
      if (o.isNotEmpty && d.isNotEmpty) {
        summaryChips.add('$o → $d');
      } else if (o.isNotEmpty) {
        summaryChips.add(o);
      }
    }
    final bud = ctx['budget_and_assumptions'];
    if (bud is Map && bud['capital_xaf'] is num) {
      summaryChips.add(tr('{v1} FCFA',
          {'v1': formatXaf((bud['capital_xaf'] as num).toDouble())}));
    }
    final instructions = (ctx['user_instructions'] as List? ?? const [])
        .map((e) => e.toString().trim())
        .where((s) => s.isNotEmpty)
        .toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 16, 6),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.arrow_back_rounded, size: 18),
                  label: Text(tr('Tous les projets')),
                  onPressed: () => _update(() => _selectedProject = null),
                ),
                Wrap(
                  spacing: 4,
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.share_outlined,
                          size: 18, color: FDTheme.blue),
                      label: Text(tr('Partager')),
                      onPressed: () => _guard(() => _shareProject(proj)),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.picture_as_pdf_outlined,
                          size: 18, color: FDTheme.green),
                      label: Text(tr('Étude PDF')),
                      onPressed: () => _guard(() async {
                        await _generateStudyDialog(proj);
                        if (mounted) await _openWorkspace(proj);
                      }),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: _loadingWorkspace
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    children: [
                      FDCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.folder_special_rounded,
                                    color: FDTheme.blue, size: 22),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    name,
                                    style: const TextStyle(
                                      fontSize: AppText.display,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.ink,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (desc.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(desc,
                                  style: const TextStyle(
                                      fontSize: AppText.bodyLarge,
                                      color: AppColors.muted)),
                            ],
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                _kpiChip(tr('Études PDF'), '${studies.length}'),
                                _kpiChip(tr('Documents'),
                                    '${_projectDocuments.length}'),
                                _kpiChip(tr('Discussions'),
                                    '${_projectConversations.length}'),
                                _kpiChip(tr('Audits Agro'),
                                    '${_projectAgroAssessments.length}'),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: () => _openToolDialog(
                                    tr('Plan de Campagne & Investissement'),
                                    (dialogCtx) => CampaignPlanScreen(
                                      apiService: widget.apiService,
                                      onSelectPrompt: (prompt) {
                                        Navigator.of(dialogCtx).pop();
                                        _triggerProjectChat(
                                          proj,
                                          initialPrompt: prompt,
                                          forceNewConversation: true,
                                        );
                                      },
                                    ),
                                  ),
                                  icon: const Icon(Icons.calculate_outlined,
                                      size: 16),
                                  label: Text(tr('Simuler Plan Campagne')),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () {
                                    final originProv = geo is Map
                                        ? geo['origin_province']?.toString()
                                        : null;
                                    _openToolDialog(
                                      tr('Compte d’Exploitation (OPEX / CAPEX)'),
                                      (dialogCtx) => FarmOperatingAccountScreen(
                                        apiService: widget.apiService,
                                        initialProvince: originProv,
                                        onSelectPrompt: (prompt) {
                                          Navigator.of(dialogCtx).pop();
                                          _triggerProjectChat(
                                            proj,
                                            initialPrompt: prompt,
                                            forceNewConversation: true,
                                          );
                                        },
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.assessment_outlined,
                                      size: 16),
                                  label: Text(tr('Compte d’Exploitation')),
                                ),
                              ],
                            ),
                            if (_projectAssessmentsError != null) ...[
                              const SizedBox(height: 12),
                              FDErrorState(
                                message: tr(
                                    'Impossible de charger les audits parcellaires : {v1}',
                                    {'v1': _projectAssessmentsError}),
                                onRetry: () => _openWorkspace(
                                  proj,
                                  silent: true,
                                ),
                              ),
                            ] else if (_projectAgroAssessments.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Text(
                                tr('Audits parcellaires rattachés'),
                                style: TextStyle(
                                  fontSize: AppText.body,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink,
                                ),
                              ),
                              const SizedBox(height: 6),
                              for (final a in _projectAgroAssessments.take(4))
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Text(
                                    tr(
                                        '• {v1} · {v2} ({v3} ha) — Score {v4}/100',
                                        {
                                          'v1': a['report_verification_code'] ??
                                              a['id'],
                                          'v2': a['province_hub'] ?? '',
                                          'v3': a['area_hectares'] ?? '—',
                                          'v4': a['computed_scores']
                                                      ?['weighted_score']
                                                  ?['total_score'] ??
                                              '—'
                                        }),
                                    style: const TextStyle(
                                        fontSize: AppText.body,
                                        color: AppColors.muted),
                                  ),
                                ),
                            ],
                            if (summaryChips.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: summaryChips
                                    .map((c) => Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: FDTheme.blueSoft,
                                            borderRadius:
                                                BorderRadius.circular(99),
                                          ),
                                          child: Text(
                                            c,
                                            style: const TextStyle(
                                              fontSize: AppText.caption,
                                              fontWeight: FontWeight.w600,
                                              color: FDTheme.blue,
                                            ),
                                          ),
                                        ))
                                    .toList(),
                              ),
                            ],
                            if (instructions.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(
                                tr('Consignes IA : {v1}',
                                    {'v1': instructions.join(' · ')}),
                                style: const TextStyle(
                                    fontSize: AppText.body,
                                    color: AppColors.muted,
                                    fontStyle: FontStyle.italic),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      // Champ de saisie direct façon ChatGPT Projects
                      FDCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr('Nouvelle discussion dans ce projet'),
                              style: TextStyle(
                                fontSize: AppText.bodyLarge,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _workspacePromptCtrl,
                                    decoration: InputDecoration(
                                      hintText: tr(
                                          'Posez une question dans « {v1} »...',
                                          {'v1': name}),
                                      isDense: true,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                    onSubmitted: (val) {
                                      final t = val.trim();
                                      if (t.isEmpty) return;
                                      _workspacePromptCtrl.clear();
                                      _triggerProjectChat(
                                        proj,
                                        initialPrompt: t,
                                        forceNewConversation: true,
                                      );
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ElevatedButton.icon(
                                  icon: const Icon(Icons.arrow_upward_rounded,
                                      size: 18),
                                  label: Text(tr('Démarrer')),
                                  onPressed: () {
                                    final t = _workspacePromptCtrl.text.trim();
                                    if (t.isEmpty) return;
                                    _workspacePromptCtrl.clear();
                                    _triggerProjectChat(
                                      proj,
                                      initialPrompt: t,
                                      forceNewConversation: true,
                                    );
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      // Discussions existantes du projet (reprise sans réinitialisation)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              tr('Discussions du projet ({v1})',
                                  {'v1': _projectConversations.length}),
                              style: const TextStyle(
                                fontSize: AppText.heading,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                              ),
                            ),
                          ),
                          if (_projectConversations.isNotEmpty)
                            TextButton.icon(
                              icon: const Icon(Icons.play_arrow_rounded,
                                  size: 18),
                              label: Text(tr('Continuer la dernière')),
                              onPressed: () => _triggerProjectChat(
                                proj,
                                conversationId: _projectConversations.first.id,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (_projectConversations.isEmpty)
                        FDCard(
                          child: Text(
                            tr('Aucune discussion enregistrée dans ce projet pour le moment. Saisissez une question ci-dessus pour démarrer avec le contexte du projet.'),
                            style: TextStyle(
                                fontSize: AppText.body, color: AppColors.muted),
                          ),
                        )
                      else
                        ..._projectConversations.map((conv) => Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: FDCard(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 6),
                                child: ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(
                                      Icons.chat_bubble_outline_rounded,
                                      color: FDTheme.blue,
                                      size: 20),
                                  title: Text(
                                    conv.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.ink,
                                    ),
                                  ),
                                  subtitle: Text(
                                    tr('{v1} message(s) · {v2}', {
                                      'v1': conv.messages.length,
                                      'v2': conv.previewText
                                    }),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: AppText.body,
                                        color: AppColors.muted),
                                  ),
                                  trailing: const Icon(
                                      Icons.chevron_right_rounded,
                                      color: AppColors.muted),
                                  onTap: () => _triggerProjectChat(
                                    proj,
                                    conversationId: conv.id,
                                  ),
                                ),
                              ),
                            )),
                      const SizedBox(height: 14),
                      Text(
                        tr('Études PDF & Versions ({v1})',
                            {'v1': studies.length}),
                        style: const TextStyle(
                          fontSize: AppText.heading,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (studies.isEmpty)
                        FDCard(
                          child: Text(
                            tr('Aucune étude PDF générée dans ce dossier.'),
                            style: TextStyle(
                                fontSize: AppText.body, color: AppColors.muted),
                          ),
                        )
                      else
                        ...studies.map((s) => Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: FDCard(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 6),
                                child: ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(
                                      Icons.picture_as_pdf_rounded,
                                      color: FDTheme.green,
                                      size: 20),
                                  title: Text(s['title']?.toString() ??
                                      s['study_id'].toString()),
                                  subtitle: Text(tr(
                                      'Dernière version : v{v1} · Maj : {v2}', {
                                    'v1': s['latest_version'],
                                    'v2': s['updated_at']
                                  })),
                                  trailing: TextButton(
                                    onPressed: () => _guard(() async {
                                      final versions = await widget.apiService
                                          .listStudyVersions(
                                        proj['project_id'].toString(),
                                        s['study_id'].toString(),
                                      );
                                      if (!mounted) return;
                                      _showVersionHistoryDialog(
                                        proj['project_id'].toString(),
                                        s['study_id'].toString(),
                                        versions,
                                      );
                                    }),
                                    child: Text(tr('Historique')),
                                  ),
                                ),
                              ),
                            )),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              tr('Documents privés du projet ({v1})',
                                  {'v1': _projectDocuments.length}),
                              style: const TextStyle(
                                fontSize: AppText.heading,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            icon: _uploadingDoc
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : const Icon(Icons.attach_file_rounded,
                                    size: 18),
                            label: Text(tr('Ajouter un PDF/CSV')),
                            onPressed: _uploadingDoc
                                ? null
                                : () => _uploadProjectDocument(proj),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (_projectDocumentsError != null)
                        FDErrorState(
                          message: tr(
                              'Impossible de charger les documents du projet : {v1}',
                              {'v1': _projectDocumentsError}),
                          onRetry: () => _openWorkspace(
                            proj,
                            silent: true,
                          ),
                        )
                      else if (_projectDocuments.isEmpty)
                        FDCard(
                          child: Text(
                            tr('Aucun document privé attaché à ce projet. Ajoutez un devis, contrat ou rapport PDF : seuls les chats de ce projet l’utiliseront.'),
                            style: TextStyle(
                                fontSize: AppText.body, color: AppColors.muted),
                          ),
                        )
                      else
                        ..._projectDocuments.map((doc) {
                          final docId = doc['doc_id']?.toString() ?? '';
                          final fname =
                              doc['filename']?.toString() ?? tr('Document');
                          final chunks = doc['chunks_count'] ?? 0;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: FDCard(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 6),
                              child: ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.description_outlined,
                                    color: FDTheme.blue, size: 20),
                                title: Text(fname,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                  tr('{v1} segment(s) · Document privé indexé',
                                      {'v1': chunks}),
                                  style: const TextStyle(
                                      fontSize: AppText.caption,
                                      color: AppColors.muted),
                                ),
                                trailing: IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded,
                                      color: FDTheme.danger, size: 20),
                                  tooltip: tr('Supprimer du projet'),
                                  onPressed: () async {
                                    final ok = await showDialog<bool>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        title:
                                            Text(tr('Supprimer ce document ?')),
                                        content: Text(tr(
                                            '« {v1} » sera supprimé définitivement de votre espace. Cette action est irréversible.',
                                            {'v1': fname})),
                                        actions: [
                                          TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx, false),
                                              child: Text(tr('Annuler'))),
                                          ElevatedButton(
                                            key: const ValueKey(
                                                'doc-delete-confirm'),
                                            style: ElevatedButton.styleFrom(
                                                backgroundColor: FDTheme.danger,
                                                foregroundColor: Colors.white),
                                            onPressed: () =>
                                                Navigator.pop(ctx, true),
                                            child: Text(tr('Supprimer')),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (ok != true || !mounted) return;
                                    await _guard(() async {
                                      await widget.apiService
                                          .deleteUserDocument(docId);
                                      if (mounted) {
                                        await _openWorkspace(proj,
                                            silent: true);
                                      }
                                    });
                                  },
                                ),
                              ),
                            ),
                          );
                        }),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    return _loading
        ? FDLoadingState(message: tr('Chargement de vos projets…'))
        : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: FDErrorState(
                      message: _error!.contains('TimeoutException')
                          ? tr(
                              'Le service met plus de temps que prévu à répondre. Réessayez dans un instant.')
                          : _error!,
                      onRetry: _load,
                    ),
                  ),
                ),
              )
            : _projects.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: FDCard(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.folder_special_outlined,
                                  size: 36, color: FDTheme.blue),
                              const SizedBox(height: 10),
                              Text(
                                tr('Aucun projet enregistré'),
                                style: TextStyle(
                                  fontSize: AppText.heading,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                tr('Créez un dossier projet pour conserver vos paramètres métier, vos discussions et vos études PDF versionnées.'),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontSize: AppText.body,
                                    color: AppColors.muted),
                              ),
                              const SizedBox(height: 14),
                              FDPrimaryButton(
                                label: tr('Créer mon premier projet'),
                                icon: Icons.add_rounded,
                                onPressed: _createProjectDialog,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                : Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                        child: TextField(
                          controller: _searchCtrl,
                          onChanged: (v) => _update(
                              () => _searchQuery = v.trim().toLowerCase()),
                          decoration: InputDecoration(
                            hintText: tr(
                                'Rechercher un projet par nom ou description…'),
                            prefixIcon:
                                const Icon(Icons.search_rounded, size: 19),
                            suffixIcon: _searchQuery.isNotEmpty
                                ? IconButton(
                                    tooltip: tr('Effacer la recherche'),
                                    icon: const Icon(Icons.clear_rounded,
                                        size: 18),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      _update(() => _searchQuery = '');
                                    },
                                  )
                                : null,
                            isDense: true,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Builder(builder: (context) {
                          final filtered = _searchQuery.isEmpty
                              ? _projects
                              : _projects.where((p) {
                                  final n = (p['name'] ?? '')
                                      .toString()
                                      .toLowerCase();
                                  final d = (p['description'] ?? '')
                                      .toString()
                                      .toLowerCase();
                                  return n.contains(_searchQuery) ||
                                      d.contains(_searchQuery);
                                }).toList();
                          if (filtered.isEmpty) {
                            return Center(
                              child: Text(
                                tr('Aucun projet ne correspond à votre recherche.'),
                                style: TextStyle(
                                    fontSize: AppText.body,
                                    color: AppColors.muted),
                              ),
                            );
                          }
                          return ListView.separated(
                            padding: const EdgeInsets.all(16),
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 10),
                            itemBuilder: (_, i) {
                              final p = filtered[i];
                              final isArchived = p['status'] == 'archived';
                              return FDCard(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 10),
                                child: Column(
                                  children: [
                                    ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      onTap: () => _openWorkspace(p),
                                      title: Text(
                                          p['name']?.toString() ?? tr('Projet'),
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.ink)),
                                      subtitle: Text(
                                        tr(
                                            'Statut : {v1} · Études : {v2} · Maj : {v3}',
                                            {
                                              'v1': isArchived
                                                  ? tr('Archivé')
                                                  : tr('Actif'),
                                              'v2': p['studies_count'] ?? 0,
                                              'v3': p['updated_at']
                                            }),
                                        style: const TextStyle(
                                            fontSize: AppText.body,
                                            color: AppColors.muted),
                                      ),
                                      trailing: PopupMenuButton<String>(
                                        onSelected: (act) => _guard(() async {
                                          if (act == 'rename') {
                                            await _renameProject(p);
                                          }
                                          if (act == 'archive') {
                                            await widget.apiService
                                                .updateProject(
                                              p['project_id'].toString(),
                                              status: isArchived
                                                  ? 'active'
                                                  : 'archived',
                                            );
                                            await _load();
                                          }
                                          if (act == 'share') {
                                            await _shareProject(p);
                                          }
                                          if (act == 'revoke_share') {
                                            await _revokeShareLinks(p);
                                          }
                                          if (act == 'delete') {
                                            await _confirmDelete(p);
                                          }
                                        }),
                                        itemBuilder: (_) => [
                                          PopupMenuItem(
                                              value: 'share',
                                              child: Text(tr(
                                                  'Partager (lecture seule)'))),
                                          PopupMenuItem(
                                              value: 'revoke_share',
                                              child: Text(tr(
                                                  'Désactiver les liens de partage'))),
                                          PopupMenuItem(
                                              value: 'rename',
                                              child: Text(tr('Renommer'))),
                                          PopupMenuItem(
                                              value: 'archive',
                                              child: Text(isArchived
                                                  ? tr('Restaurer')
                                                  : tr('Archiver'))),
                                          PopupMenuItem(
                                              value: 'delete',
                                              child: Text(tr('Supprimer'))),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Wrap(
                                      spacing: 4,
                                      runSpacing: 0,
                                      children: [
                                        TextButton.icon(
                                          icon: const Icon(
                                              Icons.folder_open_rounded,
                                              color: FDTheme.blue,
                                              size: 18),
                                          label: Text(tr('Ouvrir')),
                                          onPressed: () => _openWorkspace(p),
                                        ),
                                        TextButton.icon(
                                          icon: const Icon(
                                              Icons.chat_bubble_outline_rounded,
                                              color: FDTheme.blue,
                                              size: 17),
                                          label: Text(tr('Discuter')),
                                          onPressed: () => _guard(() async {
                                            final full = await widget.apiService
                                                .getProject(
                                                    p['project_id'].toString());
                                            final existingConvs =
                                                await LocalConversationStorage
                                                    .instance
                                                    .listProjectConversations(
                                                        p['project_id']
                                                            .toString());
                                            if (!mounted) return;
                                            _triggerProjectChat(
                                              full,
                                              conversationId:
                                                  existingConvs.isNotEmpty
                                                      ? existingConvs.first.id
                                                      : null,
                                            );
                                          }),
                                        ),
                                        TextButton.icon(
                                          icon: const Icon(
                                              Icons.picture_as_pdf_outlined,
                                              color: FDTheme.green,
                                              size: 18),
                                          label: Text(tr('Étude PDF')),
                                          onPressed: () => _guard(
                                              () => _generateStudyDialog(p)),
                                        ),
                                        TextButton.icon(
                                          icon: const Icon(
                                              Icons.history_rounded,
                                              size: 18),
                                          label: Text(tr('Versions')),
                                          onPressed: () =>
                                              _openStudiesAndVersions(p),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            },
                          );
                        }),
                      ),
                    ],
                  );
  }
}
