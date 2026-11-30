import 'package:flutter/material.dart';
import '../../core/fd_theme.dart';

class SourceCard extends StatelessWidget {
  final Map<String, dynamic> source;

  const SourceCard({super.key, required this.source});

  @override
  Widget build(BuildContext context) {
    final name = source['name']?.toString() ??
        source['title']?.toString() ??
        source['source']?.toString() ??
        'Source';
    final details = source['details']?.toString() ??
        source['provenance']?.toString() ??
        source['description']?.toString();

    return Container(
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
                          fontSize: 12.5,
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
                      fontSize: 11.5,
                      color: FDTheme.subtle,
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
