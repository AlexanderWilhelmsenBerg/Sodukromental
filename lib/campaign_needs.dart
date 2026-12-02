part of 'campaign.dart';

enum CareKind { drink, eat, sleep, survey }

enum CareSource {
  wetGlyph,
  towerTap,
  carriedCup,
  cistern,
  spring,
  pantry,
  forage,
  house,
  nest,
  towerSite,
}

enum WaterTowerStage {
  pending,
  surveying,
  proposed,
  deferred,
  accepted,
  building,
  complete,
}

class ResidentNeeds {
  ResidentNeeds([
    this._hydration = 100,
    this._satiety = 100,
    this._energy = 100,
  ]);

  int _hydration;
  int _satiety;
  int _energy;
  int _thirstMs = 0;
  int _hungerMs = 0;
  int _wakeMs = 0;

  int get hydration => _hydration;
  int get satiety => _satiety;
  int get energy => _energy;

  bool get _urgent => _hydration == 0 || _satiety == 0 || _energy == 0;

  CareKind? get _next {
    // Compare how far each meter has crossed its own attention threshold.
    final thirst = 40 - _hydration;
    final hunger = 40 - _satiety;
    final fatigue = 25 - _energy;
    if (thirst < 0 && hunger < 0 && fatigue < 0) return null;
    if (thirst >= hunger && thirst >= fatigue) return CareKind.drink;
    if (hunger >= fatigue) return CareKind.eat;
    return CareKind.sleep;
  }

  bool _advance(int delta, {required bool asleep}) {
    _thirstMs += delta;
    _hungerMs += delta;
    if (!asleep) _wakeMs += delta;
    final hydration = math.max(0, _hydration - _thirstMs ~/ 4000);
    final satiety = math.max(0, _satiety - _hungerMs ~/ 6000);
    final energy = math.max(0, _energy - _wakeMs ~/ 12000);
    final changed =
        hydration != _hydration || satiety != _satiety || energy != _energy;
    _hydration = hydration;
    _satiety = satiety;
    _energy = energy;
    _thirstMs %= 4000;
    _hungerMs %= 6000;
    _wakeMs %= 12000;
    return changed;
  }

  Map<String, dynamic> _save() => {
    'hydration': _hydration,
    'satiety': _satiety,
    'energy': _energy,
    'thirstMs': _thirstMs,
    'hungerMs': _hungerMs,
    'wakeMs': _wakeMs,
  };

  factory ResidentNeeds._restore(Map<String, dynamic> value) =>
      ResidentNeeds(
          _bounded(value['hydration'], 100, 100),
          _bounded(value['satiety'], 100, 100),
          _bounded(value['energy'], 100, 100),
        )
        .._thirstMs = _bounded(value['thirstMs'], 0, 3999)
        .._hungerMs = _bounded(value['hungerMs'], 0, 5999)
        .._wakeMs = _bounded(value['wakeMs'], 0, 11999);

  static int _bounded(Object? value, int fallback, int limit) =>
      (value is int ? value : fallback).clamp(0, limit);
}

class CareTrip {
  CareTrip._({
    required this.workerId,
    required this.kind,
    required this.source,
    required this.startedAt,
    required this.dueAt,
    this.sourceId,
    this.contour,
    this.pickupAt,
    this.shower,
    bool carrying = false,
  }) : _carrying = carrying;

  final String workerId;
  final CareKind kind;
  final CareSource source;
  final String? sourceId;
  final int? contour;
  final int? pickupAt;
  final int? shower;
  final int startedAt;
  final int dueAt;
  bool _carrying;
  bool get carrying => _carrying;

  Map<String, dynamic> _save() => {
    'worker': workerId,
    'kind': kind.name,
    'source': source.name,
    'sourceId': sourceId,
    'contour': contour,
    'pickup': pickupAt,
    'shower': shower,
    'started': startedAt,
    'due': dueAt,
    'carrying': carrying,
  };

  static CareTrip? _restore(Map<String, dynamic> value) {
    final worker = value['worker'];
    final started = value['started'];
    final due = value['due'];
    final kind = CareKind.values
        .where((kind) => kind.name == value['kind'])
        .firstOrNull;
    final source = CareSource.values
        .where((source) => source.name == value['source'])
        .firstOrNull;
    if (worker is! String ||
        started is! int ||
        due is! int ||
        due < started ||
        kind == null ||
        source == null) {
      return null;
    }
    return CareTrip._(
      workerId: worker,
      kind: kind,
      source: source,
      startedAt: started,
      dueAt: due,
      sourceId: value['sourceId'] as String?,
      contour: value['contour'] as int?,
      pickupAt: value['pickup'] as int?,
      shower: value['shower'] as int?,
      carrying: value['carrying'] == true,
    );
  }
}

class _ColonyNeeds {
  static const rationLimit = 8;
  int rations = 4;
  bool drank = false;
  bool towerOffered = false;
  bool towerAccepted = false;
  bool towerDeferred = false;
  final residents = <String, ResidentNeeds>{};
  final trips = <String, CareTrip>{};
  final zeroSince = <String, int>{};
  final heldCups = <String>{};

  int get reservedReservoir => trips.values
      .where(
        (trip) =>
            trip.source == CareSource.cistern ||
            trip.source == CareSource.towerTap,
      )
      .length;
  int get reservedRations =>
      trips.values.where((trip) => trip.source == CareSource.pantry).length;

  Map<String, dynamic> _save() => {
    'rations': rations,
    'drank': drank,
    'towerOffered': towerOffered,
    'towerAccepted': towerAccepted,
    'towerDeferred': towerDeferred,
    'meters': residents.map((id, need) => MapEntry(id, need._save())),
    'trips': [for (final trip in trips.values) trip._save()],
    'zeroSince': Map.of(zeroSince),
    'heldCups': heldCups.toList(),
  };

  void _restore(Map<String, dynamic> value, Iterable<String> residents) {
    final ids = residents.toSet();
    rations = ResidentNeeds._bounded(value['rations'], 4, rationLimit);
    drank = value['drank'] == true;
    towerOffered = value['towerOffered'] == true;
    towerAccepted = value['towerAccepted'] == true;
    towerDeferred = value['towerDeferred'] == true;
    this.residents
      ..clear()
      ..addEntries([
        for (final entry in _map(value['meters']).entries)
          if (ids.contains(entry.key))
            MapEntry(entry.key, ResidentNeeds._restore(_map(entry.value))),
      ]);
    trips.clear();
    for (final item in _maps(value['trips'])) {
      final trip = CareTrip._restore(item);
      if (trip != null && ids.contains(trip.workerId)) {
        trips.putIfAbsent(trip.workerId, () => trip);
      }
    }
    heldCups
      ..clear()
      ..addAll(_list<String>(value['heldCups']).where(ids.contains));
    zeroSince
      ..clear()
      ..addEntries([
        for (final entry in _map(value['zeroSince']).entries)
          if (ids.contains(entry.key) && entry.value is int)
            MapEntry(entry.key, entry.value as int),
      ]);
  }
}

extension CampaignNeeds on Campaign {
  Map<String, ResidentNeeds> get residentNeeds =>
      Map.unmodifiable(_needs.residents);
  Map<String, CareTrip> get careTrips => Map.unmodifiable(_needs.trips);
  int get foodRations => _needs.rations;
  bool get villageNeedsActive =>
      _cleared.contains('growth-6') && !libraryChallenge;

  WaterTowerStage get waterTowerStage {
    if (_built.containsKey('water-tower')) return WaterTowerStage.complete;
    if (_construction.containsKey('water-tower'))
      return WaterTowerStage.building;
    if (_needs.towerAccepted) return WaterTowerStage.accepted;
    if (_needs.towerDeferred) return WaterTowerStage.deferred;
    if (_needs.towerOffered) return WaterTowerStage.proposed;
    if (_needs.trips.values.any((trip) => trip.kind == CareKind.survey)) {
      return WaterTowerStage.surveying;
    }
    return WaterTowerStage.pending;
  }

  int get waterTowerSiteSeed => (seed ^ 0x54a7e2) & 0x7fffffff;

  bool acceptWaterTower() {
    if (!_needs.towerOffered || _needs.towerAccepted) return false;
    _needs
      ..towerAccepted = true
      ..towerDeferred = false;
    _changed();
    return true;
  }

  bool deferWaterTower() {
    if (!_needs.towerOffered || _needs.towerAccepted || _needs.towerDeferred) {
      return false;
    }
    _needs.towerDeferred = true;
    _changed();
    return true;
  }

  bool _residentMayOfferFavorite(String id) =>
      weather.carrierId != id &&
      _needs.trips[id] == null &&
      _needs.residents[id]?._next == null &&
      !_socialMoments.any((moment) => moment.involves(id));

  bool careNow(String id) {
    if (!villageNeedsActive || _worker(id) == null || _careBusy(id))
      return false;
    final need = _needs.residents.putIfAbsent(id, ResidentNeeds.new);
    final kind =
        need._next ??
        (need.hydration < 100
            ? CareKind.drink
            : need.satiety < 100
            ? CareKind.eat
            : need.energy < 100
            ? CareKind.sleep
            : null);
    if (kind == null || !_beginCare(id, kind)) return false;
    _changed();
    return true;
  }

  bool _careBusy(String id) =>
      jobs.any((job) => job.workerId == id) ||
      _current.offers.any((offer) => offer.workerId == id) ||
      weather.carrierId == id ||
      (board.fog != FogKind.none &&
          _current.queue.any((request) => request.kind == TaskKind.torch) &&
          fogStaffing.assignedWorkerIds.contains(id));

  void _visibleTripComplete(String id) {
    if (!villageNeedsActive) return;
    final need = _needs.residents.putIfAbsent(id, ResidentNeeds.new);
    need._energy = math.max(0, need._energy - 10);
  }

  bool _startAuthorizedJob(
    String workerId,
    _Request request, {
    required bool visible,
  }) {
    if (!visible || !villageNeedsActive) return true;
    final care = _needs.trips[workerId];
    final required =
        request.kind == TaskKind.torch ||
        (request.kind == TaskKind.digit && !request.automatic);
    if (!required &&
        (care != null || _needs.residents[workerId]?._next != null)) {
      return false;
    }
    if (care != null) _interruptCare(care);
    if (required) {
      final zeroAt = _needs.zeroSince[workerId];
      if (zeroAt != null && weather.elapsed - zeroAt >= 12000) {
        _packedCare(workerId);
      }
    }
    return true;
  }

  void _packedCare(String workerId) {
    final need = _needs.residents[workerId];
    if (need == null || !need._urgent) return;
    if (need.hydration == 0) {
      need._hydration = 60;
      _needs.drank = true;
    }
    if (need.satiety == 0) need._satiety = 60;
    if (need.energy == 0) need._energy = 80;
    _needs.zeroSince.remove(workerId);
  }

  void _interruptCare(CareTrip trip) {
    _needs.trips.remove(trip.workerId);
    _creditResidentCare(trip.workerId, restored: false);
    switch (trip.source) {
      case CareSource.cistern || CareSource.towerTap:
        weather.stored = math.min(weather.capacityLimit, weather.stored + 1);
      case CareSource.pantry:
        _needs.rations = math.min(_ColonyNeeds.rationLimit, _needs.rations + 1);
      case CareSource.wetGlyph when trip.carrying:
      case CareSource.carriedCup:
        if (weather.stored +
                _needs.reservedReservoir +
                (weather.carrierId == null ? 0 : 1) <
            weather.capacityLimit) {
          weather.stored++;
        } else {
          _needs.heldCups.add(trip.workerId);
        }
      default:
        break;
    }
  }

  bool _beginCare(String workerId, CareKind kind) {
    if (_needs.trips.containsKey(workerId)) return false;
    final now = weather.elapsed;
    final CareSource source;
    final int duration;
    String? glyph;
    int? contour;
    switch (kind) {
      case CareKind.drink:
        if (_needs.heldCups.remove(workerId)) {
          source = CareSource.carriedCup;
          duration = 1000;
        } else if (weather.stored > 0 && _built.containsKey('water-tower')) {
          source = CareSource.towerTap;
          duration = 2000;
          weather.stored--;
        } else if ((glyph = weather._sources.keys
                .where(_unreservedWet)
                .firstOrNull) !=
            null) {
          contour = _firstUnreservedContour(glyph!);
          source = CareSource.wetGlyph;
          duration = 3000;
        } else if (weather.stored > 0) {
          source = CareSource.cistern;
          duration = 3000;
          weather.stored--;
        } else {
          source = CareSource.spring;
          duration = 6000;
        }
      case CareKind.eat:
        if (_needs.rations > 0) {
          source = CareSource.pantry;
          duration = 2000;
          _needs.rations--;
        } else {
          source = CareSource.forage;
          duration = 6000;
        }
      case CareKind.sleep:
        if (_built.containsKey('house') &&
            _needs.trips.values
                    .where((trip) => trip.source == CareSource.house)
                    .length <
                2) {
          source = CareSource.house;
        } else {
          source = CareSource.nest;
        }
        duration = 5000;
      case CareKind.survey:
        source = CareSource.towerSite;
        duration = 3000;
    }
    _needs.trips[workerId] = CareTrip._(
      workerId: workerId,
      kind: kind,
      source: source,
      startedAt: now,
      dueAt: now + duration,
      sourceId: glyph,
      contour: contour,
      pickupAt: glyph == null ? null : now + 2000,
      shower: glyph == null ? null : weather.showerIndex,
      carrying: source == CareSource.carriedCup,
    );
    return true;
  }

  bool _unreservedWet(String id) => _firstUnreservedContour(id) != null;

  int? _firstUnreservedContour(String id) => weather
      ._freeContours(id)
      .where(
        (contour) => !_needs.trips.values.any(
          (trip) =>
              trip.source == CareSource.wetGlyph &&
              trip.sourceId == id &&
              !trip.carrying &&
              trip.shower == weather.showerIndex &&
              trip.contour == contour,
        ),
      )
      .firstOrNull;

  bool _advanceCare(int delta, {required int previousWatered}) {
    if (delta <= 0 || !villageNeedsActive) return false;
    var changed = false;
    if (weather.watered > previousWatered) {
      _needs.rations = math.min(
        _ColonyNeeds.rationLimit - _needs.reservedRations,
        _needs.rations + 2 * (weather.watered - previousWatered),
      );
      changed = true;
    }
    final now = weather.elapsed;
    final workers = _creatures.toList();
    for (final worker in workers) {
      final id = worker.id;
      final oldNeed = _needs.residents[id];
      final need = _needs.residents.putIfAbsent(id, ResidentNeeds.new);
      if (oldNeed != null) {
        changed |= need._advance(
          delta,
          asleep:
              _needs.trips[id]?.kind == CareKind.sleep &&
              now > _needs.trips[id]!.startedAt + 1000,
        );
      } else {
        changed = true;
      }
      if (need._urgent) {
        _needs.zeroSince.putIfAbsent(id, () => now);
      } else {
        _needs.zeroSince.remove(id);
      }
      final trip = _needs.trips[id];
      if (trip == null) continue;
      if (_careBusy(id)) {
        _interruptCare(trip);
        changed = true;
        continue;
      }
      if (trip.source == CareSource.wetGlyph &&
          !trip.carrying &&
          trip.pickupAt! <= now) {
        if (trip.shower != weather.showerIndex ||
            !weather._takeContour(trip.sourceId!, trip.contour!)) {
          _interruptCare(trip);
          changed = true;
          continue;
        }
        trip._carrying = true;
        changed = true;
      }
      if (now < trip.dueAt) continue;
      _needs.trips.remove(id);
      final restored = switch (trip.kind) {
        CareKind.drink => need.hydration < 100,
        CareKind.eat => need.satiety < 100,
        CareKind.sleep => need.energy < 100,
        CareKind.survey => false,
      };
      switch (trip.kind) {
        case CareKind.drink:
          need._hydration = math.min(100, need.hydration + 60);
          _needs.drank = true;
        case CareKind.eat:
          need._satiety = math.min(100, need.satiety + 60);
          if (trip.source == CareSource.forage &&
              (charter != Charter.oneHelper || worker.isAmoeba) &&
              _needs.rations + _needs.reservedRations <
                  _ColonyNeeds.rationLimit) {
            _needs.rations++;
          }
        case CareKind.sleep:
          need._energy = math.min(100, need.energy + 80);
        case CareKind.survey:
          _needs.towerOffered = true;
          lastFeedback = '${worker.name}: Build a water tower here.';
      }
      _creditResidentCare(id, restored: restored);
      changed = true;
    }
    for (final worker in workers) {
      final id = worker.id;
      if (_needs.trips.containsKey(id) || _careBusy(id)) continue;
      final next = _needs.residents[id]!._next;
      if (next != null) {
        changed |= _beginCare(id, next);
      }
    }
    if (_needs.drank &&
        !_needs.towerOffered &&
        !_needs.trips.values.any((trip) => trip.kind == CareKind.survey)) {
      final surveyor = _workingCreatures.where((worker) {
        final need = _needs.residents[worker.id]!;
        return need.hydration > 40 &&
            need.satiety > 40 &&
            need.energy > 25 &&
            !_needs.trips.containsKey(worker.id) &&
            !_careBusy(worker.id) &&
            !_socialMoments.any((moment) => moment.involves(worker.id));
      }).firstOrNull;
      if (surveyor != null) changed |= _beginCare(surveyor.id, CareKind.survey);
    }
    return changed;
  }

  void _supplyTower() {
    if (waterTowerStage != WaterTowerStage.accepted) return;
    if (canBuild('water-tower')) {
      startConstruction('water-tower');
      return;
    }
    for (final role in Campaign._waterTower.requirements.keys) {
      final missing = materialDemand('water-tower', role);
      if (missing > 0) requestMaterial('water-tower', role, count: missing);
    }
  }
}
