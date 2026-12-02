import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sodukromental/campaign.dart';
import 'package:sodukromental/creatures.dart';

final _epoch = DateTime.utc(2026, 1, 1);

Campaign _village({
  int residents = 1,
  int hydration = 100,
  int satiety = 100,
  int energy = 100,
  bool oneHelper = false,
}) {
  final saved = Campaign(now: _epoch).toJson();
  final roster = [
    for (var i = 0; i < residents; i++)
      Creature.generate(
        runSeed: 42,
        sequence: i,
        unlockedDigits: 7,
        recipe: i == 0
            ? CreatureRecipe.starter()
            : CreatureRecipe.communal(CreatureFounder.plant),
      ),
  ];
  final board = boardsById['growth-7']!;
  saved['progress'] = {
    board.id: {
      'cells': board.givens.toList(),
      'visible': board.indices.toList(),
      'fixed': [
        for (final i in board.indices)
          if (board.givens[i] != 0) i,
      ],
    },
  };
  saved
    ..['clears'] = ['opening', 'growth-5', 'growth-6']
    ..['active'] = board.id
    ..['creatures'] = [for (final resident in roster) resident.toJson()]
    ..['population'] = {'paused': true}
    ..['charter'] = oneHelper ? 'oneHelper' : 'standard'
    ..['needs'] = {
      'meters': {
        for (final resident in roster)
          resident.id: {
            'hydration': hydration,
            'satiety': satiety,
            'energy': energy,
          },
      },
    };
  return Campaign.fromJson(saved);
}

Campaign _reopen(Campaign run) => Campaign.fromJson(
  jsonDecode(jsonEncode(run.toJson())) as Map<String, dynamic>,
);

void _advance(Campaign run, {required int start, required int to}) {
  for (var second = start; second <= to; second++) {
    run.tick(_epoch.add(Duration(seconds: second)));
  }
}

void main() {
  test(
    'village starts full, drains by active time and stays paused offline',
    () {
      final run = _village();
      final id = run.creatures.single.id;
      _advance(run, start: 1, to: 12);
      expect(run.residentNeeds[id]!.hydration, 97);
      expect(run.residentNeeds[id]!.satiety, 98);
      expect(run.residentNeeds[id]!.energy, 99);
      run.tick(_epoch.add(const Duration(hours: 8)), offline: true);
      run.tick(_epoch.add(const Duration(hours: 9)), colonyVisible: false);
      final restored = _reopen(run);
      expect(restored.residentNeeds[id]!.hydration, 97);
      expect(restored.residentNeeds[id]!.satiety, 98);
      expect(restored.residentNeeds[id]!.energy, 99);
      expect(restored.weather.elapsed, 12000);
    },
  );

  test('two bowls reserve distinct cups and a drink survives cold reopen', () {
    var run = _village(residents: 2, hydration: 38, oneHelper: true);
    const glyph = 'growth-7:given-8';
    run.weather.observe(glyph, 2);
    _advance(run, start: 1, to: 1);
    final ids = run.creatures.map((resident) => resident.id).toSet();
    expect(run.careTrips.keys.toSet(), ids);
    expect(run.careTrips.values.map((trip) => trip.contour).toSet(), {0, 1});
    expect(run.weather.wetContours(glyph), [0, 1]);
    _advance(run, start: 2, to: 3);
    expect(run.careTrips.values.every((trip) => trip.carrying), isTrue);
    expect(run.weather.pool(glyph), 0);
    run = _reopen(run);
    run.weather.observe(glyph, 2);
    run.tick(_epoch.add(const Duration(hours: 8)), offline: true);
    expect(run.careTrips.length, 2);
    run.tick(_epoch.add(const Duration(hours: 8, seconds: 1)));
    expect(
      run.creatures.map(
        (resident) => run.residentNeeds[resident.id]!.hydration,
      ),
      [97, 97],
    );
    expect(
      run.weather.pool(glyph),
      0,
      reason: 'reflow does not refill the bowls',
    );
    expect(run.waterTowerStage, WaterTowerStage.surveying);
    expect(run.careTrips.keys, [run.creatures.first.id]);
  });

  test(
    'single founder surveys, builds and fills the tower in a later rain',
    () {
      var run = _village(hydration: 38, oneHelper: true);
      _advance(run, start: 1, to: 1);
      expect(run.careTrips.values.single.source, CareSource.spring);
      _advance(run, start: 2, to: 10);
      expect(run.waterTowerStage, WaterTowerStage.proposed);
      expect(run.deferWaterTower(), isTrue);
      run = _reopen(run);
      expect(run.waterTowerStage, WaterTowerStage.deferred);
      expect(run.acceptWaterTower(), isTrue);
      expect(run.acceptWaterTower(), isFalse);
      var second = 10;
      while (second < 88 && run.waterTowerStage != WaterTowerStage.complete) {
        second++;
        _advance(run, start: second, to: second);
      }
      expect(run.waterTowerStage, WaterTowerStage.complete);
      expect(run.weather.capacityLimit, 12);
      expect(run.weather.stored, 0);
      final nextShowerAt = (second ~/ 45 + 1) * 45;
      _advance(run, start: second + 1, to: nextShowerAt);
      expect(run.weather.showering, isTrue);
      expect(run.weather.stored, 4);
      run = _reopen(run);
      _advance(run, start: nextShowerAt + 1, to: nextShowerAt + 1);
      expect(
        run.weather.stored,
        4,
        reason: 'same shower does not credit twice',
      );
    },
  );

  test('an authorized digit cancels a pantry trip and refunds its ration', () {
    var run = _village(satiety: 38, oneHelper: true);
    _advance(run, start: 1, to: 1);
    final worker = run.creatures.single.id;
    expect(run.careTrips.values.single.source, CareSource.pantry);
    expect(run.foodRations, 3);
    expect(run.requestDigit(7, priority: true), isTrue);
    expect(run.careTrips.containsKey(worker), isFalse);
    expect(run.foodRations, 4);
    expect(run.jobs.single.workerId, worker);
    final deadline = run.jobs.single.dueAt;
    run = _reopen(run);
    expect(run.jobs.single.dueAt, deadline);
    expect(run.foodRations, 4);
  });

  test(
    'sixteen thirsty residents share three stocked taps without overbooking',
    () {
      final saved = _village(residents: 16, hydration: 38).toJson();
      saved['buildings'] = {'water-tower': <Object>[]};
      saved['weather'] = {'stored': 3, 'tower': true, 'towerEpoch': 0};
      var run = Campaign.fromJson(saved);
      _advance(run, start: 1, to: 1);
      expect(
        run.careTrips.values.where(
          (trip) => trip.source == CareSource.towerTap,
        ),
        hasLength(3),
      );
      expect(
        run.careTrips.values.where((trip) => trip.source == CareSource.spring),
        hasLength(13),
      );
      expect(run.weather.stored, 0);
      run = _reopen(run);
      _advance(run, start: 2, to: 3);
      expect(
        run.residentNeeds.values.where((need) => need.hydration > 40),
        hasLength(3),
      );
      _advance(run, start: 4, to: 7);
      expect(
        run.residentNeeds.values.every((need) => need.hydration > 40),
        isTrue,
      );
      expect(run.weather.stored, 0);
    },
  );

  test('an exhausted and hungry founder can eat, then use a quiet nest', () {
    final run = _village(satiety: 20, energy: 10, oneHelper: true);
    final id = run.creatures.single.id;
    _advance(run, start: 1, to: 1);
    expect(run.careTrips[id]!.source, CareSource.pantry);
    _advance(run, start: 2, to: 3);
    expect(run.residentNeeds[id]!.satiety, 80);
    expect(run.careTrips[id]!.source, CareSource.nest);
    _advance(run, start: 4, to: 8);
    expect(run.residentNeeds[id]!.energy, 90);
    expect(run.careTrips, isEmpty);
  });

  test('temperament produces close and incompatible six-resident villages', () {
    var incompatible = 0;
    var close = 0;
    for (var seed = 1; seed <= 256; seed++) {
      final village = [
        for (var position = 0; position < 6; position++)
          Creature.generate(
            runSeed: seed,
            sequence: position,
            unlockedDigits: 7,
            recipe: CreatureRecipe.starter(),
          ),
      ];
      final bonds = [
        for (var a = 0; a < village.length; a++)
          for (var b = a + 1; b < village.length; b++)
            CreatureBond.initial(village[a], village[b]),
      ];
      if (bonds.any((bond) => bond.band == RelationshipBand.hatred))
        incompatible++;
      if (bonds.any((bond) => bond.band == RelationshipBand.close)) close++;
    }
    expect(incompatible / 256, inInclusiveRange(.1, .5));
    expect(close / 256, inInclusiveRange(.3, .9));
  });

  test('work apart keeps the bond and survives a reopen', () {
    var run = _village(residents: 2);
    _advance(run, start: 1, to: 1);
    final moment = run.socialMoments.single;
    final bond = run.bondBetween(moment.firstId, moment.secondId)!;
    final before = bond.affinity;
    expect(run.workApart(moment.firstId, moment.secondId), isTrue);
    expect(run.socialMoments, isEmpty);
    run = _reopen(run);
    _advance(run, start: 2, to: 18);
    expect(run.socialMoments, isEmpty);
    expect(run.bondBetween(moment.firstId, moment.secondId)!.affinity, before);
    expect(run.allowMeetings(moment.firstId, moment.secondId), isTrue);
    _advance(run, start: 19, to: 26);
    expect(run.socialMoments, hasLength(1));
  });
}
