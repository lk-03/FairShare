import 'package:flutter_test/flutter_test.dart';
import 'package:fairshare/core/models/expense_shortcut.dart';
import 'package:fairshare/core/models/group_member.dart';
import 'package:fairshare/core/models/profile.dart';
import 'package:fairshare/core/models/split.dart';

void main() {
  final now = DateTime(2026, 5, 10, 10, 0);

  final members = [
    GroupMember(
      id: 'gm_1',
      cohortId: 'cohort_1',
      userId: 'user_a',
      role: 'admin',
      joinedAt: now,
      profile: UserProfile(
        id: 'user_a',
        fullName: 'Alex',
        email: 'alex@test.app',
        createdAt: now,
      ),
    ),
    GroupMember(
      id: 'gm_2',
      cohortId: 'cohort_1',
      userId: 'user_b',
      role: 'member',
      joinedAt: now,
      profile: UserProfile(
        id: 'user_b',
        fullName: 'Sam',
        email: 'sam@test.app',
        createdAt: now,
      ),
    ),
  ];

  group('ExpenseShortcut recurrence and JSON', () {
    test('round-trips recurrence fields inside split_payload', () {
      final due = DateTime(2026, 6, 5, 9, 0);
      final shortcut = ExpenseShortcut(
        id: 'short_1',
        cohortId: 'cohort_1',
        title: 'House Rent',
        category: 'bills',
        amount: 24000,
        paidByUserId: 'user_a',
        splitType: 'equal',
        recurrenceCadence: 'monthly',
        recurrenceDayOfMonth: 5,
        nextDueAt: due,
        createdAt: now,
      );

      final json = shortcut.toJson();
      final payload = json['split_payload'] as Map<String, dynamic>;
      expect(payload['recurrenceCadence'], 'monthly');
      expect(payload['recurrenceDayOfMonth'], 5);
      expect(payload['nextDueAt'], due.toIso8601String());

      final restored = ExpenseShortcut.fromJson(json);
      expect(restored.isRecurring, isTrue);
      expect(restored.recurrenceCadence, 'monthly');
      expect(restored.recurrenceDayOfMonth, 5);
      expect(restored.nextDueAt, due);
      expect(restored.recurrenceLabel, 'Monthly (Day 5)');
    });

    test('isDue checks isRecurring and nextDueAt <= now', () {
      final pastDue = ExpenseShortcut(
        id: 's1',
        cohortId: 'cohort_1',
        title: 'Wi-Fi',
        amount: 999,
        recurrenceCadence: 'monthly',
        nextDueAt: DateTime.now().subtract(const Duration(hours: 1)),
        createdAt: now,
      );
      final futureDue = pastDue.copyWith(
        nextDueAt: DateTime.now().add(const Duration(days: 5)),
      );
      final nonRecurring = pastDue.copyWith(clearRecurrence: true);

      expect(pastDue.isDue, isTrue);
      expect(futureDue.isDue, isFalse);
      expect(nonRecurring.isRecurring, isFalse);
      expect(nonRecurring.isDue, isFalse);
    });

    test('computeNextDueDate advances weekly and monthly with day clamping', () {
      final weekly = ExpenseShortcut(
        id: 's_w',
        cohortId: 'cohort_1',
        title: 'Milk',
        amount: 140,
        recurrenceCadence: 'weekly',
        createdAt: now,
      );
      expect(
        weekly.computeNextDueDate(from: DateTime(2026, 1, 10)),
        DateTime(2026, 1, 17),
      );

      final monthlyClamp = ExpenseShortcut(
        id: 's_m',
        cohortId: 'cohort_1',
        title: 'Rent',
        amount: 10000,
        recurrenceCadence: 'monthly',
        recurrenceDayOfMonth: 31,
        createdAt: now,
      );
      // Jan 31 -> Feb 2026 (non-leap year, 28 days) clamps cleanly to Feb 28
      expect(
        monthlyClamp.computeNextDueDate(from: DateTime(2026, 1, 31)),
        DateTime(2026, 2, 28, 9, 0),
      );
    });
  });

  group('ExpenseShortcut.toExpense', () {
    test('materializes equal split and falls back when saved payer left group', () {
      final shortcut = ExpenseShortcut(
        id: 's_eq',
        cohortId: 'cohort_1',
        title: 'Drinking Water',
        category: 'groceries',
        amount: 100,
        paidByUserId: 'departed_user',
        splitType: 'equal',
        createdAt: now,
      );

      final exp = shortcut.toExpense(
        members: members,
        fallbackPaidByUserId: 'user_b',
      );
      expect(exp.paidByUserId, 'user_b');
      expect(exp.splitType, SplitType.equal);
      expect(exp.splits.length, 2);
      expect(exp.splits.map((s) => s.amount).reduce((a, b) => a + b), 100.0);
    });

    test('materializes percentage and shares splits accurately', () {
      final pctShortcut = ExpenseShortcut(
        id: 's_pct',
        cohortId: 'cohort_1',
        title: 'Electricity',
        category: 'bills',
        amount: 1000,
        paidByUserId: 'user_a',
        splitType: 'percentage',
        percentageSplits: const {'user_a': 60, 'user_b': 40},
        createdAt: now,
      );
      final pctExp = pctShortcut.toExpense(members: members);
      expect(pctExp.splitType, SplitType.percentage);
      expect(pctExp.splits.firstWhere((s) => s.userId == 'user_a').amount, 600);
      expect(pctExp.splits.firstWhere((s) => s.userId == 'user_b').amount, 400);

      final sharesShortcut = ExpenseShortcut(
        id: 's_sh',
        cohortId: 'cohort_1',
        title: 'Dinner',
        amount: 300,
        paidByUserId: 'user_a',
        splitType: 'shares',
        sharesSplits: const {'user_a': 2, 'user_b': 1},
        createdAt: now,
      );
      final shExp = sharesShortcut.toExpense(members: members);
      expect(shExp.splitType, SplitType.shares);
      expect(shExp.splits.firstWhere((s) => s.userId == 'user_a').amount, 200);
      expect(shExp.splits.firstWhere((s) => s.userId == 'user_b').amount, 100);
    });
  });
}
