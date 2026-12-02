import 'dart:math' as math;

import 'package:flutter/rendering.dart';

import 'colony_atlas.dart';

const colonySiteOrder = [
  'village-center',
  'lodge',
  'nest',
  'house',
  'storehouse',
  'workshop',
  'water-tower',
  'practice-site',
  'meeting-hall',
  'memorial',
  'cosmetic-night-market',
  'cosmetic-kiln',
  'cosmetic-canal',
  'cosmetic-hilltop',
];

int colonyHash(int seed, String key) {
  var hash = seed & 0x7fffffff;
  for (final character in key.codeUnits) {
    hash = ((hash * 16777619) ^ character) & 0x7fffffff;
  }
  return hash;
}

class ColonySite {
  const ColonySite(this.id, this.art, this.pivot, this.scale);
  final String id;
  final ColonyBuilding art;
  final Offset pivot;
  final double scale;

  Offset point(Offset local) => pivot + (local - art.foot) * scale;
  Offset stand(String job) => point(art.jobs[job] ?? art.access);
  Rect get footprint => Rect.fromPoints(
    point(art.footprint.topLeft),
    point(art.footprint.bottomRight),
  );
  Rect get cover =>
      Rect.fromPoints(point(art.cover.topLeft), point(art.cover.bottomRight));
}

class ColonyPath {
  ColonyPath(this.id, this.lane, this.points);
  final String id, lane;
  final List<Offset> points;

  late final double length = [
    for (var i = 1; i < points.length; i++)
      (points[i] - points[i - 1]).distance,
  ].fold(0.0, (a, b) => a + b);

  Offset position(double fraction) {
    var remaining = length * fraction.clamp(0, 1);
    for (var i = 1; i < points.length; i++) {
      final segment = (points[i] - points[i - 1]).distance;
      if (segment > 0 && remaining <= segment) {
        return Offset.lerp(points[i - 1], points[i], remaining / segment)!;
      }
      remaining -= segment;
    }
    return points.last;
  }
}

class ColonyWorldLayout {
  ColonyWorldLayout({
    required this.size,
    required this.rects,
    required this.sites,
    required this.scale,
  });
  final Size size;
  final Map<String, Rect> rects;
  final List<ColonySite> sites;
  final double scale;

  static double scaleFor(double dpr) => math.max(1, (1.35 * dpr).round()) / dpr;
  static double aisleFor(double width) => width >= 620 ? 74 : 16;
  static const descriptionClearing = 'description-clearing';

  static int _columns(double width, double scale) =>
      math.max(1, ((width - 38) / (64 * scale)).floor());

  static double tailHeight(double width, double scale, List<String> ids) {
    var last = ids.fold(
      -1,
      (a, id) => math.max(a, colonySiteOrder.indexOf(id)),
    );
    if (last < 0) return 28;
    // The canonical row budget does not change when an earlier plot is occupied.
    return math.max(1, ((last + 1) / _columns(width, scale)).ceil()) *
            (66 * scale) +
        32;
  }

  factory ColonyWorldLayout.place({
    required Size size,
    required Map<String, Rect> rects,
    required List<String> siteIds,
    required ColonyAtlas? atlas,
    required int seed,
    required double scale,
  }) {
    final columns = _columns(size.width, scale);
    final sites = <ColonySite>[];
    final content = rects['content'];
    final board = rects['board'];
    final clearing = rects[descriptionClearing];
    if (atlas == null || content == null) {
      return ColonyWorldLayout(
        size: size,
        rects: rects,
        sites: sites,
        scale: scale,
      );
    }

    const bandIds = ['village-center', 'lodge', 'nest'];
    for (final id in siteIds) {
      final variation = colonyHash(seed, id);
      final art = atlas.building(id, variation);
      final slot = colonySiteOrder.indexOf(id);
      if (art == null || slot < 0) continue;
      final front =
          (slot % columns +
              colonyHash(seed, 'row:${slot ~/ columns}') % columns) %
          columns;
      final side = colonyHash(seed, 'edge:$id') % 2;
      final leftSpace = board?.left ?? 0;
      final rightSpace = board == null ? 0 : size.width - board.right;
      final isSide =
          slot < 6 &&
          board != null &&
          (60 + slot * 64) * scale < board.height &&
          (side == 0 ? leftSpace : rightSpace) >= 57 * scale;
      final bandIndex = bandIds.indexOf(id);
      Offset pivot;
      if (isSide) {
        pivot = Offset(
          side == 0 ? board.left - 30 * scale : board.right + 30 * scale,
          board.top + (53 + slot * 64) * scale,
        );
      } else if (bandIndex >= 0 &&
          clearing != null &&
          clearing.height >= 52 * scale &&
          clearing.width >= 158 * scale) {
        final bandColumn =
            (bandIndex + colonyHash(seed, 'notice-plots') % bandIds.length) %
            bandIds.length;
        pivot = Offset(
          clearing.left + clearing.width * (.18 + bandColumn * .32),
          clearing.bottom - 12 * scale,
        );
      } else {
        pivot = Offset(
          size.width * (front + 0.5) / columns,
          content.bottom + (46 + slot ~/ columns * 66) * scale,
        );
      }
      final jitter = (colonyHash(seed, 'walk:$id') % 7 - 3) * scale;
      sites.add(ColonySite(id, art, pivot + Offset(jitter, 0), scale));
    }
    return ColonyWorldLayout(
      size: size,
      rects: rects,
      sites: sites,
      scale: scale,
    );
  }

  ColonySite? site(String? id) =>
      sites.where((site) => site.id == id).firstOrNull;

  Offset safe(Offset point) => Offset(
    point.dx.clamp(6, math.max(6, size.width - 6)),
    point.dy.clamp(6, math.max(6, size.height - 6)),
  );

  Iterable<Rect> get _obstacles => [
    for (final id in ['board', 'pad', 'description', 'colony-tools'])
      if (rects[id] case final Rect rect) rect.inflate(4),
    for (final site in sites) site.footprint.deflate(1),
  ];

  Offset near(Offset target) {
    var point = safe(target);
    for (final wall in _obstacles) {
      if (!wall.contains(point)) continue;
      final sides =
          [
              Offset(wall.left - 2, point.dy),
              Offset(wall.right + 2, point.dy),
              Offset(point.dx, wall.top - 2),
              Offset(point.dx, wall.bottom + 2),
            ].map(safe).where((candidate) => !wall.contains(candidate)).toList()
            ..sort(
              (a, b) => (a - point).distance.compareTo((b - point).distance),
            );
      if (sides.isNotEmpty) point = sides.first;
    }
    return point;
  }

  Offset perch(Rect rect, double fraction, bool right) => near(
    Offset(
      right ? rect.right + 8 : rect.left - 8,
      rect.top + rect.height * fraction,
    ),
  );

  List<ColonyPath> routes(Offset start, Offset target) {
    final walls = _obstacles.toList();
    final from = near(start), to = near(target);
    if ((from - to).distance < 1)
      return [
        ColonyPath('direct', 'other', [from, to]),
      ];
    final nodes = <Offset>[
      from,
      to,
      for (final wall in walls)
        for (final point in [
          wall.topLeft - const Offset(2, 2),
          wall.topRight + const Offset(2, -2),
          wall.bottomLeft + const Offset(-2, 2),
          wall.bottomRight + const Offset(2, 2),
        ])
          if (point == safe(point) &&
              !walls.any((obstacle) => obstacle.contains(point)))
            point,
    ];
    final direct = _shortest(nodes, walls);
    if (direct == null) return [];
    final options = [ColonyPath('shortest', 'other', direct)];
    for (final (name, x) in [('upper', 8.0), ('outer', size.width - 8)]) {
      final turn = safe(Offset(x, (from.dy + to.dy) / 2));
      if (walls.any((wall) => wall.contains(turn))) continue;
      final a = _shortest([from, turn, ...nodes.skip(2)], walls);
      final b = _shortest([turn, to, ...nodes.skip(2)], walls);
      if (a == null || b == null) continue;
      final alternate = ColonyPath(name, name, [...a, ...b.skip(1)]);
      if (alternate.length >= directLength(direct) * 1.12 &&
          alternate.length <= directLength(direct) * 2.2 &&
          !options.any(
            (other) =>
                (other.position(.5) - alternate.position(.5)).distance < 14,
          )) {
        options.add(alternate);
      }
    }
    return options;
  }

  static double directLength(List<Offset> points) =>
      ColonyPath('', '', points).length;

  static List<Offset>? _shortest(List<Offset> nodes, List<Rect> walls) {
    final length = nodes.length;
    final cost = List.filled(length, double.infinity)..[0] = 0;
    final seen = List.filled(length, false);
    final prev = List.filled(length, -1);
    while (true) {
      int next = -1;
      for (var i = 0; i < length; i++) {
        if (!seen[i] && (next < 0 || cost[i] < cost[next])) next = i;
      }
      if (next < 0 || !cost[next].isFinite) return null;
      if (next == 1) break;
      seen[next] = true;
      for (var i = 0; i < length; i++) {
        if (seen[i] || !_open(nodes[next], nodes[i], walls)) continue;
        final candidate = cost[next] + (nodes[next] - nodes[i]).distance;
        if (candidate < cost[i]) {
          cost[i] = candidate;
          prev[i] = next;
        }
      }
    }
    final reversed = [nodes[1]];
    for (var i = prev[1]; i >= 0; i = prev[i]) reversed.add(nodes[i]);
    return reversed.reversed.toList();
  }

  static bool _open(Offset a, Offset b, List<Rect> walls) {
    for (final wall in walls) {
      // Liang–Barsky segment/rectangle intersection.
      var lo = 0.0, hi = 1.0;
      final dx = b.dx - a.dx, dy = b.dy - a.dy;
      final comparisons = [
        (-dx, a.dx - wall.left),
        (dx, wall.right - a.dx),
        (-dy, a.dy - wall.top),
        (dy, wall.bottom - a.dy),
      ];
      for (final (p, q) in comparisons) {
        if (p == 0) {
          if (q < 0) {
            lo = 2;
            break;
          }
          continue;
        }
        if (p < 0) {
          lo = math.max(lo, q / p);
        } else {
          hi = math.min(hi, q / p);
        }
      }
      if (lo <= hi) return false;
    }
    return true;
  }
}
