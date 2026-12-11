import 'dart:async';
import '../../l10n/app_locale.dart';

import '../../services/api_service.dart';

String get _genericError => tr('Une erreur est survenue. Réessayez.');

bool _looksLikeNetworkError(String text) {
  return text.contains('ClientException') ||
      text.contains('SocketException') ||
      text.contains('Failed to fetch');
}

bool _looksTechnical(String text) {
  return text.contains('http://') ||
      text.contains('https://') ||
      text.contains('Instance of') ||
      text.contains('is not a subtype') ||
      text.contains('RangeError') ||
      text.contains('StateError') ||
      text.contains('NoSuchMethodError') ||
      text.contains('UnsupportedError') ||
      text.contains('Null check operator');
}

bool _looksLikeServerDump(String text) {
  final lower = text.toLowerCase();
  return lower.contains('traceback') ||
      lower.contains('internal server error') ||
      lower.contains('<html') ||
      lower.contains('{"') ||
      lower.contains('supabase') ||
      lower.contains('postgrest') ||
      lower.contains('sqlalchemy') ||
      lower.contains('httpx');
}

/// Message d'une réponse HTTP en échec : jamais de détail d'infrastructure.
String _apiMessage(ApiHttpException error) {
  final text = error.message.trim();
  if (error.statusCode >= 500) {
    return tr(
        'Le service est momentanément indisponible. Réessayez dans un instant.');
  }
  if (error.statusCode == 429) {
    return tr(
        'Trop de demandes en peu de temps. Patientez un instant puis réessayez.');
  }
  if (text.isEmpty || _looksTechnical(text) || _looksLikeServerDump(text)) {
    return _genericError;
  }
  return text;
}

/// Transforme une erreur technique en message lisible pour l'utilisateur.
String errText(Object error) {
  if (error is ApiHttpException) return _apiMessage(error);
  if (error is TimeoutException) {
    return tr('Le serveur met trop de temps à répondre. Réessayez.');
  }
  if (error is FormatException) {
    return tr('Réponse inattendue du serveur. Réessayez.');
  }
  final text = error
      .toString()
      .replaceFirst('Exception: ', '')
      .replaceFirst('Invalid argument(s): ', '')
      .trim();
  if (_looksLikeNetworkError(text)) {
    return tr('Connexion impossible. Vérifiez votre réseau.');
  }
  if (text.isEmpty || _looksTechnical(text) || _looksLikeServerDump(text)) {
    return _genericError;
  }
  return text;
}
