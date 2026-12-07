part of 'ml_benchmark_studio.dart';

/// Sections de l'ML Studio (extraites de l'écran principal). `_update` relaie
/// `setState` de l'état.
extension _MLBenchmarkSections on _MLBenchmarkStudioState {
  // -------------------------------------------------------------------------
  // 0. Studio Overview
  // -------------------------------------------------------------------------
  Widget _buildOverviewSection() {
    final models = _allModels;
    final evalCount =
        models.where((m) => m['lifecycle_status'] == 'EVALUATION').length;
    final deployedCount =
        models.where((m) => m['lifecycle_status'] == 'DEPLOYED').length;
    final failedJobs = _historyJobs
        .where((j) => j['status'] == 'failed' || j['status'] == 'timed_out')
        .length;
    final activeDomains =
        _availableDomains.where((d) => d['active'] != false).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FDCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Indicateurs Opérationnels du Studio'),
                  style: TextStyle(
                      fontSize: AppText.heading,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _kpiTile(tr('Expériences'), '${_historyJobs.length}',
                      color: AppColors.blue),
                  _kpiTile(tr('En évaluation'), '$evalCount',
                      color: Colors.orange.shade800),
                  _kpiTile(tr('Déployés'), '$deployedCount',
                      color: AppColors.green),
                  _kpiTile(tr('Échecs'), '$failedJobs',
                      color:
                          failedJobs == 0 ? AppColors.green : AppColors.danger),
                  _kpiTile(tr('Domaines actifs'),
                      '$activeDomains / ${_availableDomains.length}'),
                  _kpiTile(
                      tr('Persistance ML'),
                      (_mlSummary['persistence_backend'] ?? 'local_sqlite')
                          .toString()),
                  _kpiTile(
                    tr('Cache LRU RAM'),
                    '${_mlSummary['loaded_count'] ?? 0} / ${_mlSummary['max_loaded_models'] ?? 4}',
                  ),
                ],
              ),
              if (widget.canManageModels) ...[
                const SizedBox(height: 12),
                FDPrimaryButton(
                  label: tr('Nouvelle expérience CSV'),
                  icon: Icons.play_arrow_rounded,
                  onPressed: () => _update(() => _section = 1),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        FDCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Activité récente des benchmarks'),
                  style: TextStyle(
                      fontSize: AppText.heading,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink)),
              const SizedBox(height: 8),
              if (_historyJobs.isEmpty)
                Text(tr('Aucune expérience exécutée dans cette session.'),
                    style: TextStyle(color: AppColors.muted))
              else
                ..._historyJobs.take(5).map((j) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                          '${j['dataset_name']} · ${j['domain']} (${j['task_type']})',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(tr('Job {v1} · {v2}',
                          {'v1': j['job_id'], 'v2': j['created_at'] ?? ''})),
                      trailing: Text(
                        (j['status'] ?? '').toString().toUpperCase(),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: AppText.caption,
                          color: widget.statusColor(j['status'] == 'completed'
                              ? 'CONNECTED'
                              : (j['status'] ?? '').toString()),
                        ),
                      ),
                      onTap: () {
                        _update(() {
                          _activeJob = j;
                          _section = 2;
                        });
                      },
                    )),
            ],
          ),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // 1. Guided 5-Step Experiment Workspace
  // -------------------------------------------------------------------------
  Widget _buildExperimentSection() {
    if (!widget.canManageModels) {
      return FDCard(
        child: Text(
          tr('Permission manage_models requise pour lancer un benchmark CSV.'),
          style: TextStyle(color: AppColors.muted),
        ),
      );
    }

    final algos =
        _MLBenchmarkStudioState._compatibleAlgorithmsByTask[_selectedTask] ??
            const [];
    final warnings = _validateExperimentConfig();
    final domains = _availableDomains;

    return FDCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final step in [
                (0, tr('1. Dataset')),
                (1, tr('2. Config')),
                (2, tr('3. Revue')),
                (3, tr('4. Exécution')),
                (4, tr('5. Résultats')),
              ])
                ChoiceChip(
                  label: Text(step.$2),
                  selected: _expStep == step.$1,
                  onSelected: (_) => _update(() => _expStep = step.$1),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (_expStep == 0) ...[
            Text(tr('Étape 1 — Jeu de données CSV (platform_public, ≤ 5 Mo)'),
                style: TextStyle(
                    fontWeight: FontWeight.w700, fontSize: AppText.heading)),
            const SizedBox(height: 6),
            Text(
              tr('Seuls les datasets autorisés (platform_public) sont acceptés. Aucun fichier privé utilisateur ne peut entraîner un modèle global.'),
              style:
                  TextStyle(fontSize: AppText.caption, color: AppColors.muted),
            ),
            const SizedBox(height: 10),
            FDSecondaryButton(
              label: tr('Sélectionner un fichier CSV'),
              icon: Icons.upload_file_rounded,
              onPressed: _pickCsvFile,
            ),
            if (_csvValidationError != null) ...[
              const SizedBox(height: 8),
              Text(_csvValidationError!,
                  style: const TextStyle(color: AppColors.danger)),
            ],
            if (_pickedCsv != null) ...[
              const SizedBox(height: 10),
              Text(
                tr('Fichier : {v1} ({v2} Ko) · {v3} colonnes détectées', {
                  'v1': _pickedCsv!.name,
                  'v2': (_pickedCsv!.bytes.length / 1024).toStringAsFixed(1),
                  'v3': _csvHeaders.length
                }),
                style: const TextStyle(
                    fontWeight: FontWeight.w600, color: AppColors.green),
              ),
              const SizedBox(height: 10),
              FDPrimaryButton(
                label: tr('Continuer vers la configuration'),
                icon: Icons.arrow_forward_rounded,
                onPressed: () => _update(() => _expStep = 1),
              ),
            ],
          ],
          if (_expStep == 1) ...[
            Text(tr('Étape 2 — Configuration de l’expérience'),
                style: TextStyle(
                    fontWeight: FontWeight.w700, fontSize: AppText.heading)),
            const SizedBox(height: 10),
            TextField(
              controller: _expNameCtrl,
              decoration:
                  InputDecoration(labelText: tr('Nom de l’expérience / CSV')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _expDescCtrl,
              decoration:
                  InputDecoration(labelText: tr('Description (optionnel)')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _expSourceCtrl,
              decoration: InputDecoration(
                labelText: tr('Source du jeu de données (obligatoire)'),
                helperText:
                    tr('Ex. : WFP / FreeData.td, collecte terrain 2026'),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _expLicenseCtrl,
              decoration: InputDecoration(
                labelText: tr('Licence (obligatoire)'),
                helperText: tr('Ex. : CC-BY 4.0, domaine public, accord écrit'),
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue:
                  domains.any((d) => d['domain_id'] == _selectedDomain)
                      ? _selectedDomain
                      : (domains.isNotEmpty
                          ? domains.first['domain_id'].toString()
                          : null),
              decoration: InputDecoration(labelText: tr('Domaine IA')),
              items: domains
                  .map((d) => DropdownMenuItem<String>(
                        value: d['domain_id'].toString(),
                        child: Text('${d['label_fr']} (${d['domain_id']})'),
                      ))
                  .toList(),
              onChanged: (v) {
                if (v != null) _update(() => _selectedDomain = v);
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _selectedTask,
              decoration: InputDecoration(labelText: tr('Type de tâche ML')),
              items: [
                DropdownMenuItem(
                    value: 'forecasting',
                    child: Text(tr('Prévision (forecasting)'))),
                DropdownMenuItem(
                    value: 'regression',
                    child: Text(tr('Régression (regression)'))),
                DropdownMenuItem(
                    value: 'classification',
                    child: Text(tr('Classification binaire (classification)'))),
                DropdownMenuItem(
                    value: 'clustering',
                    child: Text(tr('Clustering (clustering)'))),
              ],
              onChanged: (v) {
                if (v != null) _update(() => _selectedTask = v);
              },
            ),
            if (_csvHeaders.isNotEmpty) ...[
              if (_selectedTask != 'clustering') ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _csvHeaders.contains(_targetColumn)
                      ? _targetColumn
                      : _csvHeaders.last,
                  decoration:
                      InputDecoration(labelText: tr('Colonne cible (y)')),
                  items: _csvHeaders
                      .map((h) =>
                          DropdownMenuItem<String>(value: h, child: Text(h)))
                      .toList(),
                  onChanged: (v) {
                    _update(() {
                      _targetColumn = v;
                      if (v != null) _featureColumns.remove(v);
                    });
                  },
                ),
              ],
              if (_selectedTask == 'forecasting') ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _csvHeaders.contains(_timeColumn)
                      ? _timeColumn
                      : _csvHeaders.first,
                  decoration: InputDecoration(
                      labelText: tr('Colonne temporelle (tri chronologique)')),
                  items: _csvHeaders
                      .map((h) =>
                          DropdownMenuItem<String>(value: h, child: Text(h)))
                      .toList(),
                  onChanged: (v) => _update(() => _timeColumn = v),
                ),
              ],
              const SizedBox(height: 10),
              Text(tr('Colonnes explicatives (features) :'),
                  style: TextStyle(
                      fontSize: AppText.body, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _csvHeaders
                    .where((h) =>
                        _selectedTask == 'clustering' || h != _targetColumn)
                    .map((h) => FilterChip(
                          label: Text(h),
                          selected: _featureColumns.contains(h),
                          onSelected: (sel) {
                            _update(() {
                              if (sel) {
                                _featureColumns.add(h);
                              } else {
                                _featureColumns.remove(h);
                              }
                            });
                          },
                        ))
                    .toList(),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              tr('Algorithmes compatibles évalués : {v1}',
                  {'v1': algos.join(', ')}),
              style: const TextStyle(
                  fontSize: AppText.caption, color: AppColors.blue),
            ),
            const SizedBox(height: 12),
            FDPrimaryButton(
              label: tr('Passer à la revue'),
              icon: Icons.fact_check_outlined,
              onPressed: () => _update(() => _expStep = 2),
            ),
          ],
          if (_expStep == 2) ...[
            Text(tr('Étape 3 — Revue avant exécution'),
                style: TextStyle(
                    fontWeight: FontWeight.w700, fontSize: AppText.heading)),
            const SizedBox(height: 8),
            Text(tr('Dataset : {v1} (portée : platform_public)',
                {'v1': _pickedCsv?.name ?? 'Aucun'})),
            Text(tr('Domaine : {v1} · Tâche : {v2}',
                {'v1': _selectedDomain, 'v2': _selectedTask})),
            if (_selectedTask != 'clustering')
              Text(tr('Colonne cible : {v1}', {'v1': _targetColumn ?? '—'})),
            if (_selectedTask == 'forecasting')
              Text(tr('Colonne temporelle : {v1}', {'v1': _timeColumn ?? '—'})),
            Text(tr('Features : {v1}', {'v1': _featureColumns.join(', ')})),
            Text(tr('Algorithmes : {v1}', {'v1': algos.join(', ')})),
            if (warnings.isNotEmpty) ...[
              const SizedBox(height: 8),
              ...warnings.map((w) => Text(tr('• {v1}', {'v1': w}),
                  style: const TextStyle(color: AppColors.danger))),
            ],
            const SizedBox(height: 12),
            FDPrimaryButton(
              label: _submitting ? tr('Envoi...') : tr('Lancer le benchmark'),
              icon: Icons.rocket_launch_outlined,
              onPressed: (_submitting || warnings.isNotEmpty)
                  ? null
                  : _launchBenchmark,
            ),
          ],
          if (_expStep == 3) ...[
            Text(tr('Étape 4 — Exécution en arrière-plan'),
                style: TextStyle(
                    fontWeight: FontWeight.w700, fontSize: AppText.heading)),
            const SizedBox(height: 10),
            if (_activeJob == null)
              const LinearProgressIndicator()
            else ...[
              Text(tr('Job : {v1}', {'v1': _activeJob!['job_id'] ?? '—'})),
              Text(
                tr('Statut : {v1} ({v2}%)', {
                  'v1': (_activeJob!['status'] ?? 'queued')
                      .toString()
                      .toUpperCase(),
                  'v2': _activeJob!['progress_pct'] ?? 0
                }),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if (_activeJob!['tracking_message'] != null) ...[
                const SizedBox(height: 6),
                Text(
                  _activeJob!['tracking_message'].toString(),
                  style: const TextStyle(color: AppColors.muted),
                ),
                const SizedBox(height: 8),
                FDSecondaryButton(
                  label: tr('Relancer le suivi'),
                  icon: Icons.refresh_rounded,
                  onPressed: () => _startBoundedPolling(
                    (_activeJob!['job_id'] ?? '').toString(),
                  ),
                ),
              ],
              if (_activeJob!['status'] == 'queued' ||
                  _activeJob!['status'] == 'running') ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
              ],
              if (_activeJob!['error'] != null) ...[
                const SizedBox(height: 8),
                Text(_activeJob!['error'].toString(),
                    style: const TextStyle(color: AppColors.danger)),
              ],
            ],
          ],
          if (_expStep == 4) ...[
            Text(tr('Étape 5 — Résultats du benchmark'),
                style: TextStyle(
                    fontWeight: FontWeight.w700, fontSize: AppText.heading)),
            const SizedBox(height: 8),
            Text(
              tr('Tous les candidats ont été enregistrés dans le Registre ML au statut EVALUATION (aucun déploiement automatique).'),
              style: TextStyle(
                  fontSize: AppText.caption, color: AppColors.greenDark),
            ),
            const SizedBox(height: 10),
            _buildCandidatesTable(_activeJob),
            const SizedBox(height: 10),
            FDPrimaryButton(
              label: tr('Ouvrir dans le Registre ML pour approuver'),
              icon: Icons.inventory_2_outlined,
              onPressed: () => _update(() => _section = 3),
            ),
          ],
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 2. Model Comparison
  // -------------------------------------------------------------------------
  Widget _buildComparisonSection() {
    final job =
        _activeJob ?? (_historyJobs.isNotEmpty ? _historyJobs.first : null);
    return FDCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Comparaison des Modèles Candidats'),
              style: TextStyle(
                  fontSize: AppText.heading,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink)),
          const SizedBox(height: 8),
          if (job == null)
            Text(
              tr('Sélectionnez une expérience dans l’Historique ou lancez un benchmark pour comparer les algorithmes.'),
              style: TextStyle(color: AppColors.muted),
            )
          else ...[
            Text(
              tr(
                  'Expérience : {v1} · Domaine : {v2} · Tâche : {v3} · Hash : {v4}',
                  {
                    'v1': job['dataset_name'],
                    'v2': job['domain'],
                    'v3': job['task_type'],
                    'v4': (job['dataset_hash'] ?? '').toString().substring(
                        0,
                        ((job['dataset_hash'] ?? '').toString().length)
                            .clamp(0, 12))
                  }),
              style: const TextStyle(
                  fontSize: AppText.caption, color: AppColors.muted),
            ),
            const SizedBox(height: 10),
            _buildCandidatesTable(job),
          ],
        ],
      ),
    );
  }

  Widget _buildCandidatesTable(Map<String, dynamic>? job) {
    final res = job?['result'];
    final candidates = (res is Map && res['candidates'] is List)
        ? (res['candidates'] as List).cast<Map>()
        : const <Map>[];
    if (candidates.isEmpty) {
      return Text(tr('Aucun candidat évalué pour cette expérience.'),
          style: TextStyle(color: AppColors.muted));
    }
    final task = (job?['task_type'] ?? '').toString();
    final metricCols = switch (task) {
      'classification' => const ['accuracy', 'precision', 'recall', 'f1_score'],
      'clustering' => const ['inertia', 'silhouette_score'],
      _ => const ['mae', 'rmse', 'mape_pct', 'r2'],
    };

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        columns: [
          DataColumn(label: Text(tr('Algorithme'))),
          DataColumn(label: Text(tr('Statut'))),
          ...metricCols.map((c) => DataColumn(label: Text(c.toUpperCase()))),
          DataColumn(label: Text(tr('Durée (ms)'))),
        ],
        rows: candidates.map((c) {
          final m = c['metrics'] is Map ? (c['metrics'] as Map) : const {};
          return DataRow(cells: [
            DataCell(Text('${c['algorithm']} (v${c['version']})')),
            DataCell(Text((c['lifecycle_status'] ?? 'EVALUATION').toString())),
            ...metricCols.map((k) => DataCell(Text(m[k]?.toString() ?? '—'))),
            DataCell(Text('${c['duration_ms'] ?? '—'}')),
          ]);
        }).toList(),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 3. Model Management Workspace (Human Approval)
  // -------------------------------------------------------------------------
  Widget _buildRegistrySection() {
    final models = _allModels.where((m) {
      if (_registryDomainFilter != 'all' &&
          m['domain'] != _registryDomainFilter) {
        return false;
      }
      if (_registryTaskFilter != 'all' &&
          m['task_type'] != _registryTaskFilter) {
        return false;
      }
      if (_registryStatusFilter != 'all' &&
          m['lifecycle_status'] != _registryStatusFilter) {
        return false;
      }
      return true;
    }).toList();

    final domains = _allModels
        .map((m) => (m['domain'] ?? '').toString())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    return FDCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Registre ML & Approbation Humaine'),
              style: TextStyle(
                  fontSize: AppText.heading,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              DropdownButton<String>(
                value: _registryDomainFilter,
                items: [
                  DropdownMenuItem(
                      value: 'all', child: Text(tr('Tous domaines'))),
                  ...domains
                      .map((d) => DropdownMenuItem(value: d, child: Text(d))),
                ],
                onChanged: (v) =>
                    _update(() => _registryDomainFilter = v ?? 'all'),
              ),
              DropdownButton<String>(
                value: _registryTaskFilter,
                items: [
                  DropdownMenuItem(
                      value: 'all', child: Text(tr('Toutes tâches'))),
                  DropdownMenuItem(
                      value: 'forecasting', child: Text('forecasting')),
                  DropdownMenuItem(
                      value: 'regression', child: Text('regression')),
                  DropdownMenuItem(
                      value: 'classification', child: Text('classification')),
                  DropdownMenuItem(
                      value: 'clustering', child: Text('clustering')),
                ],
                onChanged: (v) =>
                    _update(() => _registryTaskFilter = v ?? 'all'),
              ),
              DropdownButton<String>(
                value: _registryStatusFilter,
                items: [
                  DropdownMenuItem(
                      value: 'all', child: Text(tr('Tous statuts'))),
                  DropdownMenuItem(
                      value: 'REGISTERED', child: Text('REGISTERED')),
                  DropdownMenuItem(
                      value: 'EVALUATION', child: Text('EVALUATION')),
                  DropdownMenuItem(value: 'APPROVED', child: Text('APPROVED')),
                  DropdownMenuItem(value: 'DEPLOYED', child: Text('DEPLOYED')),
                  DropdownMenuItem(
                      value: 'DEPRECATED', child: Text('DEPRECATED')),
                  DropdownMenuItem(value: 'FAILED', child: Text('FAILED')),
                ],
                onChanged: (v) =>
                    _update(() => _registryStatusFilter = v ?? 'all'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (models.isEmpty)
            Text(tr('Aucun modèle correspondant aux filtres.'),
                style: TextStyle(color: AppColors.muted))
          else
            ...models.map((m) {
              final modelId = (m['model_id'] ?? m['name'] ?? '').toString();
              final ver = (m['version'] is int)
                  ? m['version'] as int
                  : int.tryParse('${m['version']}') ?? 1;
              final status = (m['lifecycle_status'] ?? 'REGISTERED').toString();
              final isActiveProd = m['is_active_production'] == true;
              final metrics = m['evaluation_metrics'] is Map
                  ? (m['evaluation_metrics'] as Map)
                  : const {};
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.canvas,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.line),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$modelId v$ver · ${m['algorithm'] ?? '—'}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          Text(
                            isActiveProd
                                ? tr('{v1} · ACTIF PROD', {'v1': status})
                                : status,
                            style: TextStyle(
                              fontSize: AppText.caption,
                              fontWeight: FontWeight.w700,
                              color: widget.statusColor(
                                  status == 'DEPLOYED' ? 'CONNECTED' : status),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tr('Domaine: {v1} · Tâche: {v2} · Dataset: {v3}', {
                          'v1': m['domain'] ?? '—',
                          'v2': m['task_type'] ?? '—',
                          'v3': m['training_dataset_ref'] ?? '—'
                        }),
                        style: const TextStyle(
                            fontSize: AppText.caption, color: AppColors.muted),
                      ),
                      if (metrics.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          metrics.entries
                              .take(6)
                              .map((e) => '${e.key}: ${e.value}')
                              .join(' · '),
                          style: const TextStyle(
                              fontSize: AppText.caption,
                              fontWeight: FontWeight.w600,
                              color: AppColors.blue),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton(
                            onPressed: () => widget.onCompareModel(modelId),
                            child: Text(tr('Comparer')),
                          ),
                          if (widget.canManageModels && !isActiveProd)
                            ElevatedButton(
                              onPressed: () => _confirmAndDeployModel(m),
                              child: Text(tr('Approuver & Déployer')),
                            ),
                          if (widget.canManageModels && ver > 1)
                            OutlinedButton(
                              onPressed: _rollbackInProgressModelId == null
                                  ? () => _confirmAndRollbackModel(
                                        modelId,
                                        targetVersion: ver - 1,
                                      )
                                  : null,
                              child: Text(
                                _rollbackInProgressModelId == modelId
                                    ? tr('Rollback…')
                                    : tr('Rollback → v{v1}', {'v1': ver - 1}),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 4. Experiment History
  // -------------------------------------------------------------------------
  Widget _buildHistorySection() {
    final q = _historySearchCtrl.text.trim().toLowerCase();
    final filtered = _historyJobs.where((j) {
      if (_historyDomainFilter != 'all' &&
          j['domain'] != _historyDomainFilter) {
        return false;
      }
      if (_historyTaskFilter != 'all' && j['task_type'] != _historyTaskFilter) {
        return false;
      }
      if (_historyStatusFilter != 'all' &&
          j['status'] != _historyStatusFilter) {
        return false;
      }
      if (q.isNotEmpty) {
        final hay =
            '${j['job_id']} ${j['dataset_name']} ${j['domain']} ${j['task_type']}'
                .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      final ca = (a['created_at'] ?? '').toString();
      final cb = (b['created_at'] ?? '').toString();
      return _historySortNewestFirst ? cb.compareTo(ca) : ca.compareTo(cb);
    });

    return FDCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(tr('Historique des Expériences'),
                    style: TextStyle(
                        fontSize: AppText.heading,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink)),
              ),
              IconButton(
                tooltip: tr('Rafraîchir'),
                icon: const Icon(Icons.refresh_rounded),
                onPressed: _loadHistory,
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _historySearchCtrl,
            decoration: InputDecoration(
              labelText: tr('Rechercher par dataset, job ID ou domaine'),
              prefixIcon: Icon(Icons.search_rounded),
            ),
            onChanged: (_) => _update(() {}),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              DropdownButton<String>(
                value: _historyStatusFilter,
                items: [
                  DropdownMenuItem(
                      value: 'all', child: Text(tr('Tous statuts'))),
                  DropdownMenuItem(
                      value: 'completed', child: Text('completed')),
                  DropdownMenuItem(value: 'running', child: Text('running')),
                  DropdownMenuItem(value: 'failed', child: Text('failed')),
                  DropdownMenuItem(
                      value: 'timed_out', child: Text('timed_out')),
                ],
                onChanged: (v) =>
                    _update(() => _historyStatusFilter = v ?? 'all'),
              ),
              TextButton.icon(
                icon: Icon(_historySortNewestFirst
                    ? Icons.arrow_downward_rounded
                    : Icons.arrow_upward_rounded),
                label: Text(_historySortNewestFirst
                    ? tr('Plus récents')
                    : tr('Plus anciens')),
                onPressed: () => _update(
                    () => _historySortNewestFirst = !_historySortNewestFirst),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_loadingHistory)
            const Center(child: CircularProgressIndicator())
          else if (_historyError != null)
            Text(_historyError!,
                style: const TextStyle(color: AppColors.danger))
          else if (filtered.isEmpty)
            Text(tr('Aucune expérience trouvée.'),
                style: TextStyle(color: AppColors.muted))
          else
            ...filtered.map((j) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                      '${j['dataset_name']} · ${j['domain']} (${j['task_type']})',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(
                      '${j['job_id']} · ${j['created_at'] ?? ''} · hash ${(j['dataset_hash'] ?? '').toString().substring(0, ((j['dataset_hash'] ?? '').toString().length).clamp(0, 10))}'),
                  trailing: Text(
                    (j['status'] ?? '').toString().toUpperCase(),
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: AppText.caption),
                  ),
                  onTap: () => _update(() {
                    _activeJob = j;
                    _section = 2;
                  }),
                )),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 5. AI Monitoring (Domains & Infrastructure)
  // -------------------------------------------------------------------------
  Widget _buildMonitoringSection() {
    final infra = widget.overview['ai_infrastructure'] is Map
        ? (widget.overview['ai_infrastructure'] as Map)
        : const {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FDCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Infrastructure IA'),
                  style: TextStyle(
                      fontSize: AppText.heading,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: infra.entries
                    .map((e) => _kpiTile(
                          e.key.toString(),
                          e.value.toString(),
                          color: widget.statusColor(e.value.toString()),
                        ))
                    .toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FDCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Gestion des Domaines IA ({v1})',
                    {'v1': _availableDomains.length}),
                style: const TextStyle(
                    fontSize: AppText.heading,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink),
              ),
              const SizedBox(height: 8),
              ..._availableDomains.map((d) {
                final domId = (d['domain_id'] ?? '').toString();
                final active = d['active'] != false;
                return SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${d['label_fr'] ?? domId} ($domId)',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle:
                      Text(tr('Données: {v1} · Tier: {v2} · Usages: {v3}', {
                    'v1': d['data_status'] ?? 'in_preparation',
                    'v2': d['required_tier'] ?? 'free',
                    'v3': d['usage_count'] ?? 0
                  })),
                  value: active,
                  onChanged: widget.canManageModels &&
                          !_domainUpdatesInProgress.contains(domId)
                      ? (val) async {
                          _update(() => _domainUpdatesInProgress.add(domId));
                          try {
                            await widget.apiService.setAdminDomainStatus(
                                widget.adminToken, domId, val);
                            await widget.onRefreshOverview();
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    tr('Domaine {v1} mis à jour.',
                                        {'v1': d['label_fr'] ?? domId}),
                                  ),
                                ),
                              );
                            }
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    tr('Échec de la mise à jour du domaine : {v1}',
                                        {'v1': errText(e)}),
                                  ),
                                ),
                              );
                            }
                          } finally {
                            if (mounted) {
                              _update(
                                  () => _domainUpdatesInProgress.remove(domId));
                            }
                          }
                        }
                      : null,
                );
              }),
            ],
          ),
        ),
      ],
    );
  }
}
