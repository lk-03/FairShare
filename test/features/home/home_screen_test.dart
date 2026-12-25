import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fairshare/config/theme/app_colors.dart';
import 'package:fairshare/config/theme/app_theme.dart';
import 'package:fairshare/core/models/expense.dart';
import 'package:fairshare/core/models/group.dart';
import 'package:fairshare/core/models/group_member.dart';
import 'package:fairshare/core/models/profile.dart';
import 'package:fairshare/core/models/split.dart';
import 'package:fairshare/data/local/local_cache_service.dart';
import 'package:fairshare/data/providers/auth_provider.dart';
import 'package:fairshare/data/providers/expenses_provider.dart';
import 'package:fairshare/data/providers/groups_provider.dart';
import 'package:fairshare/features/home/presentation/screens/home_screen.dart';
import 'package:fairshare/features/home/presentation/widgets/create_group_sheet.dart';
import 'package:fairshare/features/home/presentation/widgets/join_group_sheet.dart';
import 'package:fairshare/features/expenses/presentation/widgets/add_expense_sheet.dart';
import 'package:fairshare/features/expenses/presentation/widgets/itemized_receipt_sheet.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  final testUser = UserProfile(
    id: 'user_1',
    email: 'test@fairshare.app',
    fullName: 'Lokesh Kumar',
    createdAt: DateTime(2026, 1, 1),
  );

  testWidgets('HomeScreen renders header, empty state when no groups exist', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUserNotifier(testUser)),
          groupsProvider.overrideWith(() => _MockEmptyGroupsNotifier()),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const HomeScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Verify Title & Net Balance display
    expect(find.text('FairShare'), findsOneWidget);
    expect(find.text('PERSONAL • NET BALANCE'), findsOneWidget);
    expect(find.text('₹0.00'), findsOneWidget);
    expect(find.text('You are all settled up'), findsOneWidget);

    // Verify Action buttons
    expect(find.text('Add'), findsOneWidget);
    expect(find.text('Scan Receipt'), findsOneWidget);
    expect(find.text('Join Group'), findsOneWidget);
    expect(find.text('New Group'), findsOneWidget);

    // Verify Empty state
    expect(find.text('No Groups Yet'), findsOneWidget);
    expect(find.text('No Recent Activity'), findsOneWidget);
  });

  testWidgets('HomeScreen tapping New Group opens CreateGroupSheet', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUserNotifier(testUser)),
          groupsProvider.overrideWith(() => _MockEmptyGroupsNotifier()),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const HomeScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Tap "New Group"
    await tester.tap(find.text('New Group'));
    await tester.pumpAndSettle();

    expect(find.byType(CreateGroupSheet), findsOneWidget);
    expect(find.text('Create New Group'), findsOneWidget);
    expect(find.text('GROUP NAME'), findsOneWidget);
  });

  testWidgets('HomeScreen tapping Join Group opens JoinGroupSheet', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUserNotifier(testUser)),
          groupsProvider.overrideWith(() => _MockEmptyGroupsNotifier()),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const HomeScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Tap "Join Group"
    await tester.tap(find.text('Join Group'));
    await tester.pumpAndSettle();

    expect(find.byType(JoinGroupSheet), findsOneWidget);
    expect(find.text('Join a Group'), findsOneWidget);
    expect(find.text('INVITE CODE'), findsOneWidget);
  });

  testWidgets('HomeScreen does not render import chip; CreateGroupSheet offers Import from CSV', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUserNotifier(testUser)),
          groupsProvider.overrideWith(() => _MockEmptyGroupsNotifier()),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const HomeScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Verify "Import Splitwise" chip is absent from Home screen
    expect(find.text('Import Splitwise'), findsNothing);

    // Tap "New Group"
    await tester.tap(find.text('New Group'));
    await tester.pumpAndSettle();

    // Verify CreateGroupSheet has the "Import from CSV (Splitwise)" button
    expect(find.text('Import from CSV (Splitwise)'), findsOneWidget);
  });

  testWidgets('HomeScreen computes net balance and renders groups and recent transactions', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    final alexUser = UserProfile(
      id: 'user_1',
      email: 'alex@example.com',
      fullName: 'Alex Vance',
      createdAt: DateTime(2026, 1, 1),
    );

    final samUser = UserProfile(
      id: 'user_2',
      email: 'sam@example.com',
      fullName: 'Sam',
      createdAt: DateTime(2026, 1, 1),
    );

    final mockGroup = Group(
      id: 'group_1',
      name: 'Flat 402 - Bangalore',
      category: 'house',
      currency: 'INR',
      createdBy: 'user_1',
      inviteCode: 'FLAT402',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
      members: [
        GroupMember(
          id: 'gm_1',
          cohortId: 'group_1',
          userId: 'user_1',
          role: 'admin',
          joinedAt: DateTime(2026, 1, 1),
          profile: alexUser,
        ),
        GroupMember(
          id: 'gm_2',
          cohortId: 'group_1',
          userId: 'user_2',
          role: 'member',
          joinedAt: DateTime(2026, 1, 1),
          profile: samUser,
        ),
      ],
    );

    final mockExpense = Expense(
      id: 'exp_1',
      cohortId: 'group_1',
      title: 'Groceries at Nature Basket',
      category: 'dining',
      totalAmount: 1200.0,
      paidByUserId: 'user_1',
      paidByName: 'Alex Vance',
      splits: const [
        ExpenseSplit(userId: 'user_1', amount: 600.0),
        ExpenseSplit(userId: 'user_2', amount: 600.0),
      ],
      createdAt: DateTime(2026, 1, 2),
      updatedAt: DateTime(2026, 1, 2),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUserNotifier(alexUser)),
          groupsProvider.overrideWith(() => _MockPopulatedGroupsNotifier([mockGroup])),
          groupExpensesProvider('group_1').overrideWith(
            () => _MockPopulatedExpensesNotifier([mockExpense]),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const HomeScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Total net balance (+₹600.00) appears on hero and Recent Activity share column
    expect(find.text('+₹600.00'), findsNWidgets(2));
    expect(find.text('Total amount you are owed'), findsOneWidget);

    // Group card rendered
    expect(find.text('Flat 402 - Bangalore'), findsOneWidget);
    expect(find.text('2 members'), findsOneWidget);

    // Recent transaction rendered
    expect(find.text('Groceries at Nature Basket'), findsOneWidget);
  });

  testWidgets('HomeScreen tapping Scan Receipt opens AddExpenseSheet and scanner', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    final testGroup = Group(
      id: 'group_test_scan',
      name: 'Flat 402 - Bangalore',
      category: 'house',
      currency: 'INR',
      createdBy: 'user_1',
      inviteCode: 'FLAT402',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
      members: [
        GroupMember(
          id: 'gm_1',
          cohortId: 'group_test_scan',
          userId: 'user_1',
          role: 'admin',
          joinedAt: DateTime(2026, 1, 1),
          profile: testUser,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUserNotifier(testUser)),
          groupsProvider.overrideWith(() => _MockPopulatedGroupsNotifier([testGroup])),
          groupExpensesProvider('group_test_scan').overrideWith(
            () => _MockPopulatedExpensesNotifier([]),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const HomeScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Tap "Scan Receipt" quick action
    await tester.tap(find.text('Scan Receipt'));
    await tester.pumpAndSettle();

    // Verify AddExpenseSheet and ItemizedReceiptSheet are rendered
    expect(find.byType(AddExpenseSheet), findsOneWidget);
    expect(find.byType(ItemizedReceiptSheet), findsOneWidget);
  });

  testWidgets('HomeScreen renders desktop welcome banner when width > 800 without duplicate brand logo in header', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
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
          currentUserProvider.overrideWith(() => _MockCurrentUserNotifier(testUser)),
          groupsProvider.overrideWith(() => _MockEmptyGroupsNotifier()),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const HomeScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Welcome back, Lokesh Kumar'), findsOneWidget);
    expect(find.text('Cloud Sync Active'), findsNothing);
    expect(find.text('Add Expense'), findsOneWidget);
    expect(find.text('Scan Receipt'), findsOneWidget);
    expect(find.text('New Group'), findsOneWidget);
    expect(find.text('Join Group'), findsOneWidget);
  });

  testWidgets('HomeScreen resolves member payer name, shows Added by name, and color-codes shares',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    final alexUser = UserProfile(
      id: 'user_1',
      email: 'alex@example.com',
      fullName: 'Alex Vance',
      createdAt: DateTime(2026, 1, 1),
    );
    final noelUser = UserProfile(
      id: 'user_2',
      email: 'noel@example.com',
      fullName: 'Noel Jaison',
      createdAt: DateTime(2026, 1, 1),
    );

    final group = Group(
      id: 'group_home_1',
      name: 'Cuckingham Palace',
      category: 'house',
      currency: 'INR',
      createdBy: 'user_1',
      inviteCode: 'PALACE',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
      members: [
        GroupMember(
          id: 'gm_1',
          cohortId: 'group_home_1',
          userId: 'user_1',
          role: 'admin',
          joinedAt: DateTime(2026, 1, 1),
          profile: alexUser,
        ),
        GroupMember(
          id: 'gm_2',
          cohortId: 'group_home_1',
          userId: 'user_2',
          role: 'member',
          joinedAt: DateTime(2026, 1, 1),
          profile: noelUser,
        ),
      ],
    );

    final baavas = Expense(
      id: 'exp_baavas',
      cohortId: 'group_home_1',
      title: 'baavas',
      category: 'dining',
      totalAmount: 130,
      paidByUserId: 'user_2',
      paidByName: null, // simulates cloud row without paid_by_name
      splits: const [
        ExpenseSplit(userId: 'user_1', amount: 130),
      ],
      createdAt: DateTime(2026, 1, 3),
      updatedAt: DateTime(2026, 1, 3),
      createdByUserId: 'user_2',
      createdByName: 'Noel Jaison',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUserNotifier(alexUser)),
          groupsProvider.overrideWith(() => _MockPopulatedGroupsNotifier([group])),
          groupExpensesProvider('group_home_1')
              .overrideWith(() => _MockPopulatedExpensesNotifier([baavas])),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: const HomeScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Resolved real payer name instead of "Paid by Member", plus Added by & color-coded share
    expect(find.text('Paid by Member'), findsNothing);
    expect(find.text('Paid by Noel Jaison'), findsOneWidget);
    expect(find.text('Added by Noel Jaison'), findsOneWidget);
    expect(find.text('total ₹130.00'), findsOneWidget);

    final shareText = tester.widget<Text>(find.text('-₹130.00').last);
    expect(shareText.style?.color, AppColors.rose);
  });
}

class _MockCurrentUserNotifier extends CurrentUserNotifier {
  final UserProfile? _user;
  _MockCurrentUserNotifier([this._user]);

  @override
  UserProfile? build() => _user;

  @override
  Future<void> refresh() async {
    state = _user;
  }
}

class _MockEmptyGroupsNotifier extends GroupsNotifier {
  @override
  AsyncValue<List<Group>> build() {
    return const AsyncValue.data([]);
  }

  @override
  Future<void> loadUserGroups() async {}
}

class _MockPopulatedGroupsNotifier extends GroupsNotifier {
  final List<Group> initialGroups;

  _MockPopulatedGroupsNotifier(this.initialGroups);

  @override
  AsyncValue<List<Group>> build() {
    return AsyncValue.data(initialGroups);
  }

  @override
  Future<void> loadUserGroups() async {}
}

class _MockPopulatedExpensesNotifier extends GroupExpensesNotifier {
  final List<Expense> initialExpenses;

  _MockPopulatedExpensesNotifier(this.initialExpenses) : super('dummy');

  @override
  AsyncValue<List<Expense>> build() {
    return AsyncValue.data(initialExpenses);
  }

  @override
  Future<void> loadExpenses() async {}
}
