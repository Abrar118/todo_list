import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_colors.dart';
import '../core/app_tokens.dart';
import '../services/home_widget_service.dart';
import '../services/siri/siri_actions.dart';
import '../services/siri/siri_bridge.dart';
import '../state/app_state.dart';
import 'screens/calendar_screen.dart';
import 'screens/completed_screen.dart';
import 'screens/focus_screen.dart';
import 'screens/focus_timer_screen.dart';
import 'screens/goals_screen.dart';
import 'screens/habits_screen.dart';
import 'screens/quick_add_sheet.dart';
import 'screens/search_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/task_editor_screen.dart';
import 'widgets/common.dart';
import 'widgets/glass_bar.dart';
import 'widgets/task_flows.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  late final AppState _appState;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appState = context.read<AppState>();
    _appState.openTaskRequest.addListener(_onOpenTaskRequest);
    siriUiRequest.addListener(_onSiriRequest);
    _appState.moveTaskRequest.addListener(_onMoveTaskRequest);
    // A notification that launched the app set its request before we existed.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _onOpenTaskRequest();
      _onMoveTaskRequest();
      // A Siri request that arrived while the app was still starting.
      _onSiriRequest();
    });
    context.read<HomeWidgetService>().handleClicks(
      onOpenTask: (taskId) => _appState.openTaskRequest.value = taskId,
      onQuickAdd: () {
        if (mounted) QuickAddSheet.open(context);
      },
      onShowFocus: () {
        if (mounted) setState(() => _index = 0);
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _appState.openTaskRequest.removeListener(_onOpenTaskRequest);
    siriUiRequest.removeListener(_onSiriRequest);
    _appState.moveTaskRequest.removeListener(_onMoveTaskRequest);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    if (lifecycleState == AppLifecycleState.resumed) {
      context.read<AppState>().onAppResumed();
    }
  }

  /// A notification tap asked us to open a specific task.
  void _onOpenTaskRequest() {
    final state = context.read<AppState>();
    final taskId = state.openTaskRequest.value;
    if (taskId == null) return;
    state.openTaskRequest.value = null;
    final task = state.taskById(taskId);
    if (task != null && mounted) {
      setState(() => _index = 0);
      TaskEditorScreen.open(context, task: task);
    }
  }

  /// Siri or Shortcuts asked to see a screen.
  void _onSiriRequest() {
    final request = siriUiRequest.value;
    if (request == null || !mounted) return;
    siriUiRequest.value = null;
    final navigator = Navigator.of(context);
    void showTab(int index) {
      // maybePop, not pop: an open editor saves itself on the way out.
      if (navigator.canPop()) navigator.maybePop();
      setState(() => _index = index);
    }

    switch (request.screen) {
      case SiriScreen.focus:
        if (request.taskId != null) {
          FocusTimerScreen.open(context);
        } else {
          showTab(0);
        }
      case SiriScreen.calendar:
        showTab(1);
      case SiriScreen.habits:
        showTab(2);
      case SiriScreen.goals:
        showTab(3);
      case SiriScreen.quickAdd:
        QuickAddSheet.open(context);
      case SiriScreen.completed:
        CompletedScreen.open(context);
      case SiriScreen.search:
        SearchScreen.open(context);
      case SiriScreen.settings:
        navigator.push(
          MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
        );
    }
  }

  /// The "Move to another day" button on a daily-list notification.
  void _onMoveTaskRequest() {
    final taskId = _appState.moveTaskRequest.value;
    if (taskId == null || !mounted) return;
    _appState.moveTaskRequest.value = null;
    final task = _appState.taskById(taskId);
    if (task == null) return;
    setState(() => _index = 0);
    deferFlow(context, _appState, task);
  }

  void _select(int index) => setState(() => _index = index);

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final body = IndexedStack(
      index: _index,
      children: const [
        FocusScreen(),
        CalendarScreen(),
        HabitsScreen(),
        GoalsScreen(),
      ],
    );

    // Tabs are sections, never actions: each tab owns its add action (the
    // nav-bar + on iOS, a FAB on Android), so the bar only navigates. Both
    // platforms keep their own bar, floated on a sheet of glass that the page
    // scrolls behind. Scrolling content clears it with [listBottomInset].
    final Widget bar = isCupertino(context)
        ? CupertinoTabBar(
            currentIndex: _index,
            onTap: _select,
            activeColor: colors.accent,
            inactiveColor: colors.textMuted,
            backgroundColor: Colors.transparent,
            border: null,
            height: 56,
            iconSize: 28,
            // Icons only; each icon carries its tab's name for VoiceOver.
            items: const [
              BottomNavigationBarItem(
                icon: Icon(CupertinoIcons.scope, semanticLabel: 'Focus'),
              ),
              BottomNavigationBarItem(
                icon: Icon(CupertinoIcons.calendar, semanticLabel: 'Calendar'),
              ),
              BottomNavigationBarItem(
                icon: Icon(
                  CupertinoIcons.arrow_2_circlepath,
                  semanticLabel: 'Habits',
                ),
              ),
              BottomNavigationBarItem(
                icon: Icon(CupertinoIcons.flag, semanticLabel: 'Goals'),
                activeIcon: Icon(
                  CupertinoIcons.flag_fill,
                  semanticLabel: 'Goals',
                ),
              ),
            ],
          )
        : NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: _select,
            backgroundColor: Colors.transparent,
            elevation: 0,
            // Icons only: the tab bar is a compact floating block, and each
            // destination keeps its name as a tooltip and for screen readers.
            labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.center_focus_strong_outlined),
                selectedIcon: Icon(Icons.center_focus_strong),
                label: 'Focus',
              ),
              NavigationDestination(
                icon: Icon(Icons.calendar_month_outlined),
                selectedIcon: Icon(Icons.calendar_month),
                label: 'Calendar',
              ),
              NavigationDestination(
                icon: Icon(Icons.loop_outlined),
                selectedIcon: Icon(Icons.loop_rounded),
                label: 'Habits',
              ),
              NavigationDestination(
                icon: Icon(Icons.flag_outlined),
                selectedIcon: Icon(Icons.flag_rounded),
                label: 'Goals',
              ),
            ],
          );

    final inset = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      body: body,
      extendBody: true,
      bottomNavigationBar: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          inset > 0 ? inset : AppSpacing.md,
        ),
        child: GlassBar(
          // Material's bar draws its own selection pill.
          selected: isCupertino(context) ? _index : null,
          count: 4,
          // The block already sits above the home indicator, so the bar
          // must not pad for it again — nor for the status bar, which this
          // shell-level context still reports and the bar's own SafeArea
          // would otherwise add above the icons.
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            removeBottom: true,
            child: bar,
          ),
        ),
      ),
    );
  }
}
