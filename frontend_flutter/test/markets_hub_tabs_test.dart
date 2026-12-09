import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:freedata_ai/screens/markets_hub_screen.dart';
import 'package:freedata_ai/services/api_service.dart';

void main() {
  testWidgets('Markets hub exposes exactly 4 tabs and sub-sections',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarketsHubScreen(apiService: ApiService()),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(Tab), findsNWidgets(4));
    expect(find.text('Prix & prévisions'), findsOneWidget);
    expect(find.text('Intelligence'), findsOneWidget);
    expect(find.text('Surveillance'), findsOneWidget);
    expect(find.text('Plan & crédit'), findsOneWidget);

    await tester.tap(find.text('Plan & crédit'));
    await tester.pumpAndSettle();
    expect(find.text('Investissement'), findsOneWidget);
    expect(find.text('Exploitation'), findsOneWidget);
    expect(find.text('Crédit'), findsOneWidget);
  });
  testWidgets('Markets hub navigation remains usable on a narrow phone',
      (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: Scaffold(
          body: MarketsHubScreen(apiService: ApiService()),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(Tab), findsNWidgets(4));
    expect(tester.takeException(), isNull);

    final lastTab = find.text('Plan & crédit');
    await tester.ensureVisible(lastTab);
    await tester.pumpAndSettle();
    await tester.tap(lastTab);
    await tester.pumpAndSettle();

    expect(find.text('Investissement'), findsOneWidget);
    expect(find.text('Exploitation'), findsOneWidget);
    expect(find.text('Crédit'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

}
