import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'services/ir_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: _Palette.background,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const TvBGoneApp());
}

abstract final class _Palette {
  static const Color background = Color(0xFF0A0D12);
  static const Color surface = Color(0xFF121721);
  static const Color surfaceElevated = Color(0xFF18202E);
  static const Color border = Color(0xFF232D3F);
  static const Color ready = Color(0xFF00D4AA);
  static const Color active = Color(0xFFFF4757);
  static const Color warning = Color(0xFFF59E0B);
  static const Color textPrimary = Color(0xFFF1F5F9);
  static const Color textSecondary = Color(0xFF8B98AF);
  static const Color textMuted = Color(0xFF5C677D);
}

class TvBGoneApp extends StatelessWidget {
  const TvBGoneApp({super.key, this.controller});

  final IrController? controller;

  @override
  Widget build(BuildContext context) {
    final baseScheme = ColorScheme.fromSeed(
      seedColor: _Palette.active,
      brightness: Brightness.dark,
    );
    final colorScheme = baseScheme.copyWith(
      primary: _Palette.active,
      secondary: _Palette.ready,
      surface: _Palette.surface,
      onSurface: _Palette.textPrimary,
      outline: _Palette.border,
    );

    return MaterialApp(
      title: 'TV-B-Gone',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: colorScheme,
        scaffoldBackgroundColor: _Palette.background,
        snackBarTheme: SnackBarThemeData(
          backgroundColor: _Palette.surfaceElevated,
          contentTextStyle: const TextStyle(color: _Palette.textPrimary),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: _Palette.border),
          ),
        ),
      ),
      home: TvBGoneHomePage(controller: controller),
    );
  }
}

class TvBGoneHomePage extends StatefulWidget {
  const TvBGoneHomePage({super.key, this.controller});

  final IrController? controller;

  @override
  State<TvBGoneHomePage> createState() => _TvBGoneHomePageState();
}

class _TvBGoneHomePageState extends State<TvBGoneHomePage>
    with SingleTickerProviderStateMixin {
  late final IrController _controller;
  late final bool _ownsController;
  late final AnimationController _pulseController;
  bool _showDetails = false;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? IrController();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _controller.addListener(_syncPulseAnimation);
    if (!_controller.state.isInitialized) {
      _controller.initialize();
    } else {
      _syncPulseAnimation();
    }
  }

  void _syncPulseAnimation() {
    if (_controller.state.isActive) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      }
    } else if (_pulseController.isAnimating) {
      _pulseController
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_syncPulseAnimation);
    _pulseController.dispose();
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  Future<void> _onToggleSweep() async {
    final state = _controller.state;
    if (state.isActive) {
      _controller.stopSweep();
      return;
    }
    if (!state.hasEmitter) {
      _showSnackBar('No built-in IR blaster detected on this device.');
      return;
    }
    if (state.supportedCodes.isEmpty) {
      _showSnackBar('No IR codes match this device\'s carrier frequency range.');
      return;
    }
    await _controller.startSweep();
  }

  Future<void> _onQuickFire(String brand) async {
    final state = _controller.state;
    if (!state.hasEmitter) {
      _showSnackBar('No IR emitter available to fire $brand.');
      return;
    }
    if (state.supportedCodesForBrand(brand).isEmpty) {
      _showSnackBar(
        '$brand carrier frequency is outside supported hardware ranges.',
      );
      return;
    }
    await _controller.quickFireBrand(brand);
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _Palette.background,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) {
            final state = _controller.state;
            final brands = state.uniqueBrands;

            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _HeaderBar(
                    hapticsEnabled: state.hapticsEnabled,
                    onToggleHaptics: () =>
                        _controller.setHapticsEnabled(!state.hapticsEnabled),
                  ),
                  const SizedBox(height: 14),
                  _HardwareStatusBanner(state: state),
                  const SizedBox(height: 30),
                  Center(
                    child: _PowerSweepButton(
                      state: state,
                      pulseAnimation: _pulseController,
                      onPressed: _onToggleSweep,
                    ),
                  ),
                  const SizedBox(height: 24),
                  _LiveReadoutCard(state: state),
                  const SizedBox(height: 28),
                  _QuickFireSectionHeader(
                    brandCount: brands.length,
                    showDetails: _showDetails,
                    onToggleDetails: () =>
                        setState(() => _showDetails = !_showDetails),
                  ),
                  const SizedBox(height: 12),
                  if (brands.isEmpty && !state.isInitialized)
                    const _EmptyLoadingPlaceholder()
                  else if (brands.isEmpty)
                    const _EmptyDatabaseNotice()
                  else if (_showDetails)
                    Column(
                      children: [
                        for (final brand in brands)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _BrandDetailTile(
                              brand: brand,
                              allCodes: state.allCodesForBrand(brand),
                              supportedCodes: state.supportedCodesForBrand(
                                brand,
                              ),
                              hasEmitter: state.hasEmitter,
                              isFiringNow:
                                  state.isActive && state.currentBrand == brand,
                              onTap: () => _onQuickFire(brand),
                            ),
                          ),
                      ],
                    )
                  else
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final brand in brands)
                          _BrandChipButton(
                            brand: brand,
                            allCodes: state.allCodesForBrand(brand),
                            supportedCodes: state.supportedCodesForBrand(brand),
                            hasEmitter: state.hasEmitter,
                            isFiringNow:
                                state.isActive && state.currentBrand == brand,
                            onTap: () => _onQuickFire(brand),
                          ),
                      ],
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _HeaderBar extends StatelessWidget {
  const _HeaderBar({
    required this.hapticsEnabled,
    required this.onToggleHaptics,
  });

  final bool hapticsEnabled;
  final VoidCallback onToggleHaptics;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: _Palette.active.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: _Palette.active.withValues(alpha: 0.35)),
          ),
          child: const Icon(
            Icons.settings_remote_rounded,
            color: _Palette.active,
            size: 20,
          ),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'TV-B-Gone',
                style: TextStyle(
                  color: _Palette.textPrimary,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
              ),
              Text(
                'Universal IR Power Sweep',
                style: TextStyle(
                  color: _Palette.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        Tooltip(
          message: hapticsEnabled ? 'Haptics on' : 'Haptics off',
          child: Material(
            color: _Palette.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: hapticsEnabled
                    ? _Palette.ready.withValues(alpha: 0.45)
                    : _Palette.border,
              ),
            ),
            child: InkWell(
              onTap: onToggleHaptics,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      hapticsEnabled
                          ? Icons.vibration_rounded
                          : Icons.do_not_disturb_on_outlined,
                      size: 16,
                      color: hapticsEnabled
                          ? _Palette.ready
                          : _Palette.textMuted,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      hapticsEnabled ? 'Haptics' : 'Muted',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: hapticsEnabled
                            ? _Palette.textPrimary
                            : _Palette.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _HardwareStatusBanner extends StatelessWidget {
  const _HardwareStatusBanner({required this.state});

  final IrSweepState state;

  @override
  Widget build(BuildContext context) {
    final isChecking = !state.isInitialized;
    final hasEmitter = state.hasEmitter;

    final accentColor = isChecking
        ? _Palette.textSecondary
        : (hasEmitter ? _Palette.ready : _Palette.warning);
    final headline = isChecking
        ? 'Checking IR hardware…'
        : (hasEmitter ? 'IR Emitter Detected' : 'No IR Emitter Detected');
    final subtitle = isChecking
        ? 'Querying ConsumerIrManager carrier ranges'
        : (hasEmitter
              ? 'Carrier ranges: ${state.formattedFrequencyRanges}'
              : 'Built-in IR blaster not found — previewing code database');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accentColor.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isChecking
                  ? Icons.radar_rounded
                  : (hasEmitter
                        ? Icons.sensors_rounded
                        : Icons.sensors_off_rounded),
              color: accentColor,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headline,
                  style: TextStyle(
                    color: accentColor,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.1,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: _Palette.textSecondary,
                    fontSize: 12,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          if (state.filteredOutCount > 0) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: _Palette.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _Palette.border),
              ),
              child: Text(
                '${state.filteredOutCount} filtered',
                style: const TextStyle(
                  color: _Palette.textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PowerSweepButton extends StatelessWidget {
  const _PowerSweepButton({
    required this.state,
    required this.pulseAnimation,
    required this.onPressed,
  });

  final IrSweepState state;
  final Animation<double> pulseAnimation;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final isActive = state.isActive;
    final canSweep = state.hasEmitter && state.supportedCodes.isNotEmpty;
    final targetProgress = isActive
        ? state.progress
        : (state.status == IrStatus.completed ? 1.0 : 0.0);
    final ringColor = isActive
        ? _Palette.active
        : (state.status == IrStatus.completed
              ? _Palette.ready
              : (canSweep ? _Palette.ready : _Palette.textMuted));

    return SizedBox(
      width: 248,
      height: 248,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: pulseAnimation,
            builder: (context, _) {
              final pulse = isActive ? pulseAnimation.value : 0.0;
              return Container(
                width: 214 + (pulse * 28),
                height: 214 + (pulse * 28),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: _Palette.active.withValues(
                      alpha: isActive ? (0.36 * (1 - pulse)) : 0,
                    ),
                    width: 2,
                  ),
                ),
              );
            },
          ),
          TweenAnimationBuilder<double>(
            tween: Tween<double>(end: targetProgress),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            builder: (context, animatedProgress, _) {
              return CustomPaint(
                size: const Size.square(224),
                painter: _SweepRingPainter(
                  progress: animatedProgress,
                  trackColor: _Palette.border,
                  progressColor: ringColor,
                  strokeWidth: 7,
                ),
              );
            },
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 178,
            height: 178,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                center: const Alignment(0, -0.35),
                radius: 0.9,
                colors: isActive
                    ? const [Color(0xFFFF616F), Color(0xFFC92838)]
                    : (canSweep
                          ? const [Color(0xFF1E293B), Color(0xFF111621)]
                          : const [Color(0xFF171C26), Color(0xFF10141C)]),
              ),
              border: Border.all(
                color: isActive
                    ? const Color(0xFFFF8591)
                    : (canSweep
                          ? _Palette.ready.withValues(alpha: 0.35)
                          : _Palette.border),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: isActive
                      ? _Palette.active.withValues(alpha: 0.38)
                      : Colors.black.withValues(alpha: 0.5),
                  blurRadius: isActive ? 34 : 22,
                  spreadRadius: isActive ? 2 : 0,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Material(
              color: Colors.transparent,
              shape: const CircleBorder(),
              child: InkWell(
                onTap: onPressed,
                customBorder: const CircleBorder(),
                splashColor: Colors.white.withValues(alpha: 0.14),
                highlightColor: Colors.white.withValues(alpha: 0.08),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      isActive
                          ? Icons.stop_rounded
                          : Icons.power_settings_new_rounded,
                      size: 54,
                      color: isActive
                          ? Colors.white
                          : (canSweep
                                ? _Palette.textPrimary
                                : _Palette.textMuted),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      isActive ? 'STOP SWEEP' : 'POWER SWEEP',
                      style: TextStyle(
                        color: isActive
                            ? Colors.white
                            : (canSweep
                                  ? _Palette.textPrimary
                                  : _Palette.textSecondary),
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      isActive
                          ? 'Tap to cancel'
                          : (canSweep
                                ? '${state.supportedCodes.length} codes ready'
                                : 'No IR emitter'),
                      style: TextStyle(
                        color: isActive
                            ? Colors.white.withValues(alpha: 0.85)
                            : _Palette.textMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SweepRingPainter extends CustomPainter {
  const _SweepRingPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
    required this.strokeWidth,
  });

  final double progress;
  final Color trackColor;
  final Color progressColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0) return;

    final sweepPaint = Paint()
      ..color = progressColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      rect,
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      sweepPaint,
    );
  }

  @override
  bool shouldRepaint(_SweepRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.progressColor != progressColor ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}

class _LiveReadoutCard extends StatelessWidget {
  const _LiveReadoutCard({required this.state});

  final IrSweepState state;

  @override
  Widget build(BuildContext context) {
    final code = state.currentCode;
    final isActive = state.isActive;

    final String primaryLine;
    final String? protocolLine;
    if (isActive && code != null) {
      primaryLine =
          'Transmitting: ${code.brand} (${state.currentIndex}/${state.totalCount})';
      protocolLine = '${code.protocol} · ${code.formattedKhz}';
    } else if (state.status == IrStatus.completed) {
      final label = state.lastQuickFireBrand ?? 'All Brands';
      primaryLine =
          'Sent: $label (${state.currentIndex}/${state.totalCount})';
      protocolLine = 'Completed in ${state.formattedElapsed}';
    } else if (!state.isInitialized) {
      primaryLine = 'Loading IR code database…';
      protocolLine = null;
    } else if (!state.hasEmitter) {
      primaryLine = 'Preview Mode · ${state.allCodes.length} codes loaded';
      protocolLine = 'Connect or use a device with a built-in IR blaster';
    } else {
      final supportedBrands = state.uniqueBrands
          .where((b) => state.supportedCodesForBrand(b).isNotEmpty)
          .length;
      primaryLine =
          'Ready · ${state.supportedCodes.length} codes across $supportedBrands brands';
      protocolLine = '150 ms frame spacing · Tap POWER SWEEP or a brand below';
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _Palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isActive
              ? _Palette.active.withValues(alpha: 0.45)
              : _Palette.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isActive
                      ? _Palette.active
                      : (state.status == IrStatus.completed
                            ? _Palette.ready
                            : _Palette.textMuted),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  primaryLine,
                  style: const TextStyle(
                    color: _Palette.textPrimary,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                state.formattedElapsed,
                style: const TextStyle(
                  color: _Palette.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (protocolLine != null) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(left: 18),
              child: Text(
                protocolLine,
                style: const TextStyle(
                  color: _Palette.textSecondary,
                  fontSize: 12,
                ),
              ),
            ),
          ],
          if (state.lastError != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: _Palette.warning.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _Palette.warning.withValues(alpha: 0.3),
                ),
              ),
              child: Text(
                state.lastError!,
                style: const TextStyle(color: _Palette.warning, fontSize: 11.5),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _QuickFireSectionHeader extends StatelessWidget {
  const _QuickFireSectionHeader({
    required this.brandCount,
    required this.showDetails,
    required this.onToggleDetails,
  });

  final int brandCount;
  final bool showDetails;
  final VoidCallback onToggleDetails;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Text(
          'QUICK FIRE',
          style: TextStyle(
            color: _Palette.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: _Palette.surface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: _Palette.border),
          ),
          child: Text(
            '$brandCount brands',
            style: const TextStyle(
              color: _Palette.textMuted,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const Spacer(),
        TextButton.icon(
          onPressed: onToggleDetails,
          style: TextButton.styleFrom(
            foregroundColor: _Palette.textSecondary,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: Icon(
            showDetails ? Icons.grid_view_rounded : Icons.view_agenda_outlined,
            size: 16,
          ),
          label: Text(
            showDetails ? 'Chips' : 'Details',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

class _BrandChipButton extends StatelessWidget {
  const _BrandChipButton({
    required this.brand,
    required this.allCodes,
    required this.supportedCodes,
    required this.hasEmitter,
    required this.isFiringNow,
    required this.onTap,
  });

  final String brand;
  final List<IrCode> allCodes;
  final List<IrCode> supportedCodes;
  final bool hasEmitter;
  final bool isFiringNow;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isRangeSupported = supportedCodes.isNotEmpty;
    final sample = supportedCodes.isNotEmpty ? supportedCodes.first : allCodes.first;
    final sublabel = isRangeSupported
        ? '${sample.shortProtocol} · ${sample.formattedKhz}'
        : 'Out of range';

    final borderColor = isFiringNow
        ? _Palette.active
        : (isRangeSupported && hasEmitter
              ? _Palette.border
              : _Palette.border.withValues(alpha: 0.6));
    final backgroundColor = isFiringNow
        ? _Palette.active.withValues(alpha: 0.16)
        : _Palette.surface;

    return Opacity(
      opacity: isRangeSupported ? 1.0 : 0.48,
      child: Material(
        color: backgroundColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: borderColor, width: isFiringNow ? 1.4 : 1),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isFiringNow
                      ? Icons.wifi_tethering_rounded
                      : Icons.bolt_rounded,
                  size: 16,
                  color: isFiringNow
                      ? _Palette.active
                      : (hasEmitter && isRangeSupported
                            ? _Palette.ready
                            : _Palette.textMuted),
                ),
                const SizedBox(width: 7),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      brand,
                      style: const TextStyle(
                        color: _Palette.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      sublabel,
                      style: const TextStyle(
                        color: _Palette.textMuted,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BrandDetailTile extends StatelessWidget {
  const _BrandDetailTile({
    required this.brand,
    required this.allCodes,
    required this.supportedCodes,
    required this.hasEmitter,
    required this.isFiringNow,
    required this.onTap,
  });

  final String brand;
  final List<IrCode> allCodes;
  final List<IrCode> supportedCodes;
  final bool hasEmitter;
  final bool isFiringNow;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isRangeSupported = supportedCodes.isNotEmpty;
    return Opacity(
      opacity: isRangeSupported ? 1.0 : 0.5,
      child: Material(
        color: isFiringNow
            ? _Palette.active.withValues(alpha: 0.14)
            : _Palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: isFiringNow ? _Palette.active : _Palette.border,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        brand,
                        style: const TextStyle(
                          color: _Palette.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      for (final code in allCodes)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            '${code.protocol} · ${code.formattedKhz}',
                            style: const TextStyle(
                              color: _Palette.textSecondary,
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: isFiringNow
                        ? _Palette.active.withValues(alpha: 0.25)
                        : _Palette.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isFiringNow
                          ? _Palette.active
                          : (hasEmitter && isRangeSupported
                                ? _Palette.ready.withValues(alpha: 0.35)
                                : _Palette.border),
                    ),
                  ),
                  child: Text(
                    isFiringNow
                        ? 'Firing'
                        : (isRangeSupported ? 'Fire' : 'N/A'),
                    style: TextStyle(
                      color: isFiringNow
                          ? _Palette.active
                          : (hasEmitter && isRangeSupported
                                ? _Palette.ready
                                : _Palette.textMuted),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyLoadingPlaceholder extends StatelessWidget {
  const _EmptyLoadingPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 20),
      child: Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          color: _Palette.ready,
        ),
      ),
    );
  }
}

class _EmptyDatabaseNotice extends StatelessWidget {
  const _EmptyDatabaseNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _Palette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _Palette.border),
      ),
      child: const Text(
        'No TV IR codes found in assets/tv_codes.json.',
        style: TextStyle(color: _Palette.textSecondary, fontSize: 13),
      ),
    );
  }
}
