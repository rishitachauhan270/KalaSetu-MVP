// "Publish करें" card (UI preview of multi-platform publishing): renders the
// platforms, toggles a selection, and fits a phone-width screen.
import 'package:artisanx/l10n/artisan_strings.dart';
import 'package:artisanx/widgets/marketplace_publish_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Hosts the card with its own selection state (as the screen does).
class _Host extends StatefulWidget {
  const _Host(this.strings);
  final ArtisanStrings strings;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  final Set<String> selected = {};

  @override
  Widget build(BuildContext context) => MarketplacePublishCard(
        strings: widget.strings,
        selected: selected,
        onToggle: (code) => setState(() {
          if (!selected.remove(code)) selected.add(code);
        }),
      );
}

Future<void> _pump(WidgetTester tester, ArtisanStrings strings, {double width = 360}) async {
  // A phone-width screen (the test font is wider than real Devanagari, so
  // fitting here is a strict check).
  tester.view.physicalSize = Size(width * 3, 2400);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: _Host(strings),
      ),
    ),
  ));
}

void main() {
  testWidgets('Hindi: heading, subtitle, the four platforms and "more coming"', (tester) async {
    await _pump(tester, ArtisanStrings.hi);
    expect(find.text('Publish करें'), findsOneWidget);
    expect(find.text('अगर चाहें तो इन platforms पर भी अपना product बेच सकते हैं'), findsOneWidget);
    for (final name in ['Amazon', 'ONDC', 'Flipkart', 'Meesho']) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    expect(find.text('आने वाले marketplaces'), findsOneWidget);
    expect(find.text('जल्द आ रहे हैं'), findsOneWidget);
    expect(tester.takeException(), isNull); // no overflow at 360dp
  });

  testWidgets('tapping a platform selects it; tapping again unselects it', (tester) async {
    await _pump(tester, ArtisanStrings.hi);
    final amazon = find.byKey(const Key('marketplace-amazon'));
    final checked = find.descendant(of: amazon, matching: find.byIcon(Icons.check_circle));

    expect(checked, findsNothing);
    await tester.tap(amazon);
    await tester.pump();
    expect(checked, findsOneWidget);

    await tester.tap(find.byKey(const Key('marketplace-ondc')));
    await tester.pump();
    expect(find.byIcon(Icons.check_circle), findsNWidgets(2)); // multi-select

    await tester.tap(amazon);
    await tester.pump();
    expect(checked, findsNothing);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });

  testWidgets('"more marketplaces" is not selectable', (tester) async {
    await _pump(tester, ArtisanStrings.hi);
    await tester.tap(find.byKey(const Key('marketplace-future')));
    await tester.pump();
    expect(find.byIcon(Icons.check_circle), findsNothing);
  });

  testWidgets('fits a small phone too (320dp) in Hindi and English', (tester) async {
    await _pump(tester, ArtisanStrings.hi, width: 320);
    expect(tester.takeException(), isNull);
    await _pump(tester, ArtisanStrings.en, width: 320);
    expect(find.text('Publish'), findsOneWidget);
    expect(find.text('Future Marketplaces'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
