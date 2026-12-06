import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_locale.dart';

import '../core/design_system/fd_design_system.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/file_picker.dart';
import '../core/utils/formatters.dart';
import '../core/utils/pdf_download.dart';
import '../services/api_service.dart';
import '../services/conversation_storage.dart';
import '../widgets/auth_dialog.dart';
import 'campaign_plan_screen.dart';
import 'farm_operating_account_screen.dart';
import '../core/utils/document_limits.dart';
import '../core/utils/error_text.dart';

class ProjectsScreen extends StatefulWidget {
  final ApiService apiService;
  final void Function(Map<String, dynamic> project)? onResumeProject;
  final void Function(
    Map<String, dynamic> project, {
    String? conversationId,
    String? initialPrompt,
    bool forceNewConversation,
  })? onOpenProjectChat;
  final int refreshToken;
  final List<ConversationThread>? conversations;

  const ProjectsScreen({
    super.key,
    required this.apiService,
    this.onResumeProject,
    this.onOpenProjectChat,
    this.refreshToken = 0,
    this.conversations,
  });

  @override
  State<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends State<ProjectsScreen> {
  List<Map<String, dynamic>> _projects = [];
  List<String> _commodities = const [
    'Millet',
    'Sorghum (red)',
    'Maize (white)',
    'Rice (imported)'
  ];
  List<String> _provinces = const [
    'Lac',
    "N'Djamena",
    'Salamat',
    'Logone Occidental',
    'Ouaddai'
  ];
  bool _loading = true;
  bool _includeArchived = false;
  String? _error;

  String _requestedScopeKey = '';
  int _loadToken = 0;
  int _workspaceLoadToken = 0;
  Map<String, dynamic>? _selectedProject;
  List<ConversationThread> _projectConversations = [];
  List<Map<String, dynamic>> _projectDocuments = [];
  List<Map<String, dynamic>> _projectAgroAssessments = [];
  String? _projectDocumentsError;
  String? _projectAssessmentsError;
  bool _uploadingDoc = false;
  bool _loadingWorkspace = false;
  final TextEditingController _workspacePromptCtrl = TextEditingController();
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _workspacePromptCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadMetadata();
    _load();
  }

  String get _currentScopeKey {
    final user = widget.apiService.authUser;
    if (widget.apiService.isAuthenticated) {
      final userId = user?['user_id']?.toString().trim() ?? '';
      final email = user?['email']?.toString().trim().toLowerCase() ?? '';
      final identity = userId.isNotEmpty
          ? userId
          : (email.isNotEmpty ? email : 'authenticated');
      return 'account:$identity';
    }
    return 'guest:${widget.apiService.userId}';
  }

  @override
  void didUpdateWidget(covariant ProjectsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Le compte Bearer ou l'espace invité a changé : vider l'ancien espace avant rechargement.
    if (_requestedScopeKey != _currentScopeKey) {
      _selectedProject = null;
      _projectConversations = [];
      _projectDocuments = [];
      _projectAgroAssessments = [];
      _loadingWorkspace = false;
      _loadToken++;
      _workspaceLoadToken++;
      _load();
    }
    if (oldWidget.refreshToken != widget.refreshToken ||
        oldWidget.conversations != widget.conversations) {
      if (_selectedProject != null) {
        _openWorkspace(_selectedProject!, silent: true);
      } else if (oldWidget.refreshToken != widget.refreshToken) {
        _load();
      }
    }
  }

  /// Exécute une action réseau et affiche l'erreur au lieu de l'avaler en silence.
  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      final msg = errText(e);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Action impossible : {v1}', {'v1': msg}))));
    }
  }

  /// Accepte « 2 000 000 », « 2,000,000 », « 2000000 » ; null si illisible ou ≤ 0.
  double? _parseCapital(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[\s\u00A0\u202F,]'), '');
    final v = double.tryParse(cleaned);
    return (v == null || v <= 0) ? null : v;
  }

  Future<void> _loadMetadata() async {
    try {
      final meta = await widget.apiService.getMetadata();
      final legacy = meta['legacy_fields'] ?? meta['legacy'];
      final rawComms = meta['products'] ??
          meta['commodities'] ??
          meta['passport_products'] ??
          (legacy is Map
              ? (legacy['products'] ?? legacy['commodities'])
              : null) ??
          const [];
      final rawProvs = meta['provinces'] ??
          (legacy is Map ? legacy['provinces'] : null) ??
          const [];
      final comms = rawComms is List
          ? rawComms
              .map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty)
              .toSet()
              .toList()
          : <String>[];
      final provs = rawProvs is List
          ? rawProvs
              .map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty)
              .toSet()
              .toList()
          : <String>[];
      comms.sort((a, b) => commodityLabelFr(a).compareTo(commodityLabelFr(b)));
      provs.sort();
      if (!mounted) return;
      setState(() {
        if (comms.isNotEmpty) _commodities = comms;
        if (provs.isNotEmpty) _provinces = provs;
      });
    } catch (_) {}
  }

  bool get _canAccessProjects =>
      widget.apiService.isAuthenticated ||
      widget.apiService.hasExplicitPremiumKey;

  Future<void> _openAuth({bool register = false}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AuthDialog(
        apiService: widget.apiService,
        initialRegisterMode: register,
      ),
    );
    if (ok == true && mounted) {
      await _load();
    }
  }

  Future<void> _load() async {
    if (!_canAccessProjects) {
      if (!mounted) return;
      setState(() {
        _projects = [];
        _loading = false;
        _error = null;
      });
      return;
    }
    final scopeKey = _currentScopeKey;
    final token = ++_loadToken;
    _requestedScopeKey = scopeKey;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.apiService
          .listProjects(includeArchived: _includeArchived);
      if (!mounted || token != _loadToken || scopeKey != _currentScopeKey) {
        return;
      }
      setState(() {
        _projects = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _error = errText(e);
        _loading = false;
      });
    }
  }

  Future<void> _openWorkspace(Map<String, dynamic> projSummary,
      {bool silent = false}) async {
    final pid = projSummary['project_id']?.toString() ?? '';
    if (pid.isEmpty) return;
    final scopeKey = _currentScopeKey;
    final workspaceToken = ++_workspaceLoadToken;
    if (!silent) {
      setState(() {
        _loadingWorkspace = true;
        _selectedProject = Map<String, dynamic>.from(projSummary);
      });
    }
    try {
      String? documentsError;
      String? assessmentsError;
      final results = await Future.wait<Object?>([
        widget.apiService.getProject(pid),
        LocalConversationStorage.instance.listProjectConversations(pid),
        widget.apiService
            .listUserDocuments(projectId: pid)
            .then<List<Map<String, dynamic>>>(
          (value) => value,
          onError: (Object error) {
            documentsError = errText(error);
            return <Map<String, dynamic>>[];
          },
        ),
        widget.apiService
            .listAgroFieldAssessments(projectId: pid)
            .then<List<Map<String, dynamic>>>(
          (value) => value,
          onError: (Object error) {
            assessmentsError = errText(error);
            return <Map<String, dynamic>>[];
          },
        ),
      ]);
      if (!mounted ||
          workspaceToken != _workspaceLoadToken ||
          scopeKey != _currentScopeKey) {
        return;
      }
      final liveConvs = widget.conversations != null
          ? widget.conversations!.where((c) => c.projectId == pid).toList()
          : (results[1] as List<ConversationThread>);
      setState(() {
        _selectedProject = results[0] as Map<String, dynamic>;
        _projectConversations = liveConvs;
        if (documentsError == null) {
          _projectDocuments = results[2] as List<Map<String, dynamic>>;
        }
        if (assessmentsError == null) {
          _projectAgroAssessments = results[3] as List<Map<String, dynamic>>;
        }
        _projectDocumentsError = documentsError;
        _projectAssessmentsError = assessmentsError;
        _loadingWorkspace = false;
      });
    } catch (e) {
      if (!mounted ||
          workspaceToken != _workspaceLoadToken ||
          scopeKey != _currentScopeKey) {
        return;
      }
      setState(() => _loadingWorkspace = false);
      if (!silent) {
        final userError = tr('Ouverture impossible : {v1}', {'v1': errText(e)});
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(userError)));
      }
    }
  }

  Future<void> _createProjectDialog() async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final capCtrl = TextEditingController();
    final instCtrl = TextEditingController();
    String? commodity;
    String? origin;
    String? dest;
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: Text(tr('Nouveau Projet PRO')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: tr('Nom du projet (min. 2 car.) *'),
                      hintText: tr('Ex. Négoce Mil Salamat → N’Djamena'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: descCtrl,
                    decoration: InputDecoration(
                      labelText: tr('Objectif / Description'),
                      hintText:
                          tr('Ex. Préparer un dossier de financement IMF'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    initialValue: commodity,
                    isExpanded: true,
                    decoration: InputDecoration(
                        labelText: tr('Filière / Produit (optionnel)')),
                    items: [
                      DropdownMenuItem<String?>(
                          value: null, child: Text(tr('Non spécifié'))),
                      ..._commodities.map((c) => DropdownMenuItem<String?>(
                            value: c,
                            child: Text(commodityLabelFr(c),
                                overflow: TextOverflow.ellipsis),
                          )),
                    ],
                    onChanged: (v) => setLocal(() => commodity = v),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String?>(
                    initialValue: origin,
                    isExpanded: true,
                    decoration: InputDecoration(
                        labelText: tr('Province d’origine (optionnel)')),
                    items: [
                      DropdownMenuItem<String?>(
                          value: null, child: Text(tr('Non spécifiée'))),
                      ..._provinces.map((p) => DropdownMenuItem<String?>(
                            value: p,
                            child: Text(p, overflow: TextOverflow.ellipsis),
                          )),
                    ],
                    onChanged: (v) => setLocal(() => origin = v),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String?>(
                    initialValue: dest,
                    isExpanded: true,
                    decoration: InputDecoration(
                        labelText: tr('Province de destination (optionnel)')),
                    items: [
                      DropdownMenuItem<String?>(
                          value: null, child: Text(tr('Non spécifiée'))),
                      ..._provinces.map((p) => DropdownMenuItem<String?>(
                            value: p,
                            child: Text(p, overflow: TextOverflow.ellipsis),
                          )),
                    ],
                    onChanged: (v) => setLocal(() => dest = v),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: capCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: tr('Capital estimé en FCFA (optionnel)'),
                      hintText: tr('Ex. 2 000 000'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: instCtrl,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText:
                          tr('Consignes permanentes pour l’IA (optionnel)'),
                      hintText: tr(
                          'Ex. Sans périssables, fret 20 XAF/kg, ton concis'),
                    ),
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
                  child: Text(tr('Créer le projet'))),
            ],
          ),
        ),
      );
      if (ok != true) return;
      final name = nameCtrl.text.trim();
      if (name.length < 2) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text(tr(
                    'Le nom du projet doit contenir au moins 2 caractères.'))),
          );
        }
        return;
      }
      final cap = capCtrl.text.trim().isNotEmpty
          ? _parseCapital(capCtrl.text.trim())
          : null;
      final instText = instCtrl.text.trim();
      final studyCtx = <String, dynamic>{
        'product_activity': {
          if (commodity != null) 'commodity': commodity,
        },
        'geography': {
          if (origin != null) 'origin_province': origin,
          if (dest != null) 'dest_province': dest,
          'provinces_mentioned': [
            if (origin != null) origin!,
            if (dest != null && dest != origin) dest!,
          ],
        },
        'budget_and_assumptions': {
          if (cap != null) 'capital_xaf': cap,
        },
        if (instText.isNotEmpty) 'user_instructions': [instText],
      };
      await _guard(() async {
        final created = await widget.apiService.createProject(
          name: name,
          description: descCtrl.text.trim(),
          studyContext: studyCtx,
        );
        await _load();
        if (mounted && created['project_id'] != null) {
          await _openWorkspace(created);
        }
      });
    } finally {
      nameCtrl.dispose();
      descCtrl.dispose();
      capCtrl.dispose();
      instCtrl.dispose();
    }
  }

  Future<void> _renameProject(Map<String, dynamic> proj) async {
    final ctrl = TextEditingController(text: proj['name']?.toString() ?? '');
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Renommer le projet')),
          content: TextField(
              controller: ctrl,
              decoration:
                  InputDecoration(labelText: tr('Nouveau nom (min. 2 car.)'))),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('Annuler'))),
            ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('Enregistrer'))),
          ],
        ),
      );
      if (ok != true) return;
      final name = ctrl.text.trim();
      if (name.length < 2) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text(
                    tr('Le nouveau nom doit contenir au moins 2 caractères.'))),
          );
        }
        return;
      }
      await _guard(() async {
        await widget.apiService
            .updateProject(proj['project_id'].toString(), name: name);
        await _load();
      });
    } finally {
      ctrl.dispose();
    }
  }

  Widget _kpiChip(String label, String value) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: FDTheme.blueSoft,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          '$label : $value',
          style: const TextStyle(
            fontSize: AppText.caption,
            fontWeight: FontWeight.w600,
            color: FDTheme.blueDark,
          ),
        ),
      );

  void _openToolDialog(String title, Widget child) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960, maxHeight: 760),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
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
              Expanded(child: child),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _revokeShareLinks(Map<String, dynamic> proj) async {
    final pid = proj['project_id']?.toString() ?? '';
    if (pid.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Désactiver les liens de partage ?')),
        content: Text(tr(
            'Tous les liens déjà envoyés pour « {v1} » cesseront de fonctionner immédiatement. Vous pourrez en créer un nouveau à tout moment.',
            {'v1': proj['name'] ?? ''})),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Annuler'))),
          FilledButton(
            key: const ValueKey('revoke-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Désactiver')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _guard(() async {
      await widget.apiService.revokeProjectShareLinks(pid);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Les liens de partage sont désactivés.'))),
      );
    });
  }

  Future<void> _shareProject(Map<String, dynamic> proj) async {
    final pid = proj['project_id']?.toString() ?? '';
    if (pid.isEmpty) return;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Créer un lien de partage ?')),
        content: Text(tr(
            'Toute personne qui reçoit ce lien pourra lire le projet « {v1} » et ses études, sans compte. Le lien reste valable 72 heures, et vous pouvez le désactiver à tout moment depuis le menu du projet (« Désactiver les liens de partage »). Vos documents privés ne sont pas inclus.',
            {'v1': proj['name'] ?? ''})),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Annuler'))),
          FilledButton(
            key: const ValueKey('share-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Créer le lien')),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted) return;
    try {
      final res = await widget.apiService.createProjectShareLink(pid);
      if (!mounted) return;
      final sharePath = res['share_path']?.toString() ?? '';
      final fullUrl = '${ApiService.baseUrl}$sharePath';
      final exp = res['expires_at_utc']?.toString() ?? '';
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Lien de partage (lecture seule)')),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Ce lien donne un accès en lecture seule au projet « {v1} » jusqu\'au {v2}.',
                      {'v1': proj['name'] ?? '', 'v2': exp}),
                  style: const TextStyle(fontSize: AppText.body),
                ),
                const SizedBox(height: 10),
                SelectableText(
                  fullUrl,
                  style: const TextStyle(
                      fontSize: AppText.caption, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Fermer')),
            ),
            FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: fullUrl));
                if (!ctx.mounted) return;
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                      content: Text(
                          tr('Lien de partage copié dans le presse-papiers.'))),
                );
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: Text(tr('Copier le lien')),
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

  Future<void> _confirmDelete(Map<String, dynamic> proj) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Supprimer le projet ?')),
        content: Text(tr(
            'Cette action est irréversible pour « {v1} », ses versions d’études et les documents privés rattachés à ce projet (vos discussions restent conservées dans votre historique général).',
            {'v1': proj['name']})),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Annuler'))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: FDTheme.danger, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Supprimer')),
          ),
        ],
      ),
    );
    if (ok == true) {
      final pid = proj['project_id'].toString();
      await _guard(() async {
        await widget.apiService.deleteProject(pid);
        await LocalConversationStorage.instance.detachProject(pid);
        if (mounted && _selectedProject?['project_id']?.toString() == pid) {
          setState(() {
            _selectedProject = null;
            _projectConversations = [];
            _projectDocuments = [];
          });
        }
        await _load();
      });
    }
  }

  Future<void> _generateStudyDialog(Map<String, dynamic> proj) async {
    String commodity =
        _commodities.contains('Millet') ? 'Millet' : _commodities.first;
    String origin = _provinces.contains('Lac') ? 'Lac' : _provinces.first;
    String dest =
        _provinces.contains("N'Djamena") ? "N'Djamena" : _provinces.first;
    final capCtrl = TextEditingController(text: '2000000');
    try {
      // Études déjà présentes + pré-remplissage intelligent depuis le StudyContext du projet.
      List<Map<String, dynamic>> existing = const [];
      try {
        final full =
            await widget.apiService.getProject(proj['project_id'].toString());
        existing = (full['studies'] as List? ?? [])
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
        final ctx = full['study_context'];
        if (ctx is Map) {
          final prod = ctx['product_activity'];
          if (prod is Map) {
            final c = prod['commodity']?.toString().trim() ?? '';
            if (c.isNotEmpty && _commodities.contains(c)) commodity = c;
          }
          final geo = ctx['geography'];
          if (geo is Map) {
            final o = geo['origin_province']?.toString().trim() ?? '';
            final d = geo['dest_province']?.toString().trim() ?? '';
            if (o.isNotEmpty && _provinces.contains(o)) origin = o;
            if (d.isNotEmpty && _provinces.contains(d)) dest = d;
          }
          final bud = ctx['budget_and_assumptions'];
          if (bud is Map && bud['capital_xaf'] is num) {
            capCtrl.text = (bud['capital_xaf'] as num).round().toString();
          }
        }
      } catch (_) {}
      if (!mounted) return;
      String? targetStudyId; // null = nouvelle étude
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Nouvelle étude PDF — {v1}', {'v1': proj['name']})),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (existing.isNotEmpty) ...[
                  DropdownButtonFormField<String?>(
                    initialValue: null,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: tr('Étude cible')),
                    items: [
                      DropdownMenuItem<String?>(
                          value: null, child: Text(tr('Nouvelle étude'))),
                      ...existing.map((st) => DropdownMenuItem<String?>(
                            value: st['study_id'].toString(),
                            child: Text(
                              tr('Nouvelle version de : {v1}',
                                  {'v1': st['title'] ?? st['study_id']}),
                              overflow: TextOverflow.ellipsis,
                            ),
                          )),
                    ],
                    onChanged: (v) => targetStudyId = v,
                  ),
                  const SizedBox(height: 8),
                ],
                DropdownButtonFormField<String>(
                  initialValue: commodity,
                  isExpanded: true,
                  decoration:
                      InputDecoration(labelText: tr('Produit / Céréale')),
                  items: _commodities
                      .map((c) => DropdownMenuItem(
                            value: c,
                            child: Text(commodityLabelFr(c),
                                overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (v) => commodity = v ?? commodity,
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: origin,
                  isExpanded: true,
                  decoration:
                      InputDecoration(labelText: tr('Province d\'origine')),
                  items: _provinces
                      .map((p) => DropdownMenuItem(
                          value: p,
                          child: Text(p, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (v) => origin = v ?? origin,
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: dest,
                  isExpanded: true,
                  decoration:
                      InputDecoration(labelText: tr('Province de destination')),
                  items: _provinces
                      .map((p) => DropdownMenuItem(
                          value: p,
                          child: Text(p, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (v) => dest = v ?? dest,
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: capCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('Capital (XAF)')),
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
                child: Text(tr('Générer & Sauvegarder'))),
          ],
        ),
      );
      if (ok != true) return;
      final cap = _parseCapital(capCtrl.text);
      if (cap == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text(tr(
                    'Capital invalide : saisissez un nombre positif (ex. 2 000 000).'))),
          );
        }
        return;
      }
      try {
        final created = await widget.apiService.createProjectStudy(
          proj['project_id'].toString(),
          studyId: targetStudyId,
          commodity: commodity,
          originProvince: origin.trim().isEmpty ? 'Lac' : origin.trim(),
          destProvince: dest.trim(),
          capitalXaf: cap,
        );
        await _load();
        if (!mounted) return;
        final studyId = created['study_id']?.toString() ?? '';
        final vNum = (created['version_number'] as num?)?.toInt() ?? 1;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(tr(
                  'Étude enregistrée dans le projet (v{v1}).', {'v1': vNum}))),
        );
        if (studyId.isNotEmpty) {
          final bytes = await widget.apiService.downloadStudyVersionPdf(
            proj['project_id'].toString(),
            studyId,
            vNum,
          );
          triggerPdfDownload(bytes, 'freedata_${studyId}_v$vNum.pdf');
        }
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errText(e))));
      }
    } finally {
      capCtrl.dispose();
    }
  }

  Future<void> _openStudiesAndVersions(Map<String, dynamic> proj) async {
    Map<String, dynamic> full;
    try {
      full = await widget.apiService.getProject(proj['project_id'].toString());
    } catch (e) {
      if (!mounted) return;
      final userError = tr('Ouverture impossible : {v1}', {'v1': errText(e)});
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(userError)));
      return;
    }
    if (!mounted) return;
    final studies = (full['studies'] as List? ?? [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.75),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Études & Versions — {v1}', {'v1': full['name']}),
                    style: const TextStyle(
                        fontSize: AppText.title, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                if (studies.isEmpty)
                  Text(tr('Aucune étude générée pour ce projet.'))
                else
                  ...studies.map((s) => ListTile(
                        title: Text(
                            s['title']?.toString() ?? s['study_id'].toString()),
                        subtitle: Text(tr(
                            'Dernière version : v{v1} · Maj : {v2}', {
                          'v1': s['latest_version'],
                          'v2': s['updated_at']
                        })),
                        trailing: TextButton(
                          onPressed: () => _guard(() async {
                            final versions =
                                await widget.apiService.listStudyVersions(
                              full['project_id'].toString(),
                              s['study_id'].toString(),
                            );
                            if (!ctx.mounted) return;
                            _showVersionHistoryDialog(
                                full['project_id'].toString(),
                                s['study_id'].toString(),
                                versions);
                          }),
                          child: Text(tr('Historique')),
                        ),
                      )),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Rend la différence de métriques lisible (une ligne par métrique) au lieu d'un Map brut.
  String _formatDiff(dynamic raw) {
    if (raw is! Map || raw.isEmpty)
      return tr('Aucune différence de métrique détectée.');
    final lines = <String>[];
    raw.forEach((k, v) {
      if (v is Map) {
        final before = v['from'] ?? v['old'] ?? v['before'] ?? v['a'];
        final after = v['to'] ?? v['new'] ?? v['after'] ?? v['b'];
        if (before != null || after != null) {
          lines.add(tr('• {v1} : {v2} → {v3}',
              {'v1': k, 'v2': before ?? '—', 'v3': after ?? '—'}));
        } else {
          lines.add(tr('• {v1} : {v2}', {
            'v1': k,
            'v2': v.entries.map((e) => '${e.key}=${e.value}').join(', ')
          }));
        }
      } else {
        lines.add(tr('• {v1} : {v2}', {'v1': k, 'v2': v}));
      }
    });
    return lines.join('\n');
  }

  void _showVersionHistoryDialog(
      String projectId, String studyId, List<Map<String, dynamic>> versions) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Versions — {v1}', {'v1': studyId})),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ...versions.map((v) {
                  final vNum = (v['version_number'] as num).toInt();
                  final qaStatus =
                      (v['validation'] as Map?)?['overall_status'] ?? '—';
                  final avail = v['artifact_available'] == true;
                  return ListTile(
                    dense: true,
                    title: Text(tr('Version {v1} · QA: {v2}',
                        {'v1': vNum, 'v2': qaStatus})),
                    subtitle: Text(v['created_at']?.toString() ?? ''),
                    trailing: avail
                        ? IconButton(
                            tooltip: tr('Télécharger le PDF'),
                            icon: const Icon(Icons.picture_as_pdf_rounded,
                                color: FDTheme.blue),
                            onPressed: () => _guard(() async {
                              final bytes = await widget.apiService
                                  .downloadStudyVersionPdf(
                                      projectId, studyId, vNum);
                              triggerPdfDownload(
                                  bytes, 'freedata_${studyId}_v$vNum.pdf');
                            }),
                          )
                        : Text(tr('PDF absent'),
                            style: TextStyle(
                                fontSize: AppText.caption,
                                color: FDTheme.muted)),
                  );
                }),
                if (versions.length >= 2) ...[
                  const Divider(),
                  TextButton.icon(
                    icon: const Icon(Icons.compare_arrows_rounded),
                    label: Text(tr('Comparer v{v1} et v{v2}', {
                      'v1': versions[1]['version_number'],
                      'v2': versions[0]['version_number']
                    })),
                    onPressed: () => _guard(() async {
                      final diff = await widget.apiService.compareStudyVersions(
                        projectId,
                        studyId,
                        (versions[1]['version_number'] as num).toInt(),
                        (versions[0]['version_number'] as num).toInt(),
                      );
                      if (!ctx.mounted) return;
                      showDialog(
                        context: ctx,
                        builder: (c2) => AlertDialog(
                          title: Text(tr('Comparaison de versions')),
                          content: SingleChildScrollView(
                              child: Text(_formatDiff(diff['metrics_diff']))),
                          actions: [
                            TextButton(
                                onPressed: () => Navigator.pop(c2),
                                child: Text(tr('Fermer')))
                          ],
                        ),
                      );
                    }),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: Text(tr('Fermer')))
        ],
      ),
    );
  }

  void _triggerProjectChat(
    Map<String, dynamic> proj, {
    String? conversationId,
    String? initialPrompt,
    bool forceNewConversation = false,
  }) {
    if (widget.onOpenProjectChat != null) {
      widget.onOpenProjectChat!(
        proj,
        conversationId: conversationId,
        initialPrompt: initialPrompt,
        forceNewConversation: forceNewConversation,
      );
      return;
    }
    widget.onResumeProject?.call(proj);
  }

  Future<void> _uploadProjectDocument(Map<String, dynamic> proj,
      {PickedDocumentFile? existingPicked, int chunkOffset = 0}) async {
    final pid = proj['project_id']?.toString() ?? '';
    if (pid.isEmpty || _uploadingDoc) return;
    final picked = existingPicked ?? await pickUserDocumentFile();
    if (picked == null || !mounted) return;
    final sizeProblem = documentSizeProblem(picked.name, picked.bytes.length);
    if (sizeProblem != null) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(sizeProblem)));
      return;
    }
    setState(() => _uploadingDoc = true);
    try {
      final uploaded = await widget.apiService.uploadUserDocument(
        filename: picked.name,
        bytes: picked.bytes,
        mimeType: picked.mimeType,
        projectId: pid,
        chunkOffset: chunkOffset,
      );
      if (!mounted) return;
      await _openWorkspace(proj, silent: true);
      if (!mounted) return;
      final isTruncated = uploaded['truncated'] == true;
      final nextOffset = uploaded['next_offset'];
      final warning = uploaded['indexing_warning']?.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            (isTruncated && warning != null && warning.isNotEmpty)
                ? warning
                : tr('Document « {v1} » indexé dans ce projet.',
                    {'v1': picked.name}),
          ),
          duration: Duration(seconds: isTruncated ? 8 : 4),
          action: (isTruncated && nextOffset is int)
              ? SnackBarAction(
                  label: tr('Poursuivre'),
                  onPressed: () => _uploadProjectDocument(
                    proj,
                    existingPicked: picked,
                    chunkOffset: nextOffset,
                  ),
                )
              : null,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errText(e))));
    } finally {
      if (mounted) setState(() => _uploadingDoc = false);
    }
  }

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
            child: Row(
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.arrow_back_rounded, size: 18),
                  label: Text(tr('Tous les projets')),
                  onPressed: () => setState(() => _selectedProject = null),
                ),
                const Spacer(),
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
                                    CampaignPlanScreen(
                                        apiService: widget.apiService),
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
                                      FarmOperatingAccountScreen(
                                        apiService: widget.apiService,
                                        initialProvince: originProv,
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
                                    _workspacePromptCtrl.clear();
                                    _triggerProjectChat(
                                      proj,
                                      initialPrompt: t.isEmpty ? null : t,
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
                          Text(
                            tr('Discussions du projet ({v1})',
                                {'v1': _projectConversations.length}),
                            style: const TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                          const Spacer(),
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
                          Text(
                            tr('Documents privés du projet ({v1})',
                                {'v1': _projectDocuments.length}),
                            style: const TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                          const Spacer(),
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

  @override
  Widget build(BuildContext context) {
    if (_selectedProject != null) {
      return _buildProjectWorkspace(_selectedProject!);
    }
    // Pas d'AppBar ici : MainShell affiche déjà le titre (sinon deux barres empilées).
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: !_canAccessProjects
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: FDCard(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('Vos projets & études enregistrées'),
                          style: TextStyle(
                            fontSize: AppText.title,
                            fontWeight: FontWeight.w800,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          tr('Connectez-vous ou créez un compte gratuit pour créer des dossiers projets, conserver vos discussions associées et générer des études PDF versionnées.'),
                          style: TextStyle(
                            fontSize: AppText.bodyLarge,
                            color: AppColors.muted,
                            height: 1.45,
                          ),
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
                ),
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Row(
                    children: [
                      FilterChip(
                        label: Text(tr('Archivés')),
                        selected: _includeArchived,
                        onSelected: (v) {
                          setState(() => _includeArchived = v);
                          _load();
                        },
                      ),
                      const Spacer(),
                      TextButton.icon(
                        icon: const Icon(Icons.add_rounded),
                        label: Text(tr('Nouveau projet')),
                        onPressed: _createProjectDialog,
                      ),
                    ],
                  ),
                ),
                Expanded(child: _buildBody()),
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
                              'Le serveur met plus de temps que prévu à répondre (démarrage en cours).')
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
                          onChanged: (v) => setState(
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
                                      setState(() => _searchQuery = '');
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
                                              Icons.picture_as_pdf_outlined,
                                              color: FDTheme.green,
                                              size: 18),
                                          label: Text(tr('Étude PDF')),
                                          onPressed: () => _guard(
                                              () => _generateStudyDialog(p)),
                                        ),
                                        TextButton.icon(
                                          icon: const Icon(Icons.share_outlined,
                                              color: FDTheme.blue, size: 17),
                                          label: Text(tr('Partager')),
                                          onPressed: () =>
                                              _guard(() => _shareProject(p)),
                                        ),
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
                                              Icons.play_arrow_rounded,
                                              color: FDTheme.blue,
                                              size: 18),
                                          label: Text(tr('Reprendre')),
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
