part of 'campaign.dart';

/// Water has one owner at a time: a printed counter, a carrier, or the cistern.
/// Only the mounted colony scene registers counters it has actually shaped.
class ColonyWeather {
  static const int capacity = 8;
  static const _cycle = 45000;
  static const _rainDuration = 11000;
  int elapsed = 0, stored = 0, watered = 0;
  String? carrierId;
  String? collectionSourceId;
  int? collectionContour;
  int get collectionDueAt => _due;
  int _due = 0, _lastPlanter = 0, _filledEpoch = -1;
  bool _towerEnabled = false;
  int _lastTowerEpoch = -1;
  int get capacityLimit => _towerEnabled ? 12 : capacity;
  int get showerIndex => elapsed ~/ _cycle;
  bool get showering => elapsed % _cycle < _rainDuration;
  final _sources = <String, int>{};
  final _pools = <String, int>{};
  final _takenContours = <String, Set<int>>{};
  final _caughtThisShower = <String>{};

  int pool(String id) => _pools[id] ?? 0;
  List<int> wetContours(String id) => _freeContours(id).take(pool(id)).toList();
  void observe(String id, int counters) {
    if (counters > 0) _sources[id] = counters;
  }

  void leave(String id) => _sources.remove(id);
  void drain(String id) {
    _pools.remove(id);
    _takenContours.remove(id);
    _sources.remove(id);
  }

  Iterable<int> _freeContours(String id) sync* {
    final count = _sources[id] ?? 0;
    if (pool(id) == 0) return;
    final taken = _takenContours[id] ?? const <int>{};
    for (var index = 0; index < count; index++) {
      if (!taken.contains(index)) yield index;
    }
  }

  bool _takeContour(String id, int contour) {
    if (!_freeContours(id).contains(contour)) return false;
    _takenContours.putIfAbsent(id, () => <int>{}).add(contour);
    _pools[id] = pool(id) - 1;
    return true;
  }

  void _builtTower() {
    _towerEnabled = true;
    _lastTowerEpoch = showerIndex;
  }

  Set<String> _busyWorkers(Campaign campaign, {bool excludeNeedy = true}) => {
    ...campaign.jobs.map((j) => j.workerId),
    ...campaign._needs.trips.keys,
    if (excludeNeedy)
      for (final moment in campaign._socialMoments) ...[
        moment.firstId,
        moment.secondId,
      ],
    if (excludeNeedy)
      for (final entry in campaign._needs.residents.entries)
        if (entry.value._next != null) entry.key,
    ...campaign.offers.map((o) => o.workerId),
    ...campaign.fogStaffing.assignedWorkerIds.where(
      (_) =>
          campaign.board.fog != FogKind.none &&
          campaign._current.queue.any(
            (request) => request.kind == TaskKind.torch,
          ),
    ),
  };

  bool _scoop(String id, Campaign campaign) {
    if (carrierId != null ||
        stored + campaign._needs.reservedReservoir >= capacityLimit ||
        pool(id) <= 0 ||
        !_sources.containsKey(id))
      return false;
    final busy = _busyWorkers(campaign);
    final worker = campaign._workingCreatures
        .where((c) => !busy.contains(c.id))
        .firstOrNull;
    if (worker == null) return false;
    final contour = campaign._firstUnreservedContour(id);
    if (contour == null || !_takeContour(id, contour)) return false;
    carrierId = worker.id;
    collectionSourceId = id;
    collectionContour = contour;
    _due = elapsed + 2300;
    return true;
  }

  bool _advance(int delta, Campaign campaign) {
    if (delta <= 0 ||
        campaign.population.communalCapacity == 0 ||
        campaign.libraryChallenge)
      return false;
    final previous = elapsed;
    elapsed += delta;
    var changed = previous % _cycle < _rainDuration != showering;
    if (elapsed ~/ _cycle != _filledEpoch) {
      _filledEpoch = elapsed ~/ _cycle;
      _caughtThisShower.clear();
      _takenContours.clear();
      _pools.clear();
      if (_towerEnabled && _lastTowerEpoch < _filledEpoch) {
        final room =
            capacityLimit -
            stored -
            campaign._needs.reservedReservoir -
            (carrierId == null ? 0 : 1);
        stored += math.min(4, math.max(0, room));
        _lastTowerEpoch = _filledEpoch;
        changed = true;
      }
    }
    if (showering) {
      for (final e in _sources.entries) {
        if (!campaign.claimedGlyphs.contains(e.key) &&
            _caughtThisShower.add(e.key)) {
          _pools[e.key] = e.value;
          changed = true;
        }
      }
    }
    if (carrierId != null &&
        _busyWorkers(campaign, excludeNeedy: false).contains(carrierId)) {
      // The resident keeps the bucket while a digit, lamp or building job takes priority.
      _due += delta;
    } else if (carrierId != null && elapsed >= _due) {
      stored = math.min(
        stored + 1,
        capacityLimit - campaign._needs.reservedReservoir,
      );
      carrierId = null;
      collectionSourceId = null;
      collectionContour = null;
      changed = true;
    } else if (carrierId == null && elapsed ~/ 4000 != previous ~/ 4000) {
      for (final id in _sources.keys) {
        if (_scoop(id, campaign)) {
          changed = true;
          break;
        }
      }
    }
    if (stored > 4 &&
        campaign.foodRations + campaign._needs.reservedRations <=
            _ColonyNeeds.rationLimit - 2 &&
        elapsed - _lastPlanter >= 30000) {
      stored--;
      watered++;
      _lastPlanter = elapsed;
      changed = true;
    }
    return changed;
  }

  Map<String, dynamic> _save() => {
    'elapsed': elapsed,
    'stored': stored,
    'watered': watered,
    'carrier': carrierId,
    'collectionSource': collectionSourceId,
    'collectionContour': collectionContour,
    'due': _due,
    'planter': _lastPlanter,
    'epoch': _filledEpoch,
    'pools': Map.of(_pools),
    'tower': _towerEnabled,
    'towerEpoch': _lastTowerEpoch,
    'takenContours': {
      for (final entry in _takenContours.entries)
        entry.key: entry.value.toList(),
    },
    'caught': _caughtThisShower.toList(),
  };
  void _restore(Map<String, dynamic> v) {
    elapsed = math.max(0, v['elapsed'] as int? ?? 0);
    _towerEnabled = v['tower'] == true;
    _lastTowerEpoch = v['towerEpoch'] as int? ?? -1;
    stored = (v['stored'] as int? ?? 0).clamp(0, capacityLimit);
    watered = math.max(0, v['watered'] as int? ?? 0);
    carrierId = v['carrier'] as String?;
    collectionSourceId = v['collectionSource'] as String?;
    collectionContour = v['collectionContour'] as int?;
    _due = v['due'] as int? ?? 0;
    _lastPlanter = v['planter'] as int? ?? 0;
    _filledEpoch = v['epoch'] as int? ?? -1;
    _sources.clear();
    _pools
      ..clear()
      ..addAll(
        _map(v['pools']).map((k, n) => MapEntry(k, (n as int).clamp(0, 4))),
      );
    _takenContours
      ..clear()
      ..addAll(
        _map(v['takenContours']).map(
          (id, contours) =>
              MapEntry(id, _list<int>(contours).where((n) => n >= 0).toSet()),
        ),
      );
    _caughtThisShower
      ..clear()
      ..addAll(_list<String>(v['caught']));
  }
}

extension RainCollection on Campaign {
  bool scoopWater(String id) {
    if (!weather._scoop(id, this)) return false;
    _changed();
    return true;
  }
}
