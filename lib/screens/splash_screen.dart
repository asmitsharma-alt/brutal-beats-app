import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:provider/provider.dart';

import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import 'app_shell.dart';
import 'onboarding_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  static bool hasShownSplash = false;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  static const _totalDuration = Duration(milliseconds: 2700);

  late final AnimationController _masterController;
  late final Animation<double> _logoScale;
  late final Animation<double> _logoOpacity;
  late final Animation<double> _waveProgress;
  late final Animation<double> _waveOpacity;
  late final Animation<Offset> _titleSlide;
  late final Animation<double> _titleOpacity;
  late final Animation<Offset> _taglineSlide;
  late final Animation<double> _taglineOpacity;
  late final Animation<double> _screenOpacity;

  bool _animationCompleted = false;
  bool _initializationCompleted = false;
  bool _navigated = false;
  bool _removedNativeSplash = false;

  @override
  void initState() {
    super.initState();
    _masterController = AnimationController(
      vsync: this,
      duration: _totalDuration,
    );
    _configureAnimations();
    _masterController.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _animationCompleted = true;
        _maybeNavigate();
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_removedNativeSplash) return;
      FlutterNativeSplash.remove();
      _removedNativeSplash = true;
    });

    unawaited(_masterController.forward());
    unawaited(_runInitialization());
  }

  void _configureAnimations() {
    _logoScale = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: _masterController,
        curve: const Interval(0, 0.22, curve: Curves.elasticOut),
      ),
    );
    _logoOpacity = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: _masterController,
        curve: const Interval(0, 0.2, curve: Curves.easeOut),
      ),
    );
    _waveProgress = CurvedAnimation(
      parent: _masterController,
      curve: const Interval(0.18, 0.48, curve: Curves.linear),
    );
    _waveOpacity = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: _masterController,
        curve: const Interval(0.18, 0.32, curve: Curves.easeOut),
      ),
    );
    _titleSlide = Tween<Offset>(begin: const Offset(0, 0.35), end: Offset.zero)
        .animate(
          CurvedAnimation(
            parent: _masterController,
            curve: const Interval(0.44, 0.68, curve: Curves.easeOutCubic),
          ),
        );
    _titleOpacity = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: _masterController,
        curve: const Interval(0.44, 0.66, curve: Curves.easeOutCubic),
      ),
    );
    _taglineSlide =
        Tween<Offset>(begin: const Offset(0, 0.24), end: Offset.zero).animate(
          CurvedAnimation(
            parent: _masterController,
            curve: const Interval(0.53, 0.75, curve: Curves.easeOutCubic),
          ),
        );
    _taglineOpacity = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: _masterController,
        curve: const Interval(0.53, 0.73, curve: Curves.easeOutCubic),
      ),
    );
    _screenOpacity =
        TweenSequence<double>([
          TweenSequenceItem(tween: ConstantTween<double>(1), weight: 82),
          TweenSequenceItem(tween: Tween<double>(begin: 1, end: 0), weight: 18),
        ]).animate(
          CurvedAnimation(
            parent: _masterController,
            curve: const Interval(0, 1, curve: Curves.easeOut),
          ),
        );
  }

  Future<void> _runInitialization() async {
    try {
      await context.read<MusicProvider>().init();
    } finally {
      _initializationCompleted = true;
      if (mounted) {
        _maybeNavigate();
      }
    }
  }

  void _maybeNavigate() {
    if (!_animationCompleted || !_initializationCompleted) return;
    if (_navigated || !mounted) return;
    _navigated = true;
    SplashScreen.hasShownSplash = true;
    final music = context.read<MusicProvider>();
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        pageBuilder: (context, animation, secondaryAnimation) =>
            music.hasSeenOnboarding
            ? const BrutalBeatsShell()
            : const OnboardingScreen(),
        transitionDuration: const Duration(milliseconds: 400),
        reverseTransitionDuration: const Duration(milliseconds: 250),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }

  @override
  void dispose() {
    _masterController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: AnimatedBuilder(
        animation: _masterController,
        builder: (context, child) {
          return Opacity(
            opacity: _screenOpacity.value,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    theme.scaffoldBackgroundColor,
                    Color.lerp(
                          theme.scaffoldBackgroundColor,
                          palette.purple,
                          theme.brightness == Brightness.dark ? 0.16 : 0.1,
                        ) ??
                        theme.scaffoldBackgroundColor,
                    Color.lerp(
                          theme.scaffoldBackgroundColor,
                          palette.cyan,
                          theme.brightness == Brightness.dark ? 0.1 : 0.06,
                        ) ??
                        theme.scaffoldBackgroundColor,
                  ],
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned(
                    top: -80,
                    right: -60,
                    child: _GlowOrb(
                      size: 220,
                      color: palette.pink.withValues(alpha: 0.16),
                    ),
                  ),
                  Positioned(
                    bottom: -90,
                    left: -70,
                    child: _GlowOrb(
                      size: 260,
                      color: palette.cyan.withValues(alpha: 0.16),
                    ),
                  ),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FadeTransition(
                            opacity: _logoOpacity,
                            child: ScaleTransition(
                              scale: _logoScale,
                              child: Container(
                                width: 122,
                                height: 122,
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.onSurface,
                                  border: Border.all(
                                    color: Colors.black,
                                    width: 4,
                                  ),
                                  borderRadius: BorderRadius.circular(34),
                                  boxShadow: AppTheme.hardShadow,
                                ),
                                child: Icon(
                                  Icons.music_note_rounded,
                                  size: 68,
                                  color: palette.pink,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),
                          FadeTransition(
                            opacity: _waveOpacity,
                            child: SizedBox(
                              width: 180,
                              height: 72,
                              child: CustomPaint(
                                painter: SoundWavePainter(
                                  animationValue: _waveProgress.value,
                                  color: palette.cyan,
                                  trackColor: theme.colorScheme.onSurface
                                      .withValues(alpha: 0.16),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 28),
                          FadeTransition(
                            opacity: _titleOpacity,
                            child: SlideTransition(
                              position: _titleSlide,
                              child: Text(
                                'Brutal Beats',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.headlineLarge?.copyWith(
                                  fontWeight: FontWeight.w900,
                                  color: theme.colorScheme.onPrimaryContainer,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          FadeTransition(
                            opacity: _taglineOpacity,
                            child: SlideTransition(
                              position: _taglineSlide,
                              child: Text(
                                'Cue the next wave.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: theme.colorScheme.onPrimaryContainer
                                      .withValues(alpha: 0.72),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class SoundWavePainter extends CustomPainter {
  SoundWavePainter({
    required this.animationValue,
    required this.color,
    required this.trackColor,
  });

  static const List<double> _delaysMs = [0, 100, 200, 100, 0];
  static const double _phaseWindowMs = 700;
  static const double _singleLoopMs = 350;

  final double animationValue;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.fill;
    final barPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    const barCount = 5;
    const gap = 12.0;
    final barWidth = (size.width - gap * (barCount - 1)) / barCount;
    final baseHeight = size.height * 0.22;
    final maxExtraHeight = size.height * 0.62;

    for (var index = 0; index < barCount; index++) {
      final left = index * (barWidth + gap);
      final amplitude = _barAmplitude(index);
      final barHeight = baseHeight + maxExtraHeight * amplitude;
      final trackRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, 0, barWidth, size.height),
        const Radius.circular(999),
      );
      final barRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, size.height - barHeight, barWidth, barHeight),
        const Radius.circular(999),
      );
      canvas.drawRRect(trackRect, trackPaint);
      canvas.drawRRect(barRect, barPaint);
    }
  }

  double _barAmplitude(int index) {
    final shiftedMs = animationValue * _phaseWindowMs - _delaysMs[index];
    if (shiftedMs <= 0) return 0;

    final cycleProgress = (shiftedMs / _singleLoopMs) % 1;
    final pingPong = cycleProgress < 0.5
        ? cycleProgress * 2
        : (1 - cycleProgress) * 2;
    return Curves.easeInOut.transform(pingPong.clamp(0, 1));
  }

  @override
  bool shouldRepaint(covariant SoundWavePainter oldDelegate) {
    return oldDelegate.animationValue != animationValue ||
        oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor;
  }
}

class _GlowOrb extends StatelessWidget {
  const _GlowOrb({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              color,
              color.withValues(alpha: color.a * 0.2),
              Colors.transparent,
            ],
          ),
        ),
      ),
    );
  }
}
