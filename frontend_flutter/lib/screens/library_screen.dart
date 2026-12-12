import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/pdf_download.dart';
import '../l10n/app_locale.dart';

import '../core/fd_theme.dart';
import '../services/api_service.dart';
import '../services/conversation_storage.dart';

export '../core/utils/formatters.dart' show stripMarkdown;

class LibraryScreen extends StatefulWidget {
  final ApiService apiService;
  final List<ConversationThread>? conversations;
  final VoidCallback? onConversationsUpdated;
  final void Function(String conversationId)? onOpenConversation;

  const LibraryScreen({
    super.key,
    required this.apiService,
    this.conversations,
    this.onConversationsUpdated,
    this.onOpenConversation,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<ConversationThread> _allConversations = const [];
  bool _loading = true;
  String _searchQuery = '';
  bool _showTrash = false;
  bool _filterSavedOnly = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.conversations != null && widget.conversations!.isNotEmpty) {
      _allConversations = widget.conversations!;
      _loading = false;
    }
    _load();
  }

  @override
  void didUpdateWidget(covariant LibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = widget.conversations;
    if (incoming != null && incoming != oldWidget.conversations) {
      // Recharger le stockage complet (y compris corbeille) pour capter les suppressions faites depuis la barre latérale.
      _load();
    }
  }

  Future<void> _load() async {
    final conversations = await LocalConversationStorage.instance
        .loadConversations(includeDeleted: true);
    if (!mounted) return;
    setState(() {
      _allConversations = conversations;
      _loading = false;
    });
  }

  Future<void> _toggleBookmark(String id) async {
    await LocalConversationStorage.instance.toggleLibrarySaved(id);
    await _load();
    widget.onConversationsUpdated?.call();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content:
            Text(tr('Statut de sauvegarde mis à jour dans la Bibliothèque')),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _delete(String id) async {
    await LocalConversationStorage.instance.deleteConversation(id);
    await _load();
    widget.onConversationsUpdated?.call();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('Conversation déplacée vers la Corbeille')),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _restore(String id) async {
    await LocalConversationStorage.instance.restoreConversation(id);
    await _load();
    widget.onConversationsUpdated?.call();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('Conversation restaurée avec succès')),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _permanentlyDelete(String id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Supprimer définitivement ?')),
        content: Text(
          tr('Cette conversation sera définitivement effacée du stockage local et ne pourra plus être restaurée.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Annuler')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            child: Text(tr('Supprimer')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await LocalConversationStorage.instance.permanentlyDelete(id);
    await _load();
    widget.onConversationsUpdated?.call();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('Conversation définitivement supprimée')),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _exportMarkdown(ConversationThread conv) {
    final buffer = StringBuffer();
    buffer.writeln('# ${conv.title}');
    buffer.writeln(tr('Date : {v1}', {'v1': conv.updatedAt.toIso8601String()}));
    buffer.writeln('');
    for (final msg in conv.messages) {
      if (msg.role == 'user') {
        buffer.writeln(tr('### Utilisateur'));
        buffer.writeln(msg.text);
        buffer.writeln('');
      } else {
        buffer.writeln(tr('### Assistant FreeData.AI'));
        buffer.writeln(msg.text);
        buffer.writeln('');
      }
    }

    final cleaned = conv.title.replaceAll(RegExp(r'[^A-Za-z0-9À-ÿ _-]'), '');
    final safeName = cleaned.trim().replaceAll(' ', '_');
    triggerFileDownload(
      Uint8List.fromList(utf8.encode(buffer.toString())),
      '${safeName.isEmpty ? 'conversation' : safeName}.md',
      'text/markdown',
    );
    final args = {'v1': conv.title};
    final message = tr('Export Markdown téléchargé pour "{v1}" (.md)', args);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 720;

    final nonEmptyConversations =
        _allConversations.where((c) => c.messages.isNotEmpty).toList();
    final activeConversations =
        nonEmptyConversations.where((c) => !c.isDeleted).toList();
    final savedConversations =
        activeConversations.where((c) => c.isSavedInLibrary).toList();
    final deletedConversations =
        nonEmptyConversations.where((c) => c.isDeleted).toList();

    List<ConversationThread> baseList;
    if (_showTrash) {
      baseList = deletedConversations;
    } else if (_filterSavedOnly) {
      baseList = savedConversations;
    } else {
      baseList = activeConversations;
    }

    final displayedList = baseList.where((c) {
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      final inTitle = c.title.toLowerCase().contains(q);
      final inMessages =
          c.messages.any((m) => m.text.toLowerCase().contains(q));
      return inTitle || inMessages;
    }).toList();

    return Material(
      color: Colors.white,
      child: RefreshIndicator(
        onRefresh: () async {
          await _load();
          widget.onConversationsUpdated?.call();
        },
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding:
              EdgeInsets.fromLTRB(compact ? 18 : 32, 24, compact ? 18 : 32, 36),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('Bibliothèque'),
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            color: FDTheme.ink,
                          ),
                        ),
                      ),
                      Visibility(
                        visible: !compact,
                        child: IconButton(
                          icon: const Icon(
                            Icons.refresh_rounded,
                            size: 22,
                            color: AppColors.subtle,
                          ),
                          tooltip: tr('Rafraîchir'),
                          onPressed: () {
                            _load();
                            widget.onConversationsUpdated?.call();
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tr('Retrouvez vos conversations, vos favoris et les éléments placés dans la corbeille.'),
                    style: TextStyle(
                      color: FDTheme.muted,
                      fontSize: AppText.heading,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 18),
                  // Barre de recherche
                  TextField(
                    controller: _searchController,
                    onChanged: (v) => setState(() => _searchQuery = v.trim()),
                    style: const TextStyle(
                        fontSize: AppText.heading, color: AppColors.ink),
                    decoration: InputDecoration(
                      hintText:
                          tr('Rechercher dans les conversations et analyses…'),
                      hintStyle: const TextStyle(
                          fontSize: AppText.heading, color: AppColors.subtle),
                      prefixIcon: const Icon(Icons.search_rounded,
                          size: 22, color: AppColors.subtle),
                      suffixIcon: _searchQuery.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close_rounded,
                                  size: 20, color: AppColors.subtle),
                              tooltip: tr('Effacer la recherche'),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                            ),
                      filled: true,
                      fillColor: AppColors.canvas,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 14),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: AppColors.line),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: AppColors.line),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Sélecteur de filtres sur une seule ligne
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          avatar: Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 16,
                            color: (!_showTrash && !_filterSavedOnly)
                                ? AppColors.blue
                                : AppColors.subtle,
                          ),
                          label: Text(tr('Toutes ({v1})',
                              {'v1': activeConversations.length})),
                          selected: !_showTrash && !_filterSavedOnly,
                          selectedColor: AppColors.blueSoft,
                          labelStyle: TextStyle(
                            color: (!_showTrash && !_filterSavedOnly)
                                ? AppColors.blue
                                : AppColors.body,
                            fontWeight: FontWeight.w600,
                            fontSize: AppText.bodyLarge,
                          ),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 6),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                          onSelected: (val) => setState(() {
                            _showTrash = false;
                            _filterSavedOnly = false;
                          }),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          avatar: Icon(
                            Icons.bookmark_rounded,
                            size: 16,
                            color: (!_showTrash && _filterSavedOnly)
                                ? AppColors.blue
                                : AppColors.subtle,
                          ),
                          label: Text(tr('Favoris ({v1})',
                              {'v1': savedConversations.length})),
                          selected: !_showTrash && _filterSavedOnly,
                          selectedColor: AppColors.blueSoft,
                          labelStyle: TextStyle(
                            color: (!_showTrash && _filterSavedOnly)
                                ? AppColors.blue
                                : AppColors.body,
                            fontWeight: FontWeight.w600,
                            fontSize: AppText.bodyLarge,
                          ),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 6),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                          onSelected: (val) => setState(() {
                            _showTrash = false;
                            _filterSavedOnly = true;
                          }),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          avatar: Icon(
                            Icons.delete_outline_rounded,
                            size: 16,
                            color: _showTrash
                                ? AppColors.danger
                                : AppColors.subtle,
                          ),
                          label: Text(tr('Corbeille ({v1})',
                              {'v1': deletedConversations.length})),
                          selected: _showTrash,
                          selectedColor: AppColors.dangerSoft,
                          labelStyle: TextStyle(
                            color: _showTrash
                                ? AppColors.danger
                                : AppColors.subtle,
                            fontWeight: FontWeight.w600,
                            fontSize: AppText.bodyLarge,
                          ),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 6),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                          onSelected: (val) => setState(() {
                            _showTrash = true;
                            _filterSavedOnly = false;
                          }),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (_loading)
                    FDLoadingState(
                        message: tr('Chargement de la bibliothèque…'))
                  else if (displayedList.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: FDEmptyState(
                        title: _showTrash
                            ? tr('Corbeille vide')
                            : (_searchQuery.trim().isNotEmpty
                                ? tr('Aucun résultat')
                                : (_filterSavedOnly
                                    ? tr('Aucun favori enregistré')
                                    : tr(
                                        'Aucune conversation pour le moment'))),
                        subtitle: _showTrash
                            ? tr(
                                'Les conversations mises à la corbeille peuvent être restaurées ici.')
                            : (_searchQuery.trim().isNotEmpty
                                ? tr(
                                    'Essayez un autre mot-clé ou réinitialisez la recherche.')
                                : (_filterSavedOnly
                                    ? tr(
                                        'Ajoutez vos discussions clés en favoris pour les retrouver rapidement ici.')
                                    : tr(
                                        'Vos échanges apparaîtront ici après votre première conversation avec l’IA.'))),
                        icon: _showTrash
                            ? Icons.delete_outline_rounded
                            : (_searchQuery.trim().isNotEmpty
                                ? Icons.search_off_rounded
                                : (_filterSavedOnly
                                    ? Icons.bookmark_border_rounded
                                    : Icons.history_rounded)),
                      ),
                    )
                  else
                    Column(
                      children: displayedList.map((conv) {
                        final isDeleted = _showTrash;
                        return Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          elevation: 0,
                          color: isDeleted
                              ? const Color(0xFFFFF7F7)
                              : Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(
                              color: isDeleted
                                  ? AppColors.dangerBorder
                                  : AppColors.line,
                              width: 1.2,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    IconButton(
                                      icon: Icon(
                                        isDeleted
                                            ? Icons.delete_outline_rounded
                                            : (conv.isSavedInLibrary
                                                ? Icons.bookmark_rounded
                                                : Icons
                                                    .bookmark_border_rounded),
                                        size: 20,
                                        color: isDeleted
                                            ? FDTheme.danger
                                            : (conv.isSavedInLibrary
                                                ? FDTheme.blue
                                                : FDTheme.subtle),
                                      ),
                                      tooltip: conv.isSavedInLibrary
                                          ? tr('Retirer des favoris')
                                          : tr(
                                              'Enregistrer dans la Bibliothèque'),
                                      padding: const EdgeInsets.all(10),
                                      constraints: const BoxConstraints(
                                          minWidth: 44, minHeight: 44),
                                      onPressed: isDeleted
                                          ? null
                                          : () => _toggleBookmark(conv.id),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        conv.title,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: AppText.title,
                                          color: FDTheme.ink,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (!isDeleted) ...[
                                      IconButton(
                                        icon: const Icon(Icons.download_rounded,
                                            size: 20, color: FDTheme.subtle),
                                        tooltip: tr('Exporter (.md)'),
                                        padding: const EdgeInsets.all(10),
                                        constraints: const BoxConstraints(
                                            minWidth: 44, minHeight: 44),
                                        onPressed: () => _exportMarkdown(conv),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                            Icons.delete_outline_rounded,
                                            size: 20,
                                            color: FDTheme.danger),
                                        tooltip: tr('Mettre à la corbeille'),
                                        padding: const EdgeInsets.all(10),
                                        constraints: const BoxConstraints(
                                            minWidth: 44, minHeight: 44),
                                        onPressed: () => _delete(conv.id),
                                      ),
                                    ] else ...[
                                      TextButton.icon(
                                        onPressed: () => _restore(conv.id),
                                        icon: const Icon(Icons.restore_rounded,
                                            size: 18, color: FDTheme.green),
                                        label: const Text('Restaurer',
                                            style: TextStyle(
                                                color: FDTheme.green,
                                                fontSize: AppText.body,
                                                fontWeight: FontWeight.w600)),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                            Icons.delete_forever_rounded,
                                            size: 20,
                                            color: FDTheme.danger),
                                        tooltip: tr('Supprimer définitivement'),
                                        padding: const EdgeInsets.all(10),
                                        constraints: const BoxConstraints(
                                            minWidth: 44, minHeight: 44),
                                        onPressed: () =>
                                            _permanentlyDelete(conv.id),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  stripMarkdown(conv.previewText),
                                  style: const TextStyle(
                                    fontSize: AppText.heading,
                                    color: FDTheme.muted,
                                    height: 1.5,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        tr(
                                            '{v1} message(s) · Modifié le {v2}/{v3}/{v4}',
                                            {
                                              'v1': conv.messages.length,
                                              'v2': conv.updatedAt.day
                                                  .toString()
                                                  .padLeft(2, '0'),
                                              'v3': conv.updatedAt.month
                                                  .toString()
                                                  .padLeft(2, '0'),
                                              'v4': conv.updatedAt.year
                                            }),
                                        style: const TextStyle(
                                            fontSize: AppText.body,
                                            color: AppColors.subtle),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (!isDeleted &&
                                        widget.onOpenConversation != null)
                                      TextButton.icon(
                                        onPressed: () =>
                                            widget.onOpenConversation!(conv.id),
                                        icon: const Icon(
                                            Icons.arrow_forward_rounded,
                                            size: 16),
                                        label: Text(tr('Ouvrir l’échange'),
                                            style: TextStyle(
                                                fontSize: AppText.bodyLarge,
                                                fontWeight: FontWeight.w600)),
                                        style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 6),
                                          minimumSize: const Size(0, 36),
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  const SizedBox(height: 24),
                  // Cartes d'aide et statut
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final itemWidth = constraints.maxWidth < 700
                          ? constraints.maxWidth
                          : (constraints.maxWidth - 16) / 2;
                      return Wrap(
                        spacing: 16,
                        runSpacing: 16,
                        children: [
                          SizedBox(
                            width: itemWidth,
                            child: FDCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(Icons.insights_rounded,
                                          color: FDTheme.blue, size: 22),
                                      SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          tr('Analyses'),
                                          style: TextStyle(
                                              fontWeight: FontWeight.w700,
                                              color: FDTheme.ink,
                                              fontSize: AppText.title),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    tr('Synthèses et comparaisons de prix extraites de vos échanges.'),
                                    style: TextStyle(
                                        fontSize: AppText.bodyLarge,
                                        color: FDTheme.muted,
                                        height: 1.5),
                                  ),
                                  const SizedBox(height: 12),
                                  FDBadge(
                                    label: tr('DISPONIBLE EN LOCAL'),
                                    color: FDTheme.green,
                                    backgroundColor:
                                        FDTheme.green.withValues(alpha: 0.10),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          SizedBox(
                            width: itemWidth,
                            child: FDCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                          widget.apiService.isAuthenticated
                                              ? Icons.cloud_done_outlined
                                              : Icons.storage_rounded,
                                          color:
                                              widget.apiService.isAuthenticated
                                                  ? FDTheme.green
                                                  : FDTheme.blue,
                                          size: 22),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          widget.apiService.isAuthenticated
                                              ? tr('Stockage & Synchro Cloud')
                                              : tr('Stockage local'),
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              color: FDTheme.ink,
                                              fontSize: AppText.title),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    widget.apiService.isAuthenticated
                                        ? tr(
                                            'Vos conversations sont sauvegardées sur cet appareil et synchronisées automatiquement avec votre compte FreeData.AI.')
                                        : tr(
                                            'Vos conversations sont enregistrées uniquement sur cet appareil. Connectez-vous pour activer la synchronisation cloud multi-appareils.'),
                                    style: const TextStyle(
                                        fontSize: AppText.bodyLarge,
                                        color: FDTheme.muted,
                                        height: 1.5),
                                  ),
                                  const SizedBox(height: 12),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      FDBadge(
                                        label: tr('STOCKÉ LOCALEMENT'),
                                        color: FDTheme.blue,
                                        backgroundColor: FDTheme.blue
                                            .withValues(alpha: 0.10),
                                      ),
                                      FDBadge(
                                        label: widget.apiService.isAuthenticated
                                            ? tr('SYNCHRONISATION CLOUD ACTIVE')
                                            : tr(
                                                'SYNCHRONISATION INDISPONIBLE'),
                                        color: widget.apiService.isAuthenticated
                                            ? FDTheme.greenDark
                                            : FDTheme.muted,
                                        backgroundColor:
                                            widget.apiService.isAuthenticated
                                                ? FDTheme.greenSoft
                                                : FDTheme.canvasSoft,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
