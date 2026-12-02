import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodukromental/creature_design.dart';
import 'package:sodukromental/creature_view.dart';
import 'package:sodukromental/creatures.dart';

void main() {
  testWidgets(
    'a concealed wizard saves one branch and defers unlearned skills',
    (tester) async {
      var draft = const CreatureDesignDraft(commandId: 'saved-hatch');
      CreatureRecipe? committed;
      var hatches = 0;
      Widget play() => MaterialApp(
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () => Navigator.of(context).push<Creature>(
              MaterialPageRoute(
                builder: (context) => CreatureDesignScreen(
                  initial: draft,
                  milestone: GrowthMilestone.five,
                  quote: (count) => HatchPrice.quote(1, count),
                  wallet: (_) => [],
                  balance: () => '4 DNA · 8 RNA',
                  onDraftChanged: (value) => draft = value,
                  onHatch: (id, recipe, quote) async {
                    expect(id, 'saved-hatch');
                    expect(quote, HatchPrice.quote(1, 1));
                    committed = recipe;
                    hatches++;
                    return Creature.generate(
                      runSeed: 4,
                      sequence: 1,
                      unlockedDigits: 5,
                      recipe: recipe,
                    );
                  },
                ),
              ),
            ),
            child: const Text('Open creator'),
          ),
        ),
      );

      Future<void> press(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(play());
      await press(find.text('Open creator'));
      expect(find.text('Choose a lineage'), findsOneWidget);
      expect(find.text('A digit gets loose'), findsNothing);
      expect(find.byType(CreatureSprite), findsNothing);
      await press(find.text('Plant'));
      await press(find.text('Catch both').first);
      expect(find.text('The colony needs a roof'), findsOneWidget);
      expect(find.text('A path goes dark'), findsNothing);
      await press(find.text('Fit the supports'));
      expect(find.text('A path goes dark'), findsOneWidget);
      expect(find.textContaining('A fresh upright'), findsOneWidget);

      final saved = CreatureDesignDraft.fromJson(draft.toJson());
      expect(saved.nextStep, 3);
      await tester.pumpWidget(const SizedBox.shrink());
      draft = saved;
      await tester.pumpWidget(play());
      await press(find.text('Open creator'));
      await press(find.text('Scout the entrance'));
      await press(find.text('Leave this lesson open'));
      expect(find.text('Hatch this creature?'), findsOneWidget);
      expect(find.byType(CreatureSprite), findsNothing);
      final confirmation = CreatureDesignDraft.fromJson(draft.toJson());
      expect(confirmation.complete, isTrue);
      await press(find.text('Hatch · 4 DNA · 8 RNA'));
      expect(hatches, 1);
      final path = committed!.ecologyPath!;
      expect(path.decisions, {DecisionFamily.digit: EcologyChoice.gatherPair});
      expect(path.intentions, {
        DecisionFamily.roof: EcologyChoice.fitSupports,
        DecisionFamily.light: EcologyChoice.scoutEntrance,
      });
      expect(EcologyPath.fromJson(path.toJson()).intentions, path.intentions);
    },
  );

  test('a legacy answer remains attached to its corresponding question', () {
    final old = CreatureDraft(
      commandId: 'legacy',
      recipe: CreatureRecipe(
        ecologyPath: EcologyPath(
          founder: CreatureFounder.fungal,
          nicheId: 'fungus.lantern',
          decisions: const {
            DecisionFamily.digit: EcologyChoice.chase,
            DecisionFamily.roof: EcologyChoice.fitSupports,
          },
        ),
      ),
      reviewing: true,
    );
    final migrated = CreatureDesignDraft.fromJson(old.toJson());
    expect(migrated.nextStep, 2);
    expect(migrated.order.first, DecisionFamily.light);
    expect(migrated.answers[DecisionFamily.roof], EcologyChoice.fitSupports.id);
  });
}
