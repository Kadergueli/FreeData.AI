import 'dart:async';
import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/fd_theme.dart';
import '../core/models/chat_models.dart';
import '../core/utils/file_picker.dart';
import '../core/utils/formatters.dart';
import '../core/utils/pdf_download.dart';
import '../services/api_service.dart';
import '../services/conversation_storage.dart';
import '../widgets/chat/chat_widgets.dart';
import '../core/utils/document_limits.dart';
import '../core/utils/error_text.dart';
import '../l10n/app_locale.dart';

class ChatScreen extends StatefulWidget {
  final ApiService apiService;
  final String? conversationId;
  final VoidCallback? onConversationUpdated;
  final String? initialPrompt;
  final Map<String, dynamic>? initialStudyContext;
  final VoidCallback? onPromptHandled;
  final Future<bool> Function()? onRequireAuth;
  final Future<PickedDocumentFile?> Function()? onPickDocument;
  final Map<String, dynamic>? activeProject;
  final VoidCallback? onOpenProjects;

  const ChatScreen({
    super.key,
    required this.apiService,
    this.conversationId,
    this.onConversationUpdated,
    this.initialPrompt,
    this.initialStudyContext,
    this.onPromptHandled,
    this.onRequireAuth,
    this.onPickDocument,
    this.activeProject,
    this.onOpenProjects,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _QuickAction {
  final IconData icon;
  final String label;
  final String prompt;

  const _QuickAction({
    required this.icon,
    required this.label,
    required this.prompt,
  });
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  ConversationThread? _thread;
  bool _loading = false;
  // Flux de réponse en cours : permet d'arrêter la génération sans perdre le texte déjà reçu.
  StreamSubscription<Map<String, dynamic>>? _streamSub;
  Completer<void>? _streamDone;
  Timer? _streamFlushTimer;
  bool _stopRequested = false;
  bool _uploadingDoc = false;
  List<Map<String, dynamic>> _userDocuments = const [];
  String? _documentsError;
  String? _lastDocsScopeKey;
  String? _lastPrompt;
  Map<String, dynamic>? _initialStudyContext;
  String _selectedDomain = 'auto';

  static List<Map<String, String>> get _domainChoices => [
        // « auto » (et non null) : un PopupMenuItem de valeur null n'appelle jamais onSelected.
        {'id': 'auto', 'label': tr('Auto (Tchad)')},
        {'id': 'markets_and_prices', 'label': tr('Marchés & Prix')},
        {'id': 'agriculture', 'label': tr('Agriculture')},
      ];

  static List<_QuickAction> get _quickActions => [
        _QuickAction(
          icon: Icons.show_chart_rounded,
          label: tr('Prévision Mil · N\'Djamena'),
          prompt: tr('Quelle est la prévision du prix du mil à N\'Djamena ?'),
        ),
        _QuickAction(
          icon: Icons.eco_outlined,
          label: tr('Climat & cultures · Moundou'),
          prompt: tr(
              'Analyse les conditions agro-climatiques actuelles autour de Moundou.'),
        ),
        _QuickAction(
          icon: Icons.shield_outlined,
          label: tr('Crédit 3M FCFA · Salamat'),
          prompt: tr(
              'Évalue le risque de financer 3 millions de FCFA de mil au Salamat.'),
        ),
        _QuickAction(
          icon: Icons.warning_amber_rounded,
          label: tr('Alertes de hausse (>15%)'),
          prompt: tr('Quelles sont les alertes de hausse de prix actuelles ?'),
        ),
      ];

  static _QuickAction get _proQuickAction => _QuickAction(
        icon: Icons.calendar_month_rounded,
        label: tr('Saisonnalité & Stockage · Mil'),
        prompt: tr(
            'Quel est le meilleur mois pour acheter, stocker et revendre du mil au Salamat ?'),
      );

  /// Sauvegarde locale tolérante : si le stockage du navigateur est plein ou indisponible, la conversation reste
  /// affichée en mémoire et l'envoi n'est jamais bloqué (sinon le spinner tournerait indéfiniment).
  Future<void> _safeSave(ConversationThread thread) async {
    try {
      await LocalConversationStorage.instance.saveConversation(thread);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(
          content: Text(tr(
              'Stockage local plein ou indisponible : cette conversation n’a pas pu être sauvegardée.')),
        ));
    }
  }

  Future<void> _loadDefaultDomain() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('fd_pref_domain');
      if (!mounted || saved == null) return;
      if (_domainChoices.any((d) => d['id'] == saved)) {
        setState(() => _selectedDomain = saved);
      }
    } catch (_) {}
  }

  String? _activeProjectId() {
    final eff = _effectiveProject();
    final pid = _thread?.projectId ?? eff?['project_id']?.toString();
    return (pid != null && pid.trim().isNotEmpty) ? pid.trim() : null;
  }

  String _computeDocsScopeKey() {
    final uid = widget.apiService.authUser?['user_id']?.toString() ?? '';
    return '${widget.apiService.isAuthenticated}|${widget.apiService.hasExplicitPremiumKey}|$uid|${_activeProjectId() ?? ''}';
  }

  Future<void> _setSelectedDomain(String value) async {
    if (!_domainChoices.any((domain) => domain['id'] == value)) return;
    if (mounted) setState(() => _selectedDomain = value);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('fd_pref_domain', value);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(
          content: Text(
            tr('Le domaine est sélectionné, mais sa préférence n’a pas pu être sauvegardée.'),
          ),
        ));
    }
  }

  Future<void> _loadUserDocuments() async {
    _lastDocsScopeKey = _computeDocsScopeKey();
    if (!widget.apiService.isAuthenticated &&
        !widget.apiService.hasExplicitPremiumKey) {
      if (mounted && (_userDocuments.isNotEmpty || _documentsError != null)) {
        setState(() {
          _userDocuments = const [];
          _documentsError = null;
        });
      }
      return;
    }
    try {
      final docs = await widget.apiService
          .listUserDocuments(projectId: _activeProjectId());
      if (!mounted) return;
      setState(() {
        _userDocuments = docs;
        _documentsError = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _documentsError = tr(
            'Impossible de charger vos documents. Vérifiez votre connexion puis réessayez.');
      });
    }
  }

  String _friendlyUploadError(Object e) {
    if (e is TimeoutException) {
      return tr(
          'Envoi trop long (réseau lent). Réessayez avec une meilleure connexion ou un fichier plus léger.');
    }
    final msg = errText(e);
    if (msg.contains('SocketException') ||
        msg.contains('ClientException') ||
        msg.contains('Failed to fetch')) {
      return tr(
          'Connexion perdue pendant l\'envoi. Vérifiez votre réseau puis réessayez.');
    }
    return msg;
  }

  Future<void> _handleAttachDocument() async {
    if (_uploadingDoc) return;
    if (widget.onRequireAuth != null &&
        !widget.apiService.isAuthenticated &&
        !widget.apiService.hasExplicitPremiumKey) {
      final ok = await widget.onRequireAuth!();
      if (!mounted || !ok) return;
      // Sur mobile, le navigateur n'ouvre le sélecteur de fichiers que dans un
      // geste direct de l'utilisateur : après la boîte de connexion le geste est
      // perdu. On demande donc un second appui plutôt que d'échouer en silence.
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(
          content: Text(tr(
              'Connecté. Touchez de nouveau le trombone pour choisir votre fichier.')),
        ));
      return;
    }

    final picker = widget.onPickDocument ?? pickUserDocumentFile;
    final picked = await picker();
    if (picked == null || !mounted) return;
    final sizeProblem = documentSizeProblem(picked.name, picked.bytes.length);
    if (sizeProblem != null) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(sizeProblem)));
      return;
    }

    setState(() => _uploadingDoc = true);
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(tr('Indexation sémantique en cours pour « {v1} »…',
              {'v1': picked.name})),
        ),
      );
    try {
      await _uploadPickedFileWithProgressiveIndexing(picked, chunkOffset: 0);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            backgroundColor: FDTheme.danger,
            content: Text(_friendlyUploadError(e)),
            duration: const Duration(seconds: 6),
          ),
        );
    } finally {
      if (mounted) setState(() => _uploadingDoc = false);
    }
  }

  Future<void> _uploadPickedFileWithProgressiveIndexing(
    PickedDocumentFile picked, {
    required int chunkOffset,
    String? docId,
  }) async {
    final uploaded = await widget.apiService.uploadUserDocument(
      filename: picked.name,
      bytes: picked.bytes,
      mimeType: picked.mimeType,
      projectId: _activeProjectId(),
      chunkOffset: chunkOffset,
      docId: docId,
    );
    await _loadUserDocuments();
    if (!mounted) return;
    final chunksCount = uploaded['chunks_count'] ?? 1;
    final isTruncated = uploaded['truncated'] == true;
    final nextOffset = uploaded['next_offset'];
    final warning = uploaded['indexing_warning']?.toString();
    final isDuplicate = uploaded['duplicate'] == true;

    final msg = isDuplicate
        ? tr('Document « {v1} » déjà indexé dans cet espace.',
            {'v1': picked.name})
        : (isTruncated && warning != null && warning.isNotEmpty)
            ? warning
            : tr(
                'Document privé « {v1} » indexé ({v2} segments). Posez votre question !',
                {'v1': picked.name, 'v2': chunksCount});

    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          backgroundColor: isTruncated ? FDTheme.blue : FDTheme.greenDark,
          content: Text(msg),
          duration: Duration(seconds: isTruncated ? 8 : 4),
          action: (isTruncated && nextOffset is int)
              ? SnackBarAction(
                  label: tr('Poursuivre'),
                  textColor: Colors.white,
                  onPressed: () {
                    _uploadPickedFileWithProgressiveIndexing(
                      picked,
                      chunkOffset: nextOffset,
                      docId: uploaded['doc_id']?.toString(),
                    ).catchError((_) {});
                  },
                )
              : null,
        ),
      );
    if (chunkOffset == 0 && _controller.text.trim().isEmpty) {
      setState(() {
        _controller.text = tr(
            'Analyse mon document « {v1} » et résume les points clés.',
            {'v1': picked.name});
      });
    }
  }

  Future<void> _deleteUserDocument(String docId, String filename) async {
    try {
      await widget.apiService.deleteUserDocument(docId);
      if (!mounted) return;
      setState(() {
        _userDocuments =
            _userDocuments.where((d) => d['doc_id'] != docId).toList();
      });
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content:
                Text(tr('Document privé « {v1} » supprimé.', {'v1': filename})),
            duration: const Duration(seconds: 2),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(errText(e))));
    }
  }

  @override
  void initState() {
    super.initState();
    _initialStudyContext = widget.initialStudyContext;
    // Pré-réveil silencieux Render (partagé via le cache getMetadata)
    widget.apiService.getMetadata().catchError((_) => <String, dynamic>{});
    _loadConversation(widget.conversationId);
    _loadDefaultDomain();
    _loadUserDocuments();

    if (widget.initialPrompt != null && widget.initialPrompt!.isNotEmpty) {
      final promptToSend = widget.initialPrompt!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.onPromptHandled?.call();
        _sendOrKeep(promptToSend);
      });
    }
  }

  @override
  void didUpdateWidget(covariant ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.conversationId != oldWidget.conversationId ||
        (widget.initialPrompt != null &&
            widget.initialPrompt != oldWidget.initialPrompt)) {
      _initialStudyContext = widget.initialStudyContext;
    }
    if (oldWidget.conversationId != widget.conversationId) {
      _loadConversation(widget.conversationId);
    }
    if (_computeDocsScopeKey() != _lastDocsScopeKey) {
      _loadUserDocuments();
    }
    if (widget.initialPrompt != null &&
        widget.initialPrompt!.isNotEmpty &&
        widget.initialPrompt != oldWidget.initialPrompt) {
      final promptToSend = widget.initialPrompt!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.onPromptHandled?.call();
        _sendOrKeep(promptToSend);
      });
    }
  }

  @override
  void dispose() {
    _streamFlushTimer?.cancel();
    _streamSub?.cancel();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadConversation(String? id) async {
    if (id != null &&
        _thread?.id == id &&
        (_thread?.messages.isNotEmpty ?? false)) {
      return;
    }

    if (_thread != null && id != _thread!.id) {
      _lastPrompt = null;
      if (widget.initialPrompt == null || widget.initialPrompt!.isEmpty) {
        _controller.clear();
      }
    }

    final now = DateTime.now();
    final activePid = widget.activeProject?['project_id']?.toString();
    final activePname = widget.activeProject?['name']?.toString();
    setState(() {
      _loading = false;
      if (id != null && _thread?.id != id) {
        _thread = ConversationThread(
          id: id,
          title: tr('Nouvelle conversation'),
          createdAt: now,
          updatedAt: now,
          projectId: activePid,
          projectName: activePname,
        );
      }
    });

    if (id != null) {
      final found = await LocalConversationStorage.instance.getConversation(id);
      if (!mounted || widget.conversationId != id) return;
      if (_thread?.id == id && (_thread?.messages.isNotEmpty ?? false)) return;

      if (found != null) {
        setState(() => _thread = found);
        _ensureProjectLoaded(found.projectId);
        if (_computeDocsScopeKey() != _lastDocsScopeKey) {
          _loadUserDocuments();
        }
        _scrollToBottom();
      } else {
        _ensureProjectLoaded(activePid);
      }
      return;
    }

    // Sinon, charger la plus récente active ou préparer un brouillon vide en mémoire
    final conversations =
        await LocalConversationStorage.instance.loadConversations();
    if (!mounted || widget.conversationId != null) return;

    if (conversations.isNotEmpty) {
      setState(() => _thread = conversations.first);
      _ensureProjectLoaded(conversations.first.projectId);
    } else {
      final draft = await LocalConversationStorage.instance.createConversation(
        projectId: activePid,
        projectName: activePname,
      );
      if (!mounted || widget.conversationId != null) return;
      setState(() => _thread = draft);
      _ensureProjectLoaded(activePid);
    }
    _scrollToBottom();
  }

  void _scrollToBottom({
    bool animate = true,
    bool onlyIfNearBottom = false,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final pos = _scrollController.position;
      if (onlyIfNearBottom && (pos.maxScrollExtent - pos.pixels) > 120) {
        return;
      }
      if (animate) {
        _scrollController.animateTo(
          pos.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      } else {
        _scrollController.jumpTo(pos.maxScrollExtent);
      }
    });
  }

  String _titleFromPrompt(String prompt) {
    final normalized = prompt.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.length <= 30) return normalized;
    return '${normalized.substring(0, 27)}...';
  }

  List<Map<String, dynamic>> _extractSources(Map<String, dynamic> response) {
    List<Map<String, dynamic>> normalize(dynamic value) {
      if (value is! List) return const [];
      return value.whereType<Map>().map((item) {
        return item.map<String, dynamic>(
          (key, value) => MapEntry(key.toString(), value),
        );
      }).toList();
    }

    final direct = normalize(response['sources']);
    if (direct.isNotEmpty) return direct;
    final metadata = response['metadata'];
    if (metadata is Map) return normalize(metadata['sources']);
    return const [];
  }

  Map<String, dynamic>? _loadedProject;
  String? _loadedProjectId;

  Future<void> _ensureProjectLoaded(String? projectId) async {
    final pid = projectId?.trim();
    if (pid == null || pid.isEmpty) {
      if (_loadedProject != null && mounted) {
        setState(() {
          _loadedProject = null;
          _loadedProjectId = null;
        });
      }
      return;
    }
    if (widget.activeProject != null &&
        widget.activeProject!['project_id']?.toString() == pid) {
      if (_loadedProjectId != pid && mounted) {
        setState(() {
          _loadedProject = Map<String, dynamic>.from(widget.activeProject!);
          _loadedProjectId = pid;
        });
      }
      return;
    }
    if (_loadedProjectId == pid && _loadedProject != null) return;
    try {
      final full = await widget.apiService.getProject(pid);
      if (!mounted) return;
      setState(() {
        _loadedProject = full;
        _loadedProjectId = pid;
      });
    } catch (_) {}
  }

  Map<String, dynamic>? _effectiveProject() {
    final threadPid = _thread?.projectId;
    if (threadPid != null && threadPid.isNotEmpty) {
      if (_loadedProject != null &&
          _loadedProject!['project_id']?.toString() == threadPid) {
        return _loadedProject;
      }
      if (widget.activeProject != null &&
          widget.activeProject!['project_id']?.toString() == threadPid) {
        return widget.activeProject;
      }
      return {
        'project_id': threadPid,
        'name': _thread?.projectName ?? tr('Projet PRO'),
      };
    }
    if (widget.activeProject != null &&
        (_thread == null || _thread!.messages.isEmpty)) {
      return widget.activeProject;
    }
    return null;
  }

  Map<String, dynamic>? _latestStudyContext() {
    final msgs = _thread?.messages;
    if (msgs != null) {
      for (var i = msgs.length - 1; i >= 0; i--) {
        final cs = msgs[i].metadata['client_state'];
        if (cs is Map && cs['study_context'] is Map) {
          return Map<String, dynamic>.from(cs['study_context'] as Map);
        }
      }
    }
    final proj = _effectiveProject();
    if (proj != null && proj['study_context'] is Map) {
      return Map<String, dynamic>.from(proj['study_context'] as Map);
    }
    return null;
  }

  /// Arrête la génération en cours ; le texte déjà reçu est conservé.
  void _stopGeneration() {
    if (!_loading) return;
    _stopRequested = true;
    _streamSub?.cancel();
    final done = _streamDone;
    if (done != null && !done.isCompleted) done.complete();
  }

  /// Message calme et lisible : jamais de détail technique, d'URL ni de code.
  String _friendlyChatError(Object e) {
    if (e is ApiHttpException && e.statusCode == 429) {
      return tr(
          'Vous avez envoyé beaucoup de messages en peu de temps. Patientez environ une minute, puis réessayez.');
    }
    if (e is ApiHttpException && (e.statusCode == 401 || e.statusCode == 403)) {
      return tr(
          'Votre session a expiré ou l’accès est refusé. Reconnectez-vous, puis réessayez.');
    }
    if (e is ApiHttpException && e.statusCode >= 500) {
      return tr(
          'Le service est momentanément indisponible. Réessayez dans un instant.');
    }
    final text = errText(e);
    // Un texte qui contient un code HTTP ou un détail technique n'est jamais montré tel quel.
    if (RegExp(r'\b(4\d\d|5\d\d)\b|Exception|Instance of|Failed to fetch')
        .hasMatch(text)) {
      return tr('La réponse n’a pas pu aboutir. Réessayez dans un instant.');
    }
    return text;
  }

  /// Rejoue la dernière question sans dupliquer le message de l'utilisateur dans le fil.
  Future<void> _retryLastPrompt() async {
    final prompt = _lastPrompt;
    final thread = _thread;
    if (prompt == null || thread == null || _loading) return;
    final msgs = [...thread.messages];
    if (msgs.isNotEmpty && msgs.last.role != 'user') msgs.removeLast();
    if (msgs.isNotEmpty &&
        msgs.last.role == 'user' &&
        msgs.last.text.trim() == prompt) {
      msgs.removeLast();
    }
    setState(() => _thread = thread.copyWith(messages: msgs));
    await _sendMessage(prompt);
  }

  /// Si une réponse est en cours, le prompt entrant est placé dans le champ de saisie
  /// au lieu d'être abandonné en silence.
  void _sendOrKeep(String prompt) {
    if (_loading) {
      setState(() => _controller.text = prompt);
      return;
    }
    _sendMessage(prompt);
  }

  Future<void> _sendMessage(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || _loading) return;

    if (widget.onRequireAuth != null &&
        !widget.apiService.isAuthenticated &&
        !widget.apiService.hasExplicitPremiumKey) {
      final authenticated = await widget.onRequireAuth!();
      if (!mounted || !authenticated) {
        if (mounted && _controller.text.trim().isEmpty) {
          _controller.text = trimmed;
        }
        return;
      }
    }

    if (_thread == null) {
      _thread = await LocalConversationStorage.instance.createConversation();
      if (!mounted) return;
    }

    _lastPrompt = trimmed;
    _controller.clear();

    final userMessage = ChatMessage.user(trimmed);
    final currentThread = _thread!;
    final targetThreadId = currentThread.id;
    final updatedMessages = [...currentThread.messages, userMessage];

    final nextTitle = isDefaultConversationTitle(currentThread.title)
        ? _titleFromPrompt(trimmed)
        : currentThread.title;

    final updatedThread = currentThread.copyWith(
      title: nextTitle,
      updatedAt: DateTime.now(),
      messages: updatedMessages,
    );

    setState(() {
      _thread = updatedThread;
      _loading = true;
    });
    _scrollToBottom();
    await _safeSave(updatedThread);
    widget.onConversationUpdated?.call();

    try {
      final validPrevious = currentThread.messages
          .where((m) => m.metadata['error'] != true && m.text.trim().isNotEmpty)
          .toList();
      final historySlice = validPrevious.length > 8
          ? validPrevious.sublist(validPrevious.length - 8)
          : validPrevious;
      final recentHistory = historySlice
          .map((m) => <String, String>{
                'role': m.role == 'assistant' ? 'assistant' : 'user',
                'content': m.text,
              })
          .toList();

      final activePid = _activeProjectId();
      final tierVal = widget.apiService.hasPremiumKey ? 'premium' : 'free';
      Map<String, dynamic> response = const {};
      if (_selectedDomain == 'auto') {
        final streamedBuffer = StringBuffer();
        _stopRequested = false;
        Object? streamError;
        final done = Completer<void>();
        _streamDone = done;
        var lastFlushAt = 0;
        void flushStreamText() {
          _streamFlushTimer?.cancel();
          _streamFlushTimer = null;
          if (!mounted || _thread?.id != targetThreadId) return;
          lastFlushAt = DateTime.now().millisecondsSinceEpoch;
          final partialMsg = ChatMessage.assistant(
            text: streamedBuffer.toString(),
            sources: const [],
            metadata: const {'streaming': true, 'error': false},
          );
          setState(() {
            _thread = updatedThread.copyWith(
              updatedAt: DateTime.now(),
              messages: [...updatedMessages, partialMsg],
            );
          });
          _scrollToBottom(animate: false, onlyIfNearBottom: true);
        }

        late final StreamSubscription<Map<String, dynamic>> sub;
        sub = widget.apiService
            .streamChatMessage(
          trimmed,
          history: recentHistory,
          tier: tierVal,
          studyContext: _latestStudyContext() ?? _initialStudyContext,
          projectId: activePid,
        )
            .listen(
          (evt) {
            if (!mounted) return;
            final evtName = evt['event']?.toString() ?? '';
            final evtData = evt['data'];
            if (evtName == 'delta' &&
                evtData is Map &&
                evtData['text'] != null) {
              streamedBuffer.write(evtData['text'].toString());
              if (_thread?.id == targetThreadId) {
                final nowMs = DateTime.now().millisecondsSinceEpoch;
                if (lastFlushAt == 0 || (nowMs - lastFlushAt) >= 60) {
                  flushStreamText();
                } else if (_streamFlushTimer == null ||
                    !_streamFlushTimer!.isActive) {
                  _streamFlushTimer = Timer(
                    Duration(milliseconds: 60 - (nowMs - lastFlushAt)),
                    flushStreamText,
                  );
                }
              }
            } else if (evtName == 'done' && evtData is Map) {
              response = Map<String, dynamic>.from(evtData);
            }
          },
          onError: (Object err, StackTrace st) {
            _streamFlushTimer?.cancel();
            _streamFlushTimer = null;
            streamError = err;
            if (!done.isCompleted) done.complete();
          },
          onDone: () {
            _streamFlushTimer?.cancel();
            _streamFlushTimer = null;
            if (!done.isCompleted) done.complete();
          },
          cancelOnError: true,
        );
        _streamSub = sub;
        await done.future;
        _streamFlushTimer?.cancel();
        _streamFlushTimer = null;
        if (identical(_streamSub, sub)) _streamSub = null;
        if (identical(_streamDone, done)) _streamDone = null;
        if (!mounted) return;

        final partialText = streamedBuffer.toString().trim();
        if (response.isEmpty && partialText.isNotEmpty) {
          // Arrêt volontaire ou flux coupé : on garde ce qui a été reçu, sans rejouer la requête.
          final interrupted = ChatMessage.assistant(
            text: partialText,
            metadata: {
              'error': false,
              'interrupted': true,
              'interrupted_by_user': _stopRequested,
            },
          );
          final finalThread = updatedThread.copyWith(
            updatedAt: DateTime.now(),
            messages: [...updatedMessages, interrupted],
          );
          await _safeSave(finalThread);
          widget.onConversationUpdated?.call();
          if (!mounted) return;
          if (_thread?.id == targetThreadId) {
            setState(() {
              _thread = finalThread;
              _loading = false;
            });
            _scrollToBottom();
          }
          return;
        }
        if (_stopRequested && response.isEmpty) {
          // Arrêt avant le premier mot : on retire simplement l'indicateur.
          if (_thread?.id == targetThreadId) {
            setState(() {
              _thread = updatedThread;
              _loading = false;
            });
          }
          return;
        }
        if (streamError != null && response.isEmpty) {
          throw streamError!;
        }
        if (response.isEmpty) {
          response = await widget.apiService.sendChatMessage(
            trimmed,
            history: recentHistory,
            tier: tierVal,
            studyContext: _latestStudyContext() ?? _initialStudyContext,
            projectId: activePid,
          );
        }
      } else {
        response = await widget.apiService.sendPlatformChatMessage(
          trimmed,
          domain: _selectedDomain,
          history: recentHistory,
          tier: tierVal,
          studyContext: _latestStudyContext() ?? _initialStudyContext,
          projectId: activePid,
        );
      }

      final raw = Map<String, dynamic>.from(response);
      final reply = raw['reply']?.toString() ??
          raw['message']?.toString() ??
          tr('Réponse reçue.');

      final assistantMessage = ChatMessage.assistant(
        text: reply,
        sources: _extractSources(raw),
        metadata: {
          'intent': raw['intent'] ?? '',
          'summary': raw['summary'] ?? raw['analysis'],
          'table': raw['table'] ?? raw['data'] ?? raw['results'],
          'chart': raw['chart'] ?? raw['chart_data'],
          if (raw['client_state'] is Map) 'client_state': raw['client_state'],
          if (raw['follow_ups'] is List) 'follow_ups': raw['follow_ups'],
          if (raw['disclaimer'] != null)
            'disclaimer': raw['disclaimer'].toString(),
          'error': false,
        },
      );

      final finalThread = updatedThread.copyWith(
        updatedAt: DateTime.now(),
        messages: [...updatedMessages, assistantMessage],
      );

      await _safeSave(finalThread);
      widget.onConversationUpdated?.call();

      // Resynchroniser automatiquement le StudyContext mis à jour dans le projet actif (silencieux)
      final effProj = _effectiveProject();
      final pid = finalThread.projectId ?? effProj?['project_id']?.toString();
      final newCtx = raw['client_state'] is Map
          ? (raw['client_state'] as Map)['study_context']
          : null;
      if (pid != null &&
          pid.isNotEmpty &&
          newCtx is Map &&
          widget.apiService.can('projects')) {
        final ctxMap = Map<String, dynamic>.from(newCtx);
        widget.apiService
            .updateProject(pid, studyContext: ctxMap)
            .then((updatedProj) {
          if (mounted && _loadedProjectId == pid) {
            setState(() => _loadedProject = updatedProj);
          }
        }).catchError((_) {});
      }

      if (!mounted) return;
      if (_thread?.id == targetThreadId) {
        setState(() {
          _thread = finalThread;
          _loading = false;
        });
        _scrollToBottom();
      }
    } catch (e) {
      _streamSub?.cancel();
      _streamSub = null;
      _streamDone = null;
      final errorText = _friendlyChatError(e);

      final errorMessage = ChatMessage.assistant(
        text: errorText,
        metadata: {'error': true},
      );

      final finalThread = updatedThread.copyWith(
        updatedAt: DateTime.now(),
        messages: [...updatedMessages, errorMessage],
      );

      await _safeSave(finalThread);
      widget.onConversationUpdated?.call();
      if (!mounted) return;
      if (_thread?.id == targetThreadId) {
        setState(() {
          _thread = finalThread;
          _loading = false;
        });
        _scrollToBottom();
      }
    }
  }

  Future<void> _toggleSaveLibrary() async {
    if (_thread == null || _thread!.messages.isEmpty) return;
    final next = !_thread!.isSavedInLibrary;
    final updated =
        _thread!.copyWith(isSavedInLibrary: next, updatedAt: DateTime.now());
    setState(() => _thread = updated);
    await LocalConversationStorage.instance.saveConversation(updated);
    widget.onConversationUpdated?.call();

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(next
            ? tr('Conversation ajoutée à la Library')
            : tr('Conversation retirée de la Library')),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Widget _buildActiveProjectBanner() {
    final proj = _effectiveProject();
    if (proj == null) return const SizedBox.shrink();
    final name = proj['name']?.toString().trim() ?? tr('Projet PRO');
    final ctx = proj['study_context'];
    final chips = <String>[];
    if (ctx is Map) {
      final prod = ctx['product_activity'];
      if (prod is Map &&
          (prod['commodity']?.toString().trim().isNotEmpty ?? false)) {
        chips.add(commodityLabelFr(prod['commodity'].toString()));
      }
      final geo = ctx['geography'];
      if (geo is Map) {
        final orig = geo['origin_province']?.toString().trim() ?? '';
        final dest = geo['dest_province']?.toString().trim() ?? '';
        if (orig.isNotEmpty && dest.isNotEmpty) {
          chips.add('$orig → $dest');
        } else if (orig.isNotEmpty) {
          chips.add(orig);
        }
      }
      final bud = ctx['budget_and_assumptions'];
      if (bud is Map && bud['capital_xaf'] is num) {
        chips.add(tr('{v1} FCFA',
            {'v1': formatXaf((bud['capital_xaf'] as num).toDouble())}));
      }
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: const BoxDecoration(
        color: FDTheme.blueSoft,
        border: Border(bottom: BorderSide(color: FDTheme.line)),
      ),
      child: Row(
        children: [
          const Icon(Icons.folder_special_rounded,
              size: 16, color: FDTheme.blue),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              chips.isEmpty
                  ? tr('Projet actif : {v1}', {'v1': name})
                  : tr('Projet : {v1} · {v2}',
                      {'v1': name, 'v2': chips.join(' · ')}),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: AppText.body,
                fontWeight: FontWeight.w600,
                color: FDTheme.ink,
              ),
            ),
          ),
          if (widget.onOpenProjects != null)
            TextButton(
              onPressed: widget.onOpenProjects,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                tr('Ouvrir le dossier'),
                style: TextStyle(
                    fontSize: AppText.caption, fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final messages = _thread?.messages ?? const <ChatMessage>[];

    return ColoredBox(
      color: Colors.white,
      child: Column(
        children: [
          _buildActiveProjectBanner(),
          Expanded(
            child: messages.isEmpty
                ? _buildEmptyState()
                : _buildConversationState(messages),
          ),
          _buildInputBar(messages),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    final activeProj = _effectiveProject();
    final actions = widget.apiService.can('advanced_analytics')
        ? <_QuickAction>[..._quickActions.take(3), _proQuickAction]
        : _quickActions;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                activeProj != null
                    ? tr('Projet « {v1} »', {'v1': activeProj['name'] ?? 'PRO'})
                    : tr('Que souhaitez-vous analyser ?'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                  color: FDTheme.ink,
                ),
              ),
              if (activeProj != null) ...[
                const SizedBox(height: 8),
                Text(
                  tr('Vos paramètres métier et documents de ce dossier sont pris en compte automatiquement.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: AppText.bodyLarge,
                    color: FDTheme.muted,
                    height: 1.4,
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (var i = 0; i < actions.length; i++)
                    _buildQuickActionButton(
                      actions[i],
                      isPro: widget.apiService.can('advanced_analytics') &&
                          i == actions.length - 1,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuickActionButton(_QuickAction action, {bool isPro = false}) {
    return Material(
      color: isPro ? FDTheme.greenSoft : FDTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
            color: isPro ? FDTheme.greenBorder : FDTheme.line, width: 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => _sendMessage(action.prompt),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(action.icon,
                  size: 16, color: isPro ? FDTheme.green : FDTheme.blue),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  action.label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppText.bodyLarge,
                    fontWeight: FontWeight.w500,
                    color: isPro ? FDTheme.greenDark : FDTheme.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConversationState(List<ChatMessage> messages) {
    final isSaved = _thread?.isSavedInLibrary ?? false;
    final lastAssistantIndex = messages.lastIndexWhere((m) => m.role != 'user');

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView.builder(
          controller: _scrollController,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          itemCount: messages.length + (_loading ? 1 : 0),
          itemBuilder: (context, index) {
            if (index == messages.length && _loading) {
              // Dès que du texte arrive, le texte lui-même montre la progression.
              final streaming = messages.isNotEmpty &&
                  messages.last.role != 'user' &&
                  messages.last.metadata['streaming'] == true;
              return streaming
                  ? const SizedBox.shrink()
                  : const LoadingIndicator();
            }
            final msg = messages[index];
            if (msg.role == 'user') {
              return UserMessageBubble(message: msg);
            } else {
              return AssistantMessage(
                message: msg,
                isSavedInLibrary: isSaved,
                showSaveButton: index == lastAssistantIndex,
                onRetry: _lastPrompt != null ? _retryLastPrompt : null,
                onRegenerate: (index == lastAssistantIndex &&
                        _lastPrompt != null &&
                        !_loading)
                    ? _retryLastPrompt
                    : null,
                onFeedback: (index == lastAssistantIndex &&
                        msg.metadata['error'] != true &&
                        msg.metadata['streaming'] != true)
                    ? (rating) => widget.apiService.submitFeedback(
                          feature: 'ai_response',
                          rating: rating,
                          category: 'chat_thumbs',
                        )
                    : null,
                onSaveToLibrary: _toggleSaveLibrary,
              );
            }
          },
        ),
      ),
    );
  }

  Future<void> _exportMarketStudyPdf(
      Map<String, dynamic> kp, List<String> instructions) async {
    final comm = kp['commodity']?.toString() ?? '';
    final orig = kp['origin_province']?.toString() ?? '';
    final cap = (kp['capital_xaf'] as num?)?.toDouble() ?? 0;
    if (comm.isEmpty || orig.isEmpty || cap <= 0) return;

    final effProj = _effectiveProject();
    final activePid = _thread?.projectId ?? effProj?['project_id']?.toString();

    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(
          content: Text(activePid != null && activePid.isNotEmpty
              ? tr('Génération et enregistrement du PDF PRO dans le projet...')
              : tr('Génération du dossier PDF PRO en cours...'))));
    try {
      if (activePid != null && activePid.isNotEmpty) {
        final created = await widget.apiService.createProjectStudy(
          activePid,
          commodity: comm,
          originProvince: orig,
          destProvince: kp['dest_province']?.toString(),
          capitalXaf: cap,
          promoterName: kp['promoter_name']?.toString(),
        );
        final studyId = created['study_id']?.toString() ?? '';
        final vNum = (created['version_number'] as num?)?.toInt() ?? 1;
        if (studyId.isNotEmpty) {
          final bytes = await widget.apiService
              .downloadStudyVersionPdf(activePid, studyId, vNum);
          triggerPdfDownload(bytes, 'freedata_${studyId}_v$vNum.pdf');
        }
        widget.onConversationUpdated?.call();
        if (!mounted) return;
        ScaffoldMessenger.maybeOf(context)
          ?..clearSnackBars()
          ..showSnackBar(SnackBar(
              content: Text(tr(
                  'Étude PDF enregistrée dans le projet (v{v1}) et téléchargée.',
                  {'v1': vNum}))));
      } else {
        final bytes = await widget.apiService.downloadMarketStudyPdf(
          commodity: comm,
          originProvince: orig,
          destProvince: kp['dest_province']?.toString(),
          capitalXaf: cap,
          transportCostPerKg: (kp['transport_cost_per_kg'] as num?)?.toDouble(),
          promoterName: kp['promoter_name']?.toString(),
          userInstructions: instructions,
          studyContext: _latestStudyContext(),
        );
        final slug = comm.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
        triggerPdfDownload(bytes, 'freedata_etude_$slug.pdf');
        if (!mounted) return;
        ScaffoldMessenger.maybeOf(context)
          ?..clearSnackBars()
          ..showSnackBar(
              SnackBar(content: Text(tr('Étude PDF PRO téléchargée.'))));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(errText(e))));
    }
  }

  String _selectedDomainLabel() {
    for (final item in _domainChoices) {
      if (item['id'] == _selectedDomain) return item['label'] ?? tr('Auto');
    }
    return tr('Auto');
  }

  Widget _buildInputBar(List<ChatMessage> messages) {
    final lastAssistant = messages.isNotEmpty && !_loading
        ? messages.lastWhere(
            (m) => m.role == 'assistant' && m.metadata['error'] != true,
            orElse: () => ChatMessage.assistant(text: ''),
          )
        : null;
    final rawFollowUps = lastAssistant?.metadata['follow_ups'];
    final followUps = rawFollowUps is List
        ? rawFollowUps
            .map((e) => e.toString())
            .where((s) => s.trim().isNotEmpty)
            .take(3)
            .toList()
        : <String>[];
    final stateMap = lastAssistant?.metadata['client_state'] is Map
        ? Map<String, dynamic>.from(
            lastAssistant!.metadata['client_state'] as Map)
        : const <String, dynamic>{};
    final kp = stateMap['known_params'] is Map
        ? Map<String, dynamic>.from(stateMap['known_params'] as Map)
        : const <String, dynamic>{};
    final instructions = stateMap['user_instructions'] is List
        ? (stateMap['user_instructions'] as List)
            .map((e) => e.toString())
            .toList()
        : <String>[];
    final canExportPdf = widget.apiService.can('agro_pdf') &&
        kp['commodity'] != null &&
        kp['origin_province'] != null &&
        kp['capital_xaf'] != null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Container(
            decoration: BoxDecoration(
              color: FDTheme.surface,
              border: Border.all(color: FDTheme.borderStrong, width: 1),
              borderRadius: BorderRadius.circular(24),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x0C0F172A),
                  blurRadius: 14,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_userDocuments.isNotEmpty) ...[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: _userDocuments.take(6).map((doc) {
                        final docId = doc['doc_id']?.toString() ?? '';
                        final fname =
                            doc['filename']?.toString() ?? 'Document.pdf';
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(9, 4, 4, 4),
                            decoration: BoxDecoration(
                              color: FDTheme.blueSoft,
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(
                                  color: FDTheme.blue.withValues(alpha: 0.25)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.description_outlined,
                                    size: 13.5, color: FDTheme.blue),
                                const SizedBox(width: 5),
                                ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 160),
                                  child: Text(
                                    fname,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: AppText.caption,
                                      fontWeight: FontWeight.w600,
                                      color: FDTheme.blueDark,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Tooltip(
                                  message: tr('Supprimer le document'),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(99),
                                    onTap: () =>
                                        _deleteUserDocument(docId, fname),
                                    child: const Padding(
                                      padding: EdgeInsets.all(10),
                                      child: Icon(Icons.close_rounded,
                                          size: 14, color: FDTheme.blueDark),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
                if (_documentsError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _documentsError!,
                            style: const TextStyle(
                              color: FDTheme.danger,
                              fontSize: AppText.caption,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _loadUserDocuments,
                          child: Text(tr('Réessayer')),
                        ),
                      ],
                    ),
                  ),
                TextField(
                  controller: _controller,
                  minLines: 1,
                  maxLines: 5,
                  textInputAction: TextInputAction.send,
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(4000),
                  ],
                  style: const TextStyle(
                    color: FDTheme.ink,
                    fontSize: AppText.heading,
                    height: 1.45,
                  ),
                  onSubmitted: (_) {
                    if (!_loading) _sendMessage(_controller.text);
                  },
                  decoration: InputDecoration(
                    hintText: tr('Posez une question ou joignez un document…'),
                    hintStyle: TextStyle(
                      color: FDTheme.subtle,
                      fontSize: AppText.heading,
                    ),
                    filled: false,
                    hoverColor: Colors.transparent,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    errorBorder: InputBorder.none,
                    focusedErrorBorder: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          // Bouton Joindre un document privé (PDF / CSV / TXT / MD / JSON)
                          Tooltip(
                            message: tr(
                                'Joindre un document privé (PDF, CSV, TXT, MD)'),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(99),
                              onTap:
                                  _uploadingDoc ? null : _handleAttachDocument,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 9, vertical: 6),
                                decoration: BoxDecoration(
                                  color: _userDocuments.isNotEmpty
                                      ? FDTheme.blueSoft
                                      : FDTheme.canvasSoft,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (_uploadingDoc)
                                      const SizedBox(
                                        width: 13,
                                        height: 13,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      )
                                    else
                                      Icon(
                                        Icons.attach_file_rounded,
                                        size: 15,
                                        color: _userDocuments.isNotEmpty
                                            ? FDTheme.blue
                                            : FDTheme.ink,
                                      ),
                                    if (_userDocuments.isNotEmpty) ...[
                                      const SizedBox(width: 3),
                                      Text(
                                        '${_userDocuments.length}',
                                        style: const TextStyle(
                                          fontSize: AppText.caption,
                                          fontWeight: FontWeight.w700,
                                          color: FDTheme.blue,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                          // Sélecteur de domaine compact (style ChatGPT / Claude)
                          PopupMenuButton<String>(
                            tooltip: tr('Choisir le domaine IA'),
                            onSelected: _setSelectedDomain,
                            itemBuilder: (_) => _domainChoices
                                .map((d) => PopupMenuItem<String>(
                                      value: d['id']!,
                                      child: Row(
                                        children: [
                                          Icon(
                                            _selectedDomain == d['id']
                                                ? Icons.check_rounded
                                                : Icons.circle_outlined,
                                            size: 16,
                                            color: _selectedDomain == d['id']
                                                ? FDTheme.blue
                                                : FDTheme.subtle,
                                          ),
                                          const SizedBox(width: 8),
                                          Text(d['label'] ?? tr('Auto')),
                                        ],
                                      ),
                                    ))
                                .toList(),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: FDTheme.canvasSoft,
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.auto_awesome_outlined,
                                      size: 14, color: FDTheme.blue),
                                  const SizedBox(width: 5),
                                  Text(
                                    _selectedDomainLabel(),
                                    style: const TextStyle(
                                        fontSize: AppText.body,
                                        fontWeight: FontWeight.w600,
                                        color: FDTheme.ink),
                                  ),
                                  const SizedBox(width: 2),
                                  const Icon(Icons.keyboard_arrow_down_rounded,
                                      size: 16, color: FDTheme.muted),
                                ],
                              ),
                            ),
                          ),
                          if (followUps.isNotEmpty)
                            PopupMenuButton<String>(
                              tooltip: tr('Suggestions de suite'),
                              onSelected: _sendMessage,
                              itemBuilder: (_) => followUps
                                  .map((p) => PopupMenuItem<String>(
                                        value: p,
                                        child: Text(p,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis),
                                      ))
                                  .toList(),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: FDTheme.canvasSoft,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.lightbulb_outline_rounded,
                                        size: 14, color: FDTheme.muted),
                                    SizedBox(width: 4),
                                    Text(tr('Suite'),
                                        style: TextStyle(
                                            fontSize: AppText.body,
                                            fontWeight: FontWeight.w600,
                                            color: FDTheme.ink)),
                                  ],
                                ),
                              ),
                            ),
                          if (canExportPdf)
                            InkWell(
                              borderRadius: BorderRadius.circular(99),
                              onTap: () =>
                                  _exportMarketStudyPdf(kp, instructions),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: FDTheme.blueSoft,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.picture_as_pdf_outlined,
                                        size: 14, color: FDTheme.blue),
                                    SizedBox(width: 4),
                                    Text(tr('PDF PRO'),
                                        style: TextStyle(
                                            fontSize: AppText.body,
                                            fontWeight: FontWeight.w700,
                                            color: FDTheme.blue)),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: _loading
                          ? tr('Arrêter la réponse')
                          : tr('Envoyer le message'),
                      onPressed: _loading
                          ? (_streamSub != null ? _stopGeneration : null)
                          : () => _sendMessage(_controller.text),
                      icon: Icon(
                          _loading
                              ? Icons.stop_rounded
                              : Icons.arrow_upward_rounded,
                          size: 20),
                      style: IconButton.styleFrom(
                        backgroundColor: FDTheme.blue,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: FDTheme.line,
                        disabledForegroundColor: FDTheme.subtle,
                        shape: const CircleBorder(),
                        padding: const EdgeInsets.all(8),
                        minimumSize: const Size(36, 36),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
