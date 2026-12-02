// Hallmark · Hum · Living Map · P5 H4 E4 S5 R4 V5
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'campaign.dart';
import 'colony_atlas.dart';
import 'colony_world_layout.dart';
import 'creature_view.dart';
import 'creatures.dart';
import 'glyph_rain.dart';
import 'hum.dart';

/// Puts rain in viewport coordinates instead of in the scrollable settlement.
class ColonyWorldViewport extends StatelessWidget {
  const ColonyWorldViewport({
    super.key,
    required this.campaign,
    required this.reducedMotion,
    required this.child,
  });

  final Campaign campaign;
  final bool reducedMotion;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: Stack(
      children: [
        child,
        if (campaign.villageNeedsActive && campaign.weather.showering)
          Positioned.fill(
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: _ViewportRain(still: reducedMotion),
              ),
            ),
          ),
      ],
    ),
  );
}

class _ViewportRain extends StatefulWidget {
  const _ViewportRain({required this.still});
  final bool still;

  @override
  State<_ViewportRain> createState() => _ViewportRainState();
}

class _ViewportRainState extends State<_ViewportRain>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 980),
  );

  void _animate() {
    if (widget.still) {
      _clock
        ..stop()
        ..value = .37;
    } else if (!_clock.isAnimating) {
      _clock.repeat();
    }
  }

  @override
  void initState() {
    super.initState();
    _animate();
  }

  @override
  void didUpdateWidget(covariant _ViewportRain oldWidget) {
    super.didUpdateWidget(oldWidget);
    _animate();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      key: const ValueKey('colony-rain-viewport'),
      painter: _RainPainter(_clock, Theme.of(context).brightness),
    ),
  );
}

class _RainPainter extends CustomPainter {
  _RainPainter(this.clock, this.brightness) : super(repaint: clock);
  final Animation<double> clock;
  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    final color = brightness == Brightness.dark ? Hum.cyan : Hum.focus;
    final stroke = Paint()
      ..color = color.withValues(
        alpha: brightness == Brightness.dark ? .21 : .14,
      )
      ..strokeWidth = 1;
    final columns = math.max(2, (size.width / 21).ceil());
    final rows = math.max(2, (size.height / 59).ceil());
    for (var column = 0; column < columns; column++) {
      for (var row = 0; row < rows; row++) {
        final spread = ((column * 193 + row * 49) % 89) / 89;
        final x = (column + .2 + spread * .5) * size.width / columns;
        final y = ((row + spread + clock.value) / rows % 1) * size.height;
        final length = 6 + (column + row * 3) % 8.0;
        canvas.drawLine(Offset(x, y), Offset(x - 2, y + length), stroke);
      }
    }
  }

  @override
  bool shouldRepaint(_RainPainter oldDelegate) =>
      oldDelegate.brightness != brightness || oldDelegate.clock != clock;
}

class _WorldAnchors extends InheritedWidget {
  const _WorldAnchors({required this.world, required super.child});
  final _ColonyWorldState world;

  static _ColonyWorldState? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_WorldAnchors>()?.world;

  @override
  bool updateShouldNotify(_WorldAnchors oldWidget) => world != oldWidget.world;
}

class ColonyWorldAnchor extends StatefulWidget {
  const ColonyWorldAnchor({super.key, required this.id, required this.child});
  final String id;
  final Widget child;

  @override
  State<ColonyWorldAnchor> createState() => _ColonyWorldAnchorState();
}

class _ColonyWorldAnchorState extends State<ColonyWorldAnchor> {
  final GlobalKey _anchor = GlobalKey();
  _ColonyWorldState? _world;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final world = _WorldAnchors.of(context);
    if (_world != world) {
      _world?._unregister(widget.id, _anchor);
      _world = world;
      _world?._register(widget.id, _anchor);
    }
  }

  @override
  void didUpdateWidget(covariant ColonyWorldAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      _world?._unregister(oldWidget.id, _anchor);
      _world?._register(widget.id, _anchor);
    }
  }

  @override
  void dispose() {
    _world?._unregister(widget.id, _anchor);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SizeChangedLayoutNotifier(key: _anchor, child: widget.child);
}

/// Layout follows the protected board/deck and independent scrollable world
/// coordinates. Neither sprites nor weather own board gestures.
class ColonyWorld extends StatefulWidget {
  const ColonyWorld({
    super.key,
    required this.campaign,
    required this.reducedMotion,
    required this.child,
  });
  final Campaign campaign;
  final bool reducedMotion;
  final Widget child;

  @override
  State<ColonyWorld> createState() => _ColonyWorldState();
}

class _ColonyWorldState extends State<ColonyWorld>
    with SingleTickerProviderStateMixin {
  final _root = GlobalKey();
  final _anchors = <String, GlobalKey>{};
  final _paint = ValueNotifier<int>(0);
  final _journeys = <String, _Journey>{};
  final _restored = <String>{};
  final _feet = <String, Offset>{};
  final _leisure = <String, int>{};
  final _pauseUntil = <String, int>{};
  final _pickup = <String, ({String jobId, int at})>{};
  Map<String, Rect> _measured = {};
  ColonyWorldLayout? _layout;
  ColonyAtlas? _atlas;
  Timer? _timer;
  late final Ticker _ticker = createTicker(_animate);
  late String _runId;
  Size _size = Size.zero;
  List<String> _siteIds = [];
  double _scale = 1;
  int _now = 0, _visualNow = 0;
  String? _oldBoard;
  bool _queued = false;
  bool _tickerMode = true;

  Campaign get run => widget.campaign;

  @override
  void initState() {
    super.initState();
    _runId = run.runId;
    _now = _visualNow = _gameClock;
    ColonyAtlas.load().then(
      (atlas) {
        if (!mounted) return;
        _atlas = atlas;
        _schedule();
      },
      onError: (Object error, StackTrace stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'Colony building assets',
          ),
        );
      },
    );
    _timer = Timer.periodic(
      const Duration(milliseconds: 160),
      (_) => _schedule(),
    );
  }

  int get _gameClock => run.residentPolicyClock;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerMode = TickerMode.valuesOf(context).enabled;
    _updateTicker();
  }

  void _updateTicker() {
    if (_tickerMode && !widget.reducedMotion && run.creatures.isNotEmpty) {
      if (!_ticker.isActive) _ticker.start();
    } else {
      _ticker.stop();
    }
  }

  @override
  void didUpdateWidget(covariant ColonyWorld oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.campaign != run || _runId != run.runId) {
      _runId = run.runId;
      _now = _visualNow = _gameClock;
      _journeys.clear();
      _restored.clear();
      _feet.clear();
      _leisure.clear();
      _pauseUntil.clear();
      _pickup.clear();
    }
    _updateTicker();
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ticker.dispose();
    _paint.dispose();
    super.dispose();
  }

  void _animate(Duration elapsed) {
    final animTime = DateTime.now().millisecondsSinceEpoch.clamp(
      _now,
      _now + 400,
    );
    if (animTime == _visualNow) return;
    _visualNow = animTime;
    _paint.value++;
  }

  void _register(String id, GlobalKey key) {
    _anchors[id] = key;
    _schedule();
  }

  void _unregister(String id, GlobalKey key) {
    if (_anchors[id] == key) _anchors.remove(id);
    _schedule();
  }

  void _schedule() {
    if (_queued || !mounted) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (mounted) _synchronize();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, limits) {
      final width = limits.maxWidth;
      _scale = ColonyWorldLayout.scaleFor(
        MediaQuery.devicePixelRatioOf(context),
      );
      final ids = {
        if (run.population.communalCapacity > 0) 'lodge',
        if (run.population.communalCapacity > 0) 'village-center',
        ...run.buildings,
        ...run.constructionProjects.keys,
        for (final job in run.jobs)
          if (job.projectId case final String id) id,
        if (run.waterTowerStage != WaterTowerStage.pending) 'water-tower',
      };
      _siteIds = colonySiteOrder.where(ids.contains).toList();
      final canRoam = run.creatures.isNotEmpty;
      final tail = canRoam
          ? ColonyWorldLayout.tailHeight(width, _scale, _siteIds)
          : 0.0;
      _schedule();
      return _WorldAnchors(
        world: this,
        child: NotificationListener<SizeChangedLayoutNotification>(
          onNotification: (_) {
            _schedule();
            return false;
          },
          child: Stack(
            key: _root,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: canRoam ? ColonyWorldLayout.aisleFor(width) : 0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ColonyWorldAnchor(id: 'content', child: widget.child),
                    if (tail > 0) SizedBox(height: tail),
                  ],
                ),
              ),
              if (canRoam)
                Positioned.fill(
                  child: IgnorePointer(
                    child: _WorldPainting(
                      key: const ValueKey('settlement-world'),
                      world: this,
                      paint: _paint,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );

  void _synchronize() {
    if (_atlas == null) return;
    final box = _root.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final measured = <String, Rect>{};
    for (final entry in Map.of(_anchors).entries) {
      final anchor = entry.value.currentContext?.findRenderObject();
      if (anchor is RenderBox && anchor.attached && anchor.hasSize) {
        measured[entry.key] =
            anchor.localToGlobal(Offset.zero, ancestor: box) & anchor.size;
      }
    }
    final next = ColonyWorldLayout.place(
      size: box.size,
      rects: measured,
      siteIds: _siteIds,
      atlas: _atlas,
      seed: run.seed,
      scale: _scale,
    );
    final differentSites =
        _layout?.sites.length != next.sites.length ||
        next.sites.any(
          (site) =>
              _layout?.site(site.id)?.pivot != site.pivot ||
              _layout?.site(site.id)?.art != site.art,
        );
    final changedGeometry =
        _size != box.size ||
        measured.length != _measured.length ||
        measured.entries.any((entry) => _measured[entry.key] != entry.value) ||
        differentSites ||
        _oldBoard != run.board.id;
    _layout = next;
    _measured = measured;
    _size = box.size;
    _oldBoard = run.board.id;

    final changedTime = _now != _gameClock;
    _now = _gameClock;
    if (_visualNow < _now || changedGeometry || widget.reducedMotion)
      _visualNow = _now;
    if (!changedTime && !changedGeometry && _journeys.isNotEmpty) {
      _paint.value++;
      return;
    }
    final residents = _foreground();
    for (final resident in residents) {
      _updateResident(resident, next, changedGeometry);
    }
    final present = run.creatures.map((resident) => resident.id).toSet();
    _journeys.removeWhere((id, _) => !present.contains(id));
    _feet.removeWhere((id, _) => !present.contains(id));
    _pickup.removeWhere(
      (id, timing) => !run.jobs.any((job) => job.id == timing.jobId),
    );
    _paint.value++;
  }

  List<Creature> _foreground() {
    final all = run.creatures;
    final prioritized = {
      for (final job in run.jobs)
        if (job.kind != TaskKind.torch) job.workerId,
      for (final offer in run.offers) offer.workerId,
      ...run.careTrips.keys,
      if (run.weather.carrierId case final String worker) worker,
      if (run.reaction case final reaction?) reaction.workerId,
      for (final social in run.socialMoments) ...[
        social.firstId,
        social.secondId,
      ],
      ...all.map((resident) => resident.id),
    };
    final torchWorkers = run.jobs
        .where((job) => job.kind == TaskKind.torch)
        .map((job) => job.workerId)
        .toSet();
    final reaction = run.reaction;
    final busy = run.jobs.map((job) => job.workerId).toSet();
    // The compact tray still hosts its immediate button-adjacent reaction.
    final trayActors = reaction == null || reaction.index >= 0
        ? const <String>[]
        : all
              .where(
                (resident) =>
                    !busy.contains(resident.id) &&
                    (resident.id == reaction.workerId ||
                        reaction.kind == ReactionKind.flock &&
                            resident.favorite == reaction.digit),
              )
              .take(4)
              .map((resident) => resident.id)
              .toList();
    final elsewhere = {...torchWorkers, ...trayActors};
    return prioritized
        .where((id) => !elsewhere.contains(id))
        .take(math.max(0, 6 - elsewhere.length))
        .map((id) => all.where((resident) => resident.id == id).firstOrNull)
        .whereType<Creature>()
        .toList();
  }

  void _updateResident(
    Creature resident,
    ColonyWorldLayout layout,
    bool reflow,
  ) {
    final id = resident.id;
    final cold = _restored.add(id);
    final geometry = _sceneGeometry(layout);
    if (cold) _restoreSceneRoute(id, layout, geometry);
    final old = _journeys[id];
    final needsReroute = reflow && (!cold || old == null);
    final from = layout.near(
      old?.at(_now, false) ?? _feet[id] ?? _start(resident, layout),
    );
    _feet[id] = from;

    final job = run.jobs.where((job) => job.workerId == id).firstOrNull;
    final offer = run.offers.where((offer) => offer.workerId == id).firstOrNull;
    final care = run.careTrips[id];
    final social = run.socialMoments
        .where((event) => event.involves(id))
        .firstOrNull;
    final reaction = run.reaction;

    var key = '';
    var activity = 'explore';
    var pose = CreaturePose.walk;
    String? cargo;
    String? propSite, prop;
    String? pickup;
    var aimed = <Offset>[];
    var due = _now + 1200;
    var approachMs = 0;
    var hold = false;
    final board = layout.rects['board'];
    final pad = layout.rects['pad'];
    final description = layout.rects['description'];
    final right = colonyHash(run.seed, id) % 2 == 0;
    Offset perch(Rect? rect, double row) =>
        rect == null ? layout.near(from) : layout.perch(rect, row, right);

    if (job != null) {
      key = job.id;
      due = job.dueAt;
      switch (job.kind) {
        case TaskKind.digit:
          activity = 'digits';
          pose = CreaturePose.carry;
          cargo = job.count > 1 ? '${job.digit}×${job.count}' : '${job.digit}';
          aimed = [perch(pad ?? board, .46)];
        case TaskKind.torch:
          activity = 'help';
          pose = CreaturePose.torch;
          cargo = '✶';
          // A public station at the edge. The board layer paints the earned
          // reveal separately from the carrier.
          aimed = [perch(board, .22)];
        case TaskKind.building:
          activity = 'build';
          final cutting = job.request == 'construction:cutting';
          final installing = job.request == 'construction:installing';
          final lodge = layout.site('lodge');
          final destination = layout.site(job.projectId);
          final block = lodge?.stand('cut') ?? perch(description, .9);
          if (cutting) {
            aimed = [block];
            prop = 'cutting';
            propSite = 'lodge';
            pose = CreaturePose.work;
            approachMs = math.max(1, (due - _now) ~/ 2);
          } else if (installing) {
            final waypoint = destination?.stand('build') ?? block;
            aimed = [waypoint];
            pose = CreaturePose.work;
            approachMs = math.max(1, (due - _now) * 3 ~/ 4);
          } else {
            pose = CreaturePose.carry;
            aimed = [
              for (final glyph in job.glyphs)
                if (layout.rects['glyph:${glyph.id}'] case final Rect rect)
                  layout.near(rect.bottomCenter + const Offset(0, 5)),
              layout.site('storehouse')?.stand('load') ?? block,
            ];
            pickup = job.glyphs.firstOrNull?.id;
          }
          cargo = installing ? '▰' : job.glyphs.firstOrNull?.glyph;
      }
    } else if (offer != null) {
      key = 'offer:${offer.id}';
      activity = 'digits';
      pose = CreaturePose.carry;
      cargo = '${offer.digit}';
      aimed = [perch(pad ?? board, .46)];
      due = offer.expiresAt;
      approachMs = 220;
      hold = true;
    } else if (care != null) {
      key = 'care:${care.kind.name}:${care.startedAt}';
      activity = care.kind.name == 'survey' ? 'build' : care.kind.name;
      due = _now + math.max(200, care.dueAt - run.weather.elapsed);
      approachMs = math.min(950, math.max(1, (due - _now) ~/ 2));
      switch (care.source.name) {
        case 'wetGlyph':
          final source = care.sourceId;
          final exact = layout.rects['glyph:$source'];
          final index = int.tryParse(source?.split('-').last ?? '');
          aimed = [
            if (exact != null)
              layout.near(exact.bottomCenter + const Offset(0, 5))
            else
              perch(
                board,
                index == null
                    ? .55
                    : (index ~/ run.board.size + .5) / run.board.size,
              ),
          ];
        case 'towerTap':
          aimed = [
            layout.site('water-tower')?.stand('drink') ??
                perch(description, .6),
          ];
          prop = 'pouring';
          propSite = 'water-tower';
        case 'spring':
          aimed = [layout.near(Offset(30, layout.size.height - 18))];
        case 'house':
        case 'nest':
          final home = layout.site(care.source.name);
          aimed = [
            home?.stand('sleep') ?? perch(board, .85),
            if (home?.art.door case final Offset door) home!.point(door),
          ];
          prop = 'occupied';
          propSite = care.source.name;
        case 'carriedCup':
          aimed = [from];
        case 'pantry':
        case 'cistern':
          aimed = [
            layout.site('village-center')?.stand('gather') ??
                perch(description, .8),
          ];
        case 'forage':
          aimed = [
            layout.near(
              Offset(layout.size.width - 38, layout.size.height - 18),
            ),
          ];
        case 'towerSite':
          aimed = [
            layout.site('water-tower')?.stand('survey') ??
                perch(description, .6),
          ];
          prop = 'surveying';
          propSite = 'water-tower';
      }
      pose = switch (care.kind) {
        CareKind.drink => CreaturePose.carry,
        CareKind.eat => CreaturePose.crouch,
        CareKind.sleep => CreaturePose.returnHome,
        CareKind.survey => CreaturePose.work,
      };
      cargo = care.carrying && care.source.name != 'towerTap' ? '◈' : null;
    } else if (social != null) {
      key = social.id;
      activity = 'socialize';
      final close =
          layout.site('village-center')?.stand('gather') ??
          layout.near(Offset(layout.size.width * .5, layout.size.height - 14));
      final first = id == social.firstId;
      final pairSpot = close + Offset(first ? -13 : 13, 4);
      aimed = [pairSpot];
      if (social.kind.name == 'walkTogether' || social.kind.name == 'chase') {
        aimed.add(layout.near(pairSpot + Offset(45, 11)));
      }
      due = _now + math.max(200, social.dueActiveMs - run.socialActiveMs);
      approachMs = math.min(600, (due - _now) ~/ 3);
      pose = _socialPose(social.kind.name);
      cargo = social.kind.name == 'returnGlyph' ? 'A' : null;
    } else if (run.weather.carrierId == id) {
      key = old?.key.startsWith('water:') == true ? old!.key : 'water:$_now';
      activity = 'drink';
      pose = CreaturePose.carry;
      cargo = '◈';
      final source = run.weather.collectionSourceId;
      final wet = layout.rects['glyph:$source'];
      final index = int.tryParse(source?.split('-').last ?? '');
      aimed = [
        if (wet != null)
          layout.near(wet.bottomCenter + const Offset(0, 5))
        else if (source?.startsWith('given-') == true && index != null)
          perch(board, (index ~/ run.board.size + .5) / run.board.size),
        layout.site('village-center')?.stand('gather') ??
            perch(description, .7),
      ];
      due =
          _now +
          math.max(100, run.weather.collectionDueAt - run.weather.elapsed);
    } else if (reaction != null &&
        (reaction.workerId == id ||
            reaction.kind == ReactionKind.flock &&
                resident.favorite == reaction.digit) &&
        board != null &&
        run.visible.contains(reaction.index)) {
      key = 'reaction:${reaction.dueAt}';
      pose = reaction.kind == ReactionKind.flock
          ? CreaturePose.cheer
          : CreaturePose.puzzled;
      aimed = [
        perch(
          board,
          ((reaction.index ~/ run.board.size + .5) / run.board.size +
                  (colonyHash(run.seed, id) % 7 - 3) * .024)
              .clamp(.04, .96),
        ),
      ];
      due = reaction.dueAt;
    }

    if (key.isNotEmpty && old?.key == key && !needsReroute) {
      if (old!.arrival <= _now) _settleRoute(id, old, true);
      return;
    }
    if (key.isEmpty &&
        old != null &&
        old.leisure &&
        !needsReroute &&
        _now < old.arrival)
      return;
    if (old != null && (old.key != key || needsReroute)) {
      final finished = _now >= old.arrival && !needsReroute;
      _settleRoute(id, old, finished);
      _journeys.remove(id);
      if (old.leisure && key.isEmpty && !finished) {
        _pauseUntil[id] = _now + 320;
      }
    }

    if (aimed.isEmpty) {
      if (old != null && old.leisure && _now >= old.arrival) {
        _pauseUntil[id] = _now + 320 + colonyHash(run.seed, old.key) % 700;
      }
      if ((_pauseUntil[id] ?? 0) > _now) {
        if (old != null) {
          run.rememberResidentSceneRoute(id, {
            'board': run.board.id,
            'geometry': geometry,
            'world': [layout.size.width, layout.size.height],
            'rest': [from.dx, from.dy],
            'pauseUntil': _pauseUntil[id],
          });
        }
        return;
      }
      final index = (_leisure[id] ?? 0) + 1;
      _leisure[id] = index;
      key = run.nextResidentLeisureOuting(id);
      final destination = _walkTarget(resident, layout, from, index, key);
      aimed = [destination];
      final distance = (destination - from).distance;
      due = _now + (distance * 12).round().clamp(950, 4900);
      pose = distance > 170 ? CreaturePose.run : CreaturePose.walk;
    }
    final leisure = key.startsWith('leisure:');
    final duration = math.max(100, due - _now);
    var travel = approachMs > 0 ? math.min(approachMs, duration) : duration;
    final routes = layout.routes(from, aimed.first);
    ColonyPath route;
    String? lessonId;
    if (routes.isEmpty) {
      route = ColonyPath('stationary', 'other', [from, from]);
    } else {
      final canScore =
          routes.length > 1 &&
          !needsReroute &&
          aimed.length == 1 &&
          run.board.id != 'opening' &&
          !hold;
      if (canScore) {
        lessonId = '${run.runId}:$key';
        final routeBudget = math.max(
          1,
          routes.map((item) => item.length).reduce(math.max),
        );
        final choices = [
          for (final route in routes)
            ResidentRouteOption(
              id: route.id,
              lane: route.lane,
              estimateMs: (route.length / routeBudget * travel).round().clamp(
                1,
                travel,
              ),
            ),
        ];
        final picked = run.chooseResidentRoute(
          id,
          lessonId,
          choices,
          activity: activity,
          leisurely: leisure,
          dueAt: leisure ? null : due,
        );
        route =
            routes.where((item) => item.id == picked).firstOrNull ??
            routes.first;
        travel = choices
            .firstWhere((option) => option.id == route.id)
            .estimateMs;
      } else {
        route = routes.first;
      }
      final points = route.points.toList();
      for (var index = 1; index < aimed.length; index++) {
        final last = aimed.length - 1 == index && care?.kind == CareKind.sleep;
        if (last) {
          points.add(aimed[index]);
          continue;
        }
        final next = layout.routes(points.last, aimed[index]).firstOrNull;
        if (next != null) points.addAll(next.points.skip(1));
      }
      if (aimed.length > 1) route = ColonyPath(route.id, route.lane, points);
    }

    if (pickup != null && job != null) {
      final sourceDistance =
          layout.routes(from, aimed.first).firstOrNull?.length ?? 0;
      final ratio = route.length == 0
          ? .4
          : (sourceDistance / route.length).clamp(.1, .8);
      final at = _now + (ratio * travel).round();
      for (final glyph in job.glyphs) {
        _pickup[glyph.id] = (jobId: job.id, at: at);
      }
    }
    final journey = _Journey(
      key: key,
      lesson: lessonId,
      route: route,
      start: _now,
      arrival: _now + travel,
      leisure: leisure,
      pose: pose,
      cargo: cargo,
      cargoAfter: _pickup[pickup]?.at,
      propSite: propSite,
      prop: prop,
      sleeping: care?.kind == CareKind.sleep,
    );
    _journeys[id] = journey;
    run.rememberResidentSceneRoute(id, {
      'board': run.board.id,
      'geometry': geometry,
      'world': [layout.size.width, layout.size.height],
      ...journey.toJson(),
      if (pickup != null && job != null)
        'pickups': [for (final glyph in job.glyphs) glyph.id],
    });
  }

  String _sceneGeometry(ColonyWorldLayout layout) => [
    layout.size.width.round(),
    layout.size.height.round(),
    for (final id in ['board', 'pad', 'description', 'colony-tools'])
      if (layout.rects[id] case final Rect bounds)
        '${bounds.left.round()}-${bounds.top.round()}-${bounds.right.round()}-${bounds.bottom.round()}',
    for (final site in layout.sites)
      '${site.id}-${site.art.id}-${site.pivot.dx.round()}-${site.pivot.dy.round()}',
  ].join('/');

  void _restoreSceneRoute(
    String id,
    ColonyWorldLayout layout,
    String geometry,
  ) {
    final record = run.residentSceneRoute(id);
    if (record == null || record['board'] != run.board.id) return;
    final old = _Journey.restore(record);
    final feet = old?.at(_now, false) ?? _Journey.readPoint(record['rest']);
    final oldSize = _Journey.readPoint(record['world']);
    if (oldSize == null || oldSize.dx <= 0 || oldSize.dy <= 0 || feet == null)
      return;
    if (record['geometry'] == geometry) {
      _feet[id] = feet;
      if (old != null) {
        _journeys[id] = old;
        if (record['pickups'] case final List<Object?> glyphs) {
          for (final glyph in glyphs.whereType<String>()) {
            _pickup[glyph] = (jobId: old.key, at: old.cargoAfter ?? old.start);
          }
        }
      } else if (record['pauseUntil'] case final int pause) {
        _pauseUntil[id] = pause;
      }
    } else {
      if (old != null) _settleRoute(id, old, false);
      _feet[id] = layout.near(
        Offset(
          feet.dx / oldSize.dx * layout.size.width,
          feet.dy / oldSize.dy * layout.size.height,
        ),
      );
    }
  }

  void _settleRoute(String residentId, _Journey leg, bool finished) {
    if (leg.lesson case final String id) {
      run.settleResidentRoute(
        residentId,
        id,
        elapsedMs: math.max(0, math.min(_now, leg.arrival) - leg.start),
        interrupted: !finished || _now - leg.arrival > 600,
      );
    }
  }

  Offset _start(Creature resident, ColonyWorldLayout layout) {
    final home =
        layout.site('house') ??
        layout.site('nest') ??
        layout.site('village-center');
    final board = layout.rects['board'];
    if (home != null) return home.stand('build');
    if (board != null) {
      return layout.perch(
        board,
        .1 + (colonyHash(run.seed, resident.id) % 7) * .1,
        colonyHash(run.seed, resident.name) % 2 == 0,
      );
    }
    return layout.near(Offset(20, layout.size.height - 17));
  }

  Offset _walkTarget(
    Creature resident,
    ColonyWorldLayout layout,
    Offset from,
    int outing,
    String keyForOuting,
  ) {
    final points = <String, Offset>{
      for (final site in layout.sites)
        site.id: layout.near(site.stand('build')),
    };
    if (layout.rects['board'] case final Rect board) {
      for (var i = 0; i < 6; i++) {
        final salt = colonyHash(run.seed, '${resident.id}:$outing:waypoint:$i');
        final row = .06 + (salt % 85) / 100;
        points['edge:$i'] = layout.perch(board, row, i.isOdd);
      }
      points['above'] = layout.near(Offset(board.left - 8, board.top - 10));
      points['below'] = layout.near(Offset(board.right + 8, board.bottom + 10));
      final visible = run.cells;
      final favored = run.fixed
          .where(
            (cell) =>
                run.visible.contains(cell) &&
                visible[cell] == resident.favorite,
          )
          .toList();
      if (favored.isNotEmpty) {
        final salt = colonyHash(run.seed, '${resident.id}:favor:$outing');
        final chosen = favored[salt % favored.length];
        points['favorite'] = layout.perch(
          board,
          (chosen ~/ run.board.size + .5) / run.board.size,
          chosen % run.board.size >= run.board.size / 2,
        );
      }
    }
    final pad = layout.rects['pad'];
    if (!points.containsKey('favorite') &&
        (run.tray[resident.favorite] ?? 0) > 0 &&
        pad != null) {
      points['favorite'] = layout.perch(pad, .5, false);
    }
    for (var i = 0; i < 4; i++) {
      final salt = colonyHash(run.seed, '${resident.id}:ground:$outing:$i');
      points['ground:$i'] = layout.near(
        Offset(
          18 + (layout.size.width - 36) * (salt % 101) / 100,
          layout.size.height - 16 - (salt ~/ 101) % 11,
        ),
      );
    }
    final eligible = points.entries
        .where((entry) => (entry.value - from).distance >= 36)
        .map((entry) => entry.key)
        .toList();
    final picked = run.chooseResidentLeisureDestination(
      resident.id,
      keyForOuting,
      eligible,
      favoriteId: eligible.contains('favorite') ? 'favorite' : null,
    );
    return points[picked] ?? from;
  }
}

class _Journey {
  const _Journey({
    required this.key,
    this.lesson,
    required this.route,
    required this.start,
    required this.arrival,
    required this.leisure,
    required this.pose,
    this.cargo,
    this.cargoAfter,
    this.propSite,
    this.prop,
    required this.sleeping,
  });

  final String key;
  final String? lesson;
  final ColonyPath route;
  final int start, arrival;
  final bool leisure, sleeping;
  final CreaturePose pose;
  final String? cargo, propSite, prop;
  final int? cargoAfter;

  Offset at(int now, bool still) => route.position(
    still ? 1 : ((now - start) / math.max(1, arrival - start)).clamp(0, 1),
  );

  Map<String, Object?> toJson() => {
    'key': key,
    'lesson': lesson,
    'pathId': route.id,
    'lane': route.lane,
    'points': [
      for (final point in route.points) [point.dx, point.dy],
    ],
    'start': start,
    'arrival': arrival,
    'leisure': leisure,
    'pose': pose.name,
    'cargo': cargo,
    'cargoAfter': cargoAfter,
    'propSite': propSite,
    'prop': prop,
    'sleeping': sleeping,
  };

  static Offset? readPoint(Object? value) {
    if (value is! List ||
        value.length != 2 ||
        value[0] is! num ||
        value[1] is! num)
      return null;
    final point = Offset(
      (value[0] as num).toDouble(),
      (value[1] as num).toDouble(),
    );
    return point.isFinite ? point : null;
  }

  static _Journey? restore(Map<String, Object?> state) {
    final key = state['key'];
    final start = state['start'], end = state['arrival'];
    final positions = state['points'];
    if (key is! String ||
        start is! int ||
        end is! int ||
        end < start ||
        positions is! List ||
        positions.length < 2 ||
        positions.length > 64) {
      return null;
    }
    final points = positions.map(readPoint).whereType<Offset>().toList();
    if (points.length != positions.length) return null;
    String? named(String field) => switch (state[field]) {
      final String value => value,
      _ => null,
    };
    return _Journey(
      key: key,
      lesson: named('lesson'),
      route: ColonyPath(
        named('pathId') ?? 'recovered',
        named('lane') ?? 'other',
        points,
      ),
      start: start,
      arrival: end,
      leisure: state['leisure'] == true,
      pose: CreaturePose.values.asNameMap()[named('pose')] ?? CreaturePose.idle,
      cargo: named('cargo'),
      cargoAfter: switch (state['cargoAfter']) {
        final int time => time,
        _ => null,
      },
      propSite: named('propSite'),
      prop: named('prop'),
      sleeping: state['sleeping'] == true,
    );
  }
}

class _WorldPainting extends StatelessWidget {
  const _WorldPainting({super.key, required this.world, required this.paint});
  final _ColonyWorldState world;
  final Listenable paint;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: paint,
    builder: (context, _) {
      final layout = world._layout;
      if (layout == null) return const SizedBox.expand();
      final now = world._visualNow;
      final still = world.widget.reducedMotion;
      final dark = Theme.of(context).brightness == Brightness.dark;
      final cast = [
        for (final resident in world._foreground())
          if (world._journeys[resident.id] case final journey?)
            (resident: resident, journey: journey, at: journey.at(now, still))
          else if (world._feet[resident.id] case final at?)
            (resident: resident, journey: null, at: at),
      ]..sort((a, b) => a.at.dy.compareTo(b.at.dy));
      final spriteSize = layout.size.width < 350 ? 26.0 : 32.0;
      final hiddenByRoof = {
        for (final actor in cast)
          if (layout.sites.any((site) => site.cover.contains(actor.at)))
            actor.resident.id,
      };
      final sites = layout.sites.toList()
        ..sort((a, b) => a.pivot.dy.compareTo(b.pivot.dy));
      final social = world.run.socialMoments;
      final actors = <String, Offset>{
        for (final actor in cast) actor.resident.id: actor.at,
      };
      final activeProps = <String, _Journey>{
        for (final actor in cast)
          if (actor.journey case final journey?
              when journey.propSite != null &&
                  (still || now >= journey.arrival))
            journey.propSite!: journey,
      };
      Widget sprite(Creature actor, _Journey? journey, Offset at) {
        if (journey?.sleeping == true &&
            (still || now >= journey!.arrival) &&
            layout.site(journey!.propSite)?.art.door != null) {
          return const Positioned(left: 0, top: 0, child: SizedBox.shrink());
        }
        final tangent = journey == null
            ? Offset.zero
            : journey.at(now + 50, still) - at;
        final pose = journey?.pose ?? CreaturePose.idle;
        final walking = !still && journey != null && now < journey.arrival;
        final motionPose = switch (pose) {
          CreaturePose.work ||
          CreaturePose.cheer ||
          CreaturePose.tussle ||
          CreaturePose.recoil ||
          CreaturePose.puzzled when walking => CreaturePose.walk,
          CreaturePose.returnHome when !walking => CreaturePose.sleep,
          _ => pose,
        };
        final cargo = journey == null || (journey.cargoAfter ?? 0) > now
            ? null
            : journey.cargo;
        return Positioned(
          key: ValueKey('world-resident-${actor.id}'),
          left: at.dx - spriteSize / 2,
          top: at.dy - spriteSize * .78,
          child: Transform.flip(
            flipX: tangent.dx < -1,
            child: CreatureSprite(
              creature: actor,
              size: spriteSize,
              pose: motionPose,
              cargo: cargo,
              reducedMotion: still,
            ),
          ),
        );
      }

      return Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(painter: _WorldGround(layout, world.run, dark)),
          ),
          for (final actor in cast)
            if (hiddenByRoof.contains(actor.resident.id))
              sprite(actor.resident, actor.journey, actor.at),
          if (world._atlas case final ColonyAtlas atlas)
            Positioned.fill(
              child: CustomPaint(
                painter: _WorldBuildings(
                  atlas,
                  sites,
                  world.run,
                  activeProps,
                  now,
                  MediaQuery.devicePixelRatioOf(context),
                  still,
                ),
              ),
            ),
          for (final actor in cast)
            if (!hiddenByRoof.contains(actor.resident.id))
              sprite(actor.resident, actor.journey, actor.at),
          for (final moment in social)
            if (moment.kind.name == 'ballToss' &&
                actors.containsKey(moment.firstId) &&
                actors.containsKey(moment.secondId))
              Positioned.fill(
                child: CustomPaint(
                  painter: _SocialBall(
                    actors[moment.firstId]!,
                    actors[moment.secondId]!,
                    (now -
                        world._now +
                        world.run.socialActiveMs -
                        moment.startedActiveMs),
                    moment.dueActiveMs - moment.startedActiveMs,
                    moment.ballMissed,
                    still,
                  ),
                ),
              ),
        ],
      );
    },
  );
}

CreaturePose _socialPose(String kind) => switch (kind) {
  'handoff' || 'returnGlyph' => CreaturePose.carry,
  'argument' => CreaturePose.recoil,
  'tussle' => CreaturePose.tussle,
  'standOff' || 'avoidance' => CreaturePose.puzzled,
  'walkTogether' => CreaturePose.walk,
  'chase' => CreaturePose.run,
  'ballToss' || 'hug' || 'greeting' => CreaturePose.cheer,
  _ => CreaturePose.idle,
};

class _WorldGround extends CustomPainter {
  const _WorldGround(this.layout, this.run, this.dark);
  final ColonyWorldLayout layout;
  final Campaign run;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final groundPaint = Paint()
      ..color = dark
          ? Hum.pear.withValues(alpha: .14)
          : Hum.pearEdge.withValues(alpha: .21)
      ..isAntiAlias = false;
    for (final site in layout.sites) {
      final stand = site.stand('build');
      final trail = Path()
        ..moveTo(stand.dx, stand.dy)
        ..relativeLineTo(0, 7)
        ..relativeLineTo(site.pivot.dx > size.width / 2 ? 20 : -20, 6);
      canvas.drawPath(
        trail,
        groundPaint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4,
      );
      groundPaint.style = PaintingStyle.fill;
      for (var i = 0; i < 3; i++) {
        final x = stand.dx + (colonyHash(run.seed, '${site.id}:x:$i') % 19 - 9);
        final y = stand.dy + 4 + (colonyHash(run.seed, '${site.id}:y:$i') % 11);
        canvas.drawRect(Rect.fromLTWH(x, y, 2, 2), groundPaint);
      }
    }
    if (run.villageNeedsActive) {
      final spring = Offset(30, size.height - 16);
      canvas.drawOval(
        Rect.fromCenter(center: spring, width: 25, height: 10),
        groundPaint..color = dark ? Hum.cyan.withValues(alpha: .37) : Hum.cyan,
      );
      canvas.drawLine(
        spring - const Offset(4, 1),
        spring + const Offset(5, 1),
        groundPaint..color = Hum.focus,
      );
    }
  }

  @override
  bool shouldRepaint(_WorldGround oldDelegate) =>
      oldDelegate.dark != dark ||
      oldDelegate.layout != layout ||
      oldDelegate.run != run;
}

class _WorldBuildings extends CustomPainter {
  const _WorldBuildings(
    this.atlas,
    this.sites,
    this.run,
    this.props,
    this.now,
    this.dpr,
    this.still,
  );

  final ColonyAtlas atlas;
  final List<ColonySite> sites;
  final Campaign run;
  final Map<String, _Journey> props;
  final int now;
  final double dpr;
  final bool still;

  Offset _snap(Offset point) =>
      Offset((point.dx * dpr).round() / dpr, (point.dy * dpr).round() / dpr);

  void _draw(
    Canvas canvas,
    ColonySite site,
    ColonyBuilding art,
    BuildingStage stage,
  ) {
    final source = art.frames[stage];
    if (source == null) return;
    final start = _snap(site.pivot - art.foot * site.scale);
    canvas.drawImageRect(
      art.image,
      source,
      Rect.fromLTWH(
        start.dx,
        start.dy,
        source.width * site.scale,
        source.height * site.scale,
      ),
      Paint()..filterQuality = FilterQuality.none,
    );
  }

  void _prop(
    Canvas canvas,
    ColonySite site,
    String propId,
    String clip,
    int elapsed,
  ) {
    final prop = atlas.props[propId];
    final frame = prop?.source(clip, elapsed, still);
    if (prop == null || frame == null) return;
    final anchor = prop.attachment == null
        ? site.pivot
        : site.point(site.art.attachments[prop.attachment] ?? site.art.access);
    final at = _snap(anchor - prop.origin * site.scale);
    canvas.drawImageRect(
      prop.image,
      frame,
      Rect.fromLTWH(
        at.dx,
        at.dy,
        frame.width * site.scale,
        frame.height * site.scale,
      ),
      Paint()..filterQuality = FilterQuality.none,
    );
  }

  void _peg(
    Canvas canvas,
    ColonySite site,
    BuildingStage stage,
    ProjectProgress progress,
  ) {
    if (stage == BuildingStage.complete) return;
    final fill = Paint()
      ..isAntiAlias = false
      ..color = Hum.pearEdge;
    for (final entry in site.art.sockets.entries) {
      final role = MaterialRole.values.byName(entry.key);
      for (final point in entry.value.take(progress.installed[role] ?? 0)) {
        final pixel = _snap(site.point(point));
        canvas.drawRect(
          Rect.fromLTWH(pixel.dx, pixel.dy, site.scale * 2, site.scale * 2),
          fill,
        );
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final site in sites) {
      final work = run.constructionFor(site.id);
      final isActiveProject = run.projects.any(
        (project) => project.id == site.id,
      );
      final progress = isActiveProject ? run.projectProgress(site.id) : null;
      final prop = props[site.id];
      if (site.id == 'water-tower' &&
          work == null &&
          run.waterTowerStage != WaterTowerStage.complete) {
        if (prop?.prop == 'surveying') {
          _prop(
            canvas,
            site,
            'survey-pegs',
            'surveying',
            math.max(0, now - prop!.arrival),
          );
        } else if (run.waterTowerStage != WaterTowerStage.surveying) {
          _prop(canvas, site, 'survey-pegs', 'marked', 0);
        }
        continue;
      }
      final finished =
          progress?.complete == true ||
          run.buildings.contains(site.id) ||
          site.id == 'village-center' ||
          site.id == 'lodge' && work == null;
      final stage = finished
          ? BuildingStage.complete
          : (work?.installedCount ?? 0) == 0
          ? BuildingStage.foundation
          : BuildingStage.frame;
      _draw(canvas, site, atlas.artFor(site.art, stage), stage);
      if (progress != null) _peg(canvas, site, stage, progress);
      if (stage != BuildingStage.complete) continue;
      if (prop?.prop case final String clip) {
        final id = switch (clip) {
          'cutting' => 'lodge-saw',
          'pouring' => 'tower-draw',
          'occupied' => '${site.art.id}-sleep',
          _ => '',
        };
        _prop(canvas, site, id, clip, math.max(0, now - prop!.arrival));
      } else if (site.id == 'storehouse') {
        final loading = run.jobs.any(
          (job) =>
              job.kind == TaskKind.building &&
              !job.request.startsWith('construction:'),
        );
        _prop(
          canvas,
          site,
          'storehouse-hoist',
          loading ? 'loading' : 'parked',
          now % 730,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_WorldBuildings oldDelegate) => true;
}

class _SocialBall extends CustomPainter {
  const _SocialBall(
    this.from,
    this.to,
    this.time,
    this.length,
    this.miss,
    this.still,
  );
  final Offset from, to;
  final int time, length;
  final bool miss, still;

  @override
  void paint(Canvas canvas, Size size) {
    final ratio = (time / math.max(1, length)).clamp(0.0, 1.0);
    if (ratio < .45 && !still) return;
    final p = still ? .5 : (ratio - .45).clamp(0.0, .55) / .55;
    final start = from - const Offset(0, 12);
    final end = to + (miss ? const Offset(11, 0) : const Offset(0, -12));
    final point =
        Offset.lerp(start, end, p)! - Offset(0, math.sin(p * math.pi) * 23);
    canvas.drawRect(
      Rect.fromCenter(center: point, width: 5, height: 5),
      Paint()
        ..color = Hum.pearEdge
        ..isAntiAlias = false,
    );
    canvas.drawRect(
      Rect.fromCenter(center: point - const Offset(1, 1), width: 3, height: 3),
      Paint()
        ..color = Hum.pear
        ..isAntiAlias = false,
    );
  }

  @override
  bool shouldRepaint(_SocialBall oldDelegate) => true;
}

/// Descriptions retain their text and position after an owned letter is picked.
class ColonyDescription extends StatelessWidget {
  const ColonyDescription({
    super.key,
    required this.campaign,
    required this.text,
  });
  final Campaign campaign;
  final String text;

  @override
  Widget build(BuildContext context) {
    final style =
        Theme.of(context).textTheme.bodyMedium ?? const TextStyle(fontSize: 14);
    final notices = campaign.residentNoticeGlyphs;
    final starter = {for (final glyph in starterGlyphs) glyph.index: glyph};
    final active = {
      for (final job in campaign.jobs)
        if (!job.request.startsWith('construction:'))
          for (final glyph in job.glyphs)
            if (glyph.index == null &&
                !notices.any((notice) => notice.id == glyph.id))
              glyph.id: glyph,
    };
    final isVillage = campaign.population.communalCapacity > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ColonyWorldAnchor(
          id: 'description',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: style),
              if (campaign.growthMilestone != GrowthMilestone.opening) ...[
                const SizedBox(height: 5),
                Text.rich(
                  TextSpan(
                    children: [
                      for (final (i, character)
                          in starterMaterialSentence.characters.indexed)
                        if (character.trim().isEmpty)
                          TextSpan(text: character)
                        else
                          _glyphSpan(
                            campaign,
                            starter[i] ??
                                MaterialGlyph(
                                  'inscription-$i',
                                  character,
                                  MaterialRole.support,
                                ),
                            style,
                            isVillage,
                            starter.containsKey(i),
                          ),
                    ],
                  ),
                  style: style,
                ),
              ],
              if (notices.isNotEmpty || active.isNotEmpty) ...[
                const SizedBox(height: 5),
                Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Housing notice   '),
                      for (final glyph in [...notices, ...active.values]) ...[
                        _glyphSpan(
                          campaign,
                          glyph,
                          style,
                          isVillage,
                          notices.any((notice) => notice.id == glyph.id),
                        ),
                        const TextSpan(text: '  '),
                      ],
                    ],
                  ),
                  style: style,
                ),
              ],
            ],
          ),
        ),
        if (isVillage)
          const ColonyWorldAnchor(
            id: ColonyWorldLayout.descriptionClearing,
            child: SizedBox(height: 76),
          ),
      ],
    );
  }

  static WidgetSpan _glyphSpan(
    Campaign run,
    MaterialGlyph glyph,
    TextStyle style,
    bool water,
    bool harvestable,
  ) => WidgetSpan(
    alignment: PlaceholderAlignment.baseline,
    baseline: TextBaseline.alphabetic,
    child: _NoticeGlyph(
      key: ValueKey(glyph.id),
      run: run,
      glyph: glyph,
      style: style,
      water: water,
      harvestable: harvestable,
    ),
  );
}

class _NoticeGlyph extends StatefulWidget {
  const _NoticeGlyph({
    super.key,
    required this.run,
    required this.glyph,
    required this.style,
    required this.water,
    required this.harvestable,
  });
  final Campaign run;
  final MaterialGlyph glyph;
  final TextStyle style;
  final bool water, harvestable;

  @override
  State<_NoticeGlyph> createState() => _NoticeGlyphState();
}

class _NoticeGlyphState extends State<_NoticeGlyph> {
  @override
  void initState() {
    super.initState();
    if (widget.harvestable) widget.run.observeHarvestableGlyph(widget.glyph.id);
  }

  @override
  void didUpdateWidget(covariant _NoticeGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.run != widget.run ||
        oldWidget.glyph.id != widget.glyph.id ||
        oldWidget.harvestable != widget.harvestable) {
      if (oldWidget.harvestable)
        oldWidget.run.leaveHarvestableGlyph(oldWidget.glyph.id);
      if (widget.harvestable)
        widget.run.observeHarvestableGlyph(widget.glyph.id);
    }
  }

  @override
  void dispose() {
    if (widget.harvestable) widget.run.leaveHarvestableGlyph(widget.glyph.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final world = _WorldAnchors.of(context);
    final claimed = widget.run.claimedGlyphs.contains(widget.glyph.id);
    Widget glyph(bool gray) => RainGlyph(
      run: widget.run,
      sourceId: widget.glyph.id,
      text: widget.glyph.glyph,
      style: widget.style.copyWith(
        color: gray ? Theme.of(context).colorScheme.onSurfaceVariant : null,
      ),
      dry: !widget.water || claimed,
    );
    return ColonyWorldAnchor(
      id: 'glyph:${widget.glyph.id}',
      child: claimed && world != null
          ? AnimatedBuilder(
              animation: world._paint,
              builder: (context, _) => glyph(
                world._visualNow >= (world._pickup[widget.glyph.id]?.at ?? 0),
              ),
            )
          : glyph(claimed),
    );
  }
}

/// Accessible equivalent of the ambient scene, including residents beyond the
/// visible cast and commands that should never be attached to moving sprites.
class ColonyRoster extends StatelessWidget {
  const ColonyRoster({
    super.key,
    required this.campaign,
    required this.onChanged,
    required this.onOpenJobs,
    this.onProfile,
    this.onOffer,
  });

  final Campaign campaign;
  final VoidCallback onChanged, onOpenJobs;
  final ValueChanged<Creature>? onProfile;
  final ValueChanged<DigitOffer>? onOffer;

  void _change(bool Function() command) {
    if (command()) onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final run = campaign;
    final job = run.jobs.where((job) => job.projectId != null).firstOrNull;
    final project = run.projects
        .where((project) => project.id == job?.projectId)
        .firstOrNull;
    final progress = project == null ? null : run.projectProgress(project.id);
    final offers = run.offers;
    final separation = run.socialMoments
        .where(
          (social) =>
              social.kind == SocialMomentKind.argument ||
              social.kind == SocialMomentKind.tussle,
        )
        .firstOrNull;
    final returnGlyph = run.socialMoments
        .where((social) => social.kind == SocialMomentKind.returnGlyph)
        .map((social) => social.glyphId)
        .whereType<String>()
        .firstOrNull;
    final stage = run.waterTowerStage;

    final installed =
        progress?.installed.values.fold(0, (total, n) => total + n) ?? 0;
    final total =
        progress?.requirements.values.fold(0, (count, n) => count + n) ?? 0;
    final residents =
        '${run.creatures.length} ${run.creatures.length == 1 ? 'resident' : 'residents'}';
    final status = progress == null
        ? residents
        : '${progress.name} · $installed of $total pieces fitted';

    return ColonyWorldAnchor(
      id: 'colony-tools',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            status,
            key: const ValueKey('settlement-progress'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (run.villageNeedsActive)
            Text(
              'Cistern ${run.weather.stored}/${run.weather.capacityLimit} · Food ${run.foodRations}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (stage == WaterTowerStage.surveying)
            const Text('A resident is surveying a water tower site.'),
          if (stage == WaterTowerStage.proposed ||
              stage == WaterTowerStage.deferred)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              children: [
                const Text('Build a water tower here?'),
                TextButton(
                  onPressed: () => _change(run.acceptWaterTower),
                  child: const Text('Build tower'),
                ),
                if (stage == WaterTowerStage.proposed)
                  TextButton(
                    onPressed: () => _change(run.deferWaterTower),
                    child: const Text('Later'),
                  ),
              ],
            ),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                onPressed: onOpenJobs,
                icon: const Icon(Icons.cottage_outlined),
                label: const Text('Colony jobs'),
              ),
              for (final offer in offers)
                TextButton(
                  onPressed: onOffer == null ? null : () => onOffer!(offer),
                  child: Text('Take ${offer.digit}'),
                ),
              if (run.stashedDigit != null)
                TextButton(
                  onPressed: () => _change(run.recallStash),
                  child: const Text('Bring back'),
                ),
              if (separation != null)
                TextButton(
                  onPressed: () => _change(
                    () =>
                        run.workApart(separation.firstId, separation.secondId),
                  ),
                  child: const Text('Work apart'),
                ),
              for (final bond in run.bonds.where((bond) => bond.separated))
                TextButton(
                  onPressed: () => _change(
                    () => run.allowMeetings(bond.firstId, bond.secondId),
                  ),
                  child: Text(
                    'Allow meetings · ${_pairLabel(bond.firstId, bond.secondId)}',
                  ),
                ),
              if (returnGlyph != null)
                TextButton(
                  onPressed: () =>
                      _change(() => run.returnSocialGlyph(returnGlyph)),
                  child: const Text('Return letter'),
                ),
            ],
          ),
          if (run.projects.any((project) => project.id == 'house') &&
              !run.buildings.contains('house'))
            TextButton(
              onPressed: () => _change(
                () => run.setResidentHousingPaused(!run.residentHousingPaused),
              ),
              child: Text(
                run.residentHousingPaused
                    ? 'Resume automatic housing'
                    : 'Pause automatic housing',
              ),
            ),
          if (run.creatures.isNotEmpty)
            ExpansionTile(
              key: const PageStorageKey('colony-residents-panel'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: const Text('Residents'),
              children: [
                for (final resident in run.creatures)
                  _ResidentRosterItem(run, resident, onChanged, onProfile),
              ],
            ),
        ],
      ),
    );
  }

  String _pairLabel(String first, String second) {
    final names = {
      for (final resident in campaign.creatures) resident.id: resident.name,
    };
    return '${names[first] ?? 'Resident'} and ${names[second] ?? 'neighbor'}';
  }
}

class _ResidentRosterItem extends StatelessWidget {
  const _ResidentRosterItem(
    this.run,
    this.resident,
    this.onChanged,
    this.onProfile,
  );
  final Campaign run;
  final Creature resident;
  final VoidCallback onChanged;
  final ValueChanged<Creature>? onProfile;

  @override
  Widget build(BuildContext context) {
    final policy = run.residentPolicyView(resident.id);
    final needs = run.residentNeeds[resident.id];
    final trip = run.careTrips[resident.id];
    final work = run.jobs
        .where((job) => job.workerId == resident.id)
        .firstOrNull;
    final social = run.socialMoments
        .where((moment) => moment.involves(resident.id))
        .firstOrNull;
    final activity = switch (work?.kind) {
      TaskKind.digit => 'Fetching ${work!.digit}',
      TaskKind.torch => 'Carrying a torch',
      TaskKind.building => switch (work!.request) {
        'construction:installing' => 'Fitting timber',
        'construction:cutting' => 'Cutting a letter',
        _ => 'Gathering a letter',
      },
      null => switch (trip?.kind) {
        CareKind.drink => 'Drinking',
        CareKind.eat => 'Eating',
        CareKind.sleep => 'Sleeping',
        CareKind.survey => 'Surveying a tower site',
        null => switch (social?.kind.name) {
          'walkTogether' => 'Walking with a neighbor',
          'chase' => 'Chasing a friend',
          'hug' => 'Greeting with a hug',
          'ballToss' => 'Playing catch',
          'tussle' || 'argument' => 'Arguing with a neighbor',
          'avoidance' => 'Giving a neighbor room',
          'returnGlyph' => 'Returning a letter',
          _ => policy?.doing ?? 'Exploring',
        },
      },
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(resident.name),
      subtitle: Text(
        [
          'Doing · $activity',
          if (work == null && trip == null && policy != null)
            'Why now · ${policy.why}',
          if (policy?.habit case final String habit) 'Habit · $habit',
          if (needs != null)
            'Hydration ${needs.hydration} · Food ${needs.satiety} · Energy ${needs.energy}',
        ].join('\n'),
      ),
      onTap: onProfile == null ? null : () => onProfile!(resident),
      trailing: needs == null || trip != null
          ? null
          : TextButton(
              onPressed: () {
                if (run.careNow(resident.id)) onChanged();
              },
              child: const Text('Care now'),
            ),
    );
  }
}
