import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/fd_theme.dart';
import '../../core/utils/open_url.dart';
import '../../l10n/app_locale.dart';

class SourceCard extends StatelessWidget {
  final Map<String, dynamic> source;

  const SourceCard({super.key, required this.source});

  @override
  Widget build(BuildContext context) {
    final name = source['name']?.toString() ??
        source['title']?.toString() ??
        source['source']?.toString() ??
        tr('Source');
    final details = source['details']?.toString() ??
        source['provenance']?.toString() ??
        source['description']?.toString();

    final rawLink =
        (source['url'] ?? source['link'] ?? source['href'])?.toString().trim();
    final linkUri = Uri.tryParse(rawLink ?? '');
    final hasLink = linkUri != null &&
        (linkUri.scheme == 'https' || linkUri.scheme == 'http') &&
        linkUri.host.isNotEmpty;

    final card = Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: FDTheme.canvas,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: FDTheme.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: FDTheme.blueSoft,
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Icon(
              Icons.source_outlined,
              size: 14,
              color: FDTheme.blue,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        style: const TextStyle(
                          fontSize: AppText.body,
                          fontWeight: FontWeight.w600,
                          color: FDTheme.ink,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                if (details != null && details.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    details,
                    style: const TextStyle(
                      fontSize: AppText.caption,
                      color: FDTheme.subtle,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (hasLink) ...[
            const SizedBox(width: 8),
            const Icon(Icons.open_in_new_rounded,
                size: 15, color: FDTheme.subtle),
          ],
        ],
      ),
    );

    if (!hasLink) return card;
    return Semantics(
      link: true,
      label: tr('Ouvrir la source {v1}', {'v1': name}),
      child: InkWell(
        key: const ValueKey('source-link'),
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          if (!openExternalUrl(rawLink)) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                  content: Text(tr('Ce lien ne peut pas être ouvert ici.'))),
            );
          }
        },
        child: card,
      ),
    );
  }
}
