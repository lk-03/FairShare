import 'package:flutter_test/flutter_test.dart';
import 'package:fairshare/core/models/expense.dart';
import 'package:fairshare/core/models/group_member.dart';
import 'package:fairshare/core/models/profile.dart';
import 'package:fairshare/core/models/split.dart';
import 'package:fairshare/core/utils/csv_member_remapper.dart';
import 'package:fairshare/data/repositories/expense_repository.dart';

void main() {
  final now = DateTime(2026, 10, 1);

  final memberA = GroupMember(
    id: 'gm_1',
    cohortId: '11111111-1111-4111-8111-111111111111',
    userId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    role: 'admin',
    joinedAt: now,
    profile: UserProfile(
      id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      fullName: 'Noel',
      email: 'noel@test.app',
      createdAt: now,
    ),
  );

  final memberB = GroupMember(
    id: 'gm_2',
    cohortId: '11111111-1111-4111-8111-111111111111',
    userId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
    role: 'member',
    joinedAt: now,
    profile: UserProfile(
      id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
      fullName: 'Kowsic',
      email: 'kowsic@test.app',
      createdAt: now,
    ),
  );

  final memberC = GroupMember(
    id: 'gm_3',
    cohortId: '11111111-1111-4111-8111-111111111111',
    userId: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
    role: 'member',
    joinedAt: now,
    profile: UserProfile(
      id: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
      fullName: 'Suren',
      email: 'suren@test.app',
      createdAt: now,
    ),
  );

  final importedShadowExpense = Expense(
    id: '22222222-2222-4222-8222-222222222222',
    cohortId: '11111111-1111-4111-8111-111111111111',
    title: 'Groceries',
    category: 'groceries',
    totalAmount: 300.0,
    paidByUserId: 'shadow_Suren',
    paidByName: 'Suren',
    payers: const [ExpensePayer(userId: 'shadow_Suren', amount: 300.0)],
    splitType: SplitType.exact,
    splits: [
      ExpenseSplit(userId: memberA.userId, amount: 150.0),
      const ExpenseSplit(userId: 'shadow_Suren', amount: 150.0),
    ],
    createdAt: now,
    updatedAt: now,
    notes: 'Imported from Splitwise (Groceries)',
  );

  final importedMappedExpense = Expense(
    id: '33333333-3333-4333-8333-333333333333',
    cohortId: '11111111-1111-4111-8111-111111111111',
    title: 'Electricity',
    category: 'utilities',
    totalAmount: 200.0,
    paidByUserId: memberA.userId,
    paidByName: 'Noel',
    payers: [ExpensePayer(userId: memberA.userId, amount: 200.0)],
    splitType: SplitType.exact,
    splits: [
      ExpenseSplit(userId: memberA.userId, amount: 100.0),
      ExpenseSplit(userId: memberB.userId, amount: 100.0),
    ],
    createdAt: now,
    updatedAt: now,
    notes: 'Imported from Splitwise (Electricity)',
  );

  final manualExpense = Expense(
    id: '44444444-4444-4444-8444-444444444444',
    cohortId: '11111111-1111-4111-8111-111111111111',
    title: 'Manual Dinner',
    category: 'food',
    totalAmount: 500.0,
    paidByUserId: memberB.userId,
    payers: [ExpensePayer(userId: memberB.userId, amount: 500.0)],
    splitType: SplitType.exact,
    splits: [
      ExpenseSplit(userId: memberA.userId, amount: 250.0),
      ExpenseSplit(userId: memberB.userId, amount: 250.0),
    ],
    createdAt: now,
    updatedAt: now,
    notes: 'Late night dinner',
  );

  group('CsvMemberRemapper', () {
    test('detects imported Splitwise and shadow expenses accurately', () {
      expect(CsvMemberRemapper.isImportedExpense(importedShadowExpense), isTrue);
      expect(CsvMemberRemapper.isImportedExpense(importedMappedExpense), isTrue);
      expect(CsvMemberRemapper.isImportedExpense(manualExpense), isFalse);
    });

    test('extractParticipants aggregates counts and balances only from imported expenses', () {
      final participants = CsvMemberRemapper.extractParticipants(
        [importedShadowExpense, importedMappedExpense, manualExpense],
        [memberA, memberB, memberC],
      );

      expect(participants.length, 3);
      final suren = participants.firstWhere((p) => p.userId == 'shadow_Suren');
      expect(suren.isShadow, isTrue);
      expect(suren.displayName, 'Suren');
      expect(suren.transactionCount, 1);
      expect(suren.netBalance, 150.0);

      final noel = participants.firstWhere((p) => p.userId == memberA.userId);
      expect(noel.isShadow, isFalse);
      expect(noel.transactionCount, 2);
      expect(noel.netBalance, -50.0); // -150 + (200 - 100)
    });

    test('applyRemapping reassigns shadow member to real UUID and skips manual rows', () {
      final modified = CsvMemberRemapper.applyRemapping(
        expenses: [importedShadowExpense, importedMappedExpense, manualExpense],
        reassignmentMap: {'shadow_Suren': memberC.userId},
        displayNameByUserId: {memberC.userId: 'Suren'},
      );

      expect(modified.length, 1);
      final updated = modified.first;
      expect(updated.id, importedShadowExpense.id);
      expect(updated.paidByUserId, memberC.userId);
      expect(updated.paidByName, 'Suren');
      expect(updated.payers.single.userId, memberC.userId);
      expect(updated.splits.any((s) => s.userId == memberC.userId), isTrue);
      expect(updated.splits.any((s) => s.userId == 'shadow_Suren'), isFalse);

      // Verify DB payload conversion promotes shadow -> real expense_splits rows
      final built = ExpenseRepository.buildBatchExpensePayload(
        exp: updated,
        cohortId: updated.cohortId,
        proxyUserId: memberA.userId,
        validMemberUserIds: {memberA.userId, memberB.userId, memberC.userId},
      );
      expect(built.expenseRow['paid_by_user_id'], memberC.userId);
      expect(built.splitRows.length, 2);
      expect(
        built.splitRows.any((r) => r['user_id'] == memberC.userId),
        isTrue,
      );
      expect(
        (built.expenseRow['notes'] as String).contains('[FS_SHADOW_SPLITS:'),
        isFalse,
      );
    });

    test('applyRemapping merges duplicate splits when merging two participants', () {
      final modified = CsvMemberRemapper.applyRemapping(
        expenses: [importedShadowExpense],
        reassignmentMap: {'shadow_Suren': memberA.userId},
        displayNameByUserId: {memberA.userId: 'Noel'},
      );

      expect(modified.length, 1);
      final updated = modified.first;
      expect(updated.splits.length, 1);
      expect(updated.splits.single.userId, memberA.userId);
      expect(updated.splits.single.amount, 300.0);
    });

    test('applyRemapping converts a mapped member back to shadow and round-trips through Expense.fromJson', () {
      final modified = CsvMemberRemapper.applyRemapping(
        expenses: [importedMappedExpense],
        reassignmentMap: {memberB.userId: 'shadow_Kowsic'},
      );

      expect(modified.length, 1);
      final updated = modified.first;
      expect(updated.splits.any((s) => s.userId == 'shadow_Kowsic'), isTrue);

      final built = ExpenseRepository.buildBatchExpensePayload(
        exp: updated,
        cohortId: updated.cohortId,
        proxyUserId: memberA.userId,
        validMemberUserIds: {memberA.userId, memberB.userId},
      );
      expect(built.splitRows.length, 1);
      expect(
        (built.expenseRow['notes'] as String).contains('[FS_SHADOW_SPLITS:'),
        isTrue,
      );

      final rehydrated = Expense.fromJson({
        ...built.expenseRow,
        'splits': built.splitRows,
      });
      expect(rehydrated.splits.length, 2);
      expect(
        rehydrated.splits
            .firstWhere((s) => s.userId == 'shadow_Kowsic')
            .amount,
        100.0,
      );
    });

    test('formatParticipantName formats shadow IDs cleanly as former members', () {
      expect(
        CsvMemberRemapper.formatParticipantName('shadow_keith james'),
        'keith james (former)',
      );
      expect(
        CsvMemberRemapper.formatParticipantName(
          'user_123',
          resolvedMemberName: 'Noel Jaison',
        ),
        'Noel Jaison',
      );
      expect(
        CsvMemberRemapper.formatParticipantName('shadow_ ', fallback: 'Member'),
        'Member',
      );
      expect(
        CsvMemberRemapper.formatParticipantName('unknown_uuid', fallback: 'Unknown'),
        'Unknown',
      );
    });
  });
}
