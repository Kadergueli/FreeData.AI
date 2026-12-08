import 'package:web/web.dart' as web;

/// Retire de la barre d'adresse les paramètres sensibles (clé PRO) sans recharger la page.
void removeSensitiveQueryParams(List<String> names) {
  final uri = Uri.parse(web.window.location.href);
  if (!names.any(uri.queryParameters.containsKey)) return;
  final kept = Map<String, String>.from(uri.queryParameters)
    ..removeWhere((key, _) => names.contains(key));
  final query = kept.isEmpty ? '' : '?${Uri(queryParameters: kept).query}';
  final fragment = uri.hasFragment ? '#${uri.fragment}' : '';
  web.window.history.replaceState(null, '', '${uri.path}$query$fragment');
}
