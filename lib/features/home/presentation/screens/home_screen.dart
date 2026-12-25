import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../config/theme/app_colors.dart';
import '../../../../core/models/expense.dart';
import '../../../../core/models/group.dart';
import '../../../../core/models/profile.dart';
import '../../../../core/widgets/offline_sync_banner.dart';
import '../../../../data/providers/auth_provider.dart';
import '../../../../data/providers/expenses_provider.dart';
import '../../../../data/providers/friends_provider.dart';
import '../../../../data/providers/groups_provider.dart';
import '../../../expenses/presentation/widgets/add_expense_sheet.dart';
import '../../../expenses/presentation/widgets/expense_details_sheet.dart';
import '../widgets/create_group_sheet.dart';
import '../widgets/home_groups_section.dart';
import '../widgets/home_header.dart';
import '../widgets/home_recent_activity_section.dart';
import '../widgets/join_group_sheet.dart';
import '../widgets/select_group_sheet.dart';
import '../../../profile/presentation/widgets/upi_setup_banner.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadInitialData();
    });
  }

  Future<void> _loadInitialData({bool forceRefresh = false}) async {
    try {
      await ref.read(currentUserProvider.notifier).refresh();
    } catch (_) {}
    if (!mounted) return;

    final groupsNotifier = ref.read(groupsProvider.notifier);
    if (forceRefresh) {
      await groupsNotifier.forceLoadUserGroups();
    } else {
      await groupsNotifier.loadUserGroups();
    }
    if (!mounted) return;

    final groups = ref.read(groupsProvider).value ?? [];
    final activeGroups = groups.where((g) => !g.isDeleted).toList();
    for (int i = 0; i < activeGroups.length; i += 4) {
      final end = (i + 4) > activeGroups.length ? activeGroups.length : i + 4;
      await Future.wait(
        activeGroups.sublist(i, end).map((c) {
          final notifier = ref.read(groupExpensesProvider(c.id).notifier);
          return forceRefresh
              ? notifier.forceRefreshExpenses()
              : notifier.loadExpenses();
        }),
      );
    }

    // Proactively pre-cache 1-on-1 friend expenses while online
    try {
      final friends = await ref.read(friendsProvider.future);
      final accepted = friends.where((f) => f.isAccepted || f.isLocal).toList();
      for (int i = 0; i < accepted.length; i += 4) {
        final end = (i + 4) > accepted.length ? accepted.length : i + 4;
        await Future.wait(
          accepted.sublist(i, end).map((f) {
            final notifier = ref.read(friendExpensesProvider(f.id).notifier);
            return forceRefresh
                ? notifier.forceRefreshExpenses()
                : notifier.loadExpenses();
          }),
        );
      }
    } catch (_) {}
  }

  void _handleAddExpense() {
    final groups = ref.read(groupsProvider).value ?? [];
    final activeCohorts = groups.where((c) => !c.isDeleted).toList();

    if (activeCohorts.isEmpty) {
      _handleCreateGroup();
    } else if (activeCohorts.length == 1) {
      _openAddExpenseForGroup(activeCohorts.first);
    } else {
      SelectGroupSheet.show(
        context,
        onCreateNewGroup: _handleCreateGroup,
      ).then((selected) {
        if (selected != null) {
          _openAddExpenseForGroup(selected);
        }
      });
    }
  }

  void _handleScanReceipt() {
    final groups = ref.read(groupsProvider).value ?? [];
    final activeCohorts = groups.where((c) => !c.isDeleted).toList();

    if (activeCohorts.isEmpty) {
      _handleCreateGroup();
    } else if (activeCohorts.length == 1) {
      _openScanReceiptForGroup(activeCohorts.first);
    } else {
      SelectGroupSheet.show(
        context,
        onCreateNewGroup: _handleCreateGroup,
      ).then((selected) {
        if (selected != null) {
          _openScanReceiptForGroup(selected);
        }
      });
    }
  }

  void _openAddExpenseForGroup(Group group) {
    AddExpenseSheet.show(context, cohortId: group.id);
  }

  void _openScanReceiptForGroup(Group group) {
    AddExpenseSheet.show(
      context,
      cohortId: group.id,
      autoOpenScanner: true,
    );
  }

  void _handleJoinGroup() {
    JoinGroupSheet.show(
      context,
      onScanQr: () => context.push('/scan'),
    );
  }

  void _handleCreateGroup() {
    CreateGroupSheet.show(context);
  }

  void _handleGroupTap(Group cohort) {
    context.push('/groups/${cohort.id}');
  }

  void _handleExpenseTap(Expense expense) {
    ExpenseDetailsSheet.show(
      context,
      expense: expense,
      cohortId: expense.cohortId,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<UserProfile?>(currentUserProvider, (prev, next) {
      if (prev?.id != next?.id && next != null && mounted) {
        _loadInitialData(forceRefresh: true);
      }
    });

    final colors = context.colors;
    final isDesktop = MediaQuery.of(context).size.width > 800;

    return Scaffold(
      backgroundColor: colors.screen,
      body: RefreshIndicator(
        onRefresh: () => _loadInitialData(forceRefresh: true),
        color: colors.cyan,
        backgroundColor: colors.surface,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Revolut-style Nordic Blue Header
              HomeHeader(
                onAddExpense: _handleAddExpense,
                onScanReceipt: _handleScanReceipt,
                onJoinGroup: _handleJoinGroup,
                onCreateGroup: _handleCreateGroup,
              ),

              // Offline/Sync Banner
              OfflineSyncBanner(
                onRetry: () => _loadInitialData(forceRefresh: true),
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              ),

              // Surface Content
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 36),
                child: isDesktop
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Left Column: UPI Banner + Groups Overview
                          Expanded(
                            flex: 5,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const UpiSetupBanner(),
                                HomeGroupsSection(
                                  onCreateGroup: _handleCreateGroup,
                                  onJoinGroup: _handleJoinGroup,
                                  onGroupTap: _handleGroupTap,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 28),
                          // Right Column: Recent Activity Feed
                          Expanded(
                            flex: 5,
                            child: HomeRecentActivitySection(
                              onAddExpense: _handleAddExpense,
                              onExpenseTap: _handleExpenseTap,
                            ),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // UPI Setup Reminder Banner (if not yet configured)
                          const UpiSetupBanner(),

                          // Groups horizontal section
                          HomeGroupsSection(
                            onCreateGroup: _handleCreateGroup,
                            onJoinGroup: _handleJoinGroup,
                            onGroupTap: _handleGroupTap,
                          ),
                          const SizedBox(height: 28),

                          // Recent activity section
                          HomeRecentActivitySection(
                            onAddExpense: _handleAddExpense,
                            onExpenseTap: _handleExpenseTap,
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
