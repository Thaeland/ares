// Pantheon avatars: an agent's face is one of fourteen gods, drawn as a flat
// medallion in the viewer's theme colour.
//
// What is stored for an agent is the god and a tone ("theme", "mono" or one
// of the six accents), never pixels, so every device draws the same god in
// its own colours. The glyphs are the ones from the approved mock-up, kept as
// their SVG path data in a 64 x 64 box and drawn by a small path reader here.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../nextgen/nextgen_preferences.dart';
import '../../nextgen/theme/nextgen_theme.dart';

/// One mark of a glyph.
@immutable
class PantheonMark {
  const PantheonMark.path(
    this.d, {
    this.fill = false,
    this.width = 2.6,
    this.knockout = false,
  }) : cx = 0,
       cy = 0,
       rx = 0,
       ry = 0,
       rotate = 0,
       kind = PantheonMarkKind.path;

  const PantheonMark.circle(
    this.cx,
    this.cy,
    double r, {
    this.fill = false,
    this.width = 2.6,
  }) : rx = r,
       ry = r,
       d = '',
       rotate = 0,
       knockout = false,
       kind = PantheonMarkKind.ellipse;

  const PantheonMark.ellipse(
    this.cx,
    this.cy,
    this.rx,
    this.ry, {
    this.rotate = 0,
  }) : d = '',
       fill = true,
       width = 0,
       knockout = false,
       kind = PantheonMarkKind.ellipse;

  /// A rounded rectangle outline: x, y, width, height in [cx], [cy], [rx],
  /// [ry], with corner radius [rotate] reused as the radius.
  const PantheonMark.rect(this.cx, this.cy, this.rx, this.ry, double radius)
    : d = '',
      fill = false,
      width = 2.6,
      knockout = false,
      rotate = radius,
      kind = PantheonMarkKind.rect;

  final String d;
  final bool fill;
  final double width;

  /// Painted in the medallion's own colour, to cut a shape out of a fill.
  final bool knockout;
  final double cx, cy, rx, ry, rotate;
  final PantheonMarkKind kind;
}

enum PantheonMarkKind { path, ellipse, rect }

@immutable
class PantheonGod {
  const PantheonGod(this.id, this.name, this.domain, this.keywords, this.marks);

  final String id;
  final String name;

  /// What the god looks after, shown under the name in the picker.
  final String domain;

  /// Words in an agent's title that suggest this god.
  final List<String> keywords;
  final List<PantheonMark> marks;
}

List<PantheonMark> _apollo() => [
  const PantheonMark.circle(32, 32, 7),
  for (var a = 0; a < 360; a += 45)
    PantheonMark.path(
      'M${32 + math.cos(a * math.pi / 180) * 11} '
      '${32 + math.sin(a * math.pi / 180) * 11}'
      'L${32 + math.cos(a * math.pi / 180) * 16} '
      '${32 + math.sin(a * math.pi / 180) * 16}',
    ),
];

/// The fourteen gods, in the picker's order.
final List<PantheonGod> pantheonGods = List.unmodifiable([
  const PantheonGod(
    'zeus',
    'Zeus',
    'Sky & command',
    ['orchestr', 'lead', 'manager', 'default'],
    [PantheonMark.path('M36 13 23 34h8l-4 17 14-22h-8l5-16z', fill: true)],
  ),
  const PantheonGod(
    'hera',
    'Hera',
    'Order & household',
    ['admin', 'calendar', 'family', 'house'],
    [
      PantheonMark.path('M17 42 21 22l7 11 4-15 4 15 7-11 4 20z', fill: true),
      PantheonMark.circle(21, 20, 2.2, fill: true),
      PantheonMark.circle(32, 16, 2.2, fill: true),
      PantheonMark.circle(43, 20, 2.2, fill: true),
      PantheonMark.path('M18 47h28'),
    ],
  ),
  const PantheonGod(
    'poseidon',
    'Poseidon',
    'Seas & storms',
    ['network', 'infra', 'unifi', 'cloud'],
    [
      PantheonMark.path(
        'M32 50V15M23 15v9c0 4 4 6 9 6s9-2 9-6v-9'
        'M21 18l2-4 2 4M39 18l2-4 2 4M30 15l2-4 2 4',
      ),
    ],
  ),
  const PantheonGod(
    'athena',
    'Athena',
    'Wisdom & strategy',
    ['research', 'analys', 'strategy', 'plan'],
    [
      PantheonMark.path('M21 26q11-12 22 0v8q0 13-11 16-11-3-11-16z'),
      PantheonMark.circle(27, 32, 4),
      PantheonMark.circle(37, 32, 4),
      PantheonMark.circle(27, 32, 1.6, fill: true),
      PantheonMark.circle(37, 32, 1.6, fill: true),
      PantheonMark.path('M30 37h4l-2 4z', fill: true),
      PantheonMark.path('M22 22l-2-5M42 22l2-5'),
    ],
  ),
  PantheonGod('apollo', 'Apollo', 'Light & verse', const [
    'writ',
    'content',
    'music',
    'blog',
  ], _apollo()),
  const PantheonGod(
    'artemis',
    'Artemis',
    'The hunt',
    ['search', 'scout', 'find', 'discover', 'media-release'],
    [
      PantheonMark.path('M25 14q20 18 0 36'),
      PantheonMark.path('M25 14v36', width: 1.6),
      PantheonMark.path('M17 32h28M41 28l4 4-4 4M17 32l-1-3M17 32l-1 3'),
    ],
  ),
  const PantheonGod(
    'ares',
    'Ares',
    'War & defence',
    ['secur', 'monitor', 'sentinel', 'audit', 'red team'],
    [
      PantheonMark.path('M19 50V31q0-15 13-15t13 15v19z', fill: true),
      PantheonMark.path(
        'M22 30h8.5v4H22zM33.5 30H42v4h-8.5zM29.5 34h5v16h-5z',
        fill: true,
        knockout: true,
      ),
      PantheonMark.path('M20 21q12-16 24 0', width: 4.5),
    ],
  ),
  const PantheonGod(
    'aphrodite',
    'Aphrodite',
    'Beauty & craft',
    ['design', 'ui', 'brand', 'art'],
    [
      PantheonMark.circle(32, 25, 9.5, width: 3),
      PantheonMark.path('M32 35v15M25 43h14', width: 3),
    ],
  ),
  const PantheonGod(
    'hermes',
    'Hermes',
    'Messengers',
    ['comm', 'mail', 'message', 'relay'],
    [
      PantheonMark.path('M32 14v36'),
      PantheonMark.path(
        'M32 21q-6-8-15-5 6 2 9 7 3 1 6-2z'
        'M32 21q6-8 15-5-6 2-9 7-3 1-6-2z',
        fill: true,
      ),
      PantheonMark.circle(32, 15, 2.4, fill: true),
      PantheonMark.path('M27 27q10 3 0 7t0 8M37 27q-10 3 0 7t0 8'),
    ],
  ),
  const PantheonGod(
    'hephaestus',
    'Hephaestus',
    'The forge',
    ['build', 'release', 'devops', 'deploy', 'ci'],
    [
      PantheonMark.rect(21, 17, 20, 9, 1.5),
      PantheonMark.path('M31 26v22M43 33l4-3M45 38h5M42 41l4 3'),
    ],
  ),
  const PantheonGod(
    'demeter',
    'Demeter',
    'Harvest',
    ['data', 'report', 'finance', 'sheet'],
    [
      PantheonMark.path('M32 50V16'),
      PantheonMark.ellipse(28, 20, 3.3, 5.5, rotate: -35),
      PantheonMark.ellipse(36, 27, 3.3, 5.5, rotate: 35),
      PantheonMark.ellipse(28, 34, 3.3, 5.5, rotate: -35),
      PantheonMark.ellipse(36, 41, 3.3, 5.5, rotate: 35),
    ],
  ),
  const PantheonGod(
    'dionysus',
    'Dionysus',
    'Revelry',
    ['fun', 'game', 'film', 'plex', 'party'],
    [
      PantheonMark.circle(25, 28, 3.4, width: 2.2),
      PantheonMark.circle(32, 28, 3.4, width: 2.2),
      PantheonMark.circle(39, 28, 3.4, width: 2.2),
      PantheonMark.circle(28.5, 35, 3.4, width: 2.2),
      PantheonMark.circle(35.5, 35, 3.4, width: 2.2),
      PantheonMark.circle(32, 42, 3.4, width: 2.2),
      PantheonMark.path('M32 24v-7'),
      PantheonMark.path('M32 19q7-7 13-1-6 5-13 1z', fill: true),
    ],
  ),
  const PantheonGod(
    'hades',
    'Hades',
    'The underworld',
    ['backup', 'archiv', 'storage', 'nas'],
    [
      PantheonMark.circle(32, 20, 6.5, width: 3),
      PantheonMark.path('M32 27v23M32 41h7M32 47h5', width: 3),
    ],
  ),
  const PantheonGod(
    'hestia',
    'Hestia',
    'Hearth & home',
    ['home', 'assistant', 'ha', 'baby'],
    [
      PantheonMark.path(
        'M32 13c7 8 11 13 11 21a11 11 0 0 1-22 0c0-6 4-9 6-13 1 4 2 6 4 6 '
        '0-6-2-10 1-14z',
        fill: true,
      ),
    ],
  ),
]);

PantheonGod? pantheonGod(String? id) {
  for (final god in pantheonGods) {
    if (god.id == id) return god;
  }
  return null;
}

/// The god an agent's title suggests, or null when no keyword matches.
PantheonGod? suggestPantheonGod(String title) {
  final text = title.toLowerCase();
  if (text.trim().isEmpty) return null;
  for (final god in pantheonGods) {
    if (god.keywords.any(text.contains)) return god;
  }
  return null;
}

/// The god an agent has until someone picks one: suggested by its title,
/// otherwise derived from its name, so the same name is the same god on
/// every device.
PantheonGod defaultPantheonGod(String name, {String title = ''}) {
  final suggested = suggestPantheonGod(title) ?? suggestPantheonGod(name);
  if (suggested != null) return suggested;
  var hash = 0;
  for (final unit in name.trim().toLowerCase().codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return pantheonGods[hash % pantheonGods.length];
}

/// The stored tones: "theme" follows the viewing device's accent, "mono" is
/// black or white, and an accent's name fixes that colour everywhere.
const String pantheonToneTheme = 'theme';
const String pantheonToneMono = 'mono';

List<String> get pantheonTones => [
  pantheonToneTheme,
  pantheonToneMono,
  for (final accent in NgAccent.values) accent.name,
];

/// The medallion's fill and ink for [tone] under the current theme.
({Color fill, Color ink}) pantheonColors(BuildContext context, String tone) {
  final c = NgColors.of(context);
  final brightness = Theme.of(context).brightness;
  if (tone == pantheonToneMono) {
    return (fill: c.text, ink: c.background);
  }
  for (final accent in NgAccent.values) {
    if (accent.name == tone) {
      final fixed = NgColors.build(brightness, accent, false, true);
      return (fill: fixed.accent, ink: fixed.onAccent);
    }
  }
  return (fill: c.accent, ink: c.onAccent);
}

/// An agent's avatar choice, as stored in `ui_meta.ares` on its profile.
@immutable
class PantheonLook {
  const PantheonLook({required this.god, this.tone = pantheonToneTheme});

  final String god;
  final String tone;

  static const String prefix = 'pantheon:';

  /// Reads `{avatar: "pantheon:athena", tone: "theme"}`; null for anything
  /// else, including a god this build does not know.
  static PantheonLook? fromMeta(Object? meta) {
    if (meta is! Map) return null;
    final avatar = meta['avatar'];
    if (avatar is! String || !avatar.startsWith(prefix)) return null;
    final god = pantheonGod(avatar.substring(prefix.length));
    if (god == null) return null;
    final tone = meta['tone'];
    return PantheonLook(
      god: god.id,
      tone: tone is String && pantheonTones.contains(tone)
          ? tone
          : pantheonToneTheme,
    );
  }

  Map<String, dynamic> toMeta() => {'avatar': '$prefix$god', 'tone': tone};

  @override
  bool operator ==(Object other) =>
      other is PantheonLook && other.god == god && other.tone == tone;

  @override
  int get hashCode => Object.hash(god, tone);
}

/// A god's medallion. [working] spins the dashed ring, the pose an agent
/// holds while it is busy.
class PantheonMedallion extends StatefulWidget {
  const PantheonMedallion({
    super.key,
    required this.god,
    this.tone = pantheonToneTheme,
    this.size = 40,
    this.working = false,
  });

  final PantheonGod god;
  final String tone;
  final double size;
  final bool working;

  @override
  State<PantheonMedallion> createState() => _PantheonMedallionState();
}

class _PantheonMedallionState extends State<PantheonMedallion>
    with SingleTickerProviderStateMixin {
  AnimationController? _spin;

  bool get _animate =>
      widget.working &&
      !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  void _sync() {
    if (_animate) {
      _spin ??= AnimationController(
        vsync: this,
        duration: const Duration(seconds: 9),
      )..repeat();
    } else {
      _spin?.dispose();
      _spin = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(PantheonMedallion old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _spin?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = pantheonColors(context, widget.tone);
    final spin = _spin;
    Widget paint(double turn) => CustomPaint(
      painter: PantheonPainter(
        god: widget.god,
        fill: colors.fill,
        ink: colors.ink,
        working: widget.working,
        turn: turn,
      ),
    );
    return Semantics(
      image: true,
      label: widget.god.name,
      child: SizedBox.square(
        dimension: widget.size,
        child: spin == null
            ? paint(0)
            : AnimatedBuilder(
                animation: spin,
                builder: (_, _) => paint(spin.value),
              ),
      ),
    );
  }
}

class PantheonPainter extends CustomPainter {
  PantheonPainter({
    required this.god,
    required this.fill,
    required this.ink,
    this.working = false,
    this.turn = 0,
  });

  final PantheonGod god;
  final Color fill;
  final Color ink;
  final bool working;

  /// 0 to 1, one turn of the ring.
  final double turn;

  static final Map<String, Path> _paths = {};

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 64, size.height / 64);
    canvas.drawCircle(const Offset(32, 32), 31, Paint()..color = fill);

    // The dashed ring: faint at rest, stronger and turning while working.
    final ring = Paint()
      ..color = ink.withValues(alpha: working ? .7 : .22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;
    const dash = 2.0, gap = 2.6, radius = 28.0;
    final step = (dash + gap) / radius;
    final sweep = dash / radius;
    final rect = Rect.fromCircle(center: const Offset(32, 32), radius: radius);
    final count = (2 * math.pi / step).floor();
    final start = turn * 2 * math.pi;
    for (var i = 0; i < count; i++) {
      canvas.drawArc(rect, start + i * 2 * math.pi / count, sweep, false, ring);
    }

    for (final mark in god.marks) {
      final paint = Paint()
        ..color = mark.knockout ? fill : ink
        ..isAntiAlias = true;
      if (mark.fill) {
        paint.style = PaintingStyle.fill;
      } else {
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = mark.width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
      }
      switch (mark.kind) {
        case PantheonMarkKind.path:
          canvas.drawPath(_paths[mark.d] ??= parseSvgPath(mark.d), paint);
        case PantheonMarkKind.ellipse:
          canvas
            ..save()
            ..translate(mark.cx, mark.cy)
            ..rotate(mark.rotate * math.pi / 180)
            ..drawOval(
              Rect.fromCenter(
                center: Offset.zero,
                width: mark.rx * 2,
                height: mark.ry * 2,
              ),
              paint,
            )
            ..restore();
        case PantheonMarkKind.rect:
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(mark.cx, mark.cy, mark.rx, mark.ry),
              Radius.circular(mark.rotate),
            ),
            paint,
          );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(PantheonPainter old) =>
      old.god != god ||
      old.fill != fill ||
      old.ink != ink ||
      old.working != working ||
      old.turn != turn;
}

final RegExp _svgToken = RegExp(
  r'[MmLlHhVvCcSsQqTtAaZz]|-?(?:\d+\.\d+|\.\d+|\d+)(?:e-?\d+)?',
);

/// Reads SVG path data (every command but the rarely used ones is here:
/// M L H V C S Q T A Z, absolute and relative, with implicit repeats).
@visibleForTesting
Path parseSvgPath(String d) {
  final tokens = _svgToken.allMatches(d).map((m) => m[0]!).toList();
  final path = Path();
  var i = 0;
  var x = 0.0, y = 0.0, startX = 0.0, startY = 0.0;
  // The last control point, for the smooth commands.
  double? cubicX, cubicY, quadX, quadY;
  var command = '';

  bool isCommand(String t) => RegExp(r'^[A-Za-z]$').hasMatch(t);
  double next() => double.parse(tokens[i++]);

  while (i < tokens.length) {
    if (isCommand(tokens[i])) {
      command = tokens[i++];
    } else if (command == 'M') {
      command = 'L';
    } else if (command == 'm') {
      command = 'l';
    }
    final relative = command == command.toLowerCase();
    final dx = relative ? x : 0.0, dy = relative ? y : 0.0;
    switch (command.toUpperCase()) {
      case 'M':
        x = dx + next();
        y = dy + next();
        startX = x;
        startY = y;
        path.moveTo(x, y);
        cubicX = quadX = null;
      case 'L':
        x = dx + next();
        y = dy + next();
        path.lineTo(x, y);
        cubicX = quadX = null;
      case 'H':
        x = dx + next();
        path.lineTo(x, y);
        cubicX = quadX = null;
      case 'V':
        y = dy + next();
        path.lineTo(x, y);
        cubicX = quadX = null;
      case 'C':
        final x1 = dx + next(), y1 = dy + next();
        final x2 = dx + next(), y2 = dy + next();
        x = dx + next();
        y = dy + next();
        path.cubicTo(x1, y1, x2, y2, x, y);
        cubicX = x2;
        cubicY = y2;
        quadX = null;
      case 'S':
        final x1 = cubicX == null ? x : 2 * x - cubicX;
        final y1 = cubicX == null ? y : 2 * y - cubicY!;
        final x2 = dx + next(), y2 = dy + next();
        x = dx + next();
        y = dy + next();
        path.cubicTo(x1, y1, x2, y2, x, y);
        cubicX = x2;
        cubicY = y2;
        quadX = null;
      case 'Q':
        final x1 = dx + next(), y1 = dy + next();
        x = dx + next();
        y = dy + next();
        path.quadraticBezierTo(x1, y1, x, y);
        quadX = x1;
        quadY = y1;
        cubicX = null;
      case 'T':
        final x1 = quadX == null ? x : 2 * x - quadX;
        final y1 = quadX == null ? y : 2 * y - quadY!;
        x = dx + next();
        y = dy + next();
        path.quadraticBezierTo(x1, y1, x, y);
        quadX = x1;
        quadY = y1;
        cubicX = null;
      case 'A':
        final rx = next(), ry = next();
        final rotation = next();
        final large = next() != 0;
        final sweep = next() != 0;
        x = dx + next();
        y = dy + next();
        path.arcToPoint(
          Offset(x, y),
          radius: Radius.elliptical(rx, ry),
          rotation: rotation,
          largeArc: large,
          clockwise: sweep,
        );
        cubicX = quadX = null;
      case 'Z':
        path.close();
        x = startX;
        y = startY;
        cubicX = quadX = null;
      default:
        throw FormatException('Unsupported path command $command in "$d"');
    }
  }
  return path;
}
