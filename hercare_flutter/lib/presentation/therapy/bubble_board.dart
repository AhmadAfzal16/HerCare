import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui';

enum BubbleColor {
  lavender('L'),
  mint('M'),
  coral('C'),
  honey('H');

  const BubbleColor(this.marker);
  final String marker;
}

typedef BubbleCell = (int row, int column);
typedef BubbleTrajectory = ({List<Offset> path, BubbleCell? landing});
typedef BubbleClear = ({
  Map<BubbleCell, BubbleColor> popped,
  Map<BubbleCell, BubbleColor> falling,
});

/// Staggered board in bubble-radius units so shots behave the same at any size.
class BubbleBoard {
  BubbleBoard([List<String> rows = opening]) {
    for (final (row, line) in rows.indexed) {
      for (var column = 0; column < line.length; column++) {
        final marker = line[column];
        if (marker == '.') continue;
        _bubbles[(row, column)] =
            BubbleColor.values.firstWhere((color) => color.marker == marker);
      }
    }
  }

  static const opening = [
    'LLMMCCCHH',
    'LLMMCCHH',
    'LLLMCCCHH',
    '.L.MC.H.',
    '..C.M....',
  ];
  static const width = 18.0;
  static const height = 19.5;
  static const radius = .94;
  static const maxAim = 1.18;
  static const rowCount = 9;
  static const _rowStep = 1.7320508075688772;
  static const launchPoint = Offset(width / 2, height - 1.55);

  final _bubbles = <BubbleCell, BubbleColor>{};
  late final Map<BubbleCell, BubbleColor> bubbles =
      UnmodifiableMapView(_bubbles);
  bool get atLimit => _bubbles.keys.any((cell) => cell.$1 == rowCount - 1);

  static int _columns(int row) => row.isEven ? 9 : 8;

  static Offset center(BubbleCell cell) =>
      Offset(1 + (cell.$1 % 2) + cell.$2 * 2.0, 1 + cell.$1 * _rowStep);

  static double aimAngle(Offset target) {
    final delta = target - launchPoint;
    return math
        .atan2(delta.dx, math.max(0.1, -delta.dy))
        .clamp(-maxAim, maxAim);
  }

  Iterable<BubbleCell> _neighbors(BubbleCell cell) sync* {
    final (row, column) = cell;
    final diagonal = row.isEven ? column - 1 : column + 1;
    for (final neighbor in [
      (row, column - 1),
      (row, column + 1),
      (row - 1, column),
      (row - 1, diagonal),
      (row + 1, column),
      (row + 1, diagonal),
    ]) {
      final (r, c) = neighbor;
      if (r >= 0 && r < rowCount && c >= 0 && c < _columns(r)) {
        yield neighbor;
      }
    }
  }

  BubbleCell? _nearestOpen(Iterable<BubbleCell> cells, Offset point) {
    BubbleCell? closest;
    var bestDistance = double.infinity;
    for (final cell in cells) {
      if (_bubbles.containsKey(cell)) continue;
      final distance = (center(cell) - point).distanceSquared;
      if (distance < bestDistance) {
        bestDistance = distance;
        closest = cell;
      }
    }
    return closest;
  }

  BubbleTrajectory trace(double angle) {
    angle = angle.clamp(-maxAim, maxAim);
    var origin = launchPoint;
    var direction = Offset(math.sin(angle), -math.cos(angle));
    final points = [origin];
    while (true) {
      final toCeiling = (1 - origin.dy) / direction.dy;
      final toWall = direction.dx == 0
          ? double.infinity
          : ((direction.dx > 0 ? width - 1 : 1) - origin.dx) / direction.dx;
      var travel = math.min(toCeiling, toWall);
      BubbleCell? hit;
      for (final cell in _bubbles.keys) {
        final delta = center(cell) - origin;
        final along = delta.dx * direction.dx + delta.dy * direction.dy;
        final acrossSquared = delta.distanceSquared - along * along;
        const diameter = 2 * radius;
        if (along < 0 || acrossSquared > diameter * diameter) continue;
        final contact = math.max(
            0.0, along - math.sqrt(diameter * diameter - acrossSquared));
        if (contact <= travel) {
          travel = contact;
          hit = cell;
        }
      }
      origin += direction * travel;
      points.add(origin);
      if (hit != null) {
        return (path: points, landing: _nearestOpen(_neighbors(hit), origin));
      }
      if (toCeiling <= toWall) {
        final ceiling = List.generate(_columns(0), (c) => (0, c));
        return (path: points, landing: _nearestOpen(ceiling, origin));
      }
      direction = Offset(-direction.dx, direction.dy);
    }
  }

  Set<BubbleCell> _connected(
      Iterable<BubbleCell> seeds, bool Function(BubbleCell) accepts) {
    final visited = seeds.toSet();
    final queue = Queue<BubbleCell>.of(visited);
    while (queue.isNotEmpty) {
      for (final neighbor in _neighbors(queue.removeFirst())) {
        if (accepts(neighbor) && visited.add(neighbor)) queue.add(neighbor);
      }
    }
    return visited;
  }

  BubbleClear land(BubbleCell? cell, BubbleColor color) {
    if (cell == null || _bubbles.containsKey(cell)) {
      return (popped: const {}, falling: const {});
    }
    _bubbles[cell] = color;
    final group = _connected([cell], (other) => _bubbles[other] == color);
    if (group.length < 3) return (popped: const {}, falling: const {});

    final popped = {
      for (final matched in group) matched: _bubbles.remove(matched)!
    };
    final supported = _connected(
        _bubbles.keys.where((bubble) => bubble.$1 == 0), _bubbles.containsKey);
    final loose =
        _bubbles.keys.where((bubble) => !supported.contains(bubble)).toList();
    return (
      popped: popped,
      falling: {for (final bubble in loose) bubble: _bubbles.remove(bubble)!},
    );
  }
}
