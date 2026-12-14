import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
import 'package:fairshare/features/groups/presentation/widgets/reassign_csv_members_sheet.dart';

class _MockCurrentUser extends CurrentUserNotifier {
  final UserProfile _profile;
  _MockCurrentUser(this._profile);

  @override
  UserProfile? build() => _profile;
}

class _MockGroups extends GroupsNotifier {
  final List<Group> _groups;
  _MockGroups(this._groups);

  @override
  AsyncValue<List<Group>> build() => AsyncValue.data(_groups);
}

class _SpyExpensesNotifier extends GroupExpensesNotifier {
  final List<Expense> _initial;
  Map<String, String>? lastReassignmentMap;
  List<String>? lastDeletedIds;

  _SpyExpensesNotifier(super.cohortId, this._initial);

  @override
  AsyncValue<List<Expense>> build() => AsyncValue.data(_initial);

  @override
  Future<int> reassignImportedMembers({
    required Map<String, String> reassignmentMap,
    Map<String, String> displayNameByUserId = const {},
  }) async {
    lastReassignmentMap = Map.from(reassignmentMap);
    return _initial.length;
  }

  @override
  Future<int> deleteImportedExpenses(List<String> expenseIds) async {
    lastDeletedIds = List.from(expenseIds);
    state = const AsyncValue.data([]);
    return expenseIds.length;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  final now = DateTime(2026, 10, 1);
  final user1 = UserProfile(
    id: 'user_1',
    fullName: 'Alex Vance',
    email: 'alex@test.app',
    createdAt: now,
  );
  final user2 = UserProfile(
    id: 'user_2',
    fullName: 'Sam Altman',
    email: 'sam@test.app',
    createdAt: now,
  );

  final testGroup = Group(
    id: 'cohort_1',
    name: 'Roomies',
    inviteCode: 'ROOM42',
    createdBy: user1.id,
    createdAt: now,
    updatedAt: now,
    members: [
      GroupMember(
        id: 'gm_1',
        cohortId: 'cohort_1',
        userId: user1.id,
        role: 'admin',
        joinedAt: now,
        profile: user1,
      ),
      GroupMember(
        id: 'gm_2',
        cohortId: 'cohort_1',
        userId: user2.id,
        role: 'member',
        joinedAt: now,
        profile: user2,
      ),
    ],
  );

  final importedExpense = Expense(
    id: 'exp_csv_1',
    cohortId: testGroup.id,
    title: 'Milk & Bread',
    category: 'groceries',
    totalAmount: 100.0,
    paidByUserId: 'shadow_Suren',
    paidByName: 'Suren',
    payers: const [ExpensePayer(userId: 'shadow_Suren', amount: 100.0)],
    splitType: SplitType.exact,
    splits: [
      ExpenseSplit(userId: user1.id, amount: 50.0),
      const ExpenseSplit(userId: 'shadow_Suren', amount: 50.0),
    ],
    createdAt: now,
    updatedAt: now,
    notes: 'Imported from Splitwise (Groceries)',
  );

  Future<void> pumpSheetHost(
    WidgetTester tester,
    _SpyExpensesNotifier spyNotifier,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheService = LocalCacheService(prefs);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localCacheServiceProvider.overrideWithValue(cacheService),
          currentUserProvider.overrideWith(() => _MockCurrentUser(user1)),
          groupsProvider.overrideWith(() => _MockGroups([testGroup])),
          groupExpensesProvider(testGroup.id)
              .overrideWith(() => spyNotifier),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () =>
                      ReassignCsvMembersSheet.show(context, group: testGroup),
                  child: const Text('Open Sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Sheet'));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'ReassignCsvMembersSheet displays participants and remaps shadow member',
      (tester) async {
    final spyNotifier = _SpyExpensesNotifier(testGroup.id, [importedExpense]);
    await pumpSheetHost(tester, spyNotifier);

    expect(find.text('Modify CSV Assignments'), findsOneWidget);
    expect(find.text('Suren'), findsOneWidget);
    expect(find.text('Shadow: Suren'), findsOneWidget);

    final applyFinder = find.widgetWithText(ElevatedButton, 'Apply Changes');
    expect(tester.widget<ElevatedButton>(applyFinder).onPressed, isNull);

    await tester.tap(find.text('Shadow: Suren').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam Altman').last);
    await tester.pumpAndSettle();

    expect(tester.widget<ElevatedButton>(applyFinder).onPressed, isNotNull);

    await tester.tap(applyFinder);
    await tester.pumpAndSettle();

    expect(spyNotifier.lastReassignmentMap, {'shadow_Suren': 'user_2'});
    expect(
      find.textContaining('Updated member assignments across 1 imported transaction.'),
      findsOneWidget,
    );
  });

  testWidgets(
      'ReassignCsvMembersSheet confirms and removes all imported transactions',
      (tester) async {
    final spyNotifier = _SpyExpensesNotifier(testGroup.id, [importedExpense]);
    await pumpSheetHost(tester, spyNotifier);

    await tester.tap(find.text('Remove All Imported Transactions'));
    await tester.pumpAndSettle();

    expect(find.text('Remove Imported Transactions'), findsOneWidget);
    await tester.tap(find.text('Remove All'));
    await tester.pumpAndSettle();

    expect(spyNotifier.lastDeletedIds, ['exp_csv_1']);
  });
}
