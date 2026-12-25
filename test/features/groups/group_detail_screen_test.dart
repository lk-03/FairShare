import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fairshare/config/theme/app_theme.dart';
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
import 'package:fairshare/features/groups/presentation/screens/group_detail_screen.dart';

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

  final memberAlex = GroupMember(
    id: 'gm_1',
    cohortId: 'cohort_test_1',
    userId: 'user_1',
    role: 'admin',
    joinedAt: DateTime(2026, 1, 1),
    profile: testUser,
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

  testWidgets('GroupDetailScreen renders header, balance hero, member rail, and debts',
      (tester) async {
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
          home: const GroupDetailScreen(groupId: 'cohort_test_1'),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Verify Group Name & category
    expect(find.text('Flat 402 - Bangalore'), findsWidgets);
    expect(find.text('House'), findsOneWidget);

    // Verify Balance hero
    expect(find.text('YOUR GROUP BALANCE'), findsOneWidget);
    expect(find.text('+₹600.00'), findsWidgets);
    expect(find.text('You are owed ₹600.00 in total'), findsOneWidget);

    // Verify Foldable Member Rail
    expect(find.text('MEMBERS (2)'), findsOneWidget);
    expect(find.text('Tap to expand'), findsOneWidget);

    // Tap to expand members rail
    await tester.tap(find.text('MEMBERS (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Tap to expand'), findsNothing);
    expect(find.text('Admin'), findsOneWidget);
    expect(find.text('Sam Altman'), findsOneWidget);

    // Tap again to fold
    await tester.tap(find.text('MEMBERS (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Tap to expand'), findsOneWidget);

    // Verify Debts to Settle: Sam Altman owes You ₹600.00
    expect(find.text('DEBTS TO SETTLE'), findsOneWidget);
    expect(find.text('Settle Up'), findsOneWidget);

    // Verify Expenses timeline & resolved payer label & inverted trailing column
    expect(find.text('EXPENSES (1)'), findsOneWidget);
    expect(find.text('Weekly Groceries & Supplies'), findsOneWidget);
    expect(find.textContaining('Paid by You'), findsOneWidget);
    expect(find.textContaining('total ₹1,200.00'), findsOneWidget);
    expect(find.text('Add Expense'), findsOneWidget);

    // Top bar keeps only the 3-dot menu (no inline QR/Settings/Add-Friends icons)
    expect(find.byIcon(Icons.more_vert_rounded), findsOneWidget);
    expect(find.byIcon(Icons.qr_code_rounded), findsNothing);
    expect(find.byIcon(Icons.settings_outlined), findsNothing);
    expect(find.byIcon(Icons.person_add_alt_1_rounded), findsNothing);
  });

  testWidgets('GroupDetailScreen allows swiping horizontally across tabs',
      (tester) async {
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
          home: const GroupDetailScreen(groupId: 'cohort_test_1'),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Verify Tab 0 is initially visible
    expect(find.text('YOUR GROUP BALANCE'), findsOneWidget);

    // Swipe left to go to Tab 1 (Spendings)
    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();

    // Tab 1 (Spendings) should now be active
    expect(find.text('GROUP SPENDINGS OVERVIEW'), findsOneWidget);

    // Swipe left again to go to Tab 2 (House Cart)
    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();

    // Tab 2 (House Cart) should now be active
    expect(find.text('Add needed item (e.g. Milk, Bread)...'), findsOneWidget);

    // Swipe right to go back to Tab 1
    await tester.drag(find.byType(PageView), const Offset(500, 0));
    await tester.pumpAndSettle();

    expect(find.text('GROUP SPENDINGS OVERVIEW'), findsOneWidget);
  });

  testWidgets('GroupDetailScreen auto-opens ExpenseDetailsSheet when initialExpenseId is set',
      (tester) async {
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
          home: const GroupDetailScreen(
            groupId: 'cohort_test_1',
            initialExpenseId: 'exp_test_1',
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // ExpenseDetailsSheet opens automatically for the targeted expense
    expect(find.text('Expense Details'), findsOneWidget);
    expect(find.text('SPLIT BREAKDOWN (EQUAL)'), findsOneWidget);
  });

  testWidgets('GroupDetailScreen supports ledger search/filter bar and 1-tap due shortcut logging',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);
    final mockExpenses = _MockExpenses(
      'cohort_test_1',
      [
        testExpense,
        Expense(
          id: 'exp_2',
          cohortId: 'cohort_test_1',
          title: 'Airport Uber',
          category: 'transport',
          totalAmount: 450,
          paidByUserId: 'user_sam',
          payers: const [ExpensePayer(userId: 'user_sam', amount: 450)],
          splitType: SplitType.equal,
          splits: const [
            ExpenseSplit(userId: 'user_1', amount: 225),
            ExpenseSplit(userId: 'user_sam', amount: 225),
          ],
          createdAt: DateTime(2026, 1, 2),
          updatedAt: DateTime(2026, 1, 2),
        ),
        Expense(
          id: 'exp_3',
          cohortId: 'cohort_test_1',
          title: 'Settled Rent',
          category: 'settlement',
          totalAmount: 300,
          paidByUserId: 'user_sam',
          payers: const [ExpensePayer(userId: 'user_sam', amount: 300)],
          splitType: SplitType.equal,
          splits: const [ExpenseSplit(userId: 'user_1', amount: 300)],
          createdAt: DateTime(2026, 1, 3),
          updatedAt: DateTime(2026, 1, 3),
        ),
        Expense(
          id: 'exp_4',
          cohortId: 'cohort_test_1',
          title: 'Midnight Coffee',
          category: 'dining',
          totalAmount: 180,
          paidByUserId: 'user_1',
          payers: const [ExpensePayer(userId: 'user_1', amount: 180)],
          splitType: SplitType.equal,
          splits: const [
            ExpenseSplit(userId: 'user_1', amount: 90),
            ExpenseSplit(userId: 'user_sam', amount: 90),
          ],
          createdAt: DateTime(2026, 1, 4),
          updatedAt: DateTime(2026, 1, 4),
        ),
      ],
    );
    final dueShortcut = ExpenseShortcut(
      id: 'short_due_1',
      cohortId: 'cohort_test_1',
      title: 'Water Cans',
      category: 'groceries',
      amount: 120,
      paidByUserId: 'user_1',
      splitType: 'equal',
      recurrenceCadence: 'weekly',
      nextDueAt: DateTime.now().subtract(const Duration(days: 1)),
      createdAt: DateTime(2026, 1, 1),
    );
    final mockShortcuts = _MockShortcuts('cohort_test_1', [dueShortcut]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUser(testUser)),
          groupsProvider.overrideWith(() => _MockGroups([testGroup])),
          groupExpensesProvider('cohort_test_1').overrideWith(() => mockExpenses),
          expenseShortcutsProvider('cohort_test_1')
              .overrideWith(() => mockShortcuts),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const GroupDetailScreen(groupId: 'cohort_test_1'),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Quick Shortcuts bar & DUE badge visible
    expect(find.text('QUICK SHORTCUTS'), findsOneWidget);
    expect(find.text('1 DUE'), findsOneWidget);
    expect(find.text('Water Cans'), findsOneWidget);

    // Search bar auto-appears when >3 expenses exist
    expect(find.text('EXPENSES (4)'), findsOneWidget);
    final searchField = find.byType(TextField);
    await tester.ensureVisible(searchField);
    await tester.enterText(searchField, 'Uber');
    await tester.pumpAndSettle();

    expect(find.text('EXPENSES (1 OF 4)'), findsOneWidget);

    // Reset filter and verify count restores
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(find.text('EXPENSES (4)'), findsOneWidget);

    // Log the recurring shortcut in 1 tap -> creates expense + advances nextDueAt
    await tester.ensureVisible(find.text('Water Cans'));
    await tester.tap(find.text('Water Cans'));
    await tester.pumpAndSettle();
    expect(find.text('Log Now'), findsOneWidget);
    await tester.tap(find.text('Log Now'));
    await tester.pumpAndSettle();

    expect(mockExpenses.addedExpenses.length, 1);
    expect(mockExpenses.addedExpenses.single.title, 'Water Cans');
    expect(mockShortcuts.updatedShortcuts.length, 1);
    expect(
      mockShortcuts.updatedShortcuts.single.nextDueAt!.isAfter(DateTime.now()),
      isTrue,
    );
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
  final List<Expense> addedExpenses = [];
  _MockExpenses(super.cohortId, this._expenses);

  @override
  AsyncValue<List<Expense>> build() => AsyncValue.data(_expenses);

  @override
  Future<void> loadExpenses() async {}

  @override
  Future<Expense> addExpense(Expense expense) async {
    addedExpenses.add(expense);
    state = AsyncValue.data([expense, ..._expenses, ...addedExpenses.skip(1)]);
    return expense;
  }
}

class _MockShortcuts extends ExpenseShortcutsNotifier {
  final List<ExpenseShortcut> _shortcuts;
  final List<ExpenseShortcut> updatedShortcuts = [];
  _MockShortcuts(super.cohortId, this._shortcuts);

  @override
  AsyncValue<List<ExpenseShortcut>> build() => AsyncValue.data(_shortcuts);

  @override
  Future<void> loadShortcuts() async {}

  @override
  Future<ExpenseShortcut> updateShortcut(ExpenseShortcut shortcut) async {
    updatedShortcuts.add(shortcut);
    state = AsyncValue.data([shortcut]);
    return shortcut;
  }
}
