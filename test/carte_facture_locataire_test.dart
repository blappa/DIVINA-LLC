import 'package:divina_shopping/carte_facture_locataire.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const originalTitle =
      'Bonus du 27/09/2026 au 02/10/2026 · payé par DIVINA LLC (AIDE)';
  const displayedTitle = 'Bonus du 27/09/2026 au 02/10/2026';
  const metadata =
      'Facture de contrat • Réf. FIM-NIVEAU3ST-01102026-F02848A4 • Échéance : 02/10/2026';

  Future<void> ouvrir(
    WidgetTester tester,
    double width, {
    ValueChanged<String>? action,
    double textScale = 1,
    bool paid = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 1200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var expanded = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 1200),
              textScaler: TextScaler.linear(textScale),
            ),
            child: StatefulBuilder(
              builder: (context, refresh) => CarteFactureLocataire(
                icon: const Icon(
                  Icons.receipt_long_outlined,
                  color: Colors.red,
                ),
                title: originalTitle,
                payer: 'Paiement par Divina LLC',
                category: 'Autres frais',
                metadata: metadata,
                balance: paid ? 'Reste : 0 FCFA' : 'Reste : 16 000 FCFA',
                statusLabel: paid ? 'Payée' : 'En retard · 90 j',
                statusColor: paid ? Colors.green : Colors.red,
                expanded: expanded,
                onTap: () {
                  action?.call('toggle');
                  refresh(() => expanded = !expanded);
                },
                actions: [
                  if (!paid)
                    IconButton(
                      tooltip: 'Régler la facture',
                      onPressed: () => action?.call('payment'),
                      icon: const Icon(Icons.payments_outlined),
                    ),
                  IconButton(
                    tooltip: 'Modifier la facture',
                    onPressed: () => action?.call('edit'),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                  IconButton(
                    tooltip: 'Ouvrir la facture',
                    onPressed: () => action?.call('document'),
                    icon: const Icon(Icons.open_in_new),
                  ),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final width in [
    320.0,
    390.0,
    639.0,
    640.0,
    768.0,
    1024.0,
    1280.0,
    1366.0,
    1920.0,
  ]) {
    testWidgets('readable invoice card without overflow at $width px', (
      tester,
    ) async {
      await ouvrir(tester, width);
      expect(find.text(displayedTitle), findsOneWidget);
      expect(
        find.text('Payé par DIVINA LLC (AIDE) • Autres frais'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<CarteFactureLocataire>(find.byType(CarteFactureLocataire))
            .title,
        originalTitle,
      );
      expect(
        tester.getSize(find.text(displayedTitle)).width,
        greaterThanOrEqualTo(200),
      );
      final meta = tester.widget<Text>(find.text(metadata));
      expect(meta.maxLines, 1);
      expect(meta.overflow, TextOverflow.ellipsis);
      final titleRect = tester.getRect(find.text(displayedTitle));
      final balanceRect = tester.getRect(find.text('Reste : 16 000 FCFA'));
      if (width < 640) expect(balanceRect.top, greaterThan(titleRect.bottom));
      if (width >= 1280) expect(balanceRect.left, greaterThan(titleRect.right));
      expect(
        tester.getRect(find.byIcon(Icons.keyboard_arrow_down)).right,
        lessThanOrEqualTo(width - 16),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'row and chevron toggle independently of payment and document actions',
    (tester) async {
      final calls = <String>[];
      await ouvrir(tester, 1280, action: calls.add);
      await tester.tap(find.byTooltip('Régler la facture'));
      await tester.pumpAndSettle();
      expect(calls, ['payment']);
      expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
      await tester.tap(find.byTooltip('Modifier la facture'));
      await tester.tap(find.byTooltip('Ouvrir la facture'));
      await tester.pumpAndSettle();
      expect(calls, ['payment', 'edit', 'document']);
      await tester.tap(find.text(displayedTitle));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.keyboard_arrow_up), findsOneWidget);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
      expect(calls, ['payment', 'edit', 'document', 'toggle', 'toggle']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('paid values and missing payment action remain unchanged', (
    tester,
  ) async {
    await ouvrir(tester, 390, paid: true);
    expect(find.text('Reste : 0 FCFA'), findsOneWidget);
    expect(find.text('Payée'), findsOneWidget);
    expect(find.byTooltip('Régler la facture'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text keeps the information column readable', (
    tester,
  ) async {
    await ouvrir(tester, 320, textScale: 2);
    expect(
      tester.getSize(find.text(displayedTitle)).width,
      greaterThanOrEqualTo(200),
    );
    expect(tester.takeException(), isNull);
  });
}
