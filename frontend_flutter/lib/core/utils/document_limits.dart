import '../../l10n/app_locale.dart';

/// Taille maximale acceptée côté client (plan le plus large). Le serveur applique
/// ensuite la limite exacte du plan de l'utilisateur (2, 10 ou 25 Mo).
const int kMaxClientDocumentBytes = 25 * 1024 * 1024;

/// Message calme si le fichier est trop lourd pour être envoyé, sinon `null`.
String? documentSizeProblem(String name, int bytes) {
  if (bytes <= kMaxClientDocumentBytes) return null;
  final mb = (bytes / (1024 * 1024)).toStringAsFixed(1);
  return tr(
    '« {v1} » fait {v2} Mo : c’est trop volumineux. Choisissez un fichier de 25 Mo maximum (2 Mo en offre gratuite).',
    {'v1': name, 'v2': mb},
  );
}
