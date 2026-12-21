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
  runApp(const UniversalIrApp());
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

IconData _categoryIcon(String key) {
  return switch (key) {
    'tv' => Icons.tv_rounded,
    'ac_unit' => Icons.ac_unit_rounded,
    'videocam' => Icons.video_camera_back_rounded,
    'speaker' => Icons.speaker_group_rounded,
    'wind_power' => Icons.air_rounded,
    'lightbulb' => Icons.lightbulb_rounded,
    'router' => Icons.settings_input_hdmi_rounded,
    'album' => Icons.album_rounded,
    'photo_camera' => Icons.photo_camera_rounded,
    'air' => Icons.local_fire_department_rounded,
    'monitor' => Icons.desktop_windows_rounded,
    _ => Icons.devices_other_rounded,
  };
}

class UniversalIrApp extends StatelessWidget {
  const UniversalIrApp({super.key, this.controller});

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
      title: 'Universal IR & TV-B-Gone',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: colorScheme,
        scaffoldBackgroundColor: _Palette.background,
        appBarTheme: const AppBarTheme(
          backgroundColor: _Palette.background,
          foregroundColor: _Palette.textPrimary,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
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
      home: HomePage(controller: controller),
    );
  }
}

// ---------------------------------------------------------------------------
// Screen 1: Home Grid of Device Categories (loaded from index.json)
// ---------------------------------------------------------------------------

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.controller});

  final IrController? controller;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final IrController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? IrController();
    if (!_controller.state.isInitialized) {
      _controller.initialize();
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  void _openCategory(IrCategorySummary summary) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            CategoryPage(summary: summary, controller: _controller),
      ),
    );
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

            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _HomeHeader(
                          hapticsEnabled: state.hapticsEnabled,
                          onToggleHaptics: () => _controller.setHapticsEnabled(
                            !state.hapticsEnabled,
                          ),
                        ),
                        const SizedBox(height: 14),
                        _HardwareStatusBanner(state: state),
                        if (state.categories.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          _DatabaseSummaryStrip(state: state),
                        ],
                        const SizedBox(height: 20),
                        const Text(
                          'DEVICE CATEGORIES',
                          style: TextStyle(
                            color: _Palette.textSecondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.4,
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                    ),
                  ),
                ),
                if (!state.isInitialized)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: CircularProgressIndicator(
                        color: _Palette.ready,
                        strokeWidth: 2.5,
                      ),
                    ),
                  )
                else if (state.categories.isEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.all(20),
                    sliver: SliverToBoxAdapter(
                      child: _ErrorNotice(
                        message:
                            state.lastError ??
                            'No compiled categories found in assets/ir_db/index.json.',
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                    sliver: SliverGrid(
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final cat = state.categories[index];
                        return _CategoryCard(
                          summary: cat,
                          isSweeping: state.isSweepingCategory(cat.id),
                          onTap: () => _openCategory(cat),
                        );
                      }, childCount: state.categories.length),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                            childAspectRatio: 1.12,
                          ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({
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
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: _Palette.active.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _Palette.active.withValues(alpha: 0.35)),
          ),
          child: const Icon(
            Icons.settings_remote_rounded,
            color: _Palette.active,
            size: 22,
          ),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Universal IR',
                style: TextStyle(
                  color: _Palette.textPrimary,
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
              ),
              Text(
                'TV-B-Gone & Multi-Device Blaster',
                style: TextStyle(
                  color: _Palette.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        _HapticsChip(enabled: hapticsEnabled, onTap: onToggleHaptics),
      ],
    );
  }
}

class _HapticsChip extends StatelessWidget {
  const _HapticsChip({required this.enabled, required this.onTap});

  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: enabled ? 'Haptics on' : 'Haptics off',
      child: Material(
        color: _Palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: enabled
                ? _Palette.ready.withValues(alpha: 0.45)
                : _Palette.border,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Icon(
              enabled
                  ? Icons.vibration_rounded
                  : Icons.do_not_disturb_on_outlined,
              size: 18,
              color: enabled ? _Palette.ready : _Palette.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _HardwareStatusBanner extends StatelessWidget {
  const _HardwareStatusBanner({required this.state});

  final IrState state;

  @override
  Widget build(BuildContext context) {
    final isChecking = !state.isInitialized;
    final hasEmitter = state.hasEmitter;
    final accent = isChecking
        ? _Palette.textSecondary
        : (hasEmitter ? _Palette.ready : _Palette.warning);
    final title = isChecking
        ? 'Checking IR hardware…'
        : (hasEmitter ? 'IR Emitter Detected' : 'No IR Emitter Detected');
    final subtitle = isChecking
        ? 'Querying ConsumerIrManager carrier ranges'
        : (hasEmitter
              ? 'Carrier ranges: ${state.formattedFrequencyRanges}'
              : 'Preview mode — browse remotes without a built-in IR blaster');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isChecking
                  ? Icons.radar_rounded
                  : (hasEmitter
                        ? Icons.sensors_rounded
                        : Icons.sensors_off_rounded),
              color: accent,
              size: 19,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: accent,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: _Palette.textSecondary,
                    fontSize: 11.5,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DatabaseSummaryStrip extends StatelessWidget {
  const _DatabaseSummaryStrip({required this.state});

  final IrState state;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _Palette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _Palette.border),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _SummaryMetric(
            value: '${state.categories.length}',
            label: 'Categories',
          ),
          _SummaryMetric(value: '${state.totalDeviceCount}', label: 'Remotes'),
          _SummaryMetric(
            value: '${state.totalCommandCount}',
            label: 'Commands',
          ),
        ],
      ),
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            color: _Palette.textPrimary,
            fontSize: 15,
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          label,
          style: const TextStyle(
            color: _Palette.textMuted,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({
    required this.summary,
    required this.isSweeping,
    required this.onTap,
  });

  final IrCategorySummary summary;
  final bool isSweeping;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = isSweeping ? _Palette.active : _Palette.ready;
    return Material(
      color: isSweeping
          ? _Palette.active.withValues(alpha: 0.12)
          : _Palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: isSweeping ? _Palette.active : _Palette.border,
          width: isSweeping ? 1.4 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      _categoryIcon(summary.icon),
                      color: accent,
                      size: 21,
                    ),
                  ),
                  const Spacer(),
                  if (isSweeping)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: _Palette.active,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'LIVE',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                        ),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: _Palette.surfaceElevated,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: _Palette.border),
                      ),
                      child: Text(
                        '${summary.powerSweepCount} pwr',
                        style: const TextStyle(
                          color: _Palette.textSecondary,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
              const Spacer(),
              Text(
                summary.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _Palette.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '${summary.deviceCount} remotes · ${summary.commandCount} keys',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _Palette.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Screen 2: Category View (Power Sweep + Brand/Model Search & Browser)
// ---------------------------------------------------------------------------

class CategoryPage extends StatefulWidget {
  const CategoryPage({
    super.key,
    required this.summary,
    required this.controller,
  });

  final IrCategorySummary summary;
  final IrController controller;

  @override
  State<CategoryPage> createState() => _CategoryPageState();
}

class _CategoryPageState extends State<CategoryPage> {
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _expandedBrands = {};
  String _searchQuery = '';
  IrCategoryData? _categoryData;
  String? _loadError;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    _loadData();
  }

  void _onSearchChanged() {
    final next = _searchController.text;
    if (next != _searchQuery) {
      setState(() => _searchQuery = next);
    }
  }

  Future<void> _loadData() async {
    final cached = widget.controller.cachedCategory(widget.summary.id);
    if (cached != null) {
      setState(() {
        _categoryData = cached;
        _loading = false;
      });
      return;
    }

    try {
      final data = await widget.controller.loadCategory(widget.summary.id);
      if (!mounted) return;
      setState(() {
        _categoryData = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Failed to load ${widget.summary.name}: $e';
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _onToggleSweep() async {
    final controller = widget.controller;
    if (controller.state.isSweepingCategory(widget.summary.id)) {
      controller.stopSweep();
      return;
    }
    if (!controller.state.hasEmitter) {
      _showSnackBar('No built-in IR emitter detected on this device.');
      return;
    }
    await controller.startCategorySweep(widget.summary.id);
  }

  Future<void> _onToggleBrandSweep(IrBrandGroup brand) async {
    final controller = widget.controller;
    if (controller.state.isSweepingBrand(widget.summary.id, brand.name)) {
      controller.stopSweep();
      return;
    }
    if (!controller.state.hasEmitter) {
      _showSnackBar('No built-in IR emitter detected on this device.');
      return;
    }
    await controller.startBrandSweep(
      categoryId: widget.summary.id,
      categoryName: widget.summary.name,
      brand: brand,
    );
  }

  void _openModelRemote(String brand, IrDeviceModel model) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RemoteControlPage(
          brand: brand,
          model: model,
          categoryName: widget.summary.name,
          controller: widget.controller,
        ),
      ),
    );
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    return Scaffold(
      backgroundColor: _Palette.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              summary.name,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            Text(
              '${summary.brandCount} brands · ${summary.deviceCount} remotes',
              style: const TextStyle(
                color: _Palette.textSecondary,
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: ListenableBuilder(
              listenable: widget.controller,
              builder: (context, _) => _HapticsChip(
                enabled: widget.controller.state.hapticsEnabled,
                onTap: () => widget.controller.setHapticsEnabled(
                  !widget.controller.state.hapticsEnabled,
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final state = widget.controller.state;
          final filteredBrands =
              _categoryData?.filterBrands(_searchQuery) ?? const [];
          final autoExpand = _searchQuery.trim().isNotEmpty;

          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _CategoryPowerSweepCard(
                        summary: summary,
                        state: state,
                        onToggleSweep: _onToggleSweep,
                        onSpeedChanged: widget.controller.setSweepSpeed,
                      ),
                      const SizedBox(height: 18),
                      _SearchField(
                        controller: _searchController,
                        hintText: 'Search brands or models in ${summary.name}…',
                        hasText: _searchQuery.isNotEmpty,
                        onClear: () => _searchController.clear(),
                      ),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              ),
              if (_loading)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: CircularProgressIndicator(
                      color: _Palette.ready,
                      strokeWidth: 2.5,
                    ),
                  ),
                )
              else if (_loadError != null)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  sliver: SliverToBoxAdapter(
                    child: _ErrorNotice(message: _loadError!),
                  ),
                )
              else if (filteredBrands.isEmpty)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  sliver: SliverToBoxAdapter(
                    child: _ErrorNotice(
                      message: 'No brands or models match "$_searchQuery".',
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                  sliver: SliverList.builder(
                    itemCount: filteredBrands.length,
                    itemBuilder: (context, index) {
                      final brand = filteredBrands[index];
                      final isExpanded =
                          autoExpand || _expandedBrands.contains(brand.name);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _BrandExpansionCard(
                          brand: brand,
                          expanded: isExpanded,
                          hasEmitter: state.hasEmitter,
                          isSweeping: state.isSweepingBrand(
                            summary.id,
                            brand.name,
                          ),
                          isFrequencySupported: state.isFrequencySupported,
                          onSweepBrand: () => _onToggleBrandSweep(brand),
                          onToggleExpand: () {
                            setState(() {
                              if (_expandedBrands.contains(brand.name)) {
                                _expandedBrands.remove(brand.name);
                              } else {
                                _expandedBrands.add(brand.name);
                              }
                            });
                          },
                          onSelectModel: (model) =>
                              _openModelRemote(brand.name, model),
                        ),
                      );
                    },
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _CategoryPowerSweepCard extends StatelessWidget {
  const _CategoryPowerSweepCard({
    required this.summary,
    required this.state,
    required this.onToggleSweep,
    required this.onSpeedChanged,
  });

  final IrCategorySummary summary;
  final IrState state;
  final VoidCallback onToggleSweep;
  final ValueChanged<IrSweepSpeed> onSpeedChanged;

  @override
  Widget build(BuildContext context) {
    final isSweepingThis = state.isSweepingCategory(summary.id);
    final isCompletedThis =
        state.status == IrStatus.completed &&
        state.activeCategoryId == summary.id;
    final entry = state.currentEntry;
    final upperName = summary.name.toUpperCase();
    final canSweep = state.hasEmitter && summary.powerSweepCount > 0;
    final delayMs = state.sweepSpeed.delay.inMilliseconds;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isSweepingThis
            ? _Palette.active.withValues(alpha: 0.12)
            : _Palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isSweepingThis
              ? _Palette.active
              : (canSweep
                    ? _Palette.ready.withValues(alpha: 0.35)
                    : _Palette.border),
          width: isSweepingThis ? 1.4 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            onPressed: onToggleSweep,
            style: FilledButton.styleFrom(
              backgroundColor: isSweepingThis
                  ? _Palette.active
                  : (canSweep
                        ? const Color(0xFF1F2A3C)
                        : _Palette.surfaceElevated),
              foregroundColor: isSweepingThis
                  ? Colors.white
                  : (canSweep ? _Palette.textPrimary : _Palette.textMuted),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: isSweepingThis
                      ? const Color(0xFFFF7A87)
                      : (canSweep
                            ? _Palette.ready.withValues(alpha: 0.45)
                            : _Palette.border),
                ),
              ),
            ),
            icon: Icon(
              isSweepingThis
                  ? Icons.stop_rounded
                  : Icons.power_settings_new_rounded,
              size: 22,
              color: isSweepingThis
                  ? Colors.white
                  : (canSweep ? _Palette.active : _Palette.textMuted),
            ),
            label: Text(
              isSweepingThis
                  ? 'STOP SWEEP (${state.currentIndex}/${state.totalCount})'
                  : 'SWEEP ALL $upperName POWER',
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (isSweepingThis && entry != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${entry.brand} · ${entry.model}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _Palette.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  state.formattedElapsed,
                  style: const TextStyle(
                    color: _Palette.textSecondary,
                    fontSize: 12.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              '${entry.name} · ${entry.protocol} · ${entry.formattedKhz}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _Palette.textSecondary,
                fontSize: 11.5,
              ),
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: state.progress,
                minHeight: 5,
                backgroundColor: _Palette.border,
                valueColor: const AlwaysStoppedAnimation<Color>(
                  _Palette.active,
                ),
              ),
            ),
          ] else if (isCompletedThis)
            Text(
              'Completed ${state.activeBrandName ?? summary.name}: '
              '${state.totalCount} codes in ${state.formattedElapsed}'
              '${state.filteredOutCount > 0 ? ' (${state.filteredOutCount} filtered by kHz)' : ''}',
              style: const TextStyle(
                color: _Palette.ready,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            )
          else
            Text(
              canSweep
                  ? '${summary.powerSweepCount} deduplicated power codes · $delayMs ms interval'
                  : (summary.powerSweepCount == 0
                        ? 'No power-off codes in this category'
                        : 'No IR emitter detected — tap models below to preview'),
              style: const TextStyle(
                color: _Palette.textSecondary,
                fontSize: 12,
              ),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Text(
                'Sweep speed',
                style: TextStyle(
                  color: _Palette.textMuted,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              _SpeedToggle(
                speed: state.sweepSpeed,
                onChanged: onSpeedChanged,
              ),
            ],
          ),
          if (state.lastError != null &&
              (state.activeCategoryId == summary.id ||
                  !state.hasEmitter)) ...[
            const SizedBox(height: 8),
            Text(
              state.lastError!,
              style: const TextStyle(color: _Palette.warning, fontSize: 11.5),
            ),
          ],
        ],
      ),
    );
  }
}

class _SpeedToggle extends StatelessWidget {
  const _SpeedToggle({required this.speed, required this.onChanged});

  final IrSweepSpeed speed;
  final ValueChanged<IrSweepSpeed> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: _Palette.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _Palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final option in IrSweepSpeed.values)
            _SpeedOption(
              option: option,
              selected: speed == option,
              onTap: () => onChanged(option),
            ),
        ],
      ),
    );
  }
}

class _SpeedOption extends StatelessWidget {
  const _SpeedOption({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final IrSweepSpeed option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isFast = option == IrSweepSpeed.fast;
    final accent = isFast ? _Palette.warning : _Palette.ready;
    return Material(
      color: selected ? accent.withValues(alpha: 0.16) : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isFast ? Icons.bolt_rounded : Icons.shield_outlined,
                size: 13,
                color: selected ? accent : _Palette.textMuted,
              ),
              const SizedBox(width: 4),
              Text(
                '${option.label} ${option.delay.inMilliseconds}ms',
                style: TextStyle(
                  color: selected ? _Palette.textPrimary : _Palette.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrandExpansionCard extends StatelessWidget {
  const _BrandExpansionCard({
    required this.brand,
    required this.expanded,
    required this.hasEmitter,
    required this.isSweeping,
    required this.isFrequencySupported,
    required this.onSweepBrand,
    required this.onToggleExpand,
    required this.onSelectModel,
  });

  final IrBrandGroup brand;
  final bool expanded;
  final bool hasEmitter;
  final bool isSweeping;
  final bool Function(int hz) isFrequencySupported;
  final VoidCallback onSweepBrand;
  final VoidCallback onToggleExpand;
  final ValueChanged<IrDeviceModel> onSelectModel;

  @override
  Widget build(BuildContext context) {
    final canSweep =
        hasEmitter &&
        brand.models.any(
          (m) => m.commands.any((c) => isFrequencySupported(c.frequencyHz)),
        );

    return Container(
      decoration: BoxDecoration(
        color: isSweeping
            ? _Palette.active.withValues(alpha: 0.08)
            : _Palette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isSweeping ? _Palette.active : _Palette.border,
          width: isSweeping ? 1.3 : 1,
        ),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: onToggleExpand,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          brand.name,
                          style: const TextStyle(
                            color: _Palette.textPrimary,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${brand.models.length} model${brand.models.length == 1 ? '' : 's'} · ${brand.commandCount} buttons',
                          style: const TextStyle(
                            color: _Palette.textMuted,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: isSweeping
                        ? 'Stop ${brand.name} sweep'
                        : 'Try all ${brand.name} power codes',
                    child: Material(
                      color: isSweeping
                          ? _Palette.active
                          : _Palette.surfaceElevated,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(
                          color: isSweeping
                              ? const Color(0xFFFF7A87)
                              : (canSweep
                                    ? _Palette.ready.withValues(alpha: 0.45)
                                    : _Palette.border),
                        ),
                      ),
                      child: InkWell(
                        onTap: onSweepBrand,
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isSweeping
                                    ? Icons.stop_rounded
                                    : Icons.power_settings_new_rounded,
                                size: 15,
                                color: isSweeping
                                    ? Colors.white
                                    : (canSweep
                                          ? _Palette.active
                                          : _Palette.textMuted),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                isSweeping ? 'Stop' : 'Sweep',
                                style: TextStyle(
                                  color: isSweeping
                                      ? Colors.white
                                      : (canSweep
                                            ? _Palette.textPrimary
                                            : _Palette.textMuted),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: _Palette.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(height: 1, color: _Palette.border),
            for (var i = 0; i < brand.models.length; i++) ...[
              if (i > 0)
                const Divider(
                  height: 1,
                  indent: 14,
                  endIndent: 14,
                  color: _Palette.border,
                ),
              _ModelRow(
                model: brand.models[i],
                unsupportedCount: brand.models[i].commands
                    .where((c) => !isFrequencySupported(c.frequencyHz))
                    .length,
                onTap: () => onSelectModel(brand.models[i]),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _ModelRow extends StatelessWidget {
  const _ModelRow({
    required this.model,
    required this.unsupportedCount,
    required this.onTap,
  });

  final IrDeviceModel model;
  final int unsupportedCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final freqs = model.commands.map((c) => c.formattedKhz).toSet().join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            const Icon(
              Icons.settings_remote_outlined,
              size: 17,
              color: _Palette.ready,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    model.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _Palette.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '${model.commands.length} keys · $freqs'
                    '${unsupportedCount > 0 ? ' · $unsupportedCount unsupported' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _Palette.textMuted,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: _Palette.textMuted,
              size: 19,
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Screen 3: Individual Remote Control Button Grid
// ---------------------------------------------------------------------------

class RemoteControlPage extends StatefulWidget {
  const RemoteControlPage({
    super.key,
    required this.brand,
    required this.model,
    required this.categoryName,
    required this.controller,
  });

  final String brand;
  final IrDeviceModel model;
  final String categoryName;
  final IrController controller;

  @override
  State<RemoteControlPage> createState() => _RemoteControlPageState();
}

class _RemoteControlPageState extends State<RemoteControlPage> {
  String? _lastFlashed;

  Future<void> _fire(IrCommand cmd) async {
    setState(() => _lastFlashed = '${cmd.name}_${cmd.frequencyHz}');
    final ok = await widget.controller.transmitCommand(
      cmd.frequencyHz,
      cmd.pattern,
      label: cmd.name,
    );
    if (!mounted) return;
    if (!ok && widget.controller.state.lastError != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(widget.controller.state.lastError!)),
        );
    }
    await Future<void>.delayed(const Duration(milliseconds: 160));
    if (mounted) {
      setState(() => _lastFlashed = null);
    }
  }

  static bool _isPowerLike(String name) {
    final l = name.toLowerCase();
    return l.contains('power') ||
        l.contains('pwr') ||
        l == 'off' ||
        l == 'standby';
  }

  static IconData _buttonIcon(String name) {
    final l = name.toLowerCase();
    if (_isPowerLike(name)) return Icons.power_settings_new_rounded;
    if (l.contains('mute')) return Icons.volume_off_rounded;
    if (l.contains('vol') && (l.contains('+') || l.contains('up'))) {
      return Icons.volume_up_rounded;
    }
    if (l.contains('vol') && (l.contains('-') || l.contains('d'))) {
      return Icons.volume_down_rounded;
    }
    if (l.contains('ch') && (l.contains('+') || l.contains('up'))) {
      return Icons.keyboard_arrow_up_rounded;
    }
    if (l.contains('ch') && (l.contains('-') || l.contains('d'))) {
      return Icons.keyboard_arrow_down_rounded;
    }
    if (l.contains('temp') && (l.contains('+') || l.contains('up'))) {
      return Icons.thermostat_rounded;
    }
    if (l.contains('temp') && (l.contains('-') || l.contains('d'))) {
      return Icons.ac_unit_rounded;
    }
    if (l.contains('source') || l.contains('input') || l.contains('hdmi')) {
      return Icons.input_rounded;
    }
    if (l.contains('menu')) return Icons.menu_rounded;
    if (l.contains('home')) return Icons.home_rounded;
    if (l.contains('back') || l.contains('return')) {
      return Icons.arrow_back_rounded;
    }
    if (l == 'up') return Icons.arrow_drop_up_rounded;
    if (l == 'down') return Icons.arrow_drop_down_rounded;
    if (l == 'left') return Icons.arrow_left_rounded;
    if (l == 'right') return Icons.arrow_right_rounded;
    if (l.contains('ok') || l.contains('enter')) {
      return Icons.radio_button_checked_rounded;
    }
    if (l.contains('play') || l.contains('pause')) {
      return Icons.play_arrow_rounded;
    }
    return Icons.touch_app_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final commands = widget.model.commands;
    return Scaffold(
      backgroundColor: _Palette.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.brand,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            Text(
              '${widget.model.name} · ${widget.categoryName}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _Palette.textSecondary,
                fontSize: 11.5,
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: ListenableBuilder(
              listenable: widget.controller,
              builder: (context, _) => _HapticsChip(
                enabled: widget.controller.state.hapticsEnabled,
                onTap: () => widget.controller.setHapticsEnabled(
                  !widget.controller.state.hapticsEnabled,
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final state = widget.controller.state;
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                sliver: SliverToBoxAdapter(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: _Palette.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: _Palette.border),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          state.hasEmitter
                              ? Icons.sensors_rounded
                              : Icons.sensors_off_rounded,
                          size: 17,
                          color: state.hasEmitter
                              ? _Palette.ready
                              : _Palette.warning,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            state.lastSentLabel != null
                                ? 'Last sent: ${state.lastSentLabel}'
                                : (state.hasEmitter
                                      ? '${commands.length} buttons ready · Tap any key to transmit'
                                      : 'Preview mode — no built-in IR emitter'),
                            style: const TextStyle(
                              color: _Palette.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final cmd = commands[index];
                    final supported = state.isFrequencySupported(
                      cmd.frequencyHz,
                    );
                    final isPower = _isPowerLike(cmd.name);
                    final isFlashing =
                        _lastFlashed == '${cmd.name}_${cmd.frequencyHz}';
                    final accent = isPower ? _Palette.active : _Palette.ready;

                    return Opacity(
                      opacity: supported ? 1.0 : 0.45,
                      child: Material(
                        color: isFlashing
                            ? accent.withValues(alpha: 0.25)
                            : (isPower
                                  ? _Palette.active.withValues(alpha: 0.12)
                                  : _Palette.surface),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(
                            color: isFlashing
                                ? accent
                                : (isPower
                                      ? _Palette.active.withValues(alpha: 0.45)
                                      : _Palette.border),
                            width: isFlashing ? 1.5 : 1,
                          ),
                        ),
                        child: InkWell(
                          onTap: () => _fire(cmd),
                          borderRadius: BorderRadius.circular(16),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  _buttonIcon(cmd.name),
                                  size: 24,
                                  color: supported
                                      ? (isPower
                                            ? _Palette.active
                                            : _Palette.textPrimary)
                                      : _Palette.textMuted,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  cmd.name,
                                  maxLines: 2,
                                  textAlign: TextAlign.center,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: _Palette.textPrimary,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    height: 1.15,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  supported
                                      ? '${cmd.protocol} · ${cmd.formattedKhz}'
                                      : 'Out of range',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: _Palette.textMuted,
                                    fontSize: 9.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }, childCount: commands.length),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.98,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared widgets
// ---------------------------------------------------------------------------

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.hintText,
    required this.hasText,
    required this.onClear,
  });

  final TextEditingController controller;
  final String hintText;
  final bool hasText;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      style: const TextStyle(color: _Palette.textPrimary, fontSize: 13.5),
      cursorColor: _Palette.ready,
      decoration: InputDecoration(
        hintText: hintText,
        hintStyle: const TextStyle(color: _Palette.textMuted, fontSize: 13),
        prefixIcon: const Icon(
          Icons.search_rounded,
          color: _Palette.textSecondary,
          size: 19,
        ),
        suffixIcon: hasText
            ? IconButton(
                onPressed: onClear,
                tooltip: 'Clear search',
                icon: const Icon(
                  Icons.close_rounded,
                  color: _Palette.textSecondary,
                  size: 18,
                ),
              )
            : null,
        filled: true,
        fillColor: _Palette.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: _Palette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: _Palette.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: _Palette.ready.withValues(alpha: 0.65)),
        ),
      ),
    );
  }
}

class _ErrorNotice extends StatelessWidget {
  const _ErrorNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _Palette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _Palette.border),
      ),
      child: Text(
        message,
        style: const TextStyle(color: _Palette.textSecondary, fontSize: 13),
      ),
    );
  }
}
