part of 'campaign.dart';

class _ResidentPolicyState {
  final residents = <String, ResidentPolicy>{};
  final sceneRoutes = <String, Map<String, Object?>>{};
  final houseRequests = <String, String>{};
  final optionalCare = <String, String>{};
  final visibleHarvestSources = <String>{};
  bool pausedHousing = false;
  bool startedHouse = false;
  bool heuristic = false;
  bool traceEnabled = false;
  final trace = <Map<String, Object?>>[];

  Map<String, dynamic> save() => {
    'policySchemaVersion': 1,
    'residents': residents.map((id, policy) => MapEntry(id, policy.toJson())),
    if (sceneRoutes.isNotEmpty) 'sceneRoutes': Map.of(sceneRoutes),
    'houseRequests': Map.of(houseRequests),
    'optionalCare': Map.of(optionalCare),
    'pausedHousing': pausedHousing,
    'startedHouse': startedHouse,
  };

  void record(Map<String, Object?> entry) {
    if (!traceEnabled) return;
    if (trace.length >= 256) trace.removeAt(0);
    trace.add(entry);
  }
}

extension CampaignNeuralPlayback on Campaign {
  int get residentPolicyClock => _clock;
  bool get residentHousingPaused => _residentPolicy.pausedHousing;

  Map<String, Object?>? residentSceneRoute(String id) =>
      _residentPolicy.sceneRoutes[id];

  void rememberResidentSceneRoute(String id, Map<String, Object?> route) {
    if (_worker(id) == null) return;
    _residentPolicy.sceneRoutes[id] = Map.unmodifiable(route);
    _changed();
  }

  static const _housingNotice = [
    MaterialGlyph('house-notice-roof-0', 'A', MaterialRole.roof),
    MaterialGlyph('house-notice-support-0', 't', MaterialRole.support),
    MaterialGlyph('house-notice-support-1', 'i', MaterialRole.support),
    MaterialGlyph('house-notice-support-2', 't', MaterialRole.support),
    MaterialGlyph('house-notice-ring-0', 'o', MaterialRole.ring),
    MaterialGlyph('house-notice-beam-0', 'H', MaterialRole.beam),
  ];

  List<MaterialGlyph> get residentNoticeGlyphs =>
      _cleared.contains('growth-7') ? _housingNotice : const [];

  void observeHarvestableGlyph(String id) {
    _residentPolicy.visibleHarvestSources.add(id);
  }

  void leaveHarvestableGlyph(String id) {
    _residentPolicy.visibleHarvestSources.remove(id);
  }

  ResidentPolicy _newResidentPolicy(Creature worker, {bool neutral = false}) =>
      ResidentPolicy.create(
        residentId: worker.id,
        runId: runId,
        seed: seed,
        birthSeed: int.tryParse(worker.id.split('-creature-').first) ?? seed,
        neutral: neutral,
      );

  ResidentPolicy _decisionPolicy(Creature worker) => _residentPolicy.residents
      .putIfAbsent(worker.id, () => _newResidentPolicy(worker));

  bool get _residentCanDecide =>
      board.id != 'opening' &&
      !libraryChallenge &&
      (board.id != 'growth-9' || !cleared);

  void _restoreNeuralPolicy(Object? raw) {
    final data = _map(raw);
    final entries = _map(data['residents']);
    final sceneRoutes = _map(data['sceneRoutes']);
    for (final worker in [..._creatures, if (_companion != null) _companion!]) {
      final fresh = _newResidentPolicy(worker, neutral: true);
      _residentPolicy.residents[worker.id] = entries[worker.id] is Map
          ? ResidentPolicy.restore(_map(entries[worker.id]), fresh)
          : fresh;
      if (sceneRoutes[worker.id] case final Map route) {
        _residentPolicy.sceneRoutes[worker.id] = _map(route);
      }
    }
    _residentPolicy.houseRequests.addEntries(
      _map(data['houseRequests']).entries
          .where((entry) => entry.value is String)
          .map((entry) => MapEntry(entry.key, entry.value as String)),
    );
    _residentPolicy.optionalCare.addEntries(
      _map(data['optionalCare']).entries
          .where((entry) => entry.value is String && _worker(entry.key) != null)
          .map((entry) => MapEntry(entry.key, entry.value as String)),
    );
    _residentPolicy
      ..pausedHousing = data['pausedHousing'] == true
      ..startedHouse = data['startedHouse'] == true;
  }

  void _migrateNeuralPrestige(Creature? retained) {
    final previous = retained == null
        ? null
        : _residentPolicy.residents[retained.id];
    _residentPolicy.residents.clear();
    _residentPolicy.sceneRoutes.clear();
    _residentPolicy.houseRequests.clear();
    _residentPolicy.optionalCare.clear();
    _residentPolicy.visibleHarvestSources.clear();
    _residentPolicy.pausedHousing = false;
    _residentPolicy.startedHouse = false;
    _residentPolicy.trace.clear();
    if (retained != null && previous != null) {
      _residentPolicy.residents[retained.id] = previous.carryTo(
        _newResidentPolicy(retained),
      );
    }
  }

  /// Test comparison uses the same legal options and random streams.
  void setResidentPolicyDiagnostics({
    bool trace = false,
    bool heuristic = false,
  }) {
    _residentPolicy.heuristic = heuristic;
    _residentPolicy.traceEnabled = trace;
    if (!trace) _residentPolicy.trace.clear();
  }

  List<Map<String, Object?>> get residentPolicyDiagnostics =>
      List.unmodifiable(_residentPolicy.trace);

  ResidentPolicyView? residentPolicyView(String residentId) {
    final policy = _residentPolicy.residents[residentId];
    if (policy == null) return null;
    final active = jobs.where((job) => job.workerId == residentId).firstOrNull;
    final held = _current.offers.any((offer) => offer.workerId == residentId);
    final reason = policy.activityReason;
    final doing = active == null
        ? held
              ? 'Offering a digit'
              : reason ?? 'Walking or resting'
        : switch (active.kind) {
            TaskKind.digit => 'Fetching a digit',
            TaskKind.torch => 'Carrying a torch',
            TaskKind.building => 'Working on construction',
          };
    return ResidentPolicyView(
      doing: doing,
      why:
          reason ??
          (active != null
              ? 'A queued job needs a worker'
              : 'Available for work'),
      habit: policy.habit,
    );
  }

  List<double> _policyContext(
    Creature worker,
    ResidentPolicy policy,
    ResidentActivity family,
  ) {
    final needs = _needs.residents[worker.id];
    final holding =
        _current.offers.any((offer) => offer.workerId == worker.id) ||
        jobs.any((job) => job.workerId == worker.id);
    final traits = worker.disposition;
    final orders = [..._current.queue, ..._materialQueue]
        .where((order) => _residentActivityFor(order.kind) == family)
        .map((order) => order.id)
        .toSet()
        .length;
    return [
      (needs?.hydration ?? 100) / 100,
      (needs?.satiety ?? 100) / 100,
      (needs?.energy ?? 100) / 100,
      holding ? 1 : 0,
      traits.sociability / 100,
      traits.curiosity / 100,
      traits.tidiness / 100,
      traits.patience / 100,
      traits.boldness / 100,
      math.min(1, orders / 4),
      policy.recent(social: false),
      policy.recent(social: true),
    ];
  }

  ResidentActivity _residentActivityFor(TaskKind kind) => switch (kind) {
    TaskKind.digit => ResidentActivity.digits,
    TaskKind.torch => ResidentActivity.help,
    TaskKind.building => ResidentActivity.build,
  };

  ResidentScoreObserver? _observeScores(List<Map<String, Object?>>? rows) {
    if (rows == null) return null;
    return (id, heuristic, personal, finalScore) => rows.add({
      'id': id,
      'heuristic': heuristic,
      'personal': personal,
      'score': finalScore,
    });
  }

  String? chooseResidentActivity(
    String id,
    List<ResidentActivityOption> options, {
    required String decisionId,
  }) {
    if (!_residentCanDecide || options.isEmpty) return null;
    final worker = _worker(id);
    if (worker == null) return null;
    final policy = _decisionPolicy(worker);
    final scoreRows = _residentPolicy.traceEnabled
        ? <Map<String, Object?>>[]
        : null;
    final chosen = policy.selectActivity(
      [
        for (final option in options)
          (
            option: option,
            values: quantizeResidentInput(
              _policyContext(worker, policy, option.family),
              option.family,
              (
                cost: option.estimateMs / 12000,
                margin: .5,
                clearance: .5,
                traffic: .5,
                shelter: .5,
                novelty: policy.novelty(option.key, isRoute: false),
                favorite: option.digit == worker.favorite ? 1 : 0,
                skill: option.skill,
                need: option.need,
                affinity: option.affinity == null
                    ? .5
                    : (option.affinity! + 100) / 200,
                taskExperience: policy.experience(option.key, isRoute: false),
                routeExperience: .5,
              ),
            ),
          ),
      ],
      decisionId,
      _clock,
      heuristic: _residentPolicy.heuristic,
      onScore: _observeScores(scoreRows),
    );
    if (scoreRows != null)
      _residentPolicy.record({
        'kind': 'activity',
        'resident': id,
        'decision': decisionId,
        'eligible': [for (final option in options) option.id],
        'choice': chosen,
        'scores': scoreRows,
        'mode': _residentPolicy.heuristic || policy.fallback
            ? 'heuristic'
            : 'neural',
      });
    return chosen;
  }

  void settleResidentActivity(String id, String decisionId, {int outcome = 0}) {
    if (_residentPolicy.residents[id]?.finishActivity(
          decisionId,
          outcome.sign,
        ) !=
        true) {
      return;
    }
    _residentPolicy.record({
      'kind': 'activity-outcome',
      'resident': id,
      'decision': decisionId,
      'outcome': outcome.sign,
    });
  }

  String? chooseResidentRoute(
    String residentId,
    String legId,
    List<ResidentRouteOption> options, {
    String activity = 'explore',
    bool leisurely = false,
    int? dueAt,
  }) {
    if (options.isEmpty) return null;
    final fallback = options.first.id;
    if (!_residentCanDecide) return fallback;
    final worker = _worker(residentId);
    if (worker == null) return fallback;
    final policy = _decisionPolicy(worker);
    final family =
        ResidentActivity.values.asNameMap()[activity] ??
        ResidentActivity.explore;
    final context = _policyContext(worker, policy, family);
    final wet = weather.showering ? 'wet' : 'dry';
    final load = context[3] > 0 ? 'loaded' : 'empty';
    final feasible = options
        .where(
          (option) =>
              option.clearance >= 0 &&
              option.estimateMs >= 0 &&
              (dueAt == null || _clock + option.estimateMs <= dueAt),
        )
        .take(3);
    final scoreRows = _residentPolicy.traceEnabled
        ? <Map<String, Object?>>[]
        : null;
    final chosen = policy.selectRoute(
      [
        for (final option in feasible)
          (
            option: option,
            key:
                '${option.lane}/$load/${option.destinationCategory}/$wet/${option.estimateMs ~/ 2000}',
            values: quantizeResidentInput(context, family, (
              cost: option.estimateMs / 12000,
              margin: dueAt == null
                  ? .5
                  : .5 + (dueAt - _clock - option.estimateMs) / 12000,
              clearance: option.clearance,
              traffic: option.waitMs / 4000,
              shelter: option.shelter,
              novelty: policy.novelty(option.lane, isRoute: true),
              favorite: 0,
              skill: 0,
              need: 0,
              affinity: .5,
              taskExperience: .5,
              routeExperience: policy.experience(
                '${option.lane}/$load/${option.destinationCategory}/$wet/${option.estimateMs ~/ 2000}',
                isRoute: true,
              ),
            )),
          ),
      ],
      legId,
      _clock,
      leisurely: leisurely,
      heuristic: _residentPolicy.heuristic,
      onScore: _observeScores(scoreRows),
    );
    if (scoreRows != null)
      _residentPolicy.record({
        'kind': 'route',
        'resident': residentId,
        'decision': legId,
        'eligible': [for (final option in feasible) option.id],
        'choice': chosen,
        'scores': scoreRows,
        'mode': _residentPolicy.heuristic || policy.fallback
            ? 'heuristic'
            : 'neural',
      });
    return chosen;
  }

  void settleResidentRoute(
    String residentId,
    String legId, {
    required int elapsedMs,
    int waitMs = 0,
    int trafficStops = 0,
    bool interrupted = false,
  }) {
    final policy = _residentPolicy.residents[residentId];
    if (policy?.finishRoute(
          legId,
          elapsedMs: elapsedMs,
          waitMs: waitMs,
          trafficStops: trafficStops,
          interrupted: interrupted || !_residentCanDecide,
        ) !=
        true) {
      return;
    }
    _residentPolicy.record({
      'kind': 'route-outcome',
      'resident': residentId,
      'decision': legId,
      'elapsed': elapsedMs,
      'wait': waitMs,
      'stops': trafficStops,
      'interrupted': interrupted,
    });
    _changed();
  }

  String nextResidentLeisureOuting(String residentId) {
    final worker = _worker(residentId);
    if (worker == null || !_residentCanDecide) {
      return 'scripted:$runId:$residentId:${board.id}';
    }
    final ordinal = ++_decisionPolicy(worker).leisureOrdinal;
    return 'leisure:$runId:$residentId:$ordinal';
  }

  String? chooseResidentLeisureDestination(
    String residentId,
    String outingId,
    List<String> destinationIds, {
    String? favoriteId,
  }) {
    if (destinationIds.isEmpty) return null;
    final worker = _worker(residentId);
    if (worker == null || !_residentCanDecide) return destinationIds.first;
    return _decisionPolicy(
      worker,
    ).selectLeisure(outingId, destinationIds, favoriteId: favoriteId);
  }

  bool setResidentHousingPaused(bool paused) {
    if (paused == _residentPolicy.pausedHousing) return false;
    _residentPolicy.pausedHousing = paused;
    if (paused) {
      final pending = _residentPolicy.houseRequests;
      for (final request
          in _materialQueue
              .where((item) => pending.containsKey(item.id))
              .toList()) {
        _creditResidentHousing(request.id, offline: true);
        _materialQueue.remove(request);
      }
      if (_residentPolicy.startedHouse) pauseConstruction('house');
    } else if (_residentPolicy.startedHouse) {
      resumeConstruction('house');
    }
    _changed();
    return true;
  }

  ResidentActivityOption? _residentHousingOption() {
    if (_residentPolicy.pausedHousing ||
        _residentPolicy.startedHouse ||
        _creatures.length < housing ||
        _built.containsKey('house') ||
        _construction.containsKey('house') ||
        _materialQueue.any((item) => item.project == 'house') ||
        _materialJobs.any((job) => job.projectId == 'house'))
      return null;
    final house = projects
        .where((project) => project.id == 'house')
        .firstOrNull;
    if (house == null) return null;
    if (_rawMaterialsCover(house)) {
      return const ResidentActivityOption(
        id: 'prepare-house',
        family: ResidentActivity.build,
        verb: 'survey',
        category: 'housingSite',
        targetId: 'house',
        need: 1,
        reason: 'Plans a house because all personal beds are taken',
      );
    }
    final glyph = [...starterGlyphs, ...residentNoticeGlyphs]
        .where(
          (glyph) =>
              house.requirements.containsKey(glyph.role) &&
              _residentPolicy.visibleHarvestSources.contains(glyph.id) &&
              !_claimedGlyphs.contains(glyph.id) &&
              !reservedSocialGlyphIds.contains(glyph.id) &&
              !_materialQueue.any((request) => request.glyphId == glyph.id) &&
              materialDemand('house', glyph.role) > 0,
        )
        .firstOrNull;
    if (glyph == null) return null;
    return ResidentActivityOption(
      id: 'gather-house:${glyph.id}',
      family: ResidentActivity.build,
      verb: 'gather',
      category: 'printedMaterial',
      targetId: glyph.id,
      estimateMs: 3000,
      need: 1,
      reason: 'Carries letters for a new house',
    );
  }

  void _creditResidentHousing(String request, {required bool offline}) {
    final residentId = _residentPolicy.houseRequests.remove(request);
    if (residentId == null) return;
    settleResidentActivity(residentId, request, outcome: offline ? 0 : 1);
  }

  List<ResidentActivityOption> _voluntaryCare(Creature worker) {
    final need = _needs.residents[worker.id];
    if (!villageNeedsActive ||
        need == null ||
        _careBusy(worker.id) ||
        _needs.towerAccepted && !_built.containsKey('water-tower') ||
        _construction.values.any(
          (project) => !project.paused && !project.rewardApplied,
        )) {
      return const [];
    }
    final wet = weather._sources.keys.any(_unreservedWet);
    final stored = weather.stored > 2;
    final bed =
        _built.containsKey('house') &&
        _needs.trips.values
                .where((trip) => trip.source == CareSource.house)
                .length <
            2;
    return [
      if (need.hydration <= 70 && (wet || stored))
        ResidentActivityOption(
          id: 'care:drink',
          family: ResidentActivity.drink,
          verb: 'top up',
          category: stored ? 'storedWater' : 'glyphPool',
          estimateMs: stored && _built.containsKey('water-tower') ? 2000 : 3000,
          need: (100 - need.hydration) / 100,
          reason: 'Stops for a drink while water is available',
        ),
      if (need.satiety <= 70 && _needs.rations > 1)
        ResidentActivityOption(
          id: 'care:eat',
          family: ResidentActivity.eat,
          verb: 'top up',
          category: 'foodStock',
          estimateMs: 2000,
          need: (100 - need.satiety) / 100,
          reason: 'Takes a meal while the pantry has a spare ration',
        ),
      if (need.energy <= 60)
        ResidentActivityOption(
          id: 'care:sleep',
          family: ResidentActivity.sleep,
          verb: 'top up',
          category: bed ? 'bed' : 'nest',
          estimateMs: 5000,
          need: (100 - need.energy) / 100,
          reason: 'Rests before the next job',
        ),
    ];
  }

  void _creditResidentCare(String worker, {required bool restored}) {
    final decision = _residentPolicy.optionalCare.remove(worker);
    if (decision != null) {
      settleResidentActivity(worker, decision, outcome: restored ? 1 : 0);
    }
  }

  bool _residentOptionalWork() {
    if (!_residentCanDecide ||
        cleared ||
        !_cleared.contains('growth-5') ||
        _current.queue.isNotEmpty ||
        _materialQueue.isNotEmpty ||
        jobs.isNotEmpty ||
        _current.offers.isNotEmpty)
      return false;
    final house = _residentHousingOption();
    final residents =
        _creatures
            .where(
              (worker) =>
                  _residentMayOfferFavorite(worker.id) &&
                  (_decisionPolicy(worker).readyAt(_clock)) &&
                  !_socialMoments.any((moment) => moment.involves(worker.id)),
            )
            .toList()
          ..sort((a, b) {
            final wait = _decisionPolicy(
              a,
            ).idleDue.compareTo(_decisionPolicy(b).idleDue);
            return wait != 0 ? wait : a.id.compareTo(b.id);
          });
    for (final worker in residents) {
      final workerPolicy = _decisionPolicy(worker);
      workerPolicy.scheduleNext(_clock);
      final stock = _current.stock[worker.favorite];
      final stockIndex = stock?.indexWhere(_isSortedTile) ?? -1;
      final canWork = charter != Charter.oneHelper || worker.isAmoeba;
      final canOffer =
          canWork &&
          _clock >= (_current.idleOfferAfter ?? 0) &&
          board.fog == FogKind.none &&
          stockIndex >= 0;
      final care = _voluntaryCare(worker);
      if ((!canWork || house == null) && !canOffer && care.isEmpty) continue;
      final decisionId = _id('resident-choice');
      final chosen = chooseResidentActivity(worker.id, [
        if (canWork && house != null) house,
        ...care,
        if (canOffer)
          ResidentActivityOption(
            id: 'favorite',
            family: ResidentActivity.digits,
            verb: 'offer',
            category: 'digitSupply',
            digit: worker.favorite,
            reason: 'Offers a favorite ${worker.favorite}',
          ),
        const ResidentActivityOption(
          id: 'roam',
          family: ResidentActivity.explore,
          verb: 'roam',
          category: 'openGround',
          reason: 'Walks between jobs',
        ),
      ], decisionId: decisionId);
      switch (chosen) {
        case final String id when id.startsWith('care:'):
          final kind = CareKind.values.byName(id.substring('care:'.length));
          if (_beginCare(worker.id, kind)) {
            _residentPolicy.optionalCare[worker.id] = decisionId;
            return true;
          }
          settleResidentActivity(worker.id, decisionId);
        case 'favorite':
          _current.offers.add(
            DigitOffer._(
              decisionId,
              worker.favorite,
              [stock!.removeAt(stockIndex)],
              worker.id,
              _clock + _offerMs(worker),
              idle: true,
            ),
          );
          _current.idleOfferAfter = _clock + 12000;
          if (antics != Antics.off && _current.reaction == null) {
            _current.reaction = CreatureReaction(
              worker.id,
              -1,
              worker.favorite,
              ReactionKind.flock,
              _clock + 1000,
            );
          }
          return true;
        case 'prepare-house':
          _projectWorkers.putIfAbsent('house', () => <String>{}).add(worker.id);
          final started = startConstruction('house');
          _residentPolicy.startedHouse = started;
          settleResidentActivity(
            worker.id,
            decisionId,
            outcome: started ? 1 : 0,
          );
          if (started) return true;
        case final String id when id.startsWith('gather-house:'):
          final glyph = [
            ...starterGlyphs,
            ...residentNoticeGlyphs,
          ].firstWhere((glyph) => glyph.id == house!.targetId);
          _materialQueue.add(
            _Request(
              decisionId,
              TaskKind.building,
              project: 'house',
              role: glyph.role,
              glyphId: glyph.id,
            ),
          );
          _residentPolicy.houseRequests[decisionId] = worker.id;
          _dispatch();
          return true;
        case _:
          settleResidentActivity(worker.id, decisionId);
      }
    }
    return false;
  }
}
