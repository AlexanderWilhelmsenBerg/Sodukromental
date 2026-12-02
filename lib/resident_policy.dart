import 'dart:convert';
import 'dart:math' as math;

enum ResidentActivity {
  digits,
  build,
  help,
  socialize,
  drink,
  eat,
  sleep,
  explore,
}

typedef ResidentScoreObserver =
    void Function(
      String id,
      double heuristic,
      double personal,
      double finalScore,
    );

typedef ResidentCandidateFeatures = ({
  double cost,
  double margin,
  double clearance,
  double traffic,
  double shelter,
  double novelty,
  double favorite,
  double skill,
  double need,
  double affinity,
  double taskExperience,
  double routeExperience,
});

class ResidentActivityOption {
  const ResidentActivityOption({
    required this.id,
    required this.family,
    required this.verb,
    required this.category,
    this.targetId,
    this.affinity,
    this.estimateMs = 0,
    this.digit,
    this.need = 0,
    this.skill = 0,
    this.reason,
  });

  final String id;
  final ResidentActivity family;
  final String verb;
  final String category;
  final String? targetId;
  final int? affinity;
  final int estimateMs;
  final int? digit;
  final double need;
  final double skill;
  final String? reason;

  String get key => '${family.name}/$verb/$category';
}

class ResidentRouteOption {
  const ResidentRouteOption({
    required this.id,
    required this.lane,
    required this.estimateMs,
    this.waitMs = 0,
    this.clearance = .5,
    this.shelter = .5,
    this.destinationCategory = 'landmark',
  });

  final String id;
  final String lane;
  final int estimateMs;
  final int waitMs;
  final double clearance;
  final double shelter;
  final String destinationCategory;
}

class ResidentPolicyView {
  const ResidentPolicyView({
    required this.doing,
    required this.why,
    this.habit,
  });

  final String doing;
  final String why;
  final String? habit;
}

const _modulus = 2147483647;
const _inputUnits = 4096;

double _unit(num value) => value.clamp(0, 1).toDouble();
double _round6(num value) => (value * 1000000).round() / 1000000;

class _Stream {
  _Stream(this.state, [this.draws = 0]);

  factory _Stream.seed(List<String> components) {
    var value = 1;
    for (final component in components) {
      final bytes = utf8.encode(component);
      for (final byte in [...ascii.encode('${bytes.length}:'), ...bytes]) {
        value = (131 * value + byte) % _modulus;
      }
    }
    return _Stream(value == 0 ? 1 : value);
  }

  int state;
  int draws;

  double next() {
    state = (16807 * state) % _modulus;
    draws++;
    return (state - 1) / (_modulus - 1);
  }

  List<int> toJson() => [state, draws];

  static _Stream? fromJson(Object? json) {
    if (json is! List || json.length != 2) return null;
    final state = json[0];
    final draws = json[1];
    if (state is! int ||
        state <= 0 ||
        state >= _modulus ||
        draws is! int ||
        draws < 0) {
      return null;
    }
    return _Stream(state, draws);
  }
}

/// Fixed Phase 4 v1 encoder. Inputs are quantized integers in [0, 4096].
List<double> encodeResidentInput(List<int> values) {
  final x = [for (final v in values) v / _inputUnits];
  double d(int i) => x[i] - .5;
  return [
    .75 * x[12] + .25 * x[26] + .35 * x[28] - .40,
    .75 * x[13] + .25 * x[27] + .35 * x[28] - .40,
    .70 * x[14] + .20 * x[27] + .25 * x[28] + .15 * d(30) - .35,
    .60 * x[15] + .35 * d(4) + .40 * d(29) + .25 * d(11) - .25,
    .38 * (x[16] + x[17] + x[18]) + .80 * x[28] - .20,
    .55 * x[19] + .40 * d(5) + .35 * d(25) + .20 * x[26] - .25,
    .80 * x[3] + .70 * d(23) - .55 * d(22) - .40,
    .85 * d(21) - .75 * d(20) + .30 * d(31),
    .65 * d(22) + .50 * d(24) - .50 * d(23),
    .60 * d(30) + .45 * x[28] + .25 * d(10) + .20 * d(6) + .20 * d(9),
    .45 * d(7) + .35 * d(8) - .25 * d(23) + .20 * d(31),
    .35 * d(0) + .30 * d(1) + .35 * d(2) - .25 * x[3] + .30 * d(25),
  ].map((value) => _round6(value.clamp(-1, 1))).toList(growable: false);
}

class ResidentDecisionHead {
  ResidentDecisionHead.neutral() : weights = List.filled(13, 0);
  ResidentDecisionHead._(this.weights);
  final List<int> weights; // Bias first. All values are signed millionths.

  factory ResidentDecisionHead._birth(_Stream stream) => ResidentDecisionHead._(
    [for (var i = 0; i < 13; i++) (20000 * (2 * stream.next() - 1)).round()],
  );

  static ResidentDecisionHead? _fromJson(Object? json) {
    if (json is! List ||
        json.length != 13 ||
        json.any((n) => n is! int || n.abs() > 1000000)) {
      return null;
    }
    return ResidentDecisionHead._(List<int>.from(json));
  }

  double score(List<double> hidden) {
    var sum = weights[0] / 1000000;
    for (var i = 0; i < hidden.length; i++) {
      sum += weights[i + 1] / 1000000 * hidden[i];
    }
    return _round6(sum.clamp(-1, 1));
  }

  void learn(List<int> input, int outcome) {
    if (outcome != 1 && outcome != -1) return;
    final hidden = encodeResidentInput(input);
    final step = .03 * (outcome - score(hidden));
    for (var i = 0; i < 13; i++) {
      final next = weights[i] + 1000000 * step * (i == 0 ? 1 : hidden[i - 1]);
      weights[i] = next.round().clamp(-1000000, 1000000);
    }
  }
}

List<int> quantizeResidentInput(
  List<double> context,
  ResidentActivity family,
  ResidentCandidateFeatures candidate,
) => [
  ...context,
  for (final value in ResidentActivity.values) value == family ? 1.0 : 0.0,
  candidate.cost,
  candidate.margin,
  candidate.clearance,
  candidate.traffic,
  candidate.shelter,
  candidate.novelty,
  candidate.favorite,
  candidate.skill,
  candidate.need,
  candidate.affinity,
  candidate.taskExperience,
  candidate.routeExperience,
].map((value) => (_unit(value) * _inputUnits).round()).toList(growable: false);

class _Choice {
  const _Choice(
    this.id,
    this.key,
    this.vector,
    this.at,
    this.reason,
    this.outing, {
    this.estimate = 0,
    this.wait = 0,
    this.alternativeWait,
    this.lane = '',
  });

  final String id;
  final String key;
  final List<int> vector;
  final int at;
  final String reason;
  final String outing;
  final int estimate;
  final int wait;
  final int? alternativeWait;
  final String lane;

  Map<String, Object?> toJson() => {
    'id': id,
    'key': key,
    'vector': vector,
    'at': at,
    'reason': reason,
    'outing': outing,
    'estimate': estimate,
    'wait': wait,
    'alternativeWait': alternativeWait,
    'lane': lane,
  };

  static _Choice? fromJson(Object? value) {
    if (value is! Map) return null;
    final vector = value['vector'];
    final id = value['id'];
    final key = value['key'];
    if (id is! String ||
        key is! String ||
        vector is! List ||
        vector.length != 32 ||
        vector.any((n) => n is! int || n < 0 || n > _inputUnits)) {
      return null;
    }
    return _Choice(
      id,
      key,
      List<int>.from(vector),
      value['at'] as int? ?? 0,
      value['reason'] as String? ?? '',
      value['outing'] as String? ?? id,
      estimate: value['estimate'] as int? ?? 0,
      wait: value['wait'] as int? ?? 0,
      alternativeWait: value['alternativeWait'] as int?,
      lane: value['lane'] as String? ?? '',
    );
  }
}

class _Receipt {
  const _Receipt(this.id, this.key, this.outcome, this.outing, this.reason);
  final String id;
  final String key;
  final int outcome;
  final String outing;
  final String reason;
  List<Object> toJson() => [id, key, outcome, outing, reason];
  static _Receipt? fromJson(Object? value) {
    if (value is! List || value.length != 5) return null;
    final id = value[0],
        key = value[1],
        outcome = value[2],
        outing = value[3],
        reason = value[4];
    if (id is! String ||
        key is! String ||
        outcome is! int ||
        outcome.abs() > 1 ||
        outing is! String ||
        reason is! String)
      return null;
    return _Receipt(id, key, outcome, outing, reason);
  }
}

class _Measurement {
  const _Measurement(this.key, this.wait);
  final String key;
  final int wait;
}

class ResidentPolicy {
  ResidentPolicy._(
    this.task,
    this.route,
    this._activity,
    this._routing,
    this.leisure, {
    this.opaque,
  });
  final ResidentDecisionHead task;
  final ResidentDecisionHead route;
  final _Stream _activity;
  final _Stream _routing;
  final _Stream leisure;
  final Map<String, dynamic>? opaque;
  final _taskHistory = <_Receipt>[];
  final _routeHistory = <_Receipt>[];
  final _measurements = <_Measurement>[];
  final _activityChoices = <String, _Choice>{};
  final _routeChoices = <String, _Choice>{};
  int idleDue = 0;
  int leisureOrdinal = 0;
  final _leisureSelections = <String, String>{};

  factory ResidentPolicy.create({
    required String residentId,
    required String runId,
    required int seed,
    required int birthSeed,
    bool neutral = false,
  }) {
    _Stream birth(String name) =>
        _Stream.seed(['$birthSeed', residentId, name]);
    _Stream live(String name) =>
        _Stream.seed([runId, '$seed', residentId, name]);
    return ResidentPolicy._(
      neutral
          ? ResidentDecisionHead.neutral()
          : ResidentDecisionHead._birth(birth('taskHeadBirth')),
      neutral
          ? ResidentDecisionHead.neutral()
          : ResidentDecisionHead._birth(birth('routeHeadBirth')),
      live('activity'),
      live('route'),
      live('leisureDestination'),
    );
  }

  static ResidentPolicy restore(
    Map<String, dynamic> json,
    ResidentPolicy fallback,
  ) {
    final task = ResidentDecisionHead._fromJson(json['task']);
    final route = ResidentDecisionHead._fromJson(json['route']);
    final activity = _Stream.fromJson(json['activityStream']);
    final routing = _Stream.fromJson(json['routeStream']);
    final leisure = _Stream.fromJson(json['leisureStream']);
    if (json['policySchemaVersion'] != 1 ||
        json['featureVersion'] != 1 ||
        json['encoderVersion'] != 1 ||
        json['weightFormat'] != 'signedMillionthsV1' ||
        json['rngVersion'] != 'parkMillerV1' ||
        task == null ||
        route == null ||
        activity == null ||
        routing == null ||
        leisure == null) {
      return ResidentPolicy._(
        fallback.task,
        fallback.route,
        fallback._activity,
        fallback._routing,
        fallback.leisure,
        opaque: json,
      );
    }
    final policy = ResidentPolicy._(task, route, activity, routing, leisure);
    try {
      policy.idleDue = json['idleDue'] as int? ?? 0;
      policy.leisureOrdinal = json['leisureOrdinal'] as int? ?? 0;
      policy._loadChoices(json['tasks'], policy._activityChoices);
      policy._loadChoices(json['routes'], policy._routeChoices);
      policy._loadReceipts(json['taskHistory'], policy._taskHistory);
      policy._loadReceipts(json['routeHistory'], policy._routeHistory);
      if (json['leisureSelections'] case final Map saved) {
        for (final entry in saved.entries.take(3)) {
          if (entry.key case final String id) {
            if (entry.value case final String destination) {
              policy._leisureSelections[id] = destination;
            }
          }
        }
      }
      if (json['measurements'] case final List raw) {
        for (final item in raw.take(32)) {
          if (item case [final String key, final int wait] when wait >= 0) {
            policy._measurements.add(_Measurement(key, wait));
          }
        }
      }
      return policy;
    } on TypeError {
      return ResidentPolicy._(
        fallback.task,
        fallback.route,
        fallback._activity,
        fallback._routing,
        fallback.leisure,
        opaque: json,
      );
    }
  }

  void _loadChoices(Object? data, Map<String, _Choice> into) {
    if (data is! Map) return;
    for (final entry in data.entries.take(12)) {
      if (entry.key is! String) continue;
      final choice = _Choice.fromJson(entry.value);
      if (choice != null) into[entry.key as String] = choice;
    }
  }

  void _loadReceipts(Object? data, List<_Receipt> into) {
    if (data is! List) return;
    for (final item in data.take(32)) {
      final receipt = _Receipt.fromJson(item);
      if (receipt != null) into.add(receipt);
    }
  }

  Map<String, dynamic> toJson() =>
      opaque ??
      {
        'policySchemaVersion': 1,
        'featureVersion': 1,
        'encoderVersion': 1,
        'weightFormat': 'signedMillionthsV1',
        'rngVersion': 'parkMillerV1',
        'task': List.of(task.weights),
        'route': List.of(route.weights),
        'activityStream': _activity.toJson(),
        'routeStream': _routing.toJson(),
        'leisureStream': leisure.toJson(),
        'idleDue': idleDue,
        'leisureOrdinal': leisureOrdinal,
        'leisureSelections': Map.of(_leisureSelections),
        'tasks': _activityChoices.map(
          (id, choice) => MapEntry(id, choice.toJson()),
        ),
        'routes': _routeChoices.map(
          (id, choice) => MapEntry(id, choice.toJson()),
        ),
        'taskHistory': _taskHistory.map((r) => r.toJson()).toList(),
        'routeHistory': _routeHistory.map((r) => r.toJson()).toList(),
        'measurements': [
          for (final m in _measurements) [m.key, m.wait],
        ],
      };

  ResidentPolicy carryTo(ResidentPolicy fresh) {
    final earned = ResidentPolicy._(
      task,
      route,
      fresh._activity,
      fresh._routing,
      fresh.leisure,
      opaque: opaque,
    );
    earned._taskHistory.addAll(_taskHistory);
    earned._routeHistory.addAll(_routeHistory);
    return earned;
  }

  bool get fallback => opaque != null;

  double experience(String key, {required bool isRoute}) {
    final history = isRoute ? _routeHistory : _taskHistory;
    return _signedAverage(history.reversed.where((r) => r.key == key));
  }

  double recent({required bool social}) => _signedAverage(
    _taskHistory.reversed.where((receipt) {
      final family = receipt.key.split('/').first;
      return social
          ? family == 'socialize'
          : family == 'digits' || family == 'build' || family == 'help';
    }),
  );

  double _signedAverage(Iterable<_Receipt> history) {
    final signs = history
        .where((r) => r.outcome != 0)
        .take(4)
        .map((r) => r.outcome)
        .toList();
    if (signs.isEmpty) return .5;
    return .5 + .5 * signs.reduce((a, b) => a + b) / signs.length;
  }

  double novelty(String key, {required bool isRoute}) {
    final history = isRoute ? _routeHistory : _taskHistory;
    if (history.isEmpty) return .5;
    return 1 -
        .5 *
            history.reversed
                .take(2)
                .where((r) => (isRoute ? r.key.split('/').first : r.key) == key)
                .length;
  }

  bool readyAt(int clock) => clock >= idleDue;

  void scheduleNext(int clock) {
    idleDue = clock + 2000 + (2001 * _activity.next()).floor();
  }

  String? selectLeisure(
    String outing,
    List<String> destinations, {
    String? favoriteId,
  }) {
    final available = destinations.toSet().toList()..sort();
    if (available.isEmpty) return null;
    if (_leisureSelections[outing] case final String existing) {
      if (available.contains(existing)) return existing;
    }
    final recent = _leisureSelections.values.toList().reversed.take(2).toSet();
    late final String selected;
    if (available.length == 1) {
      selected = available.single;
    } else if (leisure.next() < .10 && available.contains(favoriteId)) {
      selected = favoriteId!;
    } else {
      final weights = available
          .map((id) => recent.contains(id) ? 1 : 2)
          .toList();
      var ticket = (leisure.next() * weights.reduce((a, b) => a + b)).floor();
      var index = 0;
      while (ticket >= weights[index]) {
        ticket -= weights[index++];
      }
      selected = available[index];
    }
    if (_leisureSelections.length >= 3) {
      _leisureSelections.remove(_leisureSelections.keys.first);
    }
    _leisureSelections[outing] = selected;
    return selected;
  }

  String? selectActivity(
    List<({ResidentActivityOption option, List<int> values})> candidates,
    String decisionId,
    int clock, {
    bool heuristic = false,
    ResidentScoreObserver? onScore,
  }) {
    final existing = _activityChoices[decisionId];
    if (existing != null) {
      return candidates.any((candidate) => candidate.option.id == existing.id)
          ? existing.id
          : null;
    }
    if (candidates.isEmpty || _taskHistory.any((r) => r.id == decisionId))
      return null;
    final families =
        <
          ResidentActivity,
          List<
            ({ResidentActivityOption option, List<int> values, double score})
          >
        >{};
    final seen = <String>{};
    final ordered = candidates.toList()
      ..sort((a, b) => a.option.id.compareTo(b.option.id));
    for (final candidate in ordered) {
      final family = families.putIfAbsent(candidate.option.family, () => []);
      if (family.length >= 8 || !seen.add(candidate.option.id)) continue;
      final hx = activityHeuristic(candidate.option, candidate.values);
      final personal = heuristic || fallback
          ? 0.0
          : .35 * task.score(encodeResidentInput(candidate.values));
      final score = _round6(hx + personal);
      onScore?.call(candidate.option.id, hx, _round6(personal), score);
      family.add((
        option: candidate.option,
        values: candidate.values,
        score: score,
      ));
    }
    for (final family in families.values) {
      family.sort((a, b) {
        final score = b.score.compareTo(a.score);
        return score != 0 ? score : a.option.id.compareTo(b.option.id);
      });
    }
    final groups = families.values.toList()
      ..sort((a, b) {
        final score = b.first.score.compareTo(a.first.score);
        return score != 0
            ? score
            : a.first.option.id.compareTo(b.first.option.id);
      });
    final family = _draw(groups, _activity, .05);
    final proposed = _draw(family, _activity, .05);
    if (seen.length > 1) {
      _remember(
        _activityChoices,
        decisionId,
        _Choice(
          proposed.option.id,
          proposed.option.key,
          proposed.values,
          clock,
          proposed.option.reason ?? proposed.option.verb,
          decisionId,
        ),
      );
    }
    return proposed.option.id;
  }

  String? selectRoute(
    List<({ResidentRouteOption option, List<int> values, String key})>
    candidates,
    String legId,
    int clock, {
    required bool leisurely,
    bool heuristic = false,
    ResidentScoreObserver? onScore,
  }) {
    final existing = _routeChoices[legId];
    if (existing != null && candidates.any((c) => c.option.id == existing.id)) {
      return existing.id;
    }
    if (existing != null) finishRoute(legId, interrupted: true, elapsedMs: 0);
    if (candidates.isEmpty) return null;
    if (candidates.length == 1 || _routeHistory.any((r) => r.id == legId)) {
      return candidates.first.option.id;
    }
    final ordered =
        candidates.map((c) {
          final hx = routeHeuristic(c.values);
          final personal = heuristic || fallback
              ? 0.0
              : .35 * route.score(encodeResidentInput(c.values));
          final score = _round6(hx + personal);
          onScore?.call(c.option.id, hx, _round6(personal), score);
          return (candidate: c, score: score);
        }).toList()..sort((a, b) {
          final score = b.score.compareTo(a.score);
          return score != 0
              ? score
              : a.candidate.option.id.compareTo(b.candidate.option.id);
        });
    final selected =
        (leisurely ? _draw(ordered, _routing, 2 / 3) : ordered.first).candidate;
    final waits = <int>[];
    for (final candidate in candidates.where((c) => c.key != selected.key)) {
      final values =
          _measurements.reversed
              .where((m) => m.key == candidate.key)
              .take(3)
              .map((m) => m.wait)
              .toList()
            ..sort();
      if (values.isNotEmpty)
        waits.add(
          values.length == 2
              ? (values[0] + values[1]) ~/ 2
              : values[values.length ~/ 2],
        );
    }
    _remember(
      _routeChoices,
      legId,
      _Choice(
        selected.option.id,
        selected.key,
        selected.values,
        clock,
        'Takes the ${selected.option.lane} path',
        legId,
        estimate: selected.option.estimateMs,
        wait: selected.option.waitMs,
        alternativeWait: waits.isEmpty ? null : waits.reduce(math.min),
        lane: selected.option.lane,
      ),
    );
    return selected.option.id;
  }

  T _draw<T>(List<T> items, _Stream stream, double mode) {
    if (items.length == 1 || stream.next() >= mode) return items.first;
    return items[(stream.next() * items.length).floor()];
  }

  void _remember(Map<String, _Choice> choices, String id, _Choice choice) {
    if (choices.length >= 12) choices.remove(choices.keys.first);
    choices[id] = choice;
  }

  bool finishActivity(String decisionId, int outcome) =>
      _finish(_activityChoices, _taskHistory, task, decisionId, outcome);

  bool finishRoute(
    String legId, {
    required int elapsedMs,
    int waitMs = 0,
    int trafficStops = 0,
    bool interrupted = false,
  }) {
    final choice = _routeChoices[legId];
    if (choice == null) return false;
    var outcome = 0;
    if (!interrupted) {
      if (trafficStops >= 2) {
        outcome = -1;
      } else if (choice.alternativeWait case final int alternate) {
        if (waitMs <= alternate - 400) outcome = 1;
      } else if (elapsedMs <= choice.estimate + 500 && trafficStops == 0) {
        outcome = 1;
      }
      _push(_measurements, _Measurement(choice.key, waitMs));
    }
    return _finish(_routeChoices, _routeHistory, route, legId, outcome);
  }

  bool _finish(
    Map<String, _Choice> pending,
    List<_Receipt> history,
    ResidentDecisionHead head,
    String id,
    int outcome,
  ) {
    final choice = pending.remove(id);
    if (choice == null) return false;
    if (!fallback) head.learn(choice.vector, outcome);
    _push(
      history,
      _Receipt(id, choice.key, outcome, choice.outing, choice.reason),
    );
    return true;
  }

  void _push<T>(List<T> history, T item) {
    if (history.length >= 32) history.removeAt(0);
    history.add(item);
  }

  bool closeRoutes() {
    var changed = false;
    for (final id in _routeChoices.keys.toList()) {
      changed |= finishRoute(id, elapsedMs: 0, interrupted: true);
    }
    return changed;
  }

  String? get activityReason => _activityChoices.values.lastOrNull?.reason;
  String? get habit => _habit(_taskHistory) ?? _habit(_routeHistory);

  String? _habit(List<_Receipt> history) {
    final recent = history.reversed.take(5).toList();
    final choices = <String, List<_Receipt>>{};
    for (final receipt in recent) {
      if (receipt.outcome <= 0) continue;
      choices.putIfAbsent(receipt.key, () => []).add(receipt);
    }
    for (final sample in choices.values) {
      if (sample.length >= 3 &&
          sample.map((r) => r.outing).toSet().length >= 2) {
        return sample.first.reason;
      }
    }
    return null;
  }

  static double activityHeuristic(
    ResidentActivityOption option,
    List<int> vector,
  ) {
    double x(int i) => vector[i] / _inputUnits;
    double d(int i) => x(i) - .5;
    var base = switch (option.family) {
      ResidentActivity.digits || ResidentActivity.build => .34,
      ResidentActivity.help => .36,
      ResidentActivity.socialize => switch (option.verb) {
        'accept' => .34,
        'decline' => .32,
        _ => .30,
      },
      ResidentActivity.drink ||
      ResidentActivity.eat ||
      ResidentActivity.sleep => .25,
      ResidentActivity.explore => option.verb == 'roam' ? .28 : .35,
    };
    if (option.verb == 'wait') base = 0;
    return _round6(
      base +
          .25 * x(28) +
          .10 * x(27) +
          .07 * x(26) +
          .05 * d(25) +
          .07 * d(29) -
          .13 * x(20),
    );
  }

  static double routeHeuristic(List<int> vector) {
    double x(int i) => vector[i] / _inputUnits;
    double d(int i) => x(i) - .5;
    return _round6(
      .55 -
          .25 * x(20) +
          .13 * d(21) +
          .12 * d(22) -
          .19 * x(23) +
          .06 * x(24) +
          .04 * d(25),
    );
  }
}
