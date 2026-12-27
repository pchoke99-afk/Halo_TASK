import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Shared vector artwork with optional ambient motion for the corner launcher.
class AssistantRings extends StatefulWidget {
  const AssistantRings({
    super.key,
    this.size = 64,
    this.active = false,
    this.animateOnHover = false,
    this.animateWhenIdle = false,
  });

  final double size;
  final bool active;
  final bool animateOnHover;
  final bool animateWhenIdle;

  @override
  State<AssistantRings> createState() => _AssistantRingsState();
}

class _AssistantRingsState extends State<AssistantRings>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );

  bool _hovered = false;

  void _updateMotion() {
    if ((widget.active ||
            widget.animateWhenIdle ||
            (widget.animateOnHover && _hovered)) &&
        !MediaQuery.disableAnimationsOf(context)) {
      final duration = widget.animateOnHover && _hovered
          ? const Duration(milliseconds: 1800)
          : const Duration(seconds: 4);
      if (!_controller.isAnimating || _controller.duration != duration) {
        _controller.duration = duration;
        _controller.repeat();
      }
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateMotion();
  }

  @override
  void didUpdateWidget(AssistantRings oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateMotion();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: MouseRegion(
      onEnter: (_) {
        _hovered = true;
        _updateMotion();
      },
      onExit: (_) {
        _hovered = false;
        _updateMotion();
      },
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size,
          child: CustomPaint(painter: _RingsPainter(_controller)),
        ),
      ),
    ),
  );
}

class _RingsPainter extends CustomPainter {
  _RingsPainter(this.animation) : super(repaint: animation);
  final Animation<double> animation;

  static const _colors = [
    Color(0xFF54DFFF),
    Color(0xFF4991FF),
    Color(0xFF9AB9FF),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide;
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(-.35 + math.sin(animation.value * math.pi * 2) * .28);
    for (var i = 0; i < 3; i++) {
      final radius = unit * (.37 - i * .09);
      final oval = Rect.fromCenter(
        center: Offset.zero,
        width: radius * 2,
        height: radius * 1.4,
      );
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = unit * .065
        ..color = _colors[i].withValues(alpha: .45)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, unit * .055);
      canvas.drawOval(oval, paint);
      paint
        ..maskFilter = null
        ..strokeWidth = unit * .022
        ..color = _colors[i];
      canvas.drawOval(oval, paint);
    }
  }

  @override
  bool shouldRepaint(_RingsPainter oldDelegate) =>
      oldDelegate.animation != animation;
}

/// The ring world behind the whole window. It turns slowly while Halo is the
/// active app, and holds still otherwise or when reduced motion is on.
class HaloBackdrop extends StatefulWidget {
  const HaloBackdrop({super.key});

  static ui.FragmentProgram? _program;

  /// Call once before the first frame. Without it, or on a computer that can't
  /// run the shader, the still artwork is shown instead.
  static Future<void> load() async {
    try {
      _program = await ui.FragmentProgram.fromAsset('shaders/halo.frag');
    } catch (error) {
      debugPrint('Moving backdrop unavailable: $error');
    }
  }

  @override
  State<HaloBackdrop> createState() => _HaloBackdropState();
}

class _HaloBackdropState extends State<HaloBackdrop> {
  final ui.FragmentShader? _shader = HaloBackdrop._program?.fragmentShader();
  final _seconds = ValueNotifier<double>(0);
  final _clock = Stopwatch();
  late final AppLifecycleListener _lifecycle;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _updateMotion());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateMotion();
  }

  void _updateMotion() {
    final state = WidgetsBinding.instance.lifecycleState;
    final move =
        _shader != null &&
        (state == null || state == AppLifecycleState.resumed) &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (move == (_timer != null)) return;
    if (move) {
      _clock.start();
      // Thirty frames a second is smooth for something this slow.
      _timer = Timer.periodic(
        const Duration(milliseconds: 33),
        (_) => _seconds.value = _clock.elapsedMicroseconds / 1e6,
      );
    } else {
      _clock.stop();
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    _seconds.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: SizedBox.expand(
        child: CustomPaint(
          painter: _shader == null
              ? const _BackdropPainter()
              : _RingWorldPainter(_shader, _seconds),
        ),
      ),
    ),
  );
}

class _RingWorldPainter extends CustomPainter {
  _RingWorldPainter(this.shader, this.seconds) : super(repaint: seconds);
  final ui.FragmentShader shader;
  final ValueNotifier<double> seconds;

  @override
  void paint(Canvas canvas, Size size) {
    // Keep in step with placement() in web/src/halo.js.
    shader
      ..setFloat(0, size.width * .7)
      ..setFloat(1, size.height * .42)
      ..setFloat(2, math.max(size.width * .4, size.height * .5))
      ..setFloat(3, seconds.value);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_RingWorldPainter oldDelegate) =>
      oldDelegate.shader != shader;
}

/// Still artwork for when the moving one can't run.
class _BackdropPainter extends CustomPainter {
  const _BackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    canvas
      ..clipRect(area)
      ..drawRect(area, Paint()..color = HaloColors.background);
    // Sized by the diagonal so the rings run past the edges at any shape.
    final unit = math.sqrt(size.width * size.width + size.height * size.height);
    canvas
      ..translate(size.width * .74, 0)
      ..rotate(-.38);
    final glow = Rect.fromCircle(center: Offset.zero, radius: unit * .62);
    canvas.drawRect(
      glow,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x382F6BFF), Color(0x122F6BFF), Color(0x002F6BFF)],
          stops: [0, .5, 1],
        ).createShader(glow),
    );
    for (var i = 0; i < 3; i++) {
      final radius = unit * (.42 - i * .105);
      final oval = Rect.fromCenter(
        center: Offset.zero,
        width: radius * 2,
        height: radius * 1.4,
      );
      final color = _RingsPainter._colors[i];
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = unit * .044
        ..color = color.withValues(alpha: .13)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, unit * .022);
      canvas.drawOval(oval, paint);
      paint
        ..maskFilter = null
        ..strokeWidth = 1
        ..color = color.withValues(alpha: .22);
      canvas.drawOval(oval, paint);
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter oldDelegate) => false;
}
