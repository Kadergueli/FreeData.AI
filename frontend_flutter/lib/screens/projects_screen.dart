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

part 'projects_workspace.dart';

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
    if (_canAccessProjects) {
      final cached = widget.apiService.cachedProjects;
      if (cached != null) {
        _projects = cached;
        _loading = false;
      }
    }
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
      _loading = _projects.isEmpty;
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
    String? nameErr;
    String? capErr;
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
                      errorText: nameErr,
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
                    onChanged: (_) {
                      if (capErr != null) setLocal(() => capErr = null);
                    },
                    decoration: InputDecoration(
                      labelText: tr('Capital estimé en FCFA (optionnel)'),
                      hintText: tr('Ex. 2 000 000'),
                      errorText: capErr,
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
                  onPressed: () {
                    final rawName = nameCtrl.text.trim();
                    final rawCap = capCtrl.text.trim();
                    final invalidCap =
                        rawCap.isNotEmpty && _parseCapital(rawCap) == null;
                    if (rawName.length < 2 || invalidCap) {
                      setLocal(() {
                        nameErr = rawName.length < 2
                            ? tr(
                                'Le nom du projet doit contenir au moins 2 caractères.')
                            : null;
                        capErr = invalidCap
                            ? tr(
                                'Capital invalide : saisissez un nombre positif (ex. 2 000 000).')
                            : null;
                      });
                      return;
                    }
                    Navigator.pop(ctx, true);
                  },
                  child: Text(tr('Créer le projet'))),
            ],
          ),
        ),
      );
      if (ok != true) return;
      final name = nameCtrl.text.trim();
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
    String? err;
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: Text(tr('Renommer le projet')),
            content: TextField(
                controller: ctrl,
                decoration: InputDecoration(
                    labelText: tr('Nouveau nom (min. 2 car.)'),
                    errorText: err)),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(tr('Annuler'))),
              ElevatedButton(
                  onPressed: () {
                    if (ctrl.text.trim().length < 2) {
                      setLocal(() => err = tr(
                          'Le nouveau nom doit contenir au moins 2 caractères.'));
                      return;
                    }
                    Navigator.pop(ctx, true);
                  },
                  child: Text(tr('Enregistrer'))),
            ],
          ),
        ),
      );
      if (ok != true) return;
      final name = ctrl.text.trim();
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

  void _openToolDialog(
      String title, Widget Function(BuildContext dialogCtx) buildChild) {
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
              Expanded(child: buildChild(ctx)),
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
      String? capErr;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: Text(tr('Nouvelle étude PDF — {v1}', {'v1': proj['name']})),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (existing.isNotEmpty) ...[
                    DropdownButtonFormField<String?>(
                      initialValue: targetStudyId,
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
                      onChanged: (v) => setLocal(() => targetStudyId = v),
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
                    onChanged: (v) => setLocal(() {
                      if (v != null) commodity = v;
                    }),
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
                    onChanged: (v) => setLocal(() {
                      if (v != null) origin = v;
                    }),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: dest,
                    isExpanded: true,
                    decoration: InputDecoration(
                        labelText: tr('Province de destination')),
                    items: _provinces
                        .map((p) => DropdownMenuItem(
                            value: p,
                            child: Text(p, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) => setLocal(() {
                      if (v != null) dest = v;
                    }),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: capCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: tr('Capital (FCFA)'),
                      errorText: capErr,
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
                  onPressed: () {
                    if (_parseCapital(capCtrl.text) == null) {
                      setLocal(() => capErr = tr(
                          'Capital invalide : saisissez un nombre positif (ex. 2 000 000).'));
                      return;
                    }
                    Navigator.pop(ctx, true);
                  },
                  child: Text(tr('Générer & Sauvegarder'))),
            ],
          ),
        ),
      );
      if (ok != true) return;
      final cap = _parseCapital(capCtrl.text)!;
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
                        subtitle:
                            Text(tr('Dernière version : v{v1} · Maj : {v2}', {
                          'v1': s['latest_version'],
                          'v2': (s['updated_at']?.toString() ?? '').length >= 10
                              ? s['updated_at'].toString().substring(0, 10)
                              : (s['updated_at'] ?? '—')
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
                                versions,
                                studyTitle: s['title']?.toString());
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

  String _qaLabel(String raw) {
    switch (raw.toLowerCase()) {
      case 'pass':
      case 'passed':
      case 'approved':
      case 'ok':
        return tr('Validé');
      case 'warn':
      case 'warning':
        return tr('À vérifier');
      case 'fail':
      case 'failed':
      case 'blocked':
        return tr('Incomplet');
      default:
        return raw;
    }
  }

  void _showVersionHistoryDialog(
      String projectId, String studyId, List<Map<String, dynamic>> versions,
      {String? studyTitle}) {
    final headerTitle = (studyTitle != null && studyTitle.trim().isNotEmpty)
        ? studyTitle.trim()
        : tr('Étude PDF');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Versions — {v1}', {'v1': headerTitle})),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ...versions.map((v) {
                  final vNum = (v['version_number'] as num).toInt();
                  final rawQa = (v['validation'] as Map?)?['overall_status']
                          ?.toString() ??
                      '—';
                  final qaStatus = _qaLabel(rawQa);
                  final rawDate = v['created_at']?.toString() ?? '';
                  final dateLabel =
                      rawDate.length >= 10 ? rawDate.substring(0, 10) : rawDate;
                  final avail = v['artifact_available'] == true;
                  return ListTile(
                    dense: true,
                    title: Text(tr('Version {v1} · Statut : {v2}',
                        {'v1': vNum, 'v2': qaStatus})),
                    subtitle: Text(dateLabel),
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

  void _update(VoidCallback fn) => setState(fn);
}
