import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'board_view.dart';
import 'campaign.dart';
import 'creature_view.dart';
import 'creatures.dart';
import 'hum.dart';

/// Mark the next seam in scene coordinates without blocking other positions.
class ShatterSeamTarget extends StatelessWidget {
  const ShatterSeamTarget({
    super.key,
    required this.seam,
    required this.onPressed,
  });

  final int seam;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Stack(
      children: [
        Positioned(
          left: ((11 - seam) % 3 + .5) * constraints.maxWidth / 3 - 24,
          top: ((11 - seam) ~/ 3 + .5) * constraints.maxHeight / 4 - 24,
          width: 48,
          height: 48,
          child: IconButton(
            tooltip: 'Strike seam ${seam + 1}',
            icon: const Icon(Icons.gesture_outlined),
            onPressed: onPressed,
            style: IconButton.styleFrom(
              foregroundColor: Hum.ink,
              backgroundColor: Hum.pear,
            ),
          ),
        ),
      ],
    ),
  );
}

/// The selected worker approaches one seam. Only the contact commits a strike.
class ShatterStrike extends StatelessWidget {
  const ShatterStrike({
    super.key,
    required this.worker,
    required this.seam,
    required this.reducedMotion,
    required this.onContact,
  });

  final Creature worker;
  final int seam;
  final bool reducedMotion;
  final VoidCallback onContact;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final target = Offset(
          ((11 - seam) % 3 + .5) * width / 3,
          ((11 - seam) ~/ 3 + .5) * height / 4,
        );
        const sprite = 50.0;
        return TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: Duration(milliseconds: reducedMotion ? 60 : 390),
          onEnd: onContact,
          builder: (context, t, _) {
            final approach = reducedMotion ? 1.0 : Curves.easeOut.transform(t);
            final feet = Offset.lerp(
              Offset(seam.isEven ? 28 : width - 28, height - 8),
              target,
              approach,
            )!;
            final reach = t > .82 ? 8.0 * (t - .82) / .18 : 0.0;
            return Stack(
              children: [
                if (t > .82)
                  Positioned(
                    left: target.dx - 12,
                    top: target.dy - 12,
                    child: Icon(
                      Icons.flash_on,
                      size: 24,
                      color: Hum.pearEdge.withValues(alpha: t),
                    ),
                  ),
                Positioned(
                  left: (feet.dx - sprite * .5 + reach).clamp(
                    0,
                    width - sprite,
                  ),
                  top: (feet.dy - sprite * .8).clamp(0, height - sprite),
                  child: CreatureSprite(
                    creature: worker,
                    pose: t > .82 ? CreaturePose.work : CreaturePose.walk,
                    size: sprite,
                    reducedMotion: reducedMotion,
                  ),
                ),
              ],
            );
          },
        );
      },
    ),
  );
}

/// Physical presentation of the loose IDs owned by the campaign ledger.
class ShatterSpill extends StatefulWidget {
  const ShatterSpill({
    super.key,
    required this.pieces,
    required this.gravity,
    required this.sourceCell,
    required this.animateRelease,
    required this.reducedMotion,
    required this.onSelect,
    required this.onHold,
    required this.onDragPosition,
    this.selectedId,
  });

  static const height = 104.0;

  final List<ShatterFragment> pieces;
  final GravityDirection gravity;
  final int? Function(String) sourceCell;
  final bool animateRelease;
  final bool reducedMotion;
  final ValueChanged<ShatterFragment> onSelect;
  final ValueChanged<String?> onHold;
  final ValueChanged<Offset> onDragPosition;
  final String? selectedId;

  @override
  State<ShatterSpill> createState() => _ShatterSpillState();
}

class _LooseBody {
  _LooseBody(this.position, this.velocity, {required this.inFlight});
  Offset position;
  Offset velocity;
  bool inFlight;
  double age = 0;
}

class _ShatterSpillState extends State<ShatterSpill>
    with SingleTickerProviderStateMixin {
  static const _diameter = 34.0;
  late final Ticker _ticker = createTicker(_tick);
  final _bodies = <String, _LooseBody>{};
  Size? _size;
  Duration? _last;
  String? _held;

  @override
  void didUpdateWidget(covariant ShatterSpill oldWidget) {
    super.didUpdateWidget(oldWidget);
    final size = _size;
    if (size == null || size.isEmpty) return;
    _syncPieces(size, animate: widget.animateRelease);
    final gravityChanged = oldWidget.gravity != widget.gravity;
    final motionDisabled = !oldWidget.reducedMotion && widget.reducedMotion;
    if (gravityChanged || motionDisabled) {
      for (final body in _bodies.values) {
        if (body.inFlight && !widget.reducedMotion) continue;
        body
          ..inFlight = !widget.reducedMotion
          ..age = 0
          ..velocity = Offset.zero;
      }
    }
    _startIfNeeded();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  Offset _gravity(GravityDirection direction) => switch (direction) {
    GravityDirection.up => const Offset(0, -1),
    GravityDirection.right => const Offset(1, 0),
    GravityDirection.down => const Offset(0, 1),
    GravityDirection.left => const Offset(-1, 0),
  };

  Offset _rest(ShatterFragment fragment, Size size) {
    final x = math.max(_diameter, size.width - _diameter);
    final y = size.height - ShatterSpill.height;
    final lane = (fragment.digit - 1) / 8;
    final row = (fragment.digit - 1) % 2;
    return switch (widget.gravity) {
      GravityDirection.down => Offset(lane * x, size.height - _diameter),
      GravityDirection.up => Offset(lane * x, y + 26),
      GravityDirection.left => Offset(
        ((fragment.digit - 1) ~/ 2) * _diameter * .88,
        y + 25 + row * _diameter,
      ),
      GravityDirection.right => Offset(
        x - ((fragment.digit - 1) ~/ 2) * _diameter * .88,
        y + 25 + row * _diameter,
      ),
    };
  }

  void _syncPieces(Size size, {required bool animate}) {
    final ids = widget.pieces.map((piece) => piece.tileId).toSet();
    _bodies.removeWhere((id, _) => !ids.contains(id));
    for (final piece in widget.pieces) {
      _bodies.putIfAbsent(piece.tileId, () {
        final cell = widget.sourceCell(piece.tileId);
        if (cell == null || !animate || widget.reducedMotion) {
          return _LooseBody(_rest(piece, size), Offset.zero, inFlight: false);
        }
        final board = size.height - ShatterSpill.height;
        return _LooseBody(
          Offset(
            size.width * (cell % 9 + .5) / 9 - _diameter / 2,
            board * (cell ~/ 9 + .5) / 9 - _diameter / 2,
          ),
          Offset((cell % 3 - 1) * 125, 235 + piece.digit * 9),
          inFlight: true,
        );
      });
    }
  }

  void _startIfNeeded() {
    if (!_ticker.isActive &&
        _bodies.entries.any(
          (entry) => entry.key != _held && entry.value.inFlight,
        )) {
      _last = null;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    final size = _size;
    if (size == null || !mounted) return;
    final previous = _last;
    _last = elapsed;
    if (previous == null) return;
    final dt = math.min(.05, (elapsed - previous).inMicroseconds / 1000000);
    var active = false;
    setState(() {
      for (final entry in _bodies.entries) {
        final body = entry.value;
        if (entry.key == _held || !body.inFlight) continue;
        for (var step = 0; step < 3; step++) {
          _stepBody(body, size, dt / 3);
        }
        body.age += dt;
        body.inFlight = body.age < .98;
        active |= body.inFlight;
      }
    });
    if (!active) _ticker.stop();
  }

  void _stepBody(_LooseBody body, Size size, double dt) {
    final bottom = size.height - _diameter;
    final spillTop = size.height - ShatterSpill.height + 24;
    final belowGrid = body.position.dy >= spillTop;
    final direction = _gravity(
      belowGrid ? widget.gravity : GravityDirection.down,
    );
    body.velocity += direction * 2200 * dt;
    final next = body.position + body.velocity * dt;
    final right = math.max(0.0, size.width - _diameter);
    final top = belowGrid ? spillTop : 0.0;
    final x = next.dx.clamp(0.0, right);
    final y = next.dy.clamp(top, bottom);
    body.position = Offset(x, y);
    body.velocity = Offset(
      x == next.dx ? body.velocity.dx : -body.velocity.dx * .44,
      y == next.dy ? body.velocity.dy : -body.velocity.dy * .48,
    );
  }

  void _hold(String? id) {
    if (!mounted) return;
    setState(() => _held = id);
    widget.onHold(id);
    _startIfNeeded();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      final wasInitialized = _size != null;
      if (_size != size) {
        _size = size;
        _bodies.clear();
        _syncPieces(size, animate: !wasInitialized && widget.animateRelease);
      }
      _startIfNeeded();
      final settled = <int, List<ShatterFragment>>{};
      final moving = <ShatterFragment>[];
      for (final piece in widget.pieces) {
        if ((_bodies[piece.tileId]?.inFlight ?? false) ||
            piece.tileId == _held) {
          moving.add(piece);
        } else {
          (settled[piece.digit] ??= []).add(piece);
        }
      }
      return Stack(
        children: [
          for (final group in settled.values) ...[
            _tile(
              group
                      .where((piece) => piece.tileId == widget.selectedId)
                      .firstOrNull ??
                  group.first,
              _rest(group.first, size),
              group.length,
            ),
          ],
          for (final piece in moving)
            _tile(piece, _bodies[piece.tileId]!.position, 1),
        ],
      );
    },
  );

  Widget _tile(ShatterFragment piece, Offset at, int count) => Positioned(
    key: ValueKey('loose-${piece.tileId}'),
    top: at.dy,
    left: at.dx,
    width: _diameter,
    height: _diameter,
    child: Semantics(
      button: true,
      label: 'Loose digit ${piece.digit}${count > 1 ? ', $count copies' : ''}',
      child: Draggable<BoardDrag>(
        data: BoardDrag.digit(piece.digit, fragmentId: piece.tileId),
        maxSimultaneousDrags: _held == null || _held == piece.tileId ? 1 : 0,
        onDragStarted: () => _hold(piece.tileId),
        onDragUpdate: (details) =>
            widget.onDragPosition(details.globalPosition),
        onDragEnd: (_) => _hold(null),
        childWhenDragging: const SizedBox.shrink(),
        feedback: _face(piece, 1, held: true),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onSelect(piece),
          child: _face(piece, count),
        ),
      ),
    ),
  );

  Widget _face(ShatterFragment piece, int count, {bool held = false}) =>
      SizedBox(
        width: _diameter,
        height: _diameter,
        child: BoardDigitFace(
          value: piece.digit,
          selected: held || piece.tileId == widget.selectedId,
          footer: count == 1 ? null : '×$count',
        ),
      );
}
