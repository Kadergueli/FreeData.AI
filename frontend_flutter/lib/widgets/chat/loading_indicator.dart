import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/fd_theme.dart';
import '../../l10n/app_locale.dart';

class LoadingIndicator extends StatelessWidget {
  final String? label;

  const LoadingIndicator({super.key, this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FDLogoBadge(size: 26, radius: 6),
          const SizedBox(width: 12),
          Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: FDTheme.canvas,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: FDTheme.line),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(FDTheme.blue),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    label ?? tr('FreeData.AI analyse les données...'),
                    style: const TextStyle(
                      fontSize: AppText.body,
                      color: FDTheme.subtle,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
