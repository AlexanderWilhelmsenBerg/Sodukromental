import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodukromental/board_view.dart';
import 'package:sodukromental/campaign.dart';
import 'package:sodukromental/colony_screen.dart';
import 'package:sodukromental/creatures.dart';
import 'package:sodukromental/tilt_input.dart';

void main() {
  for (final width in [320.0, 375.0, 414.0, 768.0]) {
    testWidgets('campaign fits $width dp with enlarged text', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 1150);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      final run = Campaign();
      await tester.pumpWidget(_app(run, scale: 1.6));
      expect(find.byType(SudokuBoardView), findsOneWidget);
      expect(find.text('Where are the numbers?'), findsNothing);
      expect(find.byKey(const ValueKey('tutorial-token-0')), findsNothing);
      final prompt = find.textContaining('In this 4×4 puzzle');
      expect(
        tester.getTopLeft(prompt).dy,
        greaterThan(tester.getBottomLeft(find.byType(SudokuBoardView)).dy),
      );
      for (final (from, to) in [(5, 1), (9, 5), (10, 9), (5, 4)]) {
        expect(run.slide(from, to), isTrue);
      }
      await tester.pumpWidget(_app(run, scale: 1.6));
      await tester.pumpAndSettle();
      expect(find.text('Where are the numbers?'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        expect(find.byKey(ValueKey('tutorial-token-$i')), findsOneWidget);
      }
      await tester.tap(find.text('Where are the numbers?'));
      await tester.pumpAndSettle();
      final accessibleChoice = find.widgetWithText(
        ListTile,
        'Printed 4, 1 of 3',
      );
      expect(tester.getSize(accessibleChoice).height, greaterThanOrEqualTo(48));
      Navigator.of(tester.element(accessibleChoice)).pop();
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Row 1 column 1, 1, locked'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  }

  testWidgets(
    'opening uses selected and dragged sentence tokens and resumes a delivery',
    (tester) async {
      final start = DateTime.utc(2026);
      var run = Campaign(now: start);
      await tester.pumpWidget(_app(run));
      Future<void> cell(int index) async {
        await tester.tap(find.byKey(ValueKey('cell-$index')));
        await tester.pumpAndSettle();
      }

      for (final (from, to) in [(5, 1), (9, 5), (10, 9), (5, 4)]) {
        await cell(from);
        await cell(to);
      }
      expect(run.tutorialReady, isTrue);
      final token = find.byKey(const ValueKey('tutorial-token-0'));
      final gap = find.byKey(const ValueKey('cell-3'));
      await tester.dragFrom(
        tester.getCenter(token),
        tester.getCenter(gap) - tester.getCenter(token),
      );
      await tester.pumpAndSettle();
      expect(run.usedTutorialTokens, {0});
      for (final (id, to) in [(2, 5), (1, 10)]) {
        await tester.tap(find.byKey(ValueKey('tutorial-token-$id')));
        await tester.pumpAndSettle();
        await cell(to);
      }
      expect(run.dna, 3);
      await tester.ensureVisible(find.text('Create amoeba'));
      await tester.tap(find.text('Create amoeba'));
      await tester.pump();
      expect(run.dna, 0);
      run = Campaign.fromJson(run.toJson());
      run.tick(start.add(const Duration(seconds: 3)));
      await tester.pumpWidget(_app(run));
      await tester.pump();
      expect(run.creatures, hasLength(1));
      final offer = run.offers.single;
      final offerTile = find.byKey(ValueKey('offer-${offer.id}'));
      await tester.ensureVisible(offerTile);
      await tester.tap(offerTile);
      await tester.pump();
      await tester.ensureVisible(find.byKey(const ValueKey('cell-12')));
      await cell(12);
      expect(run.cleared, isTrue);
      expect(run.rna, 6);
      await tester.ensureVisible(find.text('Grow to 5×5'));
      await tester.tap(find.text('Grow to 5×5'));
      await tester.pumpAndSettle();
      expect(run.board.id, 'growth-5');
      expect(find.text('Request digits'), findsOneWidget);
    },
  );

  testWidgets('a delivered digit goes straight to the chosen empty cell', (
    tester,
  ) async {
    final start = DateTime.utc(2026);
    final saved = Campaign(now: start).toJson()
      ..['clears'] = ['opening']
      ..['creatures'] = [Creature.amoeba(41).toJson()];
    final run = Campaign.fromJson(saved);
    expect(run.openBoard('growth-5'), isTrue);
    expect(run.requestDigit(5), isTrue);
    for (var seconds = 1; seconds <= 60 && run.offers.isEmpty; seconds++) {
      run.tick(start.add(Duration(seconds: seconds)));
    }
    final offer = run.offers.singleWhere((offer) => offer.digit == 5);
    final index = run.board.indices.firstWhere(
      (i) => run.board.solution[i] == 5 && run.cells[i] == 0,
    );
    await tester.pumpWidget(_app(run));
    final target = find.byKey(ValueKey('cell-$index'));
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pump();
    final delivery = find.byKey(ValueKey('offer-${offer.id}'));
    await tester.ensureVisible(delivery);
    await tester.tap(delivery);
    await tester.pump();
    expect(run.cells[index], 5);
    expect(run.offers.where((o) => o.id == offer.id), isEmpty);
  });

  testWidgets('two matching, idle helpers flock at the tray', (tester) async {
    final start = DateTime.utc(2026);
    final amoeba = Creature.amoeba(1).toJson();
    final second = Creature.amoeba(2).toJson()
      ..['id'] = 'next-helper'
      ..['isAmoeba'] = false;
    final saved = Campaign(now: start).toJson()
      ..['clears'] = ['opening', 'growth-5']
      ..['creatures'] = [amoeba, second];
    final run = Campaign.fromJson(saved);
    expect(run.openBoard('growth-6'), isTrue);
    for (var step = 1; step <= 180 && run.reaction == null; step++) {
      run.tick(start.add(Duration(milliseconds: step * 100)));
    }
    expect(run.reaction?.kind, ReactionKind.flock);
    expect(run.reaction?.index, -1);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_app(run));
    expect(find.byKey(ValueKey('reacting-${amoeba['id']}')), findsOneWidget);
    expect(find.byKey(const ValueKey('reacting-next-helper')), findsOneWidget);
    expect(find.bySemanticsLabel('2 helpers gathered for 4'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('dense grid offers linear placement at 320 dp', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 1150);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final opening = Campaign().toJson();
    final renban = boardsById['renban']!;
    final saved = opening
      ..['clears'] = campaignBoards.take(6).map((board) => board.id).toList()
      ..['progress']['renban'] = {
        'cells': renban.givens,
        'visible': renban.indices.toList(),
        'fixed': renban.indices.where((i) => renban.givens[i] != 0).toList(),
        'stock': {
          '1': [
            {'id': 'renban-test-1'},
          ],
        },
      };
    final run = Campaign.fromJson(saved);
    expect(run.openBoard('renban'), isTrue);
    await tester.pumpWidget(_app(run, scale: 1.6));
    await tester.pumpAndSettle();
    final teacherPlay = find.widgetWithText(FilledButton, 'Play');
    if (teacherPlay.evaluate().isNotEmpty) {
      await tester.tap(teacherPlay);
      await tester.pumpAndSettle();
    }
    final empty = run.cells.indexOf(0);
    expect(empty, lessThan(run.board.size));
    final digit = run.tray.keys.first;
    final tile = find.byKey(ValueKey('tray-$digit'));
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    final selector = find.text('Select square');
    await tester.ensureVisible(selector);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    final target = find.widgetWithText(ListTile, 'Column ${empty + 1}');
    expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(run.cells[empty], digit);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tile supply keeps fixed 3 by 3 positions and request states', (
    tester,
  ) async {
    final saved = Campaign().toJson()..['clears'] = ['opening'];
    final run = Campaign.fromJson(saved);
    expect(run.openBoard('growth-5'), isTrue);
    await tester.pumpWidget(_app(run));

    expect(find.byKey(const ValueKey('tile-supply-grid')), findsOneWidget);
    for (var digit = 1; digit <= 9; digit++) {
      expect(
        find.byKey(ValueKey('tray-$digit')),
        digit <= 5 ? findsOneWidget : findsNothing,
      );
    }
    expect(
      find.bySemanticsLabel('Digit 6 unavailable on this board'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Digit 5, none available. Request 5'),
      findsOneWidget,
    );
    final directCell = run.board.indices.firstWhere(
      (index) =>
          run.cells[index] == 0 &&
          run.board.solution[index] < 5 &&
          (run.tray[run.board.solution[index]] ?? 0) > 0,
    );
    final directDigit = run.board.solution[directCell];
    final directCellFinder = find.byKey(ValueKey('cell-$directCell'));
    await tester.ensureVisible(directCellFinder);
    await tester.tap(directCellFinder);
    await tester.pump();
    final directStock = find.byKey(ValueKey('tray-$directDigit'));
    await tester.ensureVisible(directStock);
    await tester.tap(directStock);
    await tester.pump();
    expect(run.cells[directCell], directDigit);
    final missingFive = find.byKey(const ValueKey('tray-5'));
    await tester.ensureVisible(missingFive);
    await tester.tap(missingFive);
    await tester.pumpAndSettle();
    expect(find.text('Request digits'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on-hand order can bring an exact pad tile and take it back', (
    tester,
  ) async {
    final saved = Campaign().toJson()
      ..['clears'] = ['opening']
      ..['creatures'] = [Creature.amoeba(41).toJson()];
    final run = Campaign.fromJson(saved);
    expect(run.openBoard('growth-5'), isTrue);
    final tileId = run.trayTileIds[1]!.first;
    await tester.pumpWidget(_app(run));

    final request = find.text('Request digits');
    await tester.ensureVisible(request.first);
    await tester.tap(request.first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '1'));
    await tester.pump();
    await tester.tap(find.widgetWithText(SwitchListTile, 'Bring from pad'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Bring from pad'));
    await tester.pumpAndSettle();

    expect(run.digitReservations, hasLength(1));
    expect(run.digitReservations.single.tileId, tileId);
    final useNow = find.text('Use now');
    await tester.ensureVisible(useNow);
    await tester.tap(useNow);
    await tester.pump();
    expect(run.digitReservations, isEmpty);
    expect(run.trayTileIds[1], contains(tileId));
    expect(tester.takeException(), isNull);
  });

  testWidgets('classic shatter frees an exact digit before Renban opens', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(414, 1280);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final classic = boardsById['growth-9']!;
    final saved = Campaign().toJson()
      ..['active'] = classic.id
      ..['clears'] = campaignBoards.take(6).map((board) => board.id).toList()
      ..['creatures'] = [Creature.amoeba(41).toJson()]
      ..['seenLessons'] = ['renban']
      ..['progress'][classic.id] = {
        'cells': classic.solution,
        'visible': classic.indices.toList(),
        'fixed': classic.indices
            .where((cell) => classic.givens[cell] > 0)
            .toList(),
        'cleared': true,
      };
    final run = Campaign.fromJson(saved);
    await tester.pumpWidget(_app(run, reduceMotion: false, showHabitat: false));
    expect(run.board.id, 'growth-9');
    expect(run.openBoard('renban'), isFalse);
    await tester.tap(find.text('Break open the grid'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(run.shatter!.openedSeams, 0);
    expect(
      find.byKey(ValueKey('strike-0-${run.creatures.first.id}')),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(run.shatter!.openedSeams, 1);

    final first = run.shatter!.fragments.values.firstWhere(
      (fragment) => fragment.state == ShatterFragmentState.unsorted,
    );
    expect(run.shatter!.openedSeams, 1);
    expect(run.shatter!.strikeWorkers[0], run.creatures.first.id);
    expect(run.detachedShatterCells, isNotEmpty);
    final loose = find.byKey(ValueKey('loose-${first.tileId}'));
    final releaseY = tester.getCenter(loose).dy;
    for (var frame = 0; frame < 22; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.getCenter(loose).dy, greaterThan(releaseY));
    final matching = find.byKey(ValueKey('tray-${first.digit}'));
    final incorrect = find.byKey(ValueKey('tray-${first.digit == 1 ? 2 : 1}'));
    await tester.dragFrom(
      tester.getCenter(loose),
      tester.getCenter(incorrect) - tester.getCenter(loose),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      run.shatter!.fragments[first.tileId]!.state,
      ShatterFragmentState.unsorted,
    );
    await tester.dragFrom(
      tester.getCenter(loose),
      tester.getCenter(matching) - tester.getCenter(loose),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      run.shatter!.fragments[first.tileId]!.state,
      ShatterFragmentState.stock,
    );

    await tester.tap(find.text('Skip animation'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Continue to Renban'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final teacherPlay = find.widgetWithText(FilledButton, 'Play');
    if (teacherPlay.evaluate().isNotEmpty) {
      await tester.ensureVisible(teacherPlay);
      await tester.tap(teacherPlay);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(run.board.id, 'renban');
    expect(run.shatter!.fragments, hasLength(81));
    expect(run.trayTileIds[first.digit], contains(first.tileId));
    final physical = find
        .byWidgetPredicate((widget) => widget.key.toString().contains('loose-'))
        .first;
    final id = (tester.widget(physical).key! as ValueKey<String>).value
        .substring('loose-'.length);
    final targetIndex = run.board.indices.firstWhere(
      (cell) => !run.fixed.contains(cell),
    );
    final target = find.byKey(ValueKey('cell-$targetIndex'));
    await tester.tap(physical);
    await tester.pump();
    await tester.tap(target);
    await tester.pump(const Duration(milliseconds: 300));
    expect(run.cellTileIds[targetIndex], id);
    expect(run.undo(), isTrue);
    expect(run.shatter!.fragments[id]!.state, ShatterFragmentState.unsorted);
    expect(tester.takeException(), isNull);
  });

  test('tilt requires stable dominant readings and covers all directions', () {
    final start = DateTime.utc(2026);
    final input = TiltInput();
    for (final (x, y, direction) in [
      (-9.0, 0.0, GravityDirection.right),
      (0.0, -9.0, GravityDirection.up),
      (9.0, 0.0, GravityDirection.left),
      (0.0, 9.0, GravityDirection.down),
    ]) {
      input.reset(
        direction == GravityDirection.down
            ? GravityDirection.up
            : GravityDirection.down,
      );
      expect(input.add(0, 0, start), isNull);
      GravityDirection? settled;
      for (var i = 1; i < 20; i++) {
        final emitted = input.add(
          x,
          y,
          start.add(Duration(milliseconds: i * 20)),
        );
        if (emitted != null) settled = emitted;
      }
      expect(settled, direction);
      expect(input.add(x, y, start.add(const Duration(seconds: 1))), isNull);
    }
  });
}

Widget _app(
  Campaign run, {
  double scale = 1,
  bool reduceMotion = true,
  bool showHabitat = true,
}) => MaterialApp(
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(
        textScaler: TextScaler.linear(scale),
        disableAnimations: reduceMotion,
      ),
      child: ColonyScreen(
        campaign: run,
        onChanged: () {},
        tiltEnabled: false,
        showHabitat: showHabitat,
      ),
    ),
  ),
);
