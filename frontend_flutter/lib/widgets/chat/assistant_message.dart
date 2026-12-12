import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'package:flutter/services.dart';
import '../../core/fd_theme.dart';
import '../../core/models/chat_models.dart';
import '../../core/utils/formatters.dart';
import 'markdown_renderer.dart';
import 'source_card.dart';
import 'data_cards.dart';
import 'error_message.dart';
import '../../l10n/app_locale.dart';

class AssistantMessage extends StatelessWidget {
  final ChatMessage message;
  final Future<void> Function()? onRetry;
  final VoidCallback? onSaveToLibrary;
  final bool isSavedInLibrary;
  final bool showSaveButton;

  /// Relance la dernière question (uniquement sur la dernière réponse).
  final Future<void> Function()? onRegenerate;

  /// Envoie un avis sur la réponse : 5 = utile, 1 = à améliorer.
  final Future<void> Function(int rating)? onFeedback;

  const AssistantMessage({
    super.key,
    required this.message,
    this.onRetry,
    this.onSaveToLibrary,
    this.isSavedInLibrary = false,
    this.showSaveButton = true,
    this.onRegenerate,
    this.onFeedback,
  });

  static final RegExp _trailingDisclaimerRegex = RegExp(
    r'\n{1,2}[_*]*((?:Indicateur informatif|Une prévision est une estimation|Les indicateurs constituent une aide)[^\n]+)[_*]*\s*$',
  );

  ({String body, String? disclaimer}) _extractBodyAndDisclaimer() {
    final explicitDisclaimer =
        message.metadata['disclaimer']?.toString().trim();
    final match = _trailingDisclaimerRegex.firstMatch(message.text);
    if (match != null) {
      final body = message.text.substring(0, match.start).trimRight();
      final extracted =
          match.group(1)?.replaceAll(RegExp(r'^[_*\s]+|[_*\s]+$'), '').trim();
      return (
        body: body.isNotEmpty ? body : message.text,
        disclaimer:
            (explicitDisclaimer != null && explicitDisclaimer.isNotEmpty)
                ? explicitDisclaimer
                : extracted,
      );
    }
    return (
      body: message.text,
      disclaimer: (explicitDisclaimer != null && explicitDisclaimer.isNotEmpty)
          ? explicitDisclaimer
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool hasError = message.metadata['error'] == true;
    final bool isStreaming = message.metadata['streaming'] == true;
    final bool wasInterrupted = message.metadata['interrupted'] == true;
    final bool stoppedByUser = message.metadata['interrupted_by_user'] == true;
    final List<Map<String, dynamic>> sources =
        (message.sources).cast<Map<String, dynamic>>();
    final dynamic tableData = message.metadata['table'] ??
        message.metadata['data'] ??
        message.metadata['results'];
    final List<Map<String, dynamic>> tableRows = tableData is List
        ? tableData
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList()
        : const <Map<String, dynamic>>[];
    final dynamic chartData =
        message.metadata['chart'] ?? message.metadata['chart_data'];
    final dynamic summary =
        message.metadata['summary'] ?? message.metadata['analysis'];
    final parsed = _extractBodyAndDisclaimer();

    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const FDLogoBadge(size: 20, radius: 5),
              const SizedBox(width: 8),
              const Text(
                'FreeData.AI',
                style: TextStyle(
                  fontSize: AppText.caption,
                  fontWeight: FontWeight.w600,
                  color: FDTheme.subtle,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (hasError)
            ErrorMessage(
              message: message.text,
              onRetry: onRetry,
            )
          else ...[
            MarkdownRenderer(content: parsed.body),
            if (summary is Map) ...[
              AnalysisSummary(summary: Map<String, dynamic>.from(summary)),
            ],
            if (tableRows.isNotEmpty) ...[
              DataTableCard(rows: tableRows),
            ],
            if (chartData != null) ...[
              ChartCard(data: chartData),
            ],
            if (sources.isNotEmpty) ...[
              ...sources.map((s) => SourceCard(source: s)),
            ],
            if (parsed.disclaimer != null && parsed.disclaimer!.isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 10),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: FDTheme.canvas,
                  border: Border.all(color: FDTheme.line),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  parsed.disclaimer!,
                  style: const TextStyle(
                    fontSize: AppText.caption,
                    height: 1.45,
                    color: FDTheme.subtle,
                  ),
                ),
              ),
            if (wasInterrupted)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    const Icon(Icons.pause_circle_outline_rounded,
                        size: 16, color: FDTheme.subtle),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        stoppedByUser
                            ? tr('Réponse arrêtée')
                            : tr(
                                'Réponse interrompue : le texte ci-dessus est incomplet.'),
                        style: const TextStyle(
                          fontSize: AppText.body,
                          color: FDTheme.subtle,
                        ),
                      ),
                    ),
                    if (onRetry != null && !stoppedByUser)
                      TextButton(
                        onPressed: () => onRetry!(),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(tr('Réessayer'),
                            style: TextStyle(fontSize: AppText.body)),
                      ),
                  ],
                ),
              ),
            if (!isStreaming) ...[
              const SizedBox(height: 8),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  IconButton(
                    icon: const Icon(Icons.copy_rounded,
                        size: 18, color: FDTheme.subtle),
                    tooltip: tr('Copier la réponse'),
                    padding: const EdgeInsets.all(10),
                    constraints:
                        const BoxConstraints(minWidth: 44, minHeight: 44),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(
                          text: cleanMarkdownForClipboard(message.text)));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content:
                              Text(tr('Réponse copiée dans le presse-papiers')),
                          duration: Duration(seconds: 2),
                        ),
                      );
                    },
                  ),
                  if (onFeedback != null)
                    AnswerFeedbackButtons(onFeedback: onFeedback!),
                  if (onRegenerate != null)
                    TextButton.icon(
                      key: const ValueKey('regenerate-answer'),
                      icon: const Icon(Icons.refresh_rounded,
                          size: 18, color: FDTheme.subtle),
                      label: Text(
                        tr('Régénérer'),
                        style: TextStyle(
                          fontSize: AppText.bodyLarge,
                          fontWeight: FontWeight.w500,
                          color: FDTheme.subtle,
                        ),
                      ),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        minimumSize: const Size(0, 44),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => onRegenerate!(),
                    ),
                  if (showSaveButton)
                    TextButton.icon(
                      icon: Icon(
                        isSavedInLibrary
                            ? Icons.bookmark_rounded
                            : Icons.bookmark_border_rounded,
                        size: 18,
                        color: isSavedInLibrary ? FDTheme.blue : FDTheme.subtle,
                      ),
                      label: Text(
                        isSavedInLibrary
                            ? tr('Enregistrée dans Library')
                            : tr('Sauvegarder dans Library'),
                        style: TextStyle(
                          fontSize: AppText.bodyLarge,
                          fontWeight: FontWeight.w500,
                          color:
                              isSavedInLibrary ? FDTheme.blue : FDTheme.subtle,
                        ),
                      ),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        minimumSize: const Size(0, 44),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () {
                        if (onSaveToLibrary != null) {
                          onSaveToLibrary!();
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(tr(
                                  'Analyse enregistrée dans la Bibliothèque locale')),
                              duration: Duration(seconds: 2),
                            ),
                          );
                        }
                      },
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Pouces « utile / à améliorer » : un seul avis par réponse, erreurs silencieuses
/// et calmes (le message de remerciement n'apparaît que si l'envoi a réussi).
class AnswerFeedbackButtons extends StatefulWidget {
  final Future<void> Function(int rating) onFeedback;

  const AnswerFeedbackButtons({super.key, required this.onFeedback});

  @override
  State<AnswerFeedbackButtons> createState() => _AnswerFeedbackButtonsState();
}

class _AnswerFeedbackButtonsState extends State<AnswerFeedbackButtons> {
  int? _sent;
  bool _busy = false;

  Future<void> _send(int rating) async {
    if (_busy || _sent != null) return;
    setState(() => _busy = true);
    try {
      await widget.onFeedback(rating);
      if (!mounted) return;
      setState(() => _sent = rating);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(tr('Merci pour votre retour.')),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
              tr('Votre avis n’a pas pu être envoyé. Réessayez plus tard.')),
          duration: Duration(seconds: 3),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget button(
        int rating, IconData icon, IconData doneIcon, String tip, Key key) {
      final selected = _sent == rating;
      return IconButton(
        key: key,
        icon: Icon(selected ? doneIcon : icon,
            size: 18, color: selected ? FDTheme.blue : FDTheme.subtle),
        tooltip: tip,
        padding: const EdgeInsets.all(10),
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        onPressed: _sent == null && !_busy ? () => _send(rating) : null,
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(5, Icons.thumb_up_alt_outlined, Icons.thumb_up_alt_rounded,
            tr('Réponse utile'), const ValueKey('feedback-up')),
        button(1, Icons.thumb_down_alt_outlined, Icons.thumb_down_alt_rounded,
            tr('Réponse à améliorer'), const ValueKey('feedback-down')),
      ],
    );
  }
}
