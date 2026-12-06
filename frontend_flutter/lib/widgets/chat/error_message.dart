import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/fd_theme.dart';
import '../../l10n/app_locale.dart';

/// Message d'échec discret : ton neutre, aucune couleur d'alarme, aucun détail technique.
class ErrorMessage extends StatefulWidget {
  final String message;
  final Future<void> Function()? onRetry;

  const ErrorMessage({
    super.key,
    required this.message,
    this.onRetry,
  });

  @override
  State<ErrorMessage> createState() => _ErrorMessageState();
}

class _ErrorMessageState extends State<ErrorMessage> {
  bool _retrying = false;

  Future<void> _handleRetry() async {
    if (_retrying || widget.onRetry == null) return;
    setState(() => _retrying = true);
    try {
      await widget.onRetry!();
    } finally {
      if (mounted) {
        setState(() => _retrying = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: FDTheme.canvas,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: FDTheme.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.info_outline_rounded,
                color: FDTheme.subtle, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('La réponse n’a pas pu aboutir'),
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: FDTheme.ink,
                    fontSize: AppText.bodyLarge,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.message,
                  style: const TextStyle(
                    fontSize: AppText.body,
                    color: FDTheme.subtle,
                    height: 1.45,
                  ),
                ),
                if (widget.onRetry != null) ...[
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: _retrying ? null : _handleRetry,
                    icon: _retrying
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded,
                            size: 16, color: FDTheme.blue),
                    label: Text(
                      _retrying ? tr('Nouvelle tentative…') : tr('Réessayer'),
                      style: const TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w600,
                        color: FDTheme.blue,
                      ),
                    ),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
