import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodukromental/campaign.dart';
import 'package:sodukromental/colony_atlas.dart';
import 'package:sodukromental/colony_world.dart';
import 'package:sodukromental/colony_world_layout.dart';

void main() {
  testWidgets(
    'atlas village stays reachable and seeded on narrow and wide boards',
    (tester) async {
      final atlas = (await tester.runAsync(ColonyAtlas.load))!;
      final structures = [
        'lodge',
        'village-center',
        'nest',
        'house',
        'storehouse',
        'water-tower',
      ];
      ColonyWorldLayout village(double width, int seed) {
        final aisle = ColonyWorldLayout.aisleFor(width);
        final board = Rect.fromLTWH(aisle, 10, width - aisle * 2, 268);
        final keypad = Rect.fromLTWH(aisle, 286, width - aisle * 2, 140);
        final description = Rect.fromLTWH(aisle, 434, width - aisle * 2, 68);
        return ColonyWorldLayout.place(
          size: Size(
            width,
            660 + ColonyWorldLayout.tailHeight(width, 1, structures),
          ),
          rects: {
            'content': Rect.fromLTWH(aisle, 0, width - aisle * 2, 660),
            'board': board,
            'pad': keypad,
            'description': description,
            ColonyWorldLayout.descriptionClearing: Rect.fromLTWH(
              aisle,
              504,
              width - aisle * 2,
              76,
            ),
          },
          siteIds: structures,
          atlas: atlas,
          seed: seed,
          scale: 1,
        );
      }

      for (final width in [320.0, 375.0, 414.0, 768.0]) {
        final layout = village(width, 23);
        final same = village(width, 23);
        expect(layout.sites, hasLength(structures.length));
        expect(
          layout.sites.map((site) => (site.art.id, site.pivot)),
          same.sites.map((site) => (site.art.id, site.pivot)),
        );
        final board = layout.rects['board']!;
        final pad = layout.rects['pad']!;
        for (final site in layout.sites) {
          expect(site.footprint.overlaps(board), isFalse);
          expect(site.footprint.overlaps(pad), isFalse);
          expect(site.footprint.contains(site.stand('build')), isFalse);
        }
        final start = layout.perch(board, .1, false);
        final end = layout.site('house')!.stand('build');
        final route = layout.routes(start, end).first;
        expect(route.length, greaterThan(150));
        expect(route.points, hasLength(greaterThan(1)));
        for (var i = 0; i <= 100; i++) {
          expect(board.contains(route.position(i / 100)), isFalse);
          expect(pad.contains(route.position(i / 100)), isFalse);
        }
      }
      expect(
        village(375, 23).sites.map((value) => value.pivot),
        isNot(village(375, 91).sites.map((value) => value.pivot)),
      );
    },
  );

  testWidgets('resident visual trip survives a campaign round trip', (
    tester,
  ) async {
    await tester.runAsync(ColonyAtlas.load);
    final start = DateTime.now();
    var campaign = Campaign(seed: 23, now: start);
    for (final (from, to) in [(5, 1), (9, 5), (10, 9), (5, 4)]) {
      expect(campaign.slide(from, to), isTrue);
    }
    for (final index in [3, 5, 10]) {
      expect(campaign.placeTutorialToken(index), isTrue);
    }
    expect(campaign.createAmoeba(), isTrue);
    campaign.tick(start.add(const Duration(seconds: 2)), offline: true);
    expect(campaign.place(12, 4), isTrue);
    expect(campaign.openBoard('growth-5'), isTrue);
    final resident = campaign.creatures.single.id;
    Widget world() => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ColonyWorld(
            campaign: campaign,
            reducedMotion: true,
            child: Column(
              children: const [
                ColonyWorldAnchor(id: 'board', child: SizedBox(height: 300)),
                ColonyWorldAnchor(id: 'pad', child: SizedBox(height: 90)),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(world());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    final route = campaign.residentSceneRoute(resident)!;
    expect(route['board'], 'growth-5');
    expect(route['points'], isA<List>());
    expect(find.byKey(ValueKey('world-resident-$resident')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());

    campaign = Campaign.fromJson(
      jsonDecode(jsonEncode(campaign.toJson())) as Map<String, dynamic>,
    );
    expect(campaign.residentSceneRoute(resident), route);
    await tester.pumpWidget(world());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    expect(campaign.residentSceneRoute(resident), route);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
