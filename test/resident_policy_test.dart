import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sodukromental/campaign.dart';
import 'package:sodukromental/creatures.dart' show Creature;
import 'package:sodukromental/resident_policy.dart'
    show ResidentDecisionHead, ResidentPolicy, encodeResidentInput;

Map<String, dynamic> _copy(Map<String, dynamic> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

Map<String, dynamic> _policy(Campaign campaign, String worker) {
  final json = _copy(campaign.toJson());
  final state = json['residentPolicy'] as Map<String, dynamic>;
  return (state['residents'] as Map<String, dynamic>)[worker]
      as Map<String, dynamic>;
}

Campaign _earlyColony() {
  final epoch = DateTime.utc(2026, 12, 2);
  final campaign = Campaign(seed: 5, now: epoch);
  for (final (from, to) in [(5, 1), (9, 5), (10, 9), (5, 4)]) {
    expect(campaign.slide(from, to), isTrue);
  }
  for (final index in [3, 5, 10]) {
    expect(campaign.placeTutorialToken(index), isTrue);
  }
  expect(campaign.createAmoeba(), isTrue);
  campaign.tick(epoch.add(const Duration(seconds: 2)), offline: true);
  expect(campaign.place(12, 4), isTrue);
  expect(campaign.advance(), isTrue);
  return campaign;
}

void main() {
  test('voluntary housing claims a rendered caption letter for one worker', () {
    final campaign = _earlyColony();
    var now = DateTime.fromMillisecondsSinceEpoch(campaign.residentPolicyClock);
    while (campaign.board.id != 'growth-8') {
      for (var digit = 1; digit <= campaign.board.size; digit++) {
        if (campaign.demand(digit) > 0) {
          campaign.requestDigit(digit, count: campaign.board.size);
        }
      }
      for (var i = 0; i < 20 && !campaign.cleared; i++) {
        now = now.add(const Duration(seconds: 30));
        campaign.tick(now, offline: true);
        for (final index in campaign.visible.where(
          (i) => campaign.cells[i] == 0,
        )) {
          campaign.place(index, campaign.board.solution[index]);
        }
      }
      expect(campaign.advance(), isTrue);
    }

    expect(campaign.creatures.length, greaterThanOrEqualTo(campaign.housing));
    // Stock and already-rendered caption IDs remain authoritative. The
    // volunteer may wait while there is no valid source to lift.
    now = now.add(const Duration(seconds: 1));
    campaign.tick(now);
    expect(campaign.jobs.where((j) => j.projectId == 'house'), isEmpty);
    final roof = campaign.residentNoticeGlyphs.first;
    campaign.observeHarvestableGlyph(roof.id);
    for (
      var i = 0;
      i < 12 && !campaign.jobs.any((j) => j.projectId == 'house');
      i++
    ) {
      now = now.add(const Duration(seconds: 1));
      campaign.tick(now);
    }
    final job = campaign.jobs.singleWhere((j) => j.projectId == 'house');
    expect(job.glyphs.single.id, roof.id);
    final snapshot = _copy(campaign.toJson());
    final ownership =
        (snapshot['residentPolicy'] as Map)['houseRequests'] as Map;
    expect(ownership[job.request], job.workerId);
    var reopened = Campaign.fromJson(snapshot);
    now = now.add(const Duration(seconds: 5));
    reopened.tick(now, offline: true);
    expect(
      reopened.stockedGlyphs.where((glyph) => glyph.id == roof.id),
      hasLength(1),
    );
    reopened = Campaign.fromJson(_copy(reopened.toJson()));
    reopened.tick(now.add(const Duration(seconds: 5)), offline: true);
    expect(
      reopened.stockedGlyphs.where((glyph) => glyph.id == roof.id),
      hasLength(1),
    );
  });

  test(
    'a resident can choose a snack before required care and learn on arrival',
    () {
      final time = DateTime.utc(2026, 12, 2);
      final worker = Creature.amoeba(5);
      final board = boardsById['growth-7']!;
      final old = Campaign(seed: 5, now: time).toJson()
        ..['clears'] = ['opening', 'growth-5', 'growth-6']
        ..['active'] = board.id
        ..['creatures'] = [worker.toJson()]
        ..['population'] = {'paused': true}
        ..['progress'] = {
          board.id: {
            'cells': board.givens.toList(),
            'visible': board.indices.toList(),
            'fixed': [
              for (final i in board.indices)
                if (board.givens[i] != 0) i,
            ],
          },
        }
        ..['needs'] = {
          'meters': {
            worker.id: {'hydration': 100, 'satiety': 50, 'energy': 100},
          },
        };
      var run = Campaign.fromJson(old);
      final before = _policy(run, worker.id)['task'];
      run.tick(time.add(const Duration(seconds: 1)));
      expect(run.careTrips[worker.id]?.kind, CareKind.eat);
      expect(run.foodRations, 3);
      run = Campaign.fromJson(_copy(run.toJson()));
      run.tick(time.add(const Duration(seconds: 2)));
      run.tick(time.add(const Duration(seconds: 3)));
      expect(run.residentNeeds[worker.id]?.satiety, 100);
      expect(_policy(run, worker.id)['task'], isNot(equals(before)));
      run.tick(time.add(const Duration(seconds: 4)));
      expect(run.foodRations, 3);
    },
  );

  test('v1 fixed encoder and the reward update match the golden fixture', () {
    final features = List<int>.filled(32, 2048);
    features.setRange(0, 4, [4096, 4096, 4096, 0]);
    features[9] = 0;
    features.fillRange(12, 20, 0);
    features[13] = 4096;
    features[26] = features[27] = 0;
    final encoded = encodeResidentInput(features);
    expect(encoded, [
      -.225,
      .525,
      -.225,
      -.25,
      .20,
      -.25,
      -.40,
      0,
      0,
      .125,
      0,
      .50,
    ]);
    final head = ResidentDecisionHead.neutral();
    head.learn(features, 1);
    expect(head.weights, [
      30000,
      -6750,
      15750,
      -6750,
      -7500,
      6000,
      -7500,
      -12000,
      0,
      0,
      3750,
      0,
      15000,
    ]);
    expect(head.score(encoded), .059025);
    expect(
      ResidentPolicy.activityHeuristic(
        const ResidentActivityOption(
          id: 'roof',
          family: ResidentActivity.build,
          verb: 'gather',
          category: 'printedMaterial',
        ),
        features,
      ),
      .4,
    );
  });

  test('route decisions resume and settle once without updating work', () {
    var campaign = _earlyColony();
    final worker = campaign.creatures.single.id;
    const routes = [
      ResidentRouteOption(id: 'up', lane: 'upper', estimateMs: 1400),
      ResidentRouteOption(id: 'right', lane: 'lodgeSide', estimateMs: 600),
    ];
    final choice = campaign.chooseResidentRoute(worker, 'outing-1', routes);
    final before = _policy(campaign, worker);
    expect(choice, 'right');
    campaign = Campaign.fromJson(_copy(campaign.toJson()));
    expect(
      campaign.chooseResidentRoute(
        worker,
        'outing-1',
        routes.reversed.toList(),
      ),
      choice,
    );
    expect(_policy(campaign, worker)['routeStream'], before['routeStream']);
    campaign.settleResidentRoute(worker, 'outing-1', elapsedMs: 600);
    final learned = _policy(campaign, worker);
    expect(learned['task'], before['task']);
    expect(learned['route'], isNot(equals(before['route'])));
    campaign.settleResidentRoute(worker, 'outing-1', elapsedMs: 600);
    expect(_policy(campaign, worker)['route'], learned['route']);
  });

  test('old saves seed neutral heads and a scripted opening stays dormant', () {
    final campaign = _earlyColony();
    final worker = campaign.creatures.single.id;
    final old = _copy(campaign.toJson())..remove('residentPolicy');
    final migrated = Campaign.fromJson(old);
    expect(_policy(migrated, worker)['task'], List.filled(13, 0));
    final scripted = Campaign.fromJson(old..['active'] = 'opening');
    const routes = [
      ResidentRouteOption(id: 'first', lane: 'square', estimateMs: 500),
      ResidentRouteOption(id: 'second', lane: 'upper', estimateMs: 300),
    ];
    final before = _policy(scripted, worker);
    expect(scripted.chooseResidentRoute(worker, 'script', routes), 'first');
    expect(_policy(scripted, worker), before);
  });

  test('activity credit is independent and neutral on interrupted choices', () {
    final campaign = _earlyColony();
    final worker = campaign.creatures.single.id;
    const options = [
      ResidentActivityOption(
        id: 'accept',
        family: ResidentActivity.socialize,
        verb: 'accept',
        category: 'neighbor',
        affinity: 85,
      ),
      ResidentActivityOption(
        id: 'decline',
        family: ResidentActivity.socialize,
        verb: 'decline',
        category: 'neighbor',
      ),
    ];
    expect(
      campaign.chooseResidentActivity(worker, options, decisionId: 'choice-1'),
      isNotNull,
    );
    final before = _policy(campaign, worker);
    campaign.settleResidentActivity(worker, 'choice-1');
    expect(_policy(campaign, worker)['task'], before['task']);
    expect(
      campaign.chooseResidentActivity(worker, options, decisionId: 'choice-2'),
      isNotNull,
    );
    campaign.settleResidentActivity(worker, 'choice-2', outcome: 1);
    final after = _policy(campaign, worker);
    expect(after['task'], isNot(equals(before['task'])));
    expect(after['route'], before['route']);
    campaign.settleResidentActivity(worker, 'choice-2', outcome: -1);
    expect(_policy(campaign, worker)['task'], after['task']);
  });

  test(
    'visible favorite keeps mild weighting, save and retry do not reroll',
    () {
      final policy = ResidentPolicy.create(
        residentId: 'test',
        runId: 'run-1',
        seed: 31,
        birthSeed: 31,
      );
      const options = ['1', '2', '3', '4'];
      var favorites = 0;
      for (var index = 0; index < 2000; index++) {
        final result = policy.selectLeisure(
          'outing-$index',
          options,
          favoriteId: '4',
        );
        if (result == '4') favorites++;
        expect(
          policy.selectLeisure('outing-$index', options, favoriteId: '4'),
          result,
        );
      }
      expect(favorites, inInclusiveRange(580, 720));
    },
  );
}
