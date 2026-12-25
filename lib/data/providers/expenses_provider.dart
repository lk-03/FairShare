import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/algorithms/debt_simplifier.dart';
import '../../core/models/activity_item.dart';
import '../../core/models/comment.dart';
import '../../core/models/direct_debt.dart';
import '../../core/models/expense.dart';
import '../../core/models/expense_shortcut.dart';
import '../../core/utils/async_load_coordinator.dart';
import '../../core/utils/csv_member_remapper.dart';
import '../../core/utils/debounced_realtime_helper.dart';
import '../../core/utils/expense_audit_helper.dart';
import '../repositories/expense_repository.dart';
import '../services/supabase_service.dart';
import 'auth_provider.dart';
import 'groups_provider.dart';
import 'sync_status_provider.dart';

final expenseRepositoryProvider = Provider<ExpenseRepository>((ref) {
  final supabase = ref.watch(supabaseServiceProvider);
  final profileRepo = ref.watch(profileRepositoryProvider);
  final cache = ref.watch(localCacheServiceProvider);
  return ExpenseRepository(
    supabaseService: supabase,
    profileRepository: profileRepo,
    cacheService: cache,
    onSyncStatus: ({required bool isOffline, String? message}) {
      final notifier = ref.read(syncStatusProvider.notifier);
      if (isOffline) {
        notifier.markOffline(message);
      } else {
        notifier.markOnline();
      }
    },
  );
});

class GroupExpensesNotifier
    extends Notifier<AsyncValue<List<Expense>>> {
  late final String _cohortId;
  DebouncedRealtimeHelper? _realtime;
  final AsyncLoadCoordinator _loadCoordinator = AsyncLoadCoordinator();
  bool _hasPurgedExpired = false;
  bool _forceNextLoad = false;

  GroupExpensesNotifier(String cohortId) {
    _cohortId = cohortId;
  }

  @override
  AsyncValue<List<Expense>> build() {
    _realtime?.dispose();
    final helper = DebouncedRealtimeHelper(onRefresh: forceRefreshExpenses);
    _realtime = helper;
    ref.onDispose(helper.dispose);

    final supabase = ref.read(supabaseServiceProvider);
    if (supabase.isConfigured &&
        isUuid(_cohortId) &&
        !_cohortId.startsWith('local_')) {
      helper.attach(
        supabase.client,
        (client, onEvent) => client
            .channel('public:expenses:cohort:$_cohortId')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'expenses',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'cohort_id',
                value: _cohortId,
              ),
              callback: (_) => onEvent(),
            ),
      );

      ref.listen<int>(
        syncStatusProvider.select((s) => s.reconnectVersion),
        (prev, next) {
          if (prev != null && next > prev) {
            helper.resubscribe();
            forceRefreshExpenses();
          }
        },
      );
    }

    final cache = ref.watch(localCacheServiceProvider);
    final cached = cache.getCachedExpenses(_cohortId);
    return AsyncValue.data(cached.where((e) => !e.isDeleted).toList());
  }

  Future<void> loadExpenses() {
    final force = _forceNextLoad;
    _forceNextLoad = false;
    return _loadCoordinator.run(
      () => _performLoadExpenses(purgeExpired: force || !_hasPurgedExpired),
      force: force,
    );
  }

  Future<void> forceRefreshExpenses() {
    _forceNextLoad = true;
    return loadExpenses();
  }

  Future<void> _performLoadExpenses({required bool purgeExpired}) async {
    if (!ref.mounted) return;
    if (!state.hasValue) {
      state = const AsyncValue.loading();
    }
    try {
      final repo = ref.read(expenseRepositoryProvider);
      if (purgeExpired) {
        await repo.purgeExpiredDeletedExpenses(_cohortId);
        _hasPurgedExpired = true;
      }
      final expenses = await repo.fetchExpensesForCohort(_cohortId);
      if (!ref.mounted) return;
      state = AsyncValue.data(expenses.where((e) => !e.isDeleted).toList());
    } catch (e, st) {
      if (!ref.mounted) return;
      if (!state.hasValue) {
        state = AsyncValue.error(e, st);
      }
    }
  }

  Future<Expense> addExpense(Expense expense) async {
    final repo = ref.read(expenseRepositoryProvider);
    final saved = await repo.createExpense(expense);
    final current = state.value ?? [];
    state = AsyncValue.data([saved, ...current.where((e) => e.id != saved.id)]);
    return saved;
  }

  Future<Expense> updateExpense(Expense expense) async {
    final repo = ref.read(expenseRepositoryProvider);
    final current = state.value ?? [];
    final previous = current.where((e) => e.id == expense.id).firstOrNull;
    final saved = await repo.updateExpense(expense);
    state = AsyncValue.data(current.map((e) => e.id == saved.id ? saved : e).toList());

    final members = ref.read(groupMembersProvider(_cohortId));
    final memberNames = {
      for (final m in members) m.userId: m.displayName,
    };
    await recordExpenseEditAuditComment(
      ref,
      previous: previous,
      saved: saved,
      memberNames: memberNames,
    );
    return saved;
  }

  Future<void> deleteExpense(String expenseId) async {
    final repo = ref.read(expenseRepositoryProvider);
    await repo.deleteExpense(expenseId, _cohortId);
    final current = state.value ?? [];
    state = AsyncValue.data(current.where((e) => e.id != expenseId).toList());
  }

  Future<void> restoreExpense(String expenseId) async {
    final repo = ref.read(expenseRepositoryProvider);
    final restored = await repo.restoreExpense(expenseId, _cohortId);
    if (restored != null) {
      final current = state.value ?? [];
      state = AsyncValue.data([restored, ...current.where((e) => e.id != restored.id)]);
    }
  }

  Future<void> purgeExpensePermanently(String expenseId) async {
    final repo = ref.read(expenseRepositoryProvider);
    await repo.purgeExpensePermanently(expenseId, _cohortId);
    final current = state.value ?? [];
    state = AsyncValue.data(current.where((e) => e.id != expenseId).toList());
  }

  Future<int> reassignImportedMembers({
    required Map<String, String> reassignmentMap,
    Map<String, String> displayNameByUserId = const {},
  }) async {
    final current = state.value ?? [];
    final modified = CsvMemberRemapper.applyRemapping(
      expenses: current,
      reassignmentMap: reassignmentMap,
      displayNameByUserId: displayNameByUserId,
    );
    if (modified.isEmpty) return 0;

    final repo = ref.read(expenseRepositoryProvider);
    final updatedAll = await repo.batchReassignExpenses(_cohortId, modified);
    state = AsyncValue.data(updatedAll.where((e) => !e.isDeleted).toList());
    return modified.length;
  }

  Future<int> deleteImportedExpenses(List<String> expenseIds) async {
    if (expenseIds.isEmpty) return 0;
    final repo = ref.read(expenseRepositoryProvider);
    final count = await repo.deleteImportedExpenses(_cohortId, expenseIds);
    final idSet = expenseIds.toSet();
    final current = state.value ?? [];
    state = AsyncValue.data(
      current.where((e) => !idSet.contains(e.id)).toList(),
    );
    return count;
  }
}

final groupExpensesProvider =
    NotifierProvider.family<GroupExpensesNotifier, AsyncValue<List<Expense>>, String>(
  (cohortId) => GroupExpensesNotifier(cohortId),
);

/// Soft-deleted expenses in trash (< 24 hours) for a cohort
final groupTrashExpensesProvider =
    Provider.family<List<Expense>, String>((ref, cohortId) {
  final cache = ref.watch(localCacheServiceProvider);
  ref.watch(groupExpensesProvider(cohortId));
  final allCached = cache.getCachedExpenses(cohortId);
  final now = DateTime.now();
  const twentyFourHours = Duration(hours: 24);

  return allCached.where((e) {
    if (!e.isDeleted || e.deletedAt == null) return false;
    return now.difference(e.deletedAt!) < twentyFourHours;
  }).toList()
    ..sort((a, b) => (b.deletedAt ?? b.updatedAt).compareTo(a.deletedAt ?? a.updatedAt));
});

/// Memoized per-cohort debt simplification shared by debts, member balances, and summaries.
final groupSimplificationProvider =
    Provider.family<DebtSimplificationResult, String>((ref, cohortId) {
  final expenses = ref.watch(groupExpensesProvider(cohortId)).value ?? [];
  final members = ref.watch(groupMembersProvider(cohortId));

  return DebtSimplifier.calculateSimplifiedDebts(
    cohortId: cohortId,
    members: members,
    expenses: expenses,
  );
});

/// Computes simplified min-flow direct debt settlements for a cohort
final groupDebtsProvider =
    Provider.family<List<DirectDebt>, String>((ref, cohortId) {
  return ref.watch(groupSimplificationProvider(cohortId)).simplifiedDebts;
});

/// Calculates net balances for all members in a cohort (+ is owed, - owes)
final groupMemberBalancesProvider =
    Provider.family<Map<String, double>, String>((ref, cohortId) {
  return ref.watch(groupSimplificationProvider(cohortId)).netBalances;
});

/// Total amount spent in a group across all expenses
final groupTotalSpendingProvider =
    Provider.family<double, String>((ref, cohortId) {
  final expenses = ref.watch(groupExpensesProvider(cohortId)).value ?? [];
  return expenses.fold(0.0, (sum, e) => sum + e.totalAmount);
});

/// Net balance for current user in a specific group (+ is owed, - owes)
final userNetBalanceProvider =
    Provider.family<double, String>((ref, cohortId) {
  final currentUser = ref.watch(currentUserProvider);
  if (currentUser == null) return 0.0;

  final expenses = ref.watch(groupExpensesProvider(cohortId)).value ?? [];
  return expenses.fold(0.0, (sum, e) => sum + e.userNetBalance(currentUser.id));
});

/// Net balance totals across all active, non-archived groups for current user
class OverallNetBalance {
  final double totalOwed;
  final double totalOwe;
  final double netTotal;

  const OverallNetBalance({
    this.totalOwed = 0.0,
    this.totalOwe = 0.0,
    this.netTotal = 0.0,
  });
}

final overallNetBalanceProvider = Provider<OverallNetBalance>((ref) {
  final currentUser = ref.watch(currentUserProvider);
  if (currentUser == null) return const OverallNetBalance();

  final groups = ref.watch(groupsProvider).value ?? [];
  final activeCohorts =
      groups.where((c) => !c.isDeleted && !c.isArchived).toList();

  double owed = 0.0;
  double owe = 0.0;

  for (final cohort in activeCohorts) {
    final res = ref.watch(groupSimplificationProvider(cohort.id));
    final userBal = res.netBalances[currentUser.id] ?? 0.0;
    if (userBal > 0.01) {
      owed += userBal;
    } else if (userBal < -0.01) {
      owe += userBal.abs();
    }
  }

  return OverallNetBalance(
    totalOwed: owed,
    totalOwe: owe,
    netTotal: owed - owe,
  );
});

/// Recent expenses gathered and sorted across all active cohorts
final allRecentExpensesProvider = Provider<List<Expense>>((ref) {
  final groups = ref.watch(groupsProvider).value ?? [];
  final activeCohorts = groups.where((c) => !c.isDeleted).toList();

  final List<Expense> all = [];
  for (final cohort in activeCohorts) {
    final exps = ref.watch(groupExpensesProvider(cohort.id)).value ?? [];
    all.addAll(exps);
  }

  all.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return all.take(5).toList();
});

/// Aggregated activity feed gathered across all active cohorts where user is involved
final activityFeedProvider = Provider<List<ActivityItem>>((ref) {
  final groups = ref.watch(groupsProvider).value ?? [];
  final activeCohorts = groups.where((c) => !c.isDeleted).toList();
  final currentUser = ref.watch(currentUserProvider);

  final List<ActivityItem> feed = [];

  for (final cohort in activeCohorts) {
    final members = ref.watch(groupMembersProvider(cohort.id));
    final exps = ref.watch(groupExpensesProvider(cohort.id)).value ?? [];

    for (final exp in exps) {
      final isPayer = currentUser != null && exp.paidByUserId == currentUser.id;
      final isSplitter = currentUser != null &&
          exp.splits.any((s) => s.userId == currentUser.id);

      // Include if user is involved, or if currentUser is null (preview/mock mode)
      if (currentUser == null || isPayer || isSplitter) {
        final payerMember =
            members.where((m) => m.userId == exp.paidByUserId).firstOrNull;
        final payerName = (currentUser != null && exp.paidByUserId == currentUser.id)
            ? 'You'
            : (payerMember?.displayName ?? exp.paidByName ?? 'Member');

        feed.add(ActivityItem(
          id: 'exp_${exp.id}',
          type: ActivityType.expense,
          timestamp: exp.createdAt,
          cohortId: cohort.id,
          cohortName: cohort.name,
          title: exp.title,
          amount: exp.totalAmount,
          meta: '$payerName added a new expense',
          category: exp.category,
          customIcon: exp.customIcon,
          rawExpense: exp,
        ));
      }

      // Check comments for this expense
      final comments =
          ref.watch(expenseCommentsProvider(exp.id)).value ?? [];
      for (final comment in comments) {
        final isUserComment =
            currentUser != null && comment.userId == currentUser.id;
        if (currentUser == null || isUserComment || isPayer || isSplitter) {
          final commenterMember =
              members.where((m) => m.userId == comment.userId).firstOrNull;
          final commenterName =
              (currentUser != null && comment.userId == currentUser.id)
                  ? 'You'
                  : (commenterMember?.displayName ??
                      comment.profile?.displayName ??
                      'Member');

          feed.add(ActivityItem(
            id: 'com_${comment.id}',
            type: ActivityType.comment,
            timestamp: comment.createdAt,
            cohortId: cohort.id,
            cohortName: cohort.name,
            title: exp.title,
            amount: null,
            meta: '$commenterName commented: "${comment.content}"',
            category: 'comment',
            rawExpense: exp,
            commentId: comment.id,
            commentContent: comment.content,
          ));
        }
      }
    }
  }

  feed.sort((a, b) => b.timestamp.compareTo(a.timestamp));
  return feed;
});

// --- Expense Comments ---

class ExpenseCommentsNotifier
    extends Notifier<AsyncValue<List<TransactionComment>>> {
  late final String _expenseId;
  DebouncedRealtimeHelper? _realtime;

  ExpenseCommentsNotifier(String expenseId) {
    _expenseId = expenseId;
  }

  @override
  AsyncValue<List<TransactionComment>> build() {
    _realtime?.dispose();
    final helper = DebouncedRealtimeHelper(onRefresh: loadComments);
    _realtime = helper;
    ref.onDispose(helper.dispose);

    final supabase = ref.read(supabaseServiceProvider);
    if (supabase.isConfigured && isUuid(_expenseId)) {
      helper.attach(
        supabase.client,
        (client, onEvent) => client
            .channel('public:comments:expense:$_expenseId')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'comments',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'expense_id',
                value: _expenseId,
              ),
              callback: (_) => onEvent(),
            ),
      );

      ref.listen<int>(
        syncStatusProvider.select((s) => s.reconnectVersion),
        (prev, next) {
          if (prev != null && next > prev) {
            helper.resubscribe();
            loadComments();
          }
        },
      );
    }

    final cache = ref.watch(localCacheServiceProvider);
    return AsyncValue.data(cache.getCachedComments(_expenseId));
  }

  Future<void> loadComments() async {
    if (!ref.mounted) return;
    if (!state.hasValue) {
      state = const AsyncValue.loading();
    }
    try {
      final repo = ref.read(expenseRepositoryProvider);
      final comments = await repo.fetchCommentsForExpense(_expenseId);
      comments.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      if (!ref.mounted) return;
      state = AsyncValue.data(comments);
    } catch (e, st) {
      if (!ref.mounted) return;
      if (!state.hasValue) {
        state = AsyncValue.error(e, st);
      }
    }
  }

  Future<TransactionComment> addComment(String content) async {
    final currentUser = ref.read(currentUserProvider);
    final repo = ref.read(expenseRepositoryProvider);

    final newComment = TransactionComment(
      id: 'comm_${DateTime.now().millisecondsSinceEpoch}',
      expenseId: _expenseId,
      userId: currentUser?.id ?? '',
      content: content,
      createdAt: DateTime.now(),
      profile: currentUser,
    );

    final saved = await repo.addComment(newComment);
    final current = state.value ?? [];
    final updated = [
      ...current.where((c) => c.id != saved.id && c.id != newComment.id),
      saved,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    state = AsyncValue.data(updated);
    return saved;
  }
}

/// Logs an audit-trail comment when an expense is edited.
Future<void> recordExpenseEditAuditComment(
  Ref ref, {
  required Expense? previous,
  required Expense saved,
  Map<String, String> memberNames = const {},
}) async {
  if (previous == null) return;
  final summary = ExpenseAuditHelper.buildEditSummary(
    before: previous,
    after: saved,
    memberNames: memberNames,
  );
  if (summary == null) return;
  try {
    await ref.read(expenseCommentsProvider(saved.id).notifier).addComment(summary);
  } catch (_) {
    // Non-fatal: the expense update itself already succeeded.
  }
}

final expenseCommentsProvider = NotifierProvider.family<
    ExpenseCommentsNotifier, AsyncValue<List<TransactionComment>>, String>(
  (expenseId) => ExpenseCommentsNotifier(expenseId),
);

// --- Expense Shortcuts ---

class ExpenseShortcutsNotifier
    extends Notifier<AsyncValue<List<ExpenseShortcut>>> {
  late final String _cohortId;

  ExpenseShortcutsNotifier(String cohortId) {
    _cohortId = cohortId;
  }

  @override
  AsyncValue<List<ExpenseShortcut>> build() {
    final cache = ref.watch(localCacheServiceProvider);
    return AsyncValue.data(cache.getCachedShortcuts(_cohortId));
  }

  Future<void> loadShortcuts() async {
    if (!ref.mounted) return;
    if (!state.hasValue) {
      state = const AsyncValue.loading();
    }
    try {
      final repo = ref.read(expenseRepositoryProvider);
      final shortcuts = await repo.fetchShortcuts(_cohortId);
      if (!ref.mounted) return;
      state = AsyncValue.data(shortcuts);
    } catch (e, st) {
      if (!ref.mounted) return;
      if (!state.hasValue) {
        state = AsyncValue.error(e, st);
      }
    }
  }

  Future<ExpenseShortcut> addShortcut(ExpenseShortcut shortcut) async {
    final repo = ref.read(expenseRepositoryProvider);
    final saved = await repo.createShortcut(shortcut);
    final current = state.value ?? [];
    state = AsyncValue.data([
      ...current.where((s) => s.id != saved.id && s.id != shortcut.id),
      saved,
    ]);
    return saved;
  }

  Future<ExpenseShortcut> updateShortcut(ExpenseShortcut shortcut) async {
    final repo = ref.read(expenseRepositoryProvider);
    final saved = await repo.updateShortcut(shortcut);
    final current = state.value ?? [];
    state = AsyncValue.data(
      current.map((s) => s.id == saved.id ? saved : s).toList(),
    );
    return saved;
  }

  Future<void> deleteShortcut(String shortcutId) async {
    final repo = ref.read(expenseRepositoryProvider);
    await repo.deleteShortcut(shortcutId, _cohortId);
    final current = state.value ?? [];
    state = AsyncValue.data(current.where((s) => s.id != shortcutId).toList());
  }
}

final expenseShortcutsProvider = NotifierProvider.family<
    ExpenseShortcutsNotifier, AsyncValue<List<ExpenseShortcut>>, String>(
  (cohortId) => ExpenseShortcutsNotifier(cohortId),
);
