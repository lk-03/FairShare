import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fairshare/config/theme/app_theme.dart';
import 'package:fairshare/core/models/expense.dart';
import 'package:fairshare/core/models/group.dart';
import 'package:fairshare/core/models/group_member.dart';
import 'package:fairshare/core/models/need_item.dart';
import 'package:fairshare/core/models/profile.dart';
import 'package:fairshare/data/local/local_cache_service.dart';
import 'package:fairshare/data/providers/auth_provider.dart';
import 'package:fairshare/data/providers/expenses_provider.dart';
import 'package:fairshare/data/providers/groups_provider.dart';
import 'package:fairshare/data/providers/needs_provider.dart';
import 'package:fairshare/features/expenses/presentation/widgets/add_expense_sheet.dart';
import 'package:fairshare/features/expenses/presentation/widgets/itemized_receipt_sheet.dart';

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

  testWidgets('AddExpenseSheet renders minimal uncluttered form and allows entering expense details',
      (tester) async {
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
              .overrideWith(() => _MockExpenses('cohort_test_1', [])),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const Scaffold(
            body: AddExpenseSheet(cohortId: 'cohort_test_1'),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Verify minimal uncluttered headers and elements
    expect(find.text('Add an expense'), findsOneWidget);
    expect(find.text('With '), findsOneWidget);
    expect(find.text('Flat 402 - Bangalore'), findsOneWidget);
    expect(find.text('Paid by '), findsOneWidget);
    expect(find.text('you'), findsOneWidget);
    expect(find.text(' and split '), findsOneWidget);
    expect(find.text('equally'), findsOneWidget);

    // Enter title
    final titleField = find.widgetWithText(TextField, 'Enter a description');
    await tester.enterText(titleField, 'Dinner Party');

    // Enter amount
    final amountField = find.widgetWithText(TextField, '0.00');
    await tester.enterText(amountField, '1000');

    await tester.pumpAndSettle();

    // Verify save button is rendered
    expect(find.text('Save Expense'), findsOneWidget);

    // Tap Save Expense
    await tester.tap(find.text('Save Expense'), warnIfMissed: false);
    await tester.pumpAndSettle();
  });

  testWidgets('AddExpenseSheet opens payer and split sub-sheets', (tester) async {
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
              .overrideWith(() => _MockExpenses('cohort_test_1', [])),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const Scaffold(
            body: AddExpenseSheet(cohortId: 'cohort_test_1'),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Enter amount first so splits and payer have a base
    final amountField = find.widgetWithText(TextField, '0.00');
    await tester.enterText(amountField, '1000');
    await tester.pumpAndSettle();

    // Tap 'you' to open PayerSelectionSheet
    await tester.tap(find.text('you'));
    await tester.pumpAndSettle();

    expect(find.text('Who paid?'), findsOneWidget);
    expect(find.text('Multiple People'), findsOneWidget);

    // Close payer sheet
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();

    // Tap 'equally' to open AdjustSplitSheet
    await tester.tap(find.text('equally'));
    await tester.pumpAndSettle();

    expect(find.text('Adjust split'), findsOneWidget);
    expect(find.text('Unequally'), findsOneWidget);
    expect(find.text('Percent'), findsOneWidget);
    expect(find.text('Shares'), findsOneWidget);

    // Close split sheet
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();
  });

  testWidgets('prompts to cross off matching House Cart items when saving expense',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    final cartNeed = NeedItem(
      id: 'need_banana_1',
      cohortId: 'cohort_test_1',
      title: 'Bananas',
      addedByUserId: 'user_sam',
      createdAt: DateTime(2026, 10, 10),
      addedByName: 'Sam Altman',
    );

    final mockNeeds = _MockNeeds('cohort_test_1', [cartNeed]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUser(testUser)),
          groupsProvider.overrideWith(() => _MockGroups([testGroup])),
          groupExpensesProvider('cohort_test_1')
              .overrideWith(() => _MockExpenses('cohort_test_1', [])),
          groupNeedsProvider('cohort_test_1').overrideWith(() => mockNeeds),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const Scaffold(
            body: AddExpenseSheet(cohortId: 'cohort_test_1'),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Enter description and amount
    final textFields = find.byType(TextField);
    await tester.enterText(textFields.at(0), 'Bought 1kg Bananas');
    await tester.enterText(textFields.at(1), '50.00');
    await tester.pumpAndSettle();

    // Tap Save Expense
    await tester.tap(find.text('Save Expense'));
    await tester.pumpAndSettle();

    // Verify CrossOffCartSheet pops up with item details and author
    expect(find.text('House Cart Match'), findsOneWidget);
    expect(find.text('Bananas'), findsOneWidget);
    expect(
      find.textContaining('Sam Altman added this to the group house cart'),
      findsOneWidget,
    );
    expect(find.text('Cross Off & Save'), findsOneWidget);

    // Tap Cross Off & Save
    await tester.tap(find.text('Cross Off & Save'));
    await tester.pumpAndSettle();

    // Verify item was marked completed in mock needs
    expect(mockNeeds.toggledIds, contains('need_banana_1'));
  });

  testWidgets('AddExpenseSheet with autoOpenScanner true opens ItemizedReceiptSheet', (tester) async {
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
              .overrideWith(() => _MockExpenses('cohort_test_1', [])),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const Scaffold(
            body: AddExpenseSheet(
              cohortId: 'cohort_test_1',
              autoOpenScanner: true,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Verify ItemizedReceiptSheet is opened
    expect(find.byType(ItemizedReceiptSheet), findsOneWidget);
    expect(find.text('Scan Receipt'), findsOneWidget);
  });

  testWidgets('AddExpenseSheet saves expense with zero-storage receiptUrl null', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);
    final mockExpenses = _MockExpenses('cohort_test_1', []);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUser(testUser)),
          groupsProvider.overrideWith(() => _MockGroups([testGroup])),
          groupExpensesProvider('cohort_test_1').overrideWith(() => mockExpenses),
          groupNeedsProvider('cohort_test_1')
              .overrideWith(() => _MockNeeds('cohort_test_1', [])),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const Scaffold(
            body: AddExpenseSheet(cohortId: 'cohort_test_1'),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    final textFields = find.byType(TextField);
    await tester.enterText(textFields.at(0), 'Lunch at Chipotle');
    await tester.enterText(textFields.at(1), '45.00');
    await tester.pumpAndSettle();

    // Save Expense
    await tester.tap(find.text('Save Expense'));
    await tester.pumpAndSettle();

    // Verify newly added expense has null receiptUrl for zero-storage guarantee
    final added = mockExpenses.addedExpenses.last;
    expect(added.title, 'Lunch at Chipotle');
    expect(added.receiptUrl, isNull);
  });

  testWidgets('AddExpenseSheet restricts amount input to numbers and max 2 decimal places, rejecting letters like SVVVV', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUser(testUser)),
          groupsProvider.overrideWith(() => _MockGroups([testGroup])),
          groupMembersProvider('cohort_test_1')
              .overrideWithValue([memberAlex, memberSam]),
          groupExpensesProvider('cohort_test_1')
              .overrideWith(() => _MockExpenses('cohort_test_1', [])),
          groupNeedsProvider('cohort_test_1')
              .overrideWith(() => _MockNeeds('cohort_test_1', [])),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const Scaffold(
            body: AddExpenseSheet(cohortId: 'cohort_test_1'),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    final textFields = find.byType(TextField);
    // Amount TextField is at(1)
    await tester.enterText(textFields.at(1), 'SVVVV');
    await tester.pumpAndSettle();
    expect(find.text('SVVVV'), findsNothing);

    await tester.enterText(textFields.at(1), '123.456');
    await tester.pumpAndSettle();
    expect(find.text('123.45'), findsOneWidget);
  });

  testWidgets('Equal split exclusions survive amount changes, reopening AdjustSplitSheet, and saving',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);
    final mockExpenses = _MockExpenses('cohort_test_1', []);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUser(testUser)),
          groupsProvider.overrideWith(() => _MockGroups([testGroup])),
          groupExpensesProvider('cohort_test_1').overrideWith(() => mockExpenses),
          groupNeedsProvider('cohort_test_1')
              .overrideWith(() => _MockNeeds('cohort_test_1', [])),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const Scaffold(
            body: AddExpenseSheet(cohortId: 'cohort_test_1'),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    final textFields = find.byType(TextField);
    await tester.enterText(textFields.at(0), 'Solo Lunch');
    await tester.enterText(textFields.at(1), '1000');
    await tester.pumpAndSettle();

    // Open AdjustSplitSheet and uncheck Sam Altman
    await tester.tap(find.text('equally'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sam Altman'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.check_rounded));
    await tester.pumpAndSettle();

    expect(find.text('1 person (₹1,000.00 / person)'), findsOneWidget);

    // Change amount -> excluded member must stay excluded!
    await tester.enterText(find.byType(TextField).at(1), '1500');
    await tester.pumpAndSettle();

    expect(find.text('1 person (₹1,500.00 / person)'), findsOneWidget);

    // Save -> persisted splits must only charge Alex Vance (user_1)
    await tester.tap(find.text('Save Expense'));
    await tester.pumpAndSettle();

    expect(mockExpenses.addedExpenses.length, 1);
    final saved = mockExpenses.addedExpenses.single;
    expect(saved.splits.length, 1);
    expect(saved.splits.single.userId, 'user_1');
    expect(saved.splits.single.amount, 1500.0);
  });

  testWidgets('Changing amount after Unequally split shows inline mismatch error and blocks save',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);
    final mockExpenses = _MockExpenses('cohort_test_1', []);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUser(testUser)),
          groupsProvider.overrideWith(() => _MockGroups([testGroup])),
          groupExpensesProvider('cohort_test_1').overrideWith(() => mockExpenses),
          groupNeedsProvider('cohort_test_1')
              .overrideWith(() => _MockNeeds('cohort_test_1', [])),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const Scaffold(
            body: AddExpenseSheet(cohortId: 'cohort_test_1'),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    final textFields = find.byType(TextField);
    await tester.enterText(textFields.at(0), 'Dinner');
    await tester.enterText(textFields.at(1), '1000');
    await tester.pumpAndSettle();

    await tester.tap(find.text('equally'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unequally'));
    await tester.pumpAndSettle();

    final splitFields = find.byType(TextField);
    await tester.enterText(splitFields.at(2), '700');
    await tester.enterText(splitFields.at(3), '300');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.check_rounded));
    await tester.pumpAndSettle();

    // Update total amount to 1500 -> stale 1000 splits flagged visibly inside sheet
    await tester.enterText(find.byType(TextField).at(1), '1500');
    await tester.pumpAndSettle();
    expect(find.textContaining('Split mismatch'), findsOneWidget);

    await tester.tap(find.text('Save Expense'));
    await tester.pumpAndSettle();
    expect(mockExpenses.addedExpenses, isEmpty);
    expect(find.textContaining('do not match the total'), findsOneWidget);
  });

  testWidgets('AddExpenseSheet meets accessibility tap target, labeling, and contrast guidelines',
      (tester) async {
    final handle = tester.ensureSemantics();
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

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
              .overrideWith(() => _MockExpenses('cohort_test_1', [])),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.light),
          home: const Scaffold(
            body: AddExpenseSheet(cohortId: 'cohort_test_1'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    try {
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    } finally {
      handle.dispose();
    }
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
    state = AsyncValue.data([..._expenses, expense]);
    return expense;
  }
}

class _MockNeeds extends GroupNeedsNotifier {
  final List<NeedItem> _initial;
  final Set<String> toggledIds = {};
  _MockNeeds(super.cohortId, this._initial);

  @override
  AsyncValue<List<NeedItem>> build() => AsyncValue.data(_initial);

  @override
  Future<void> toggleNeed(String itemId) async {
    toggledIds.add(itemId);
  }
}
