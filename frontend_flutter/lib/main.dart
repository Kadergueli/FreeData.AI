import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'l10n/app_locale.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'services/auth_token_storage.dart';
import 'core/fd_theme.dart';
import 'core/utils/clean_url.dart';
import 'services/api_service.dart';
import 'services/conversation_storage.dart';
import 'services/session_logout.dart';
import 'screens/chat_screen.dart';
import 'screens/explore_screen.dart';
import 'screens/library_screen.dart';
import 'screens/account_screen.dart' deferred as account_lib;
import 'screens/admin_screen.dart' deferred as admin_lib;
import 'screens/agro_pro_screen.dart' deferred as agro_lib;
import 'screens/docs_screen.dart' deferred as docs_lib;
import 'screens/markets_hub_screen.dart' deferred as markets_lib;
import 'screens/projects_screen.dart' deferred as projects_lib;
import 'screens/settings_screen.dart' deferred as settings_lib;
import 'screens/subscription_screen.dart' deferred as sub_lib;
import 'screens/support_screen.dart' deferred as support_lib;
import 'widgets/auth_dialog.dart';
import 'widgets/deferred_screen.dart';
import 'widgets/password_reset_dialogs.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLocale.init();
  runApp(const FreeDataAIApp());
}

class FreeDataAIApp extends StatelessWidget {
  const FreeDataAIApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: AppLocale.notifier,
      builder: (context, _, __) => _buildApp(),
    );
  }

  Widget _buildApp() {
    return MaterialApp(
      title: 'FreeData.AI',
      debugShowCheckedModeBanner: false,
      locale: AppLocale.locale,
      supportedLocales: const [Locale('fr'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: FDTheme.light(),
      onGenerateRoute: (settings) {
        if (settings.name == '/admin') {
          return MaterialPageRoute(
            settings: settings,
            builder: (_) => const _OwnedAdminRoute(),
          );
        }
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => const MainShell(),
        );
      },
    );
  }
}

class MainShell extends StatefulWidget {
  final Uri? initialUri;
  final ApiService? apiService;
  final bool requireAuthOnChat;
  const MainShell({
    super.key,
    this.initialUri,
    this.apiService,
    this.requireAuthOnChat = true,
  });

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  static const String _premiumKeyStorageKey = 'fd_ai_premium_key_v1';

  int _selectedIndex = 0;
  int _agroInitialTab = 0;
  final Set<int> _visitedTabs = {0};
  final GlobalKey _pagesStackKey = GlobalKey();
  late final ApiService _apiService = widget.apiService ?? ApiService();
  String? _activeConversationId;
  String? _pendingPrompt;
  Map<String, dynamic>? _pendingStudyContext;
  Map<String, dynamic>? _activeProject;
  int _projectsRefreshToken = 0;
  List<ConversationThread> _conversations = const [];
  List<Map<String, dynamic>> _watchlistAlerts = const [];
  int _triggeredWatchlistCount = 0;
  bool _loggingOut = false;

  @override
  void initState() {
    super.initState();
    LocalConversationStorage.instance.attachCloudApi(_apiService);
    // Clé refusée par le serveur (403) : on la retire aussi du stockage et on redessine l'interface (onglets PRO).
    _apiService.onPremiumKeyRejected = () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_premiumKeyStorageKey);
      } catch (_) {}
      if (!mounted) return;
      setState(() {});
      _showSnackBar(SnackBar(
          content: Text(tr(
              'Clé PRO refusée par le serveur : accès PRO désactivé. Saisissez une clé valide.'))));
    };
    _apiService.onAuthSessionExpired = () async {
      try {
        await AuthTokenStorage.delete();
      } catch (_) {}
      if (!mounted) return;
      setState(() {});
      _showSnackBar(SnackBar(
          content: Text(tr(
              'Votre session a expiré ou été révoquée. Veuillez vous reconnecter.'))));
    };
    _loadPremiumKey();
    _reloadConversations();
    _openResetPasswordFromLink();
  }

  @override
  void dispose() {
    _apiService.onPremiumKeyRejected = null;
    _apiService.onAuthSessionExpired = null;
    LocalConversationStorage.instance.attachCloudApi(null);
    if (widget.apiService == null) {
      _apiService.dispose();
    }
    super.dispose();
  }

  /// Lien reçu par e-mail : `?reset_token=…` ouvre directement le choix d'un nouveau mot de passe.
  void _openResetPasswordFromLink() {
    final uri = widget.initialUri ?? Uri.base;
    final token = uri.queryParameters['reset_token']?.trim() ?? '';
    if (token.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final done = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) =>
            ResetPasswordDialog(apiService: _apiService, token: token),
      );
      if (done == true && mounted) {
        _showSnackBar(SnackBar(
            content: Text(
                tr('Mot de passe mis à jour. Vous pouvez vous connecter.'))));
        await _openAuthDialog();
      }
    });
  }

  Future<void> _syncCloudConversations() async {
    if (!_apiService.isAuthenticated) return;
    try {
      await LocalConversationStorage.instance.syncWithCloud(_apiService);
      if (mounted) await _reloadConversations();
    } catch (_) {}
  }

  void _showSnackBar(SnackBar snackBar) {
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(snackBar);
  }

  void _showSnackBarAfterFrame(SnackBar snackBar) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _showSnackBar(snackBar);
    });
  }

  void _preloadDeferredModules() {
    for (final entry in <MapEntry<String, Future<void> Function()>>[
      MapEntry('markets', markets_lib.loadLibrary),
      MapEntry('agro', agro_lib.loadLibrary),
      MapEntry('projects', projects_lib.loadLibrary),
      MapEntry('account', account_lib.loadLibrary),
      MapEntry('subscription', sub_lib.loadLibrary),
      MapEntry('settings', settings_lib.loadLibrary),
      MapEntry('support', support_lib.loadLibrary),
      MapEntry('docs', docs_lib.loadLibrary),
    ]) {
      DeferredScreen.preload(entry.key, entry.value).catchError((_) {});
    }
  }

  Future<void> _loadPremiumKey() async {
    final uri = widget.initialUri ?? Uri.base;
    final urlKey =
        (uri.queryParameters['key'] ?? uri.queryParameters['premium_key'])
            ?.trim();
    // La clé ne doit pas rester dans l'historique ni la barre d'adresse.
    removeSensitiveQueryParams(const ['key', 'premium_key']);
    final prefs = await SharedPreferences.getInstance();
    try {
      await AuthTokenStorage.migrateLegacy(prefs);
    } catch (_) {
      // Never fall back to plaintext token storage if secure migration fails.
    }
    var uid = prefs.getString('fd_pref_user_id');
    if (uid == null || !ApiService.isStrongUserId(uid)) {
      uid = ApiService.generateUserId();
      await prefs.setString('fd_pref_user_id', uid);
    }
    _apiService.setUserId(uid);
    // Recharge le bon espace anonyme après restauration de son identifiant persistant.
    await _reloadConversations();
    // Pré-chauffage parallèle des caches (métadonnées, catalogue plans, pôles agro, prévision) sans bloquer l'affichage.
    _apiService.prefetchBillingCatalog();
    _apiService.prefetchWorkspaceWarmup();
    _preloadDeferredModules();
    String? savedAuthToken;
    try {
      savedAuthToken = await AuthTokenStorage.read();
    } catch (_) {
      savedAuthToken = null;
    }
    if (savedAuthToken != null && savedAuthToken.trim().isNotEmpty) {
      _apiService.setAuthSession(token: savedAuthToken);
      try {
        await _apiService.getAuthMe();
        if (mounted) setState(() {});
        // Synchronisation cloud en arrière-plan sans bloquer la suite de l'initialisation.
        _syncCloudConversations();
        _refreshWatchlistNotifications();
      } on ApiHttpException catch (e) {
        if (e.statusCode == 401) {
          await AuthTokenStorage.delete();
          _apiService.clearAuthSession();
          if (mounted) setState(() {});
        }
      } catch (_) {}
    }
    if (urlKey != null && urlKey.isNotEmpty) {
      try {
        final isValid = await _apiService.verifyPremiumKey(urlKey);
        if (isValid) {
          await prefs.setString(_premiumKeyStorageKey, urlKey);
          _apiService.setRuntimePremiumKey(urlKey);
          try {
            await _apiService.refreshFeatureEntitlements();
          } catch (_) {}
          if (mounted) setState(() {});
        } else {
          await prefs.remove(_premiumKeyStorageKey);
          _apiService.setRuntimePremiumKey(null);
          if (mounted) setState(() {});
          _showSnackBarAfterFrame(
            SnackBar(
              backgroundColor: FDTheme.danger,
              content: Text(tr('Clé d’accès refusée : clé invalide.')),
              duration: Duration(seconds: 3),
            ),
          );
        }
      } on ApiHttpException catch (e) {
        _apiService.setRuntimePremiumKey(null);
        if (mounted) setState(() {});
        _showSnackBarAfterFrame(
          SnackBar(
            backgroundColor: FDTheme.danger,
            content: Text(e.message),
            duration: const Duration(seconds: 4),
          ),
        );
      } catch (_) {
        _apiService.setRuntimePremiumKey(null);
        if (mounted) setState(() {});
        _showSnackBarAfterFrame(
          SnackBar(
            backgroundColor: FDTheme.danger,
            content: Text(
              tr('Serveur momentanément injoignable pour vérifier la clé. Réessayez dans quelques instants.'),
            ),
            duration: Duration(seconds: 3),
          ),
        );
      }
      return;
    }

    final saved = prefs.getString(_premiumKeyStorageKey);
    if (saved != null && saved.trim().isNotEmpty) {
      try {
        final isValid = await _apiService.verifyPremiumKey(saved);
        if (isValid) {
          _apiService.setRuntimePremiumKey(saved);
          try {
            await _apiService.refreshFeatureEntitlements();
          } catch (_) {}
          if (mounted) setState(() {});
        } else {
          await prefs.remove(_premiumKeyStorageKey);
          _apiService.setRuntimePremiumKey(null);
          if (mounted) setState(() {});
        }
      } on ApiHttpException catch (e) {
        _apiService.setRuntimePremiumKey(null);
        if (mounted) setState(() {});
        _showSnackBarAfterFrame(
          SnackBar(
            backgroundColor: FDTheme.danger,
            content: Text(e.message),
            duration: const Duration(seconds: 4),
          ),
        );
      } catch (_) {
        _apiService.setRuntimePremiumKey(null);
        if (mounted) setState(() {});
      }
    }
  }

  void _selectTab(int index) {
    setState(() {
      _selectedIndex = index;
      _visitedTabs.add(index);
      if (index == 3) {
        _projectsRefreshToken++;
      }
    });
  }

  Future<void> _reloadConversations() async {
    final activeAtStart = _activeConversationId;
    final wasSaved = activeAtStart != null &&
        _conversations.any((c) => c.id == activeAtStart);
    final list = await LocalConversationStorage.instance.loadConversations();
    if (!mounted) return;

    String? replacementId;
    final shouldReplace = wasSaved && !list.any((c) => c.id == activeAtStart);
    if (shouldReplace) {
      if (list.isNotEmpty) {
        replacementId = list.first.id;
      } else {
        final draft =
            await LocalConversationStorage.instance.createConversation();
        if (!mounted) return;
        replacementId = draft.id;
      }
    }

    setState(() {
      _conversations = list;
      if (_activeConversationId == activeAtStart) {
        if (shouldReplace) {
          _activeConversationId = replacementId;
        } else if (_activeConversationId == null && list.isNotEmpty) {
          _activeConversationId = list.first.id;
        }
      }
    });
  }

  Future<void> _createNewConversation() async {
    final newThread =
        await LocalConversationStorage.instance.createConversation();
    if (!mounted) return;
    setState(() {
      _selectedIndex = 0;
      _visitedTabs.add(0);
      _activeConversationId = newThread.id;
      _activeProject = null;
      _pendingPrompt = null;
      _pendingStudyContext = null;
    });
    await _reloadConversations();
  }

  Future<void> _openPromptInChat(String prompt) async {
    final newThread =
        await LocalConversationStorage.instance.createConversation();
    if (!mounted) return;
    setState(() {
      _selectedIndex = 0;
      _visitedTabs.add(0);
      _activeConversationId = newThread.id;
      _activeProject = null;
      _pendingPrompt = prompt;
      _pendingStudyContext = null;
    });
    await _reloadConversations();
  }

  Future<void> _openPromptInChatWithContext(
    String prompt,
    Map<String, dynamic> studyContext,
  ) async {
    final newThread =
        await LocalConversationStorage.instance.createConversation();
    if (!mounted) return;
    setState(() {
      _selectedIndex = 0;
      _visitedTabs.add(0);
      _activeConversationId = newThread.id;
      _activeProject = null;
      _pendingPrompt = prompt;
      _pendingStudyContext = Map<String, dynamic>.from(studyContext);
    });
    await _reloadConversations();
  }

  Future<void> _openProjectInChat(
    Map<String, dynamic> proj, {
    String? conversationId,
    String? initialPrompt,
    bool forceNewConversation = false,
  }) async {
    final pid = proj['project_id']?.toString().trim() ?? '';
    final pname = proj['name']?.toString().trim() ?? tr('Projet PRO');

    // 1. Si l'utilisateur rouvre une discussion existante du projet : ZÉRO réinitialisation !
    if (!forceNewConversation &&
        conversationId != null &&
        conversationId.trim().isNotEmpty) {
      setState(() {
        _selectedIndex = 0;
        _visitedTabs.add(0);
        _activeProject = proj;
        _activeConversationId = conversationId;
        _pendingPrompt = initialPrompt;
        _pendingStudyContext = null;
      });
      return;
    }

    // 2. Si on clique sur "Reprendre" sans forcer une nouvelle discussion et qu'une discussion existe déjà : la rouvrir directement.
    if (!forceNewConversation && pid.isNotEmpty) {
      final existing =
          await LocalConversationStorage.instance.listProjectConversations(pid);
      if (!mounted) return;
      if (existing.isNotEmpty) {
        setState(() {
          _selectedIndex = 0;
          _visitedTabs.add(0);
          _activeProject = proj;
          _activeConversationId = existing.first.id;
          _pendingPrompt = initialPrompt;
        });
        return;
      }
    }

    // 3. Sinon, ouvrir une nouvelle discussion proprement rattachée à ce projet (avec son StudyContext).
    final newThread =
        await LocalConversationStorage.instance.createConversation(
      title: tr('Nouvelle conversation'),
      projectId: pid.isEmpty ? null : pid,
      projectName: pname,
    );
    if (!mounted) return;
    setState(() {
      _selectedIndex = 0;
      _visitedTabs.add(0);
      _activeProject = proj;
      _activeConversationId = newThread.id;
      _pendingPrompt = initialPrompt;
    });
    await _reloadConversations();
  }

  Future<void> _renameConversation(String id, String currentTitle) async {
    final newTitle = await showDialog<String>(
      context: context,
      builder: (_) => _RenameConversationDialog(initialTitle: currentTitle),
    );

    if (newTitle != null && newTitle.isNotEmpty) {
      await LocalConversationStorage.instance.renameConversation(id, newTitle);
      _reloadConversations();
    }
  }

  Future<void> _deleteConversation(String id) async {
    await LocalConversationStorage.instance.deleteConversation(id);
    await _reloadConversations();
    if (!mounted) return;
    _showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 3),
        persist: false,
        content: Row(
          children: [
            Expanded(child: Text(tr('Conversation mise à la corbeille'))),
            TextButton(
              onPressed: () async {
                ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
                await LocalConversationStorage.instance.restoreConversation(id);
                _reloadConversations();
              },
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF93C5FD),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(tr('Restaurer')),
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded,
                  size: 18, color: Colors.white70),
              tooltip: tr('Fermer'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: () =>
                  ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar(),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleLibrary(String id) async {
    await LocalConversationStorage.instance.toggleLibrarySaved(id);
    await _reloadConversations();
    if (!mounted) return;
    _showSnackBar(
      SnackBar(
        content: Text(tr('Statut Bibliothèque mis à jour')),
        duration: Duration(seconds: 2),
      ),
    );
  }

  String _getTitle(int index) {
    switch (index) {
      case 1:
        return tr('Explorer');
      case 2:
        return tr('Bibliothèque');
      case 3:
        return tr('Projets PRO');
      case 4:
        return tr('Marchés & Crédit');
      case 5:
        return _apiService.can('agro_pro')
            ? tr('Agriculture · Agro PRO')
            : tr('Agriculture');
      default:
        return 'FreeData.AI';
    }
  }

  Future<bool> _openAuthDialog(
      {bool register = false, String? reasonBanner}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AuthDialog(
        apiService: _apiService,
        initialRegisterMode: register,
        reasonBanner: reasonBanner,
      ),
    );
    if (ok == true && mounted) {
      if (reasonBanner == null) {
        final persona = _apiService.userPersona;
        final targetTab = switch (persona) {
          'agronome' => 5,
          'marche' || 'banque' => 4,
          _ => 0,
        };
        _selectedIndex = targetTab;
        _visitedTabs.add(targetTab);
      }
      setState(() {});
      _apiService.prefetchBillingCatalog();
      _refreshWatchlistNotifications();
      await _syncCloudConversations();
      final email = _apiService.authUser?['email']?.toString() ?? '';
      _showSnackBar(
        SnackBar(
          content: Text(email.isNotEmpty
              ? tr('Connecté : {v1}', {'v1': email})
              : tr('Session activée.')),
          duration: const Duration(seconds: 3),
        ),
      );
      return true;
    }
    return false;
  }

  Future<bool> _ensureAuthenticated() async {
    if (_apiService.isAuthenticated || _apiService.hasExplicitPremiumKey)
      return true;
    return _openAuthDialog(
      reasonBanner: tr(
          'Connectez-vous ou créez un compte gratuit pour envoyer votre message et retrouver vos conversations sur tous vos appareils.'),
    );
  }

  void _openAccountScreen() {
    Navigator.of(context)
        .push(
      MaterialPageRoute(
        builder: (_) => DeferredScreen(
          libraryKey: 'account',
          loadLibrary: account_lib.loadLibrary,
          builder: (_) => account_lib.AccountScreen(
            apiService: _apiService,
            onSessionChanged: () {
              if (mounted) {
                setState(() {
                  if (!_apiService.isAuthenticated) {
                    _activeConversationId = null;
                    _selectedIndex = 0;
                  }
                });
                _reloadConversations();
              }
            },
          ),
        ),
      ),
    )
        .then((_) {
      if (mounted) {
        setState(() {
          if (!_apiService.isAuthenticated) {
            _activeConversationId = null;
            _selectedIndex = 0;
          }
        });
        _reloadConversations();
      }
    });
  }

  Future<void> _openSubscriptionScreen() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DeferredScreen(
          libraryKey: 'subscription',
          loadLibrary: sub_lib.loadLibrary,
          builder: (_) => sub_lib.SubscriptionScreen(
            apiService: _apiService,
            onSessionChanged: () {
              if (mounted) {
                setState(() {});
                _refreshWatchlistNotifications();
              }
            },
          ),
        ),
      ),
    );
    if (mounted) {
      setState(() {});
      _refreshWatchlistNotifications();
    }
  }

  void _openSupportScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DeferredScreen(
          libraryKey: 'support',
          loadLibrary: support_lib.loadLibrary,
          builder: (_) => support_lib.SupportScreen(apiService: _apiService),
        ),
      ),
    );
  }

  void _openDocsScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DeferredScreen(
          libraryKey: 'docs',
          loadLibrary: docs_lib.loadLibrary,
          builder: (_) => docs_lib.DocsScreen(),
        ),
      ),
    );
  }

  void _openSettingsScreen() {
    Navigator.of(context)
        .push(MaterialPageRoute(
            builder: (_) => DeferredScreen(
                  libraryKey: 'settings',
                  loadLibrary: settings_lib.loadLibrary,
                  builder: (_) => settings_lib.SettingsScreen(
                    apiService: _apiService,
                    onConfigureKey: _openSubscriptionScreen,
                    onSessionChanged: () {
                      if (!mounted) return;
                      setState(() {
                        if (!_apiService.isAuthenticated) {
                          _activeConversationId = null;
                          _selectedIndex = 0;
                        }
                      });
                      _reloadConversations();
                    },
                    onPreferencesSaved: () {
                      if (mounted) setState(() {});
                    },
                  ),
                )))
        .then((_) {
      if (mounted) {
        setState(() {
          if (!_apiService.isAuthenticated) {
            _activeConversationId = null;
            _selectedIndex = 0;
          }
        });
        _reloadConversations();
      }
    });
  }

  Future<void> _handleLogout() async {
    if (_loggingOut) return;
    setState(() => _loggingOut = true);
    try {
      final result = await SessionLogout.perform(apiService: _apiService);
      _apiService.setRuntimePremiumKey(null);
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_premiumKeyStorageKey);
      } catch (_) {
        // The account session is already safely closed; stale PRO preferences
        // must not prevent the user from completing logout.
      }
      if (!mounted) return;
      setState(() {
        _activeConversationId = null;
        _activeProject = null;
        _watchlistAlerts = const [];
        _triggeredWatchlistCount = 0;
        _selectedIndex = 0;
      });
      await _reloadConversations();
      if (!mounted) return;
      _showSnackBar(
        SnackBar(
          content: Text(
            result.cacheCleared
                ? tr('Déconnexion effectuée.')
                : tr(
                    'Déconnexion effectuée. Le cache local n’a pas pu être entièrement effacé.'),
          ),
          duration: const Duration(seconds: 3),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      _showSnackBar(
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

  static String _userInitials(Map<String, dynamic>? user) {
    final name = user?['display_name']?.toString().trim() ?? '';
    final email = user?['email']?.toString().trim() ?? '';
    final src = name.isNotEmpty ? name : email;
    if (src.isEmpty) return 'FD';
    final parts =
        src.split(RegExp(r'[\s@._-]+')).where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    return src.substring(0, src.length >= 2 ? 2 : 1).toUpperCase();
  }

  static PopupMenuItem<String> _buildMenuOption({
    required String value,
    required IconData icon,
    required String label,
    Color? color,
    bool highlight = false,
  }) {
    final fg = color ?? (highlight ? FDTheme.blue : FDTheme.ink);
    final iconColor = color ?? (highlight ? FDTheme.blue : FDTheme.subtle);
    return PopupMenuItem<String>(
      value: value,
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          Icon(icon, size: 17, color: iconColor),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: (highlight || color != null)
                    ? FontWeight.w600
                    : FontWeight.w500,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool _isWatchlistTriggered(Map<String, dynamic> w) =>
      w['triggered'] == true || w['alert_triggered'] == true;

  Future<void> _refreshWatchlistNotifications() async {
    if (!_apiService.can('watchlists')) return;
    try {
      final overview = await _apiService.getMarketProOverview();
      final raw = overview['watchlists'];
      if (raw is List && mounted) {
        final items = raw
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        final triggered = items.where(_isWatchlistTriggered).length;
        setState(() {
          _watchlistAlerts = items;
          _triggeredWatchlistCount = triggered;
        });
      }
    } catch (_) {}
  }

  Future<void> _openWatchlistNotificationsDialog() async {
    bool refreshing = _apiService.can('watchlists');
    bool refreshStarted = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          if (refreshing && !refreshStarted) {
            refreshStarted = true;
            _refreshWatchlistNotifications().whenComplete(() {
              if (ctx.mounted) {
                setDlgState(() => refreshing = false);
              }
            });
          }
          final triggeredItems =
              _watchlistAlerts.where(_isWatchlistTriggered).toList();
          final activeItems =
              _watchlistAlerts.where((w) => !_isWatchlistTriggered(w)).toList();

          return AlertDialog(
            title: Row(
              children: [
                const Icon(Icons.notifications_active_outlined,
                    color: FDTheme.blue),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('Alertes prix ({v1} déclenchée{v2})', {
                      'v1': triggeredItems.length,
                      'v2': triggeredItems.length > 1 ? 's' : ''
                    }),
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
                if (refreshing)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!_apiService.can('watchlists'))
                      Text(
                        tr('Activez PRO pour configurer vos alertes prix et recevoir les notifications quand un seuil est franchi (données mensuelles).'),
                        style: TextStyle(fontSize: 13, color: FDTheme.muted),
                      )
                    else if (_watchlistAlerts.isEmpty && refreshing)
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          tr('Chargement de vos alertes prix…'),
                          style: TextStyle(fontSize: 13, color: FDTheme.muted),
                        ),
                      )
                    else if (_watchlistAlerts.isEmpty)
                      Text(
                        tr('Aucune alerte configurée pour le moment. Ajoutez des seuils dans Agriculture → Marchés & crédit pour suivre vos produits.'),
                        style: TextStyle(fontSize: 13, color: FDTheme.muted),
                      )
                    else ...[
                      if (triggeredItems.isNotEmpty) ...[
                        Text(
                          tr('Seuils franchis'),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: FDTheme.danger,
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final w in triggeredItems)
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(10),
                              border:
                                  Border.all(color: const Color(0xFFFECACA)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${w['label_fr'] ?? w['commodity_std'] ?? w['crop_id'] ?? tr('Produit')} · ${w['province'] ?? tr('Toutes provinces')}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                    color: FDTheme.ink,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  tr(
                                      'Prix prévu : {v1} FCFA/kg · Seuil : {v2} FCFA/kg ({v3})',
                                      {
                                        'v1': w['predicted_xaf_kg'] ??
                                            w['current_xaf_kg'] ??
                                            '—',
                                        'v2': w['threshold_xaf_kg'] ?? '—',
                                        'v3': w['direction'] == 'above'
                                            ? '≥'
                                            : '≤'
                                      }),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: FDTheme.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                      if (activeItems.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          tr('Surveillances actives'),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: FDTheme.muted,
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final w in activeItems)
                          Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: FDTheme.canvas,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: FDTheme.line),
                            ),
                            child: Text(
                              tr(
                                  '{v1} · {v2} — Seuil {v3} {v4} FCFA/kg (prévu : {v5})',
                                  {
                                    'v1': w['label_fr'] ??
                                        w['commodity_std'] ??
                                        w['crop_id'] ??
                                        tr('Produit'),
                                    'v2':
                                        w['province'] ?? tr('Toutes provinces'),
                                    'v3': w['direction'] == 'above' ? '≥' : '≤',
                                    'v4': w['threshold_xaf_kg'] ?? '—',
                                    'v5': w['predicted_xaf_kg'] ??
                                        w['current_xaf_kg'] ??
                                        '—'
                                  }),
                              style: const TextStyle(
                                  fontSize: 12.5, color: FDTheme.ink),
                            ),
                          ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(tr('Fermer')),
              ),
              FilledButton.icon(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  if (_apiService.can('watchlists')) {
                    setState(() => _agroInitialTab = 2);
                    _selectTab(5);
                  } else {
                    _openSubscriptionScreen();
                  }
                },
                icon: Icon(
                    _apiService.can('watchlists')
                        ? Icons.notifications_active_outlined
                        : Icons.workspace_premium_outlined,
                    size: 16),
                label: Text(_apiService.can('watchlists')
                    ? tr('Agriculture · Marchés & crédit')
                    : tr('Passer à PRO')),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildWatchlistNotificationButton() {
    final count = _triggeredWatchlistCount;
    return IconButton(
      tooltip: count > 0
          ? tr('{v1} alerte(s) prix déclenchée(s)', {'v1': count})
          : tr('Notifications d’alertes prix'),
      onPressed: _openWatchlistNotificationsDialog,
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(
            count > 0
                ? Icons.notifications_active_rounded
                : Icons.notifications_outlined,
            color: count > 0 ? FDTheme.danger : FDTheme.ink,
          ),
          if (count > 0)
            Positioned(
              right: -4,
              top: -4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: FDTheme.danger,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  count > 9 ? '9+' : '$count',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildUtilityMenu({
    bool includeSubscription = false,
    bool includeAccount = true,
  }) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert_rounded, color: FDTheme.ink),
      tooltip: tr('Plus d\'options'),
      color: FDTheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      shadowColor: FDTheme.shadow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: FDTheme.line),
      ),
      onSelected: (value) {
        if (value == 'account') {
          if (_apiService.isAuthenticated) {
            _openAccountScreen();
          } else {
            _openAuthDialog();
          }
        } else if (value == 'support') {
          _openSupportScreen();
        } else if (value == 'subscription') {
          _openSubscriptionScreen();
        } else if (value == 'settings') {
          _openSettingsScreen();
        } else if (value == 'docs') {
          _openDocsScreen();
        } else if (value == 'logout') {
          _handleLogout();
        }
      },
      itemBuilder: (context) => [
        if (includeAccount)
          _buildMenuOption(
            value: 'account',
            icon: _apiService.isAuthenticated
                ? Icons.person_outline_rounded
                : Icons.login_rounded,
            label: _apiService.isAuthenticated
                ? tr('Mon compte')
                : tr('Connexion / Compte'),
          ),
        if (includeSubscription || !_apiService.hasPremiumKey)
          _buildMenuOption(
            value: 'subscription',
            icon: Icons.workspace_premium_outlined,
            label: _apiService.hasPremiumKey
                ? tr('Abonnement & Quotas')
                : tr('Passer à PRO'),
            highlight: !_apiService.hasPremiumKey,
          ),
        _buildMenuOption(
          value: 'settings',
          icon: Icons.tune_rounded,
          label: tr('Préférences'),
        ),
        _buildMenuOption(
          value: 'support',
          icon: Icons.support_agent_outlined,
          label: tr('Assistance & Avis'),
        ),
        _buildMenuOption(
          value: 'docs',
          icon: Icons.menu_book_outlined,
          label: tr('Documentation'),
        ),
        if (includeAccount && _apiService.isAuthenticated) ...[
          const PopupMenuDivider(height: 8),
          _buildMenuOption(
            value: 'logout',
            icon: Icons.logout_rounded,
            label: tr('Se déconnecter'),
            color: FDTheme.danger,
          ),
        ],
      ],
    );
  }

  /// Identifiant de portée du compte actif : change à chaque connexion,
  /// déconnexion ou changement de compte pour réinitialiser les écrans
  /// qui gardent un état local (formulaires, brouillons, profil de cabinet).
  String get _accountScope {
    final uid = _apiService.authUser?['user_id']?.toString().trim() ?? '';
    return uid.isEmpty ? 'guest' : uid;
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 900;

    final pages = [
      ChatScreen(
        apiService: _apiService,
        conversationId: _activeConversationId,
        activeProject: _activeProject,
        onOpenProjects:
            _apiService.can('projects') ? () => _selectTab(3) : null,
        onConversationUpdated: _reloadConversations,
        initialPrompt: _pendingPrompt,
        initialStudyContext: _pendingStudyContext,
        onRequireAuth: widget.requireAuthOnChat ? _ensureAuthenticated : null,
        onPromptHandled: () {
          if (!mounted || _pendingPrompt == null) return;
          setState(() {
            _pendingPrompt = null;
            _pendingStudyContext = null;
          });
        },
      ),
      if (_visitedTabs.contains(1))
        ExploreScreen(
          apiService: _apiService,
          onSelectPrompt: _openPromptInChat,
          onOpenAgriculture: () {
            setState(() {
              _selectedIndex = 5;
              _visitedTabs.add(5);
            });
          },
        )
      else
        const SizedBox.shrink(),
      if (_visitedTabs.contains(2))
        LibraryScreen(
          key: ValueKey('library-$_accountScope'),
          apiService: _apiService,
          conversations: _conversations,
          onConversationsUpdated: _reloadConversations,
          onOpenConversation: (id) {
            setState(() {
              _selectedIndex = 0;
              _visitedTabs.add(0);
              _activeProject = null;
              _activeConversationId = id;
            });
          },
        )
      else
        const SizedBox.shrink(),
      if (_apiService.can('projects') && _visitedTabs.contains(3))
        DeferredScreen(
          key: ValueKey('projects-$_accountScope'),
          libraryKey: 'projects',
          loadLibrary: projects_lib.loadLibrary,
          builder: (_) => projects_lib.ProjectsScreen(
            apiService: _apiService,
            refreshToken: _projectsRefreshToken,
            conversations: _conversations,
            onOpenProjectChat: _openProjectInChat,
            onResumeProject: (proj) => _openProjectInChat(proj),
          ),
        )
      else
        const SizedBox.shrink(),
      if (_visitedTabs.contains(4))
        DeferredScreen(
          key: ValueKey('markets-$_accountScope'),
          libraryKey: 'markets',
          loadLibrary: markets_lib.loadLibrary,
          builder: (_) => markets_lib.MarketsHubScreen(
            apiService: _apiService,
            onSelectPrompt: _openPromptInChat,
            onSelectPromptWithContext: _openPromptInChatWithContext,
            onRequestPro: _openSubscriptionScreen,
          ),
        )
      else
        const SizedBox.shrink(),
      if (_visitedTabs.contains(5))
        DeferredScreen(
          key: ValueKey('agro-$_accountScope'),
          libraryKey: 'agro',
          loadLibrary: agro_lib.loadLibrary,
          builder: (_) => agro_lib.AgroProScreen(
            apiService: _apiService,
            initialTab: _agroInitialTab,
            onAskAssistant: _openPromptInChat,
            onAskAssistantWithContext: _openPromptInChatWithContext,
            onRequestPro: _openSubscriptionScreen,
          ),
        )
      else
        const SizedBox.shrink(),
    ];

    final effectiveIndex = (!_apiService.can('projects') && _selectedIndex == 3)
        ? 0
        : _selectedIndex;

    if (isDesktop) {
      return Scaffold(
        backgroundColor: Colors.white,
        body: Row(
          children: [
            SizedBox(
              width: 280,
              child: _SidebarContent(
                currentIndex: effectiveIndex,
                activeConversationId: _activeConversationId,
                conversations: _conversations,
                hasPremiumKey: _apiService.hasPremiumKey,
                canProjects: _apiService.can('projects'),
                isAuthenticated: _apiService.isAuthenticated,
                authUser: _apiService.authUser,
                onConfigurePremiumKey: _openSubscriptionScreen,
                onLogin: () => _openAuthDialog(register: false),
                onRegister: () => _openAuthDialog(register: true),
                onOpenAccount: _openAccountScreen,
                onOpenSubscription: _openSubscriptionScreen,
                onOpenSupport: _openSupportScreen,
                onOpenDocs: _openDocsScreen,
                onOpenSettings: _openSettingsScreen,
                onLogout: _handleLogout,
                onSelectNavigation: _selectTab,
                onSelectConversation: (id) {
                  setState(() {
                    _selectedIndex = 0;
                    _visitedTabs.add(0);
                    _activeProject = null;
                    _activeConversationId = id;
                  });
                },
                onNewConversation: _createNewConversation,
                onRenameConversation: _renameConversation,
                onDeleteConversation: _deleteConversation,
                onToggleLibrary: _toggleLibrary,
                isDrawer: false,
              ),
            ),
            const VerticalDivider(width: 1, thickness: 1, color: FDTheme.line),
            Expanded(
              child: Column(
                children: [
                  Container(
                    height: 56,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: const BoxDecoration(
                      color: FDTheme.surface,
                      border: Border(
                          bottom:
                              BorderSide(color: FDTheme.canvasSoft, width: 1)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _getTitle(effectiveIndex),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: FDTheme.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Semantics(
                          button: _apiService.isAuthenticated ||
                              _apiService.hasPremiumKey,
                          label: _apiService.hasPremiumKey
                              ? tr('Abonnement PRO actif')
                              : tr('Tchad · Marchés et Prix'),
                          child: InkWell(
                            onTap: (_apiService.isAuthenticated ||
                                    _apiService.hasPremiumKey)
                                ? _openSubscriptionScreen
                                : null,
                            borderRadius: BorderRadius.circular(99),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: _apiService.hasPremiumKey
                                    ? FDTheme.greenSoft
                                    : FDTheme.blueSoft,
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _apiService.hasPremiumKey
                                        ? Icons.verified_rounded
                                        : Icons.circle,
                                    size: _apiService.hasPremiumKey ? 13 : 7,
                                    color: _apiService.hasPremiumKey
                                        ? FDTheme.green
                                        : FDTheme.blue,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _apiService.hasPremiumKey
                                        ? tr('FreeData PRO · Tchad')
                                        : tr('Tchad · Marchés et Prix'),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: _apiService.hasPremiumKey
                                          ? FDTheme.greenDark
                                          : FDTheme.blue,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (_apiService.isAuthenticated)
                          InkWell(
                            onTap: _openAccountScreen,
                            borderRadius: BorderRadius.circular(99),
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
                              decoration: BoxDecoration(
                                color: FDTheme.canvas,
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(color: FDTheme.line),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CircleAvatar(
                                    radius: 13,
                                    backgroundColor: FDTheme.blue,
                                    child: Text(
                                      _userInitials(_apiService.authUser),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 7),
                                  ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 140),
                                    child: Text(
                                      (_apiService.authUser?['display_name']
                                                  ?.toString()
                                                  .trim()
                                                  .isNotEmpty ??
                                              false)
                                          ? _apiService
                                              .authUser!['display_name']
                                              .toString()
                                          : (_apiService.authUser?['email']
                                                  ?.toString() ??
                                              tr('Mon compte')),
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: FDTheme.ink,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else ...[
                          OutlinedButton(
                            onPressed: () => _openAuthDialog(register: false),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: FDTheme.ink,
                              side: const BorderSide(color: FDTheme.line),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              minimumSize: const Size(0, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(99)),
                            ),
                            child: Text(tr('Se connecter'),
                                style: TextStyle(
                                    fontSize: 12, fontWeight: FontWeight.w600)),
                          ),
                          const SizedBox(width: 6),
                          FilledButton(
                            onPressed: () => _openAuthDialog(register: true),
                            style: FilledButton.styleFrom(
                              backgroundColor: FDTheme.ink,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              minimumSize: const Size(0, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(99)),
                            ),
                            child: Text(tr('S’inscrire'),
                                style: TextStyle(
                                    fontSize: 12, fontWeight: FontWeight.w600)),
                          ),
                        ],
                        _buildWatchlistNotificationButton(),
                        _buildUtilityMenu(
                          includeSubscription: true,
                          includeAccount: false,
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: IndexedStack(
                      key: _pagesStackKey,
                      index: effectiveIndex,
                      children: pages,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    // Mobile layout
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        shape: const Border(
          bottom: BorderSide(
            color: Color(0xFFF1F5F9),
            width: 1,
          ),
        ),
        leading: Builder(
          builder: (context) => IconButton(
            tooltip: tr('Ouvrir le menu'),
            icon: const Icon(Icons.menu_rounded, color: Color(0xFF0F172A)),
            onPressed: () => Scaffold.of(context).openDrawer(),
          ),
        ),
        title: Row(
          children: [
            Semantics(
              label: tr('Logo FreeData.AI'),
              child: const FDLogoBadge(size: 28, radius: 8),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                _getTitle(effectiveIndex),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: FDTheme.ink,
                  fontSize: 17.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (_apiService.hasPremiumKey) ...[
              const SizedBox(width: 8),
              Semantics(
                button: true,
                label: tr('Abonnement PRO actif'),
                child: InkWell(
                  onTap: _openSubscriptionScreen,
                  borderRadius: BorderRadius.circular(99),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: FDTheme.greenSoft,
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(
                          color: FDTheme.green.withValues(alpha: 0.3)),
                    ),
                    child: const Text(
                      'PRO',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: FDTheme.greenDark,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          _buildWatchlistNotificationButton(),
          _buildUtilityMenu(includeSubscription: true),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Tooltip(
              message: tr('Nouvelle conversation'),
              child: InkWell(
                onTap: _createNewConversation,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: FDTheme.canvas,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: FDTheme.line),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.edit_square,
                    size: 19,
                    color: FDTheme.ink,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      drawer: Drawer(
        width: 290,
        backgroundColor: FDTheme.surface,
        child: SafeArea(
          child: _SidebarContent(
            currentIndex: effectiveIndex,
            activeConversationId: _activeConversationId,
            conversations: _conversations,
            hasPremiumKey: _apiService.hasPremiumKey,
            canProjects: _apiService.can('projects'),
            isAuthenticated: _apiService.isAuthenticated,
            authUser: _apiService.authUser,
            onConfigurePremiumKey: () {
              Navigator.of(context).pop();
              _openSubscriptionScreen();
            },
            onLogin: () {
              Navigator.of(context).pop();
              _openAuthDialog(register: false);
            },
            onRegister: () {
              Navigator.of(context).pop();
              _openAuthDialog(register: true);
            },
            onOpenAccount: () {
              Navigator.of(context).pop();
              _openAccountScreen();
            },
            onOpenSubscription: () {
              Navigator.of(context).pop();
              _openSubscriptionScreen();
            },
            onOpenSupport: () {
              Navigator.of(context).pop();
              _openSupportScreen();
            },
            onOpenDocs: () {
              Navigator.of(context).pop();
              _openDocsScreen();
            },
            onOpenSettings: () {
              Navigator.of(context).pop();
              _openSettingsScreen();
            },
            onLogout: () {
              Navigator.of(context).pop();
              _handleLogout();
            },
            onSelectNavigation: (index) {
              _selectTab(index);
              Navigator.of(context).pop();
            },
            onSelectConversation: (id) {
              setState(() {
                _selectedIndex = 0;
                _visitedTabs.add(0);
                _activeProject = null;
                _activeConversationId = id;
              });
              Navigator.of(context).pop();
            },
            onNewConversation: () {
              Navigator.of(context).pop();
              _createNewConversation();
            },
            onRenameConversation: _renameConversation,
            onDeleteConversation: _deleteConversation,
            onToggleLibrary: _toggleLibrary,
            isDrawer: true,
          ),
        ),
      ),
      body: IndexedStack(
        key: _pagesStackKey,
        index: effectiveIndex,
        children: pages,
      ),
    );
  }
}

class _SidebarContent extends StatefulWidget {
  final int currentIndex;
  final String? activeConversationId;
  final List<ConversationThread> conversations;
  final bool hasPremiumKey;
  final bool canProjects;
  final bool isAuthenticated;
  final Map<String, dynamic>? authUser;
  final VoidCallback onConfigurePremiumKey;
  final VoidCallback onLogin;
  final VoidCallback onRegister;
  final VoidCallback onOpenAccount;
  final VoidCallback onOpenSubscription;
  final VoidCallback onOpenSupport;
  final VoidCallback onOpenDocs;
  final VoidCallback onOpenSettings;
  final VoidCallback onLogout;
  final ValueChanged<int> onSelectNavigation;
  final ValueChanged<String> onSelectConversation;
  final VoidCallback onNewConversation;
  final void Function(String id, String currentTitle) onRenameConversation;
  final ValueChanged<String> onDeleteConversation;
  final ValueChanged<String> onToggleLibrary;
  final bool isDrawer;

  const _SidebarContent({
    required this.currentIndex,
    required this.activeConversationId,
    required this.conversations,
    required this.hasPremiumKey,
    required this.canProjects,
    required this.isAuthenticated,
    required this.authUser,
    required this.onConfigurePremiumKey,
    required this.onLogin,
    required this.onRegister,
    required this.onOpenAccount,
    required this.onOpenSubscription,
    required this.onOpenSupport,
    required this.onOpenDocs,
    required this.onOpenSettings,
    required this.onLogout,
    required this.onSelectNavigation,
    required this.onSelectConversation,
    required this.onNewConversation,
    required this.onRenameConversation,
    required this.onDeleteConversation,
    required this.onToggleLibrary,
    required this.isDrawer,
  });

  @override
  State<_SidebarContent> createState() => _SidebarContentState();
}

class _SidebarContentState extends State<_SidebarContent> {
  bool _searching = false;
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  static String _initials(Map<String, dynamic>? user) {
    final name = user?['display_name']?.toString().trim() ?? '';
    final email = user?['email']?.toString().trim() ?? '';
    final src = name.isNotEmpty ? name : email;
    if (src.isEmpty) return 'FD';
    final parts =
        src.split(RegExp(r'[\s@._-]+')).where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    return src.substring(0, src.length >= 2 ? 2 : 1).toUpperCase();
  }

  List<Widget> _buildGroupedConversations(List<ConversationThread> list) {
    final now = DateTime.now();
    final startOfToday = DateTime(now.year, now.month, now.day);
    final sevenDaysAgo = startOfToday.subtract(const Duration(days: 7));

    final today = <ConversationThread>[];
    final last7 = <ConversationThread>[];
    final older = <ConversationThread>[];

    for (final c in list) {
      if (!c.updatedAt.isBefore(startOfToday)) {
        today.add(c);
      } else if (!c.updatedAt.isBefore(sevenDaysAgo)) {
        last7.add(c);
      } else {
        older.add(c);
      }
    }

    final widgets = <Widget>[];
    void addSection(String title, List<ConversationThread> items) {
      if (items.isEmpty) return;
      widgets.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 11,
              color: FDTheme.subtle,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
      for (final conv in items) {
        widgets.add(_buildConversationTile(conv));
      }
    }

    addSection(tr('Aujourd’hui'), today);
    addSection(tr('7 derniers jours'), last7);
    addSection(tr('Plus ancien'), older);
    return widgets;
  }

  Widget _buildConversationTile(ConversationThread conv) {
    final isSelected =
        widget.currentIndex == 0 && conv.id == widget.activeConversationId;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 2),
      child: Material(
        color: isSelected ? FDTheme.blueSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: ListTile(
          dense: false,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          contentPadding: const EdgeInsets.only(left: 10, right: 4),
          leading: Icon(
            conv.isSavedInLibrary
                ? Icons.bookmark_rounded
                : (conv.projectId != null
                    ? Icons.folder_special_outlined
                    : Icons.chat_bubble_outline_rounded),
            size: 18,
            color: isSelected
                ? FDTheme.blue
                : (conv.projectId != null ? FDTheme.blue : FDTheme.subtle),
          ),
          title: Text(
            conv.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              color: isSelected ? FDTheme.blue : FDTheme.body,
            ),
          ),
          subtitle: (conv.projectName != null && conv.projectName!.isNotEmpty)
              ? Text(
                  conv.projectName!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: FDTheme.blue,
                    fontWeight: FontWeight.w500,
                  ),
                )
              : null,
          trailing: PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded,
                size: 16, color: FDTheme.subtle),
            padding: EdgeInsets.zero,
            tooltip: tr('Options'),
            onSelected: (val) {
              if (val == 'rename') {
                widget.onRenameConversation(conv.id, conv.title);
              } else if (val == 'library') {
                widget.onToggleLibrary(conv.id);
              } else if (val == 'delete') {
                widget.onDeleteConversation(conv.id);
              }
            },
            itemBuilder: (ctx) => [
              PopupMenuItem(
                value: 'rename',
                child: Row(
                  children: [
                    Icon(Icons.edit_outlined, size: 16),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        tr('Renommer'),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'library',
                child: Row(
                  children: [
                    Icon(
                        conv.isSavedInLibrary
                            ? Icons.bookmark_remove_outlined
                            : Icons.bookmark_add_outlined,
                        size: 16),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        conv.isSavedInLibrary
                            ? tr('Retirer de Library')
                            : tr('Sauvegarder dans Library'),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'delete',
                child: Row(
                  children: [
                    Icon(Icons.delete_outline_rounded,
                        size: 16, color: Color(0xFFDC2626)),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        tr('Supprimer'),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Color(0xFFDC2626)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          onTap: () => widget.onSelectConversation(conv.id),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchQuery.trim().toLowerCase();
    final visibleConvs = q.isEmpty
        ? widget.conversations
        : widget.conversations.where((c) {
            if (c.title.toLowerCase().contains(q)) return true;
            return c.messages.any((m) => m.text.toLowerCase().contains(q));
          }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Le mobile possède déjà cette action dans l'AppBar.
        if (!widget.isDrawer)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: FilledButton.icon(
              onPressed: widget.onNewConversation,
              icon: const Icon(Icons.add_rounded, size: 20),
              label: Text(tr('Nouvelle conversation'),
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
              style: FilledButton.styleFrom(
                backgroundColor: FDTheme.blue,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(46),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        // Zone défilante : Espace de travail + Espace PRO + Historique récent
        Expanded(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, 10, 20, 6),
                child: Text(
                  tr('IA & SAVOIR'),
                  style: TextStyle(
                    fontSize: 11.5,
                    color: FDTheme.subtle,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              _navItem(
                  0, Icons.chat_bubble_outline_rounded, tr('Assistant IA')),
              _navItem(1, Icons.explore_outlined, tr('Explorer')),
              _navItem(2, Icons.bookmark_outline_rounded, tr('Bibliothèque')),
              if (widget.canProjects)
                _navItem(3, Icons.folder_special_outlined, tr('Projets')),
              Padding(
                padding: EdgeInsets.fromLTRB(20, 14, 20, 6),
                child: Text(
                  tr('INTELLIGENCE SECTORIELLE'),
                  style: TextStyle(
                    fontSize: 11.5,
                    color: FDTheme.subtle,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              _navItem(4, Icons.show_chart_rounded, tr('Marchés & Crédit')),
              _navItem(
                5,
                Icons.eco_outlined,
                widget.hasPremiumKey
                    ? tr('Agriculture · Agro PRO')
                    : tr('Agriculture'),
              ),
              const Divider(
                  height: 18, thickness: 1, color: FDTheme.canvasSoft),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 10, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('HISTORIQUE RÉCENT'),
                        style: TextStyle(
                          fontSize: 12,
                          color: FDTheme.subtle,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        _searching ? Icons.close_rounded : Icons.search_rounded,
                        size: 17,
                        color: FDTheme.subtle,
                      ),
                      tooltip: _searching
                          ? tr('Fermer la recherche')
                          : tr('Rechercher dans l’historique'),
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints(minWidth: 44, minHeight: 44),
                      onPressed: () {
                        setState(() {
                          _searching = !_searching;
                          if (!_searching) {
                            _searchQuery = '';
                            _searchCtrl.clear();
                          }
                        });
                      },
                    ),
                  ],
                ),
              ),
              if (_searching)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
                  child: TextField(
                    controller: _searchCtrl,
                    autofocus: true,
                    onChanged: (v) => setState(() => _searchQuery = v),
                    decoration: InputDecoration(
                      hintText: tr('Filtrer les discussions…'),
                      isDense: true,
                      prefixIcon: Icon(Icons.search_rounded, size: 17),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                  ),
                ),
              if (visibleConvs.isEmpty)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Text(
                    q.isNotEmpty
                        ? tr('Aucune conversation ne correspond.')
                        : tr('Aucune conversation enregistrée.'),
                    style: const TextStyle(fontSize: 14, color: FDTheme.muted),
                  ),
                )
              else
                ..._buildGroupedConversations(visibleConvs),
            ],
          ),
        ),
        // Pied de Sidebar façon ChatGPT (Profil / Compte + Accès PRO)
        const Divider(height: 1, thickness: 1, color: FDTheme.line),
        if (widget.isAuthenticated)
          _buildAuthenticatedFooter()
        else
          _buildGuestFooter(),
      ],
    );
  }

  Widget _buildAuthenticatedFooter() {
    final user = widget.authUser;
    final name = user?['display_name']?.toString().trim() ?? '';
    final email = user?['email']?.toString().trim() ?? '';
    final displayTitle =
        name.isNotEmpty ? name : (email.isNotEmpty ? email : tr('Mon compte'));
    final displaySubtitle = widget.hasPremiumKey
        ? tr('FreeData PRO · Synchronisé')
        : (name.isNotEmpty && email.isNotEmpty
            ? email
            : tr('Plan Gratuit · Synchronisé'));

    return Padding(
      padding: const EdgeInsets.all(10),
      child: PopupMenuButton<String>(
        tooltip: tr('Menu du compte'),
        offset: const Offset(0, -268),
        color: FDTheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        shadowColor: FDTheme.shadow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: FDTheme.line),
        ),
        constraints: const BoxConstraints(minWidth: 252, maxWidth: 260),
        onSelected: (val) {
          if (val == 'account') {
            widget.onOpenAccount();
          } else if (val == 'subscription') {
            widget.onOpenSubscription();
          } else if (val == 'settings') {
            widget.onOpenSettings();
          } else if (val == 'support') {
            widget.onOpenSupport();
          } else if (val == 'docs') {
            widget.onOpenDocs();
          } else if (val == 'logout') {
            widget.onLogout();
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem<String>(
            enabled: false,
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: FDTheme.ink,
                  ),
                ),
                if (email.isNotEmpty && email != displayTitle)
                  Text(
                    email,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: FDTheme.subtle,
                    ),
                  ),
              ],
            ),
          ),
          const PopupMenuDivider(height: 8),
          _MainShellState._buildMenuOption(
            value: 'account',
            icon: Icons.person_outline_rounded,
            label: tr('Mon compte & Profil'),
          ),
          _MainShellState._buildMenuOption(
            value: 'subscription',
            icon: Icons.workspace_premium_outlined,
            label: widget.hasPremiumKey
                ? tr('Abonnement & Quotas')
                : tr('Passer à PRO'),
            highlight: !widget.hasPremiumKey,
          ),
          _MainShellState._buildMenuOption(
            value: 'settings',
            icon: Icons.tune_rounded,
            label: tr('Préférences'),
          ),
          _MainShellState._buildMenuOption(
            value: 'support',
            icon: Icons.support_agent_outlined,
            label: tr('Assistance & Avis'),
          ),
          _MainShellState._buildMenuOption(
            value: 'docs',
            icon: Icons.menu_book_outlined,
            label: tr('Documentation'),
          ),
          const PopupMenuDivider(height: 8),
          _MainShellState._buildMenuOption(
            value: 'logout',
            icon: Icons.logout_rounded,
            label: tr('Se déconnecter'),
            color: FDTheme.danger,
          ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: FDTheme.canvas,
            border: Border.all(color: FDTheme.line),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 17,
                backgroundColor: FDTheme.blue,
                child: Text(
                  _initials(user),
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 12),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: FDTheme.ink),
                    ),
                    Text(
                      displaySubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: widget.hasPremiumKey
                            ? FDTheme.greenDark
                            : FDTheme.subtle,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: widget.hasPremiumKey
                      ? FDTheme.greenSoft
                      : FDTheme.surface,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: widget.hasPremiumKey
                        ? FDTheme.green.withValues(alpha: 0.3)
                        : FDTheme.line,
                  ),
                ),
                child: Text(
                  widget.hasPremiumKey ? 'PRO' : tr('Gratuit'),
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: widget.hasPremiumKey
                        ? FDTheme.greenDark
                        : FDTheme.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGuestFooter() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Sur Desktop, Se connecter / S'inscrire sont déjà en haut à droite (pas de doublon dans la sidebar).
        if (widget.isDrawer && !widget.hasPremiumKey)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: widget.onLogin,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: FDTheme.ink,
                      side: const BorderSide(color: FDTheme.line),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      minimumSize: const Size(0, 34),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    child: Text(tr('Connexion'),
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    onPressed: widget.onRegister,
                    style: FilledButton.styleFrom(
                      backgroundColor: FDTheme.ink,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      minimumSize: const Size(0, 34),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    child: Text(tr('Créer compte'),
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(10.0),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.hasPremiumKey ? widget.onConfigurePremiumKey : null,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  children: [
                    Semantics(
                      label: tr('Logo FreeData.AI'),
                      child: const FDLogoBadge(size: 34, radius: 8),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'FreeData.AI',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.bold,
                              color: FDTheme.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.hasPremiumKey
                                ? tr('Abonnement PRO actif · Tchad')
                                : tr('Intelligence des Marchés · Tchad'),
                            style: TextStyle(
                              fontSize: 12.0,
                              color: widget.hasPremiumKey
                                  ? FDTheme.greenDark
                                  : FDTheme.subtle,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    if (widget.hasPremiumKey) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: FDTheme.greenSoft,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: FDTheme.green.withValues(alpha: 0.3),
                          ),
                        ),
                        child: const Text(
                          'PRO',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: FDTheme.greenDark,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _navItem(int index, IconData icon, String label) {
    final isSelected = widget.currentIndex == index;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: ListTile(
        dense: false,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        tileColor: isSelected ? FDTheme.blueSoft : Colors.transparent,
        leading: Icon(
          icon,
          color: isSelected ? FDTheme.blue : FDTheme.subtle,
          size: 22,
        ),
        title: Text(
          label,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            color: isSelected ? FDTheme.blue : FDTheme.ink,
          ),
        ),
        onTap: () => widget.onSelectNavigation(index),
      ),
    );
  }
}

class _RenameConversationDialog extends StatefulWidget {
  final String initialTitle;

  const _RenameConversationDialog({required this.initialTitle});

  @override
  State<_RenameConversationDialog> createState() =>
      _RenameConversationDialogState();
}

class _RenameConversationDialogState extends State<_RenameConversationDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialTitle);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Renommer la conversation')),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(labelText: tr('Titre de la conversation')),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Annuler'))),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          child: Text(tr('Enregistrer')),
        ),
      ],
    );
  }
}

class _OwnedAdminRoute extends StatefulWidget {
  const _OwnedAdminRoute();

  @override
  State<_OwnedAdminRoute> createState() => _OwnedAdminRouteState();
}

class _OwnedAdminRouteState extends State<_OwnedAdminRoute> {
  final ApiService _api = ApiService();

  @override
  void dispose() {
    _api.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DeferredScreen(
      libraryKey: 'admin',
      loadLibrary: admin_lib.loadLibrary,
      builder: (_) => admin_lib.AdminScreen(apiService: _api),
    );
  }
}
