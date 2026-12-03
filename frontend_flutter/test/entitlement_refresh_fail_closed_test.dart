import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:freedata_ai/services/api_service.dart';

void main() {
  test('failed entitlement refresh removes stale privileged UI capabilities',
      () async {
    final client = MockClient((request) async {
      return http.Response('temporary failure', 503);
    });
    final api = ApiService(client: client)
      ..setAuthSession(
        token: 'premium-session',
        user: const {'user_id': 'premium-user'},
        isPro: true,
        entitlements: const {
          'chat',
          'explore',
          'markets',
          'agro_pro',
          'market_intel',
          'advanced_analytics',
          'data_exports',
        },
      );

    await expectLater(
      api.refreshFeatureEntitlements(),
      throwsA(isA<ApiHttpException>()),
    );

    expect(api.can('agro_pro'), isFalse);
    expect(api.can('market_intel'), isFalse);
    expect(api.can('advanced_analytics'), isFalse);
    expect(api.can('data_exports'), isFalse);
    expect(api.can('projects'), isTrue);
    client.close();
  });

  test('new registration refreshes exact trial capabilities from domains API',
      () async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/api/v1/auth/register')) {
        return http.Response(
          jsonEncode({
            'token': 'trial-session',
            'user': {'user_id': 'trial-user', 'email': 'trial@example.td'},
            'subscription': {'effective_plan_id': 'trial'},
            'is_pro': true,
            'entitlements': [
              'chat',
              'explore',
              'markets',
              'agro_pdf',
              'credit_passport',
              'projects',
              'ml_studio',
              'watchlists',
            ],
            'roles': ['user'],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/api/v1/domains')) {
        return http.Response(
          jsonEncode({
            'domains': [],
            'entitlements': {
              'allowed_features': [
                'general_chat',
                'domain_chat',
                'rag_search',
                'analytics_read',
                'market_lookup',
                'project_workspace',
                'pro_pdf_reports',
                'llm_synthesis',
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('not found', 404);
    });
    final api = ApiService(client: client);

    await api.registerAccount(
      email: 'trial@example.td',
      password: 'Valid-password-123!',
    );

    expect(api.can('projects'), isTrue);
    expect(api.can('agro_pdf'), isTrue);
    expect(api.can('agro_pro'), isFalse);
    expect(api.can('market_intel'), isFalse);
    expect(api.can('watchlists'), isFalse);
    expect(api.can('advanced_analytics'), isFalse);
    client.close();
  });
}
