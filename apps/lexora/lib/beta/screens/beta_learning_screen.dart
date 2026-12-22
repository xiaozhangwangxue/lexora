import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../widgets/lexora_glass.dart';
import '../controllers/beta_controller.dart';
import '../domain/four_stage_engine.dart';
import '../models/learning_models.dart';
import 'dashboard_page.dart';
import 'four_stage_study_page.dart';
import 'learning_settings_page.dart';
import 'library_page.dart';
import 'stats_page.dart';

class BetaLearningScreen extends StatefulWidget {
  const BetaLearningScreen({super.key, this.active = true, this.controller});

  final bool active;
  final BetaController? controller;

  @override
  State<BetaLearningScreen> createState() => _BetaLearningScreenState();
}

class _BetaLearningScreenState extends State<BetaLearningScreen>
    with WidgetsBindingObserver {
  late final BetaController _controller = widget.controller ?? BetaController();
  int _index = 0; // 0: 学习, 1: 词库, 2: 统计与设置
  bool _initialized = false;
  FourStageGroupSession? _activeGroup;
  String _activeGroupTitle = '今日学习';
  SessionFocus _lastFocus = SessionFocus.mixed;
  Set<String>? _lastRestrictIds;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeIfNeeded();
  }

  @override
  void didUpdateWidget(covariant BetaLearningScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active) _initializeIfNeeded();
  }

  void _initializeIfNeeded() {
    if (!widget.active || _initialized) return;
    _initialized = true;
    unawaited(_controller.initialize());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_controller.refreshDueTasks());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  void _select(int index) {
    if (_index == index) return;
    setState(() => _index = index);
  }

  void _launchGroup({
    SessionFocus focus = SessionFocus.mixed,
    Set<String>? restrictToWordIds,
    String title = '今日学习',
  }) {
    final group = _controller.createGroupSession(
      focus: focus,
      restrictToWordIds: restrictToWordIds,
      groupSize: 10,
    );
    if (group.isCompleted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            focus == SessionFocus.reviews
                ? '当前没有到期复习词条。'
                : '当前没有可学习的词条，请先在「词库」添加或启用词书。',
          ),
        ),
      );
      return;
    }
    setState(() {
      _lastFocus = focus;
      _lastRestrictIds = restrictToWordIds;
      _activeGroupTitle = title;
      _activeGroup = group;
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, _) {
      if (_controller.loading) {
        return const Center(child: CircularProgressIndicator());
      }
      if (_controller.error != null && _controller.data.words.isEmpty) {
        return _ErrorState(
          error: _controller.error!,
          onRetry: _controller.retry,
        );
      }

      // Immersive full-screen focus mode while studying a 4-stage group.
      if (_activeGroup != null) {
        return FourStageStudyPage(
          controller: _controller,
          session: _activeGroup!,
          title: _activeGroupTitle,
          onExit: () => setState(() => _activeGroup = null),
          onStartNextGroup: () => _launchGroup(
            focus: _lastFocus,
            restrictToWordIds: _lastRestrictIds,
            title: _activeGroupTitle,
          ),
        );
      }

      final pages = [
        DashboardPage(
          controller: _controller,
          onOpenStudy: () => _launchGroup(
            focus: SessionFocus.mixed,
            title: '今日混合学习',
          ),
          onLaunchFocus: (focus, restrictIds, title) => _launchGroup(
            focus: focus,
            restrictToWordIds: restrictIds,
            title: title,
          ),
        ),
        LibraryPage(controller: _controller),
        _StatsAndSettingsHub(controller: _controller),
      ];
      final width = MediaQuery.sizeOf(context).width;
      final showTopNavigation = width >= 720;
      final desktop = Platform.isMacOS && showTopNavigation;
      return Column(
        children: [
          _Header(
            selectedIndex: _index,
            onSelected: _select,
            showNavigation: showTopNavigation,
            desktop: desktop,
          ),
          if (!showTopNavigation)
            _MobileTabs(selectedIndex: _index, onSelected: _select),
          Expanded(
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              switchInCurve: const Cubic(.2, .8, .2, 1),
              switchOutCurve: const Cubic(.4, 0, 1, 1),
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(.012, 0),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: KeyedSubtree(key: ValueKey(_index), child: pages[_index]),
            ),
          ),
        ],
      );
    },
  );
}

class _StatsAndSettingsHub extends StatefulWidget {
  const _StatsAndSettingsHub({required this.controller});

  final BetaController controller;

  @override
  State<_StatsAndSettingsHub> createState() => _StatsAndSettingsHubState();
}

class _StatsAndSettingsHubState extends State<_StatsAndSettingsHub> {
  int _section = 0;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 6, 24, 4),
        child: Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<int>(
            segments: const [
              ButtonSegment(
                value: 0,
                icon: Icon(Icons.insights_rounded, size: 17),
                label: Text('学习统计'),
              ),
              ButtonSegment(
                value: 1,
                icon: Icon(Icons.tune_rounded, size: 17),
                label: Text('学习设置'),
              ),
            ],
            selected: {_section},
            onSelectionChanged: (values) =>
                setState(() => _section = values.first),
          ),
        ),
      ),
      Expanded(
        child: _section == 0
            ? StatsPage(controller: widget.controller)
            : LearningSettingsPage(controller: widget.controller),
      ),
    ],
  );
}

class _Header extends StatelessWidget {
  const _Header({
    required this.selectedIndex,
    required this.onSelected,
    required this.showNavigation,
    required this.desktop,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool showNavigation;
  final bool desktop;

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: Padding(
      padding: EdgeInsets.fromLTRB(24, desktop ? 42 : 18, 24, 12),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  Icons.auto_stories_rounded,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Lexora 学习 Beta',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '四阶段通关 · FSRS 自适应记忆曲线',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (MediaQuery.sizeOf(context).width >= 720)
                TextButton.icon(
                  onPressed: () => onSelected(1),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('添加单词'),
                ),
            ],
          ),
          if (showNavigation) ...[
            const SizedBox(height: 16),
            _DesktopTabs(selectedIndex: selectedIndex, onSelected: onSelected),
          ],
        ],
      ),
    ),
  );
}

class _DesktopTabs extends StatelessWidget {
  const _DesktopTabs({required this.selectedIndex, required this.onSelected});

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  static const _items = [
    ('学习', Icons.school_outlined, Icons.school_rounded),
    ('词库', Icons.menu_book_outlined, Icons.menu_book_rounded),
    ('统计与设置', Icons.insights_outlined, Icons.insights_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final scheme = Theme.of(context).colorScheme;
    return LexoraGlassSurface(
      borderRadius: BorderRadius.circular(16),
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          for (var index = 0; index < _items.length; index++)
            Expanded(
              child: Semantics(
                selected: selectedIndex == index,
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onSelected(index),
                  child: AnimatedContainer(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 170),
                    curve: const Cubic(.2, .82, .2, 1),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: selectedIndex == index
                          ? scheme.primary.withValues(alpha: .14)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                      border: selectedIndex == index
                          ? Border.all(
                              color: scheme.primary.withValues(alpha: .22),
                            )
                          : null,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          selectedIndex == index
                              ? _items[index].$3
                              : _items[index].$2,
                          size: 17,
                          color: selectedIndex == index
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            _items[index].$1,
                            maxLines: 1,
                            overflow: TextOverflow.fade,
                            softWrap: false,
                            style: TextStyle(
                              fontWeight: selectedIndex == index
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: selectedIndex == index
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MobileTabs extends StatefulWidget {
  const _MobileTabs({required this.selectedIndex, required this.onSelected});

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  State<_MobileTabs> createState() => _MobileTabsState();
}

class _MobileTabsState extends State<_MobileTabs> {
  final _scrollController = ScrollController();
  final _keys = List.generate(_DesktopTabs._items.length, (_) => GlobalKey());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _centerSelection());
  }

  @override
  void didUpdateWidget(covariant _MobileTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _centerSelection());
    }
  }

  Future<void> _centerSelection() async {
    if (!mounted) return;
    final itemContext = _keys[widget.selectedIndex].currentContext;
    if (itemContext == null) return;
    await Scrollable.ensureVisible(
      itemContext,
      alignment: widget.selectedIndex == 0
          ? 0
          : widget.selectedIndex == _DesktopTabs._items.length - 1
          ? 1
          : .5,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      curve: const Cubic(.2, .82, .2, 1),
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Padding(
      key: const ValueKey('beta-top-tabs'),
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow.withValues(alpha: .94),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: theme.colorScheme.outlineVariant.withValues(alpha: .52),
          ),
          boxShadow: [
            BoxShadow(
              color: theme.colorScheme.shadow.withValues(alpha: .055),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: SingleChildScrollView(
            controller: _scrollController,
            scrollDirection: Axis.horizontal,
            physics: const ClampingScrollPhysics(),
            padding: const EdgeInsets.all(4),
            child: Row(
              children: [
                for (var index = 0; index < _DesktopTabs._items.length; index++)
                  SizedBox(
                    key: _keys[index],
                    width: switch (index) {
                      0 => 104,
                      5 => 116,
                      _ => 112,
                    },
                    child: Semantics(
                      selected: widget.selectedIndex == index,
                      button: true,
                      child: InkWell(
                        key: ValueKey('beta-top-tab-$index'),
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => widget.onSelected(index),
                        child: AnimatedContainer(
                          duration: reduceMotion
                              ? Duration.zero
                              : const Duration(milliseconds: 165),
                          curve: const Cubic(.2, .82, .2, 1),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: widget.selectedIndex == index
                                ? theme.colorScheme.surface
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: widget.selectedIndex == index
                                ? [
                                    BoxShadow(
                                      color: theme.colorScheme.shadow
                                          .withValues(alpha: .07),
                                      blurRadius: 10,
                                      offset: const Offset(0, 2),
                                    ),
                                  ]
                                : const [],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                widget.selectedIndex == index
                                    ? _DesktopTabs._items[index].$3
                                    : _DesktopTabs._items[index].$2,
                                size: 20,
                                color: widget.selectedIndex == index
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 7),
                              Flexible(
                                child: Text(
                                  index == 0
                                      ? '学习首页'
                                      : _DesktopTabs._items[index].$1,
                                  maxLines: 1,
                                  overflow: TextOverflow.fade,
                                  softWrap: false,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: widget.selectedIndex == index
                                        ? theme.colorScheme.primary
                                        : theme.colorScheme.onSurfaceVariant,
                                    fontWeight: widget.selectedIndex == index
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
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

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.error, required this.onRetry});

  final Object error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 44,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 14),
            Text('学习数据暂时无法打开', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text('$error', textAlign: TextAlign.center),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重新读取'),
            ),
          ],
        ),
      ),
    ),
  );
}
