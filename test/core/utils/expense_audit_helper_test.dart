import 'package:flutter_test/flutter_test.dart';
import 'package:fairshare/core/models/expense.dart';
import 'package:fairshare/core/models/split.dart';
import 'package:fairshare/core/utils/expense_audit_helper.dart';
import 'package:fairshare/data/repositories/expense_repository.dart';

void main() {
  final now = DateTime(2026, 12, 22, 19, 12);

  final baseExpense = Expense(
    id: '11111111-1111-4111-8111-111111111111',
    cohortId: '22222222-2222-4222-8222-222222222222',
    title: 'Power Bill',
    category: 'bills',
    totalAmount: 1500,
    paidByUserId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    payers: const [
      ExpensePayer(
        userId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        amount: 1500,
      ),
    ],
    splitType: SplitType.equal,
    splits: const [
      ExpenseSplit(userId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', amount: 750),
      ExpenseSplit(userId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', amount: 750),
    ],
    createdAt: now,
    updatedAt: now,
    createdByUserId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    createdByName: 'Lokesh',
  );

  group('ExpenseAuditHelper', () {
    test('returns null when nothing changed', () {
      expect(
        ExpenseAuditHelper.buildEditSummary(
          before: baseExpense,
          after: baseExpense.copyWith(updatedAt: now.add(const Duration(minutes: 5))),
        ),
        isNull,
      );
    });

    test('summarizes amount, payer, and split changes cleanly', () {
      final edited = baseExpense.copyWith(
        totalAmount: 1800,
        paidByUserId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        payers: const [
          ExpensePayer(
            userId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
            amount: 1800,
          ),
        ],
        splitType: SplitType.exact,
        splits: const [
          ExpenseSplit(userId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', amount: 1000),
          ExpenseSplit(userId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', amount: 800),
        ],
      );

      final summary = ExpenseAuditHelper.buildEditSummary(
        before: baseExpense,
        after: edited,
        memberNames: const {
          'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa': 'Lokesh',
          'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb': 'Noel Jaison',
        },
      );

      expect(summary, isNotNull);
      expect(ExpenseAuditHelper.isAuditComment(summary!), isTrue);
      final stripped = ExpenseAuditHelper.stripPrefix(summary);
      expect(stripped, contains('amount ₹1,500.00 → ₹1,800.00'));
      expect(stripped, contains('paid by Lokesh → Noel Jaison'));
      expect(stripped, contains('split equal → exact'));
    });
  });

  group('Expense createdBy persistence', () {
    test('preserves createdByUserId and createdByName through buildBatchExpensePayload and fromJson', () {
      final payload = ExpenseRepository.buildBatchExpensePayload(
        exp: baseExpense,
        cohortId: baseExpense.cohortId,
        proxyUserId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        validMemberUserIds: const {
          'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
          'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        },
      );

      final restored = Expense.fromJson({
        ...payload.expenseRow,
        'splits': payload.splitRows,
      });

      expect(restored.createdByUserId, 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
      expect(restored.createdByName, 'Lokesh');
      expect(restored.notes, isNull);
    });
  });
}
