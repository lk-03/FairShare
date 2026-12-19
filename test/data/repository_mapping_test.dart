import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fairshare/core/models/expense.dart';
import 'package:fairshare/core/models/group.dart';
import 'package:fairshare/core/models/need_item.dart';
import 'package:fairshare/core/models/profile.dart';
import 'package:fairshare/core/models/split.dart';
import 'package:fairshare/data/local/local_cache_service.dart';
import 'package:fairshare/data/repositories/group_repository.dart';
import 'package:fairshare/data/repositories/expense_repository.dart';
import 'package:fairshare/data/repositories/needs_repository.dart';
import 'package:fairshare/data/repositories/profile_repository.dart';
import 'package:fairshare/data/services/supabase_service.dart';

void main() {
  late SharedPreferences prefs;
  late LocalCacheService cacheService;
  late SupabaseService supabaseService;
  late ProfileRepository profileRepo;
  late GroupRepository groupRepo;
  late ExpenseRepository expenseRepo;
  late NeedsRepository needsRepo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    cacheService = LocalCacheService(prefs);
    supabaseService = SupabaseService();
    profileRepo = ProfileRepository(
      supabaseService: supabaseService,
      cacheService: cacheService,
    );
    groupRepo = GroupRepository(
      supabaseService: supabaseService,
      profileRepository: profileRepo,
      cacheService: cacheService,
    );
    expenseRepo = ExpenseRepository(
      supabaseService: supabaseService,
      profileRepository: profileRepo,
      cacheService: cacheService,
    );
    needsRepo = NeedsRepository(
      supabaseService: supabaseService,
      profileRepository: profileRepo,
      cacheService: cacheService,
    );
  });

  group('Domain & Utility Functions', () {
    test('isUuid validates standard RFC 4122 UUID strings', () {
      expect(isUuid('a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'), isTrue);
      expect(isUuid('A0EEBC99-9C0B-4EF8-BB6D-6BB9BD380A11'), isTrue);
      expect(isUuid('not-a-uuid'), isFalse);
      expect(isUuid(''), isFalse);
      expect(isUuid(null), isFalse);
    });

    test('generateInviteCode produces 6-character uppercase alphanumeric code', () {
      final code = generateInviteCode();
      expect(code.length, equals(6));
      expect(RegExp(r'^[A-Z0-9]{6}$').hasMatch(code), isTrue);
    });

    test('Group daysUntilPermanentDeletion calculates 15-day window accurately', () {
      final now = DateTime.now();
      final groupActive = Group(
        id: 'g_act',
        name: 'Active',
        createdBy: 'u_1',
        inviteCode: 'ACT123',
        createdAt: now,
        updatedAt: now,
      );
      expect(groupActive.daysUntilPermanentDeletion, equals(15));

      final groupDeleted3DaysAgo = groupActive.copyWith(
        isDeleted: true,
        deletedAt: now.subtract(const Duration(days: 3)),
      );
      expect(groupDeleted3DaysAgo.daysUntilPermanentDeletion, inInclusiveRange(11, 12));

      final groupExpired = groupActive.copyWith(
        isDeleted: true,
        deletedAt: now.subtract(const Duration(days: 16)),
      );
      expect(groupExpired.daysUntilPermanentDeletion, equals(0));
    });

    test('NeedItem isStale detects items unfulfilled for 5 or more days', () {
      final now = DateTime.now();
      final freshItem = NeedItem(
        id: 'n_fresh',
        cohortId: 'g_1',
        title: 'Milk',
        addedByUserId: 'u_1',
        createdAt: now.subtract(const Duration(days: 2)),
      );
      expect(freshItem.isStale, isFalse);

      final staleItem = NeedItem(
        id: 'n_stale',
        cohortId: 'g_1',
        title: 'Dish soap',
        addedByUserId: 'u_1',
        createdAt: now.subtract(const Duration(days: 6)),
      );
      expect(staleItem.isStale, isTrue);

      final completedOldItem = staleItem.copyWith(
        isCompleted: true,
        completedAt: now,
      );
      expect(completedOldItem.isStale, isFalse);
    });
  });

  group('Offline Repositories Integration', () {
    test('ProfileRepository updates and fetches local profile gracefully', () async {
      final profile = await profileRepo.updateProfile(
        'u_test',
        fullName: 'Bob Builder',
        vpaId: 'bob@upi',
      );
      expect(profile.fullName, equals('Bob Builder'));
      expect(profile.vpaId, equals('bob@upi'));

      final fetched = await profileRepo.fetchProfile('u_test');
      expect(fetched?.fullName, equals('Bob Builder'));
    });

    test('GroupRepository creates and updates cohorts locally', () async {
      final creator = UserProfile(
        id: 'u_owner',
        fullName: 'Group Owner',
        createdAt: DateTime.fromMillisecondsSinceEpoch(0),
      );

      final newGroup = Group(
        id: 'cohort_101',
        name: 'Weekend Trip',
        category: 'trip',
        createdBy: creator.id,
        inviteCode: 'WKND26',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final res = await groupRepo.createCohort(newGroup, creator);
      expect(res.cohort.name, equals('Weekend Trip'));
      expect(res.member.role, equals('admin'));

      // Check fetch
      final userCohorts = await groupRepo.fetchUserCohorts(creator.id);
      expect(userCohorts.cohorts.length, equals(1));
      expect(userCohorts.cohorts.first.id, equals('cohort_101'));

      // Archive toggle
      await groupRepo.toggleArchiveCohort('cohort_101', true);
      final afterArchive = await groupRepo.fetchUserCohorts(creator.id);
      expect(afterArchive.cohorts.first.isArchived, isTrue);

      // Soft delete
      await groupRepo.deleteCohort('cohort_101');
      final afterDelete = await groupRepo.fetchUserCohorts(creator.id);
      expect(afterDelete.cohorts.first.isDeleted, isTrue);

      // Restore
      await groupRepo.restoreDeletedCohort('cohort_101');
      final afterRestore = await groupRepo.fetchUserCohorts(creator.id);
      expect(afterRestore.cohorts.first.isDeleted, isFalse);
    });

    test('ExpenseRepository creates and fetches expenses locally', () async {
      final expense = Expense(
        id: 'exp_55',
        cohortId: 'cohort_101',
        title: 'Fuel',
        totalAmount: 2400.0,
        paidByUserId: 'u_owner',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final saved = await expenseRepo.createExpense(expense);
      expect(saved.title, equals('Fuel'));

      final expenses = await expenseRepo.fetchExpensesForCohort('cohort_101');
      expect(expenses.length, equals(1));
      expect(expenses.first.totalAmount, equals(2400.0));

      await expenseRepo.deleteExpense('exp_55', 'cohort_101');
      final afterDelete = await expenseRepo.fetchExpensesForCohort('cohort_101');
      expect(afterDelete, isEmpty);
    });

    test('NeedsRepository creates, toggles and deletes checklist items locally', () async {
      final item = NeedItem(
        id: 'need_77',
        cohortId: 'cohort_101',
        title: 'Snacks',
        addedByUserId: 'u_owner',
        createdAt: DateTime.now(),
      );

      final saved = await needsRepo.createSharedListItem(item);
      expect(saved.title, equals('Snacks'));
      expect(saved.isCompleted, isFalse);

      await needsRepo.toggleSharedListItem('need_77', 'cohort_101', true);
      final items = await needsRepo.fetchSharedListItems('cohort_101');
      expect(items.first.isCompleted, isTrue);

      await needsRepo.deleteSharedListItem('need_77', 'cohort_101');
      final afterDelete = await needsRepo.fetchSharedListItems('cohort_101');
      expect(afterDelete, isEmpty);
    });

    test('buildBatchExpensePayload persists created_at, shares/adjustment meta, shadow splits, and friendship_id cleanly', () {
      const uid1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
      const uid2 = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
      const friendShipId = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
      final customDate = DateTime(2026, 9, 15, 14, 30);

      final exp = Expense(
        id: 'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
        cohortId: '',
        friendshipId: friendShipId,
        title: 'Backdated Concert',
        category: 'event',
        totalAmount: 300.0,
        paidByUserId: uid1,
        payers: const [ExpensePayer(userId: uid1, amount: 300.0)],
        splitType: SplitType.shares,
        splits: const [
          ExpenseSplit(userId: uid1, amount: 200.0, shares: 2.0),
          ExpenseSplit(userId: uid2, amount: 100.0, shares: 1.0),
        ],
        createdAt: customDate,
        updatedAt: customDate,
      );

      final built = ExpenseRepository.buildBatchExpensePayload(
        exp: exp,
        cohortId: '',
        friendshipId: friendShipId,
        proxyUserId: uid1,
        validMemberUserIds: {uid1, uid2},
        preserveSplitType: true,
      );

      expect(built.expenseRow['friendship_id'], friendShipId);
      expect(built.expenseRow.containsKey('cohort_id'), isFalse);
      expect(built.expenseRow['split_type'], 'shares');
      expect(built.expenseRow['created_at'], customDate.toIso8601String());
      expect(
        (built.expenseRow['notes'] as String).contains('[FS_SPLIT_META:'),
        isTrue,
      );

      final rehydrated = Expense.fromJson({
        ...built.expenseRow,
        'splits': built.splitRows,
      });
      expect(rehydrated.splitType, SplitType.shares);
      expect(rehydrated.splits[0].shares, 2.0);
      expect(rehydrated.splits[1].shares, 1.0);
      expect(rehydrated.notes, isNull);

      // Verify [FS_SPLIT_TYPE: shares] fallback tag restores splitType cleanly
      final fallbackRehydrated = Expense.fromJson({
        ...built.expenseRow,
        'split_type': 'exact',
        'notes': '${built.expenseRow['notes']}\n[FS_SPLIT_TYPE: shares]',
        'splits': built.splitRows,
      });
      expect(fallbackRehydrated.splitType, SplitType.shares);
      expect(fallbackRehydrated.notes, isNull);
    });
  });

  group('Atomic Expense Writes & Offline Upload Blocking', () {
    const cohortId = '11111111-1111-4111-8111-111111111111';
    const uid1 = '22222222-2222-4222-8222-222222222222';
    const uid2 = '33333333-3333-4333-8333-333333333333';
    const expId = '44444444-4444-4444-8444-444444444444';

    test('rejects positive cloud expense with empty splits before network or cache write',
        () async {
      bool rpcCalled = false;
      final repo = ExpenseRepository(
        supabaseService: supabaseService,
        profileRepository: profileRepo,
        cacheService: cacheService,
        isConfiguredOverride: true,
        rpcExecutorOverride: (_, _) async {
          rpcCalled = true;
          return {};
        },
      );

      final invalidExpense = Expense(
        id: 'exp_empty',
        cohortId: cohortId,
        title: 'Broken Split',
        totalAmount: 130.0,
        paidByUserId: uid1,
        splits: const [],
        createdAt: DateTime(2026, 12, 17),
        updatedAt: DateTime(2026, 12, 17),
      );

      await expectLater(
        repo.createExpense(invalidExpense),
        throwsA(
          isA<ExpenseSyncException>().having(
            (e) => e.message,
            'message',
            contains('without split details'),
          ),
        ),
      );
      expect(rpcCalled, isFalse);
      expect(cacheService.getCachedExpenses(cohortId), isEmpty);
    });

    test('cloud createExpense calls create_expense_with_splits RPC atomically',
        () async {
      String? calledFn;
      Map<String, dynamic>? calledParams;

      final repo = ExpenseRepository(
        supabaseService: supabaseService,
        profileRepository: profileRepo,
        cacheService: cacheService,
        isConfiguredOverride: true,
        memberResolverOverride: (_, _) async => (
          currentUserId: uid1,
          validMemberUserIds: {uid1, uid2},
        ),
        rpcExecutorOverride: (fn, params) async {
          calledFn = fn;
          calledParams = params;
          final expPayload =
              Map<String, dynamic>.from(params['p_expense'] as Map);
          return {
            ...expPayload,
            'id': expId,
          };
        },
      );

      final exp = Expense(
        id: 'exp_temp_1',
        cohortId: cohortId,
        title: 'baavas',
        totalAmount: 130.0,
        paidByUserId: uid1,
        splits: const [
          ExpenseSplit(userId: uid1, amount: 65.0),
          ExpenseSplit(userId: uid2, amount: 65.0),
        ],
        createdAt: DateTime(2026, 12, 17),
        updatedAt: DateTime(2026, 12, 17),
      );

      final saved = await repo.createExpense(exp);
      expect(calledFn, 'create_expense_with_splits');
      expect((calledParams!['p_splits'] as List).length, 2);
      expect(saved.id, expId);
      expect(saved.splits.length, 2);

      final cached = cacheService.getCachedExpenses(cohortId);
      expect(cached.length, 1);
      expect(cached.first.id, expId);
    });

    test('cloud createExpense blocks offline failure and does not pollute cache',
        () async {
      final repo = ExpenseRepository(
        supabaseService: supabaseService,
        profileRepository: profileRepo,
        cacheService: cacheService,
        isConfiguredOverride: true,
        memberResolverOverride: (_, _) async => (
          currentUserId: uid1,
          validMemberUserIds: {uid1, uid2},
        ),
        rpcExecutorOverride: (_, _) async {
          throw Exception('SocketException: Failed host lookup');
        },
      );

      final exp = Expense(
        id: 'exp_temp_offline',
        cohortId: cohortId,
        title: 'Offline Dinner',
        totalAmount: 200.0,
        paidByUserId: uid1,
        splits: const [
          ExpenseSplit(userId: uid1, amount: 100.0),
          ExpenseSplit(userId: uid2, amount: 100.0),
        ],
        createdAt: DateTime(2026, 12, 17),
        updatedAt: DateTime(2026, 12, 17),
      );

      await expectLater(
        repo.createExpense(exp),
        throwsA(
          isA<ExpenseSyncException>()
              .having((e) => e.isOffline, 'isOffline', isTrue)
              .having((e) => e.message, 'message', contains('No internet')),
        ),
      );
      expect(cacheService.getCachedExpenses(cohortId), isEmpty);
    });

    test('cloud updateExpense calls update_expense_with_splits and handles shares fallback',
        () async {
      final existing = Expense(
        id: expId,
        cohortId: cohortId,
        title: 'baavas',
        totalAmount: 130.0,
        paidByUserId: uid1,
        splitType: SplitType.shares,
        splits: const [
          ExpenseSplit(userId: uid1, amount: 65.0, shares: 1.0),
          ExpenseSplit(userId: uid2, amount: 65.0, shares: 1.0),
        ],
        createdAt: DateTime(2026, 12, 17),
        updatedAt: DateTime(2026, 12, 17),
      );
      await cacheService.saveExpenses(cohortId, [existing]);

      int callCount = 0;
      final repo = ExpenseRepository(
        supabaseService: supabaseService,
        profileRepository: profileRepo,
        cacheService: cacheService,
        isConfiguredOverride: true,
        memberResolverOverride: (_, _) async => (
          currentUserId: uid1,
          validMemberUserIds: {uid1, uid2},
        ),
        rpcExecutorOverride: (fn, params) async {
          expect(fn, 'update_expense_with_splits');
          expect(params['p_expense_id'], expId);
          callCount++;
          final expPayload =
              Map<String, dynamic>.from(params['p_expense'] as Map);
          if (callCount == 1 && expPayload['split_type'] == 'shares') {
            throw Exception('violates check constraint "expenses_split_type_check"');
          }
          return {
            ...expPayload,
            'id': expId,
            'cohort_id': cohortId,
          };
        },
      );

      final updated = await repo.updateExpense(existing.copyWith(totalAmount: 150.0));
      expect(callCount, 2);
      expect(updated.totalAmount, 150.0);
      expect(updated.splitType, SplitType.shares);
      expect(cacheService.getCachedExpenses(cohortId).first.totalAmount, 150.0);
    });
  });

  group('Paginated History Fetch & Offline Cache Reporting', () {
    const cohortId = '11111111-1111-4111-8111-111111111111';
    const friendshipId = '99999999-9999-4999-8999-999999999999';
    const uid1 = '22222222-2222-4222-8222-222222222222';
    const uid2 = '33333333-3333-4333-8333-333333333333';

    test('fetchExpensesForCohort paginates expenses and chunks splits past page limits',
        () async {
      final allExpenses = List.generate(5, (i) {
        final id = '00000000-0000-4000-8000-00000000000$i';
        return {
          'id': id,
          'cohort_id': cohortId,
          'title': 'Expense $i',
          'category': 'dining',
          'total_amount': 100.0 + i,
          'currency': 'INR',
          'paid_by_user_id': uid1,
          'split_type': 'equal',
          'created_at': DateTime(2026, 12, 18 - i).toIso8601String(),
          'updated_at': DateTime(2026, 12, 18 - i).toIso8601String(),
        };
      });

      final allSplits = <Map<String, dynamic>>[];
      for (int i = 0; i < 5; i++) {
        final expId = '00000000-0000-4000-8000-00000000000$i';
        allSplits.add({
          'id': 'sp_${i}_1',
          'expense_id': expId,
          'user_id': uid1,
          'amount': (100.0 + i) / 2,
        });
        allSplits.add({
          'id': 'sp_${i}_2',
          'expense_id': expId,
          'user_id': uid2,
          'amount': (100.0 + i) / 2,
        });
      }

      final List<(int, int)> expenseRanges = [];
      final List<(int, int, int)> splitCalls = [];
      bool? lastOffline;

      final repo = ExpenseRepository(
        supabaseService: supabaseService,
        profileRepository: profileRepo,
        cacheService: cacheService,
        isConfiguredOverride: true,
        expensePageSize: 2,
        splitExpenseIdChunkSize: 2,
        splitPageSize: 2,
        onSyncStatus: ({required bool isOffline, String? message}) {
          lastOffline = isOffline;
        },
        expensePageFetcherOverride: (col, val, start, end) async {
          expect(col, 'cohort_id');
          expect(val, cohortId);
          expenseRanges.add((start, end));
          if (start >= allExpenses.length) return [];
          final sliceEnd = (end + 1) > allExpenses.length
              ? allExpenses.length
              : (end + 1);
          return allExpenses.sublist(start, sliceEnd);
        },
        splitPageFetcherOverride: (ids, start, end) async {
          splitCalls.add((ids.length, start, end));
          final matching = allSplits
              .where((s) => ids.contains(s['expense_id']))
              .toList();
          if (start >= matching.length) return [];
          final sliceEnd =
              (end + 1) > matching.length ? matching.length : (end + 1);
          return matching.sublist(start, sliceEnd);
        },
      );

      final result = await repo.fetchExpensesForCohort(cohortId);
      expect(result.length, 5);
      expect(expenseRanges, [(0, 1), (2, 3), (4, 5)]);
      expect(splitCalls.length, greaterThanOrEqualTo(3));
      for (final exp in result) {
        expect(exp.splits.length, 2);
      }
      expect(lastOffline, isFalse);
      expect(cacheService.getCachedExpenses(cohortId).length, 5);
    });

    test('fetchExpensesForCohort returns cached expenses and marks offline on failure',
        () async {
      final cachedExp = Expense(
        id: '00000000-0000-4000-8000-000000000099',
        cohortId: cohortId,
        title: 'Cached Dinner',
        totalAmount: 420.0,
        paidByUserId: uid1,
        splits: const [
          ExpenseSplit(userId: uid1, amount: 210.0),
          ExpenseSplit(userId: uid2, amount: 210.0),
        ],
        createdAt: DateTime(2026, 12, 17),
        updatedAt: DateTime(2026, 12, 17),
      );
      await cacheService.saveExpenses(cohortId, [cachedExp]);

      bool? lastOffline;
      String? lastMessage;

      final repo = ExpenseRepository(
        supabaseService: supabaseService,
        profileRepository: profileRepo,
        cacheService: cacheService,
        isConfiguredOverride: true,
        onSyncStatus: ({required bool isOffline, String? message}) {
          lastOffline = isOffline;
          lastMessage = message;
        },
        expensePageFetcherOverride: (_, _, _, _) async {
          throw Exception('SocketException: Network is unreachable');
        },
      );

      final result = await repo.fetchExpensesForCohort(cohortId);
      expect(result.length, 1);
      expect(result.first.title, 'Cached Dinner');
      expect(lastOffline, isTrue);
      expect(lastMessage, contains('No internet connection'));
    });

    test('fetchExpensesForFriend returns cached expenses and marks offline on failure',
        () async {
      final cachedFriendExp = Expense(
        id: '00000000-0000-4000-8000-000000000088',
        cohortId: '',
        friendshipId: friendshipId,
        title: '1-on-1 Coffee',
        totalAmount: 180.0,
        paidByUserId: uid1,
        splits: const [
          ExpenseSplit(userId: uid1, amount: 90.0),
          ExpenseSplit(userId: uid2, amount: 90.0),
        ],
        createdAt: DateTime(2026, 12, 17),
        updatedAt: DateTime(2026, 12, 17),
      );
      await cacheService.saveFriendExpenses(friendshipId, [cachedFriendExp]);

      bool? lastOffline;
      final repo = ExpenseRepository(
        supabaseService: supabaseService,
        profileRepository: profileRepo,
        cacheService: cacheService,
        isConfiguredOverride: true,
        onSyncStatus: ({required bool isOffline, String? message}) {
          lastOffline = isOffline;
        },
        expensePageFetcherOverride: (_, _, _, _) async {
          throw Exception('ClientException: Failed to fetch');
        },
      );

      final result = await repo.fetchExpensesForFriend(friendshipId);
      expect(result.length, 1);
      expect(result.first.title, '1-on-1 Coffee');
      expect(lastOffline, isTrue);
    });
  });
}
