import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fairshare/config/theme/app_theme.dart';
import 'package:fairshare/core/models/comment.dart';
import 'package:fairshare/core/models/expense.dart';
import 'package:fairshare/core/models/expense_shortcut.dart';
import 'package:fairshare/core/models/group.dart';
import 'package:fairshare/core/models/group_member.dart';
import 'package:fairshare/core/models/profile.dart';
import 'package:fairshare/core/models/split.dart';
import 'package:fairshare/data/local/local_cache_service.dart';
import 'package:fairshare/data/providers/auth_provider.dart';
import 'package:fairshare/data/providers/expenses_provider.dart';
import 'package:fairshare/data/providers/groups_provider.dart';
import 'package:fairshare/features/expenses/presentation/widgets/expense_details_sheet.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  final testUser = UserProfile(
    id: 'user_1',
    email: 'alex@fairshare.app',
    fullName: 'Alex Vance',
    createdAt: DateTime(2026, 1, 1),
  );

  final memberAlex = GroupMember(
    id: 'gm_1',
    cohortId: 'cohort_test_1',
    userId: 'user_1',
    role: 'admin',
    joinedAt: DateTime(2026, 1, 1),
    profile: testUser,
  );

  final memberSam = GroupMember(
    id: 'gm_2',
    cohortId: 'cohort_test_1',
    userId: 'user_sam',
    role: 'member',
    joinedAt: DateTime(2026, 1, 1),
    profile: UserProfile(
      id: 'user_sam',
      fullName: 'Sam Altman',
      email: 'sam@fairshare.app',
      createdAt: DateTime(2026, 1, 1),
    ),
  );

  final testGroup = Group(
    id: 'cohort_test_1',
    name: 'Flat 402 - Bangalore',
    description: 'Roommate splits',
    category: 'house',
    currency: 'INR',
    createdBy: 'user_1',
    inviteCode: 'FLAT402',
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
    members: [memberAlex, memberSam],
  );

  final testExpense = Expense(
    id: 'exp_test_1',
    cohortId: 'cohort_test_1',
    title: 'Weekly Groceries & Supplies',
    category: 'dining',
    totalAmount: 1200.0,
    paidByUserId: 'user_1',
    paidByName: 'Alex Vance',
    splitType: SplitType.equal,
    splits: const [
      ExpenseSplit(userId: 'user_1', amount: 600.0),
      ExpenseSplit(userId: 'user_sam', amount: 600.0),
    ],
    createdAt: DateTime(2026, 1, 2),
    updatedAt: DateTime(2026, 1, 2),
  );

  testWidgets('ExpenseDetailsSheet renders expense info and splits', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUser(testUser)),
          groupsProvider.overrideWith(() => _MockGroups([testGroup])),
          groupExpensesProvider('cohort_test_1')
              .overrideWith(() => _MockExpenses('cohort_test_1', [testExpense])),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: ExpenseDetailsSheet(
              cohortId: 'cohort_test_1',
              expense: testExpense,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Verify header
    expect(find.text('Expense Details'), findsOneWidget);

    // Verify title and amount
    expect(find.text('Weekly Groceries & Supplies'), findsOneWidget);
    expect(find.text('₹1,200.00'), findsOneWidget);

    // Verify Paid By
    expect(find.text('Paid by You'), findsOneWidget);

    // Verify Splits breakdown
    expect(find.text('SPLIT BREAKDOWN (EQUAL)'), findsOneWidget);
    expect(find.text('Sam Altman'), findsOneWidget);
    expect(find.text('₹600.00'), findsWidgets);
  });

  testWidgets('ExpenseDetailsSheet watches live provider splits and shows share counts cleanly',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    final staleSnapshot = testExpense.copyWith(
      totalAmount: 230.0,
      splitType: SplitType.shares,
      splits: const [ExpenseSplit(userId: 'user_sam', amount: 100.0)],
    );

    final updatedExpense = testExpense.copyWith(
      totalAmount: 300.0,
      splitType: SplitType.shares,
      splits: const [
        ExpenseSplit(userId: 'user_1', amount: 200.0, shares: 2.0),
        ExpenseSplit(userId: 'user_sam', amount: 100.0, shares: 1.0),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUser(testUser)),
          groupsProvider.overrideWith(() => _MockGroups([testGroup])),
          groupExpensesProvider('cohort_test_1')
              .overrideWith(() => _MockExpenses('cohort_test_1', [updatedExpense])),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: ExpenseDetailsSheet(
              cohortId: 'cohort_test_1',
              expense: staleSnapshot,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Renders live updated data (not stale ₹230 / single ₹100 split)
    expect(find.text('₹300.00'), findsOneWidget);
    expect(find.text('SPLIT BREAKDOWN (SHARES)'), findsOneWidget);
    expect(find.textContaining('2 shares'), findsOneWidget);
    expect(find.text('1 share'), findsOneWidget);
    expect(find.text('₹200.00'), findsOneWidget);
    expect(find.text('₹100.00'), findsOneWidget);
  });

  testWidgets('ExpenseDetailsSheet displays missing-splits warning when splits are empty',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    final missingSplitsExpense = testExpense.copyWith(
      title: 'baavas',
      totalAmount: 130.0,
      splits: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUser(testUser)),
          groupsProvider.overrideWith(() => _MockGroups([testGroup])),
          groupExpensesProvider('cohort_test_1').overrideWith(
            () => _MockExpenses('cohort_test_1', [missingSplitsExpense]),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: ExpenseDetailsSheet(
              cohortId: 'cohort_test_1',
              expense: missingSplitsExpense,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(
      find.text(
        'Split details are missing for this expense. Tap Edit to assign who owes.',
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextButton, 'Edit'), findsOneWidget);
  });

  testWidgets('ExpenseDetailsSheet triggers loadComments on mount and renders peer comments',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    final peerComment = TransactionComment(
      id: 'comm_peer_1',
      expenseId: 'exp_test_1',
      userId: 'user_sam',
      content: 'Yep you owe half of this!',
      createdAt: DateTime(2026, 1, 2, 10, 0),
    );
    final mockCommentsNotifier = _MockExpenseComments('exp_test_1', [peerComment]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUser(testUser)),
          groupsProvider.overrideWith(() => _MockGroups([testGroup])),
          groupExpensesProvider('cohort_test_1').overrideWith(
            () => _MockExpenses('cohort_test_1', [testExpense]),
          ),
          expenseCommentsProvider('exp_test_1').overrideWith(
            () => mockCommentsNotifier,
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: ExpenseDetailsSheet(
              cohortId: 'cohort_test_1',
              expense: testExpense,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(mockCommentsNotifier.loadCalled, isTrue);
    expect(find.text('DISCUSSION & NOTES (1)'), findsOneWidget);
    expect(find.text('Sam Altman'), findsWidgets);
    expect(
      find.text('Yep you owe half of this!', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('ExpenseDetailsSheet renders shadow participants as (former) and saves recurring shortcut',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);
    final mockShortcuts = _MockExpenseShortcuts('cohort_test_1', []);
    final shadowExpense = Expense(
      id: 'exp_shadow_1',
      cohortId: 'cohort_test_1',
      title: 'Airport Cab',
      category: 'transport',
      totalAmount: 500,
      paidByUserId: 'shadow_keith james',
      payers: const [ExpensePayer(userId: 'shadow_keith james', amount: 500)],
      splitType: SplitType.equal,
      splits: const [
        ExpenseSplit(userId: 'user_1', amount: 250),
        ExpenseSplit(userId: 'shadow_keith james', amount: 250),
      ],
      createdAt: DateTime(2026, 1, 2),
      updatedAt: DateTime(2026, 1, 2),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUser(testUser)),
          groupsProvider.overrideWith(() => _MockGroups([testGroup])),
          groupExpensesProvider('cohort_test_1')
              .overrideWith(() => _MockExpenses('cohort_test_1', [shadowExpense])),
          expenseCommentsProvider('exp_shadow_1')
              .overrideWith(() => _MockExpenseComments('exp_shadow_1', [])),
          expenseShortcutsProvider('cohort_test_1')
              .overrideWith(() => mockShortcuts),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: ExpenseDetailsSheet(
              cohortId: 'cohort_test_1',
              expense: shadowExpense,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Both payer summary and split breakdown show named "(former)" label
    expect(find.textContaining('keith james (former)'), findsWidgets);

    // Save as recurring shortcut via header bolt icon
    await tester.tap(find.byTooltip('Save as Shortcut'));
    await tester.pumpAndSettle();

    expect(find.text('Save as Shortcut'), findsOneWidget);
    await tester.tap(find.text('Weekly'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(mockShortcuts.addedShortcuts.length, 1);
    expect(mockShortcuts.addedShortcuts.single.title, 'Airport Cab');
    expect(mockShortcuts.addedShortcuts.single.recurrenceCadence, 'weekly');
    expect(mockShortcuts.addedShortcuts.single.nextDueAt, isNotNull);
  });

  testWidgets('ExpenseDetailsSheet displays Added by creator and chronological edit audit comments',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    final trackedExpense = testExpense.copyWith(
      createdByUserId: 'user_sam',
      createdByName: 'Sam Altman',
    );

    final outOfOrderComments = [
      TransactionComment(
        id: 'comm_later',
        expenseId: 'exp_test_1',
        userId: 'user_1',
        content: 'Looks good now!',
        createdAt: DateTime(2026, 1, 2, 12, 0),
      ),
      TransactionComment(
        id: 'comm_audit',
        expenseId: 'exp_test_1',
        userId: 'user_sam',
        content: '[FS_AUDIT] Edited: amount ₹1,000.00 → ₹1,200.00',
        createdAt: DateTime(2026, 1, 2, 11, 0),
      ),
      TransactionComment(
        id: 'comm_first',
        expenseId: 'exp_test_1',
        userId: 'user_1',
        content: 'Initial bill was 1000',
        createdAt: DateTime(2026, 1, 2, 10, 0),
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUser(testUser)),
          groupsProvider.overrideWith(() => _MockGroups([testGroup])),
          groupExpensesProvider('cohort_test_1')
              .overrideWith(() => _MockExpenses('cohort_test_1', [trackedExpense])),
          expenseCommentsProvider('exp_test_1')
              .overrideWith(() => _MockExpenseComments('exp_test_1', outOfOrderComments)),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: ExpenseDetailsSheet(
              cohortId: 'cohort_test_1',
              expense: trackedExpense,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Added by Sam Altman'), findsOneWidget);
    expect(find.text('Sam Altman edited'), findsOneWidget);
    expect(find.text('amount ₹1,000.00 → ₹1,200.00'), findsOneWidget);

    // Verify chronological vertical ordering: first comment < audit entry < later reply
    final firstY = tester.getTopLeft(find.text('Initial bill was 1000', findRichText: true)).dy;
    final auditY = tester.getTopLeft(find.text('Sam Altman edited')).dy;
    final laterY = tester.getTopLeft(find.text('Looks good now!', findRichText: true)).dy;
    expect(firstY, lessThan(auditY));
    expect(auditY, lessThan(laterY));
  });
}

class _MockCurrentUser extends CurrentUserNotifier {
  final UserProfile _user;
  _MockCurrentUser(this._user);

  @override
  UserProfile? build() => _user;
}

class _MockGroups extends GroupsNotifier {
  final List<Group> _groups;
  _MockGroups(this._groups);

  @override
  AsyncValue<List<Group>> build() => AsyncValue.data(_groups);

  @override
  Future<void> loadUserGroups() async {}
}

class _MockExpenses extends GroupExpensesNotifier {
  final List<Expense> _expenses;
  _MockExpenses(super.cohortId, this._expenses);

  @override
  AsyncValue<List<Expense>> build() => AsyncValue.data(_expenses);

  @override
  Future<void> loadExpenses() async {}
}

class _MockExpenseComments extends ExpenseCommentsNotifier {
  final List<TransactionComment> _loadedComments;
  bool loadCalled = false;

  _MockExpenseComments(super.expenseId, this._loadedComments);

  @override
  AsyncValue<List<TransactionComment>> build() => const AsyncValue.data([]);

  @override
  Future<void> loadComments() async {
    loadCalled = true;
    state = AsyncValue.data(_loadedComments);
  }
}

class _MockExpenseShortcuts extends ExpenseShortcutsNotifier {
  final List<ExpenseShortcut> _initial;
  final List<ExpenseShortcut> addedShortcuts = [];

  _MockExpenseShortcuts(super.cohortId, this._initial);

  @override
  AsyncValue<List<ExpenseShortcut>> build() => AsyncValue.data(_initial);

  @override
  Future<void> loadShortcuts() async {}

  @override
  Future<ExpenseShortcut> addShortcut(ExpenseShortcut shortcut) async {
    addedShortcuts.add(shortcut);
    state = AsyncValue.data([..._initial, ...addedShortcuts]);
    return shortcut;
  }
}
