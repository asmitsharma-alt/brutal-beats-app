import 'package:brutal_beats/widgets/adaptive_choice_group.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('compact width shows every choice in a two-column grid', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: _ChoiceHarness()));

    expect(tester.takeException(), isNull);
    expect(find.byType(ChoiceChip), findsNWidgets(4));
    expect(
      tester.getTopLeft(find.text('All')).dy,
      tester.getTopLeft(find.text('Favorites')).dy,
    );
    expect(
      tester.getTopLeft(find.text('Recent')).dy,
      greaterThan(tester.getTopLeft(find.text('All')).dy),
    );

    await tester.tap(find.text('Albums'));
    await tester.pump();

    final albumsChip = tester.widget<ChoiceChip>(
      find.ancestor(of: find.text('Albums'), matching: find.byType(ChoiceChip)),
    );
    expect(albumsChip.selected, isTrue);
  });

  testWidgets('wide width keeps all choices on one row', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: _ChoiceHarness()));

    final top = tester.getTopLeft(find.text('All')).dy;
    expect(tester.getTopLeft(find.text('Favorites')).dy, top);
    expect(tester.getTopLeft(find.text('Recent')).dy, top);
    expect(tester.getTopLeft(find.text('Albums')).dy, top);
    expect(tester.takeException(), isNull);
  });
}

class _ChoiceHarness extends StatefulWidget {
  const _ChoiceHarness();

  @override
  State<_ChoiceHarness> createState() => _ChoiceHarnessState();
}

class _ChoiceHarnessState extends State<_ChoiceHarness> {
  String selected = 'all';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(18),
        child: AdaptiveChoiceGroup<String>(
          selected: selected,
          onChanged: (value) => setState(() => selected = value),
          choices: const [
            AdaptiveChoice(value: 'all', label: 'All', color: Colors.yellow),
            AdaptiveChoice(
              value: 'favorites',
              label: 'Favorites',
              color: Colors.pink,
            ),
            AdaptiveChoice(
              value: 'recent',
              label: 'Recent',
              color: Colors.cyan,
            ),
            AdaptiveChoice(
              value: 'albums',
              label: 'Albums',
              color: Colors.green,
            ),
          ],
        ),
      ),
    );
  }
}
