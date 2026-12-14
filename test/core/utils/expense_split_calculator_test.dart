import 'package:flutter_test/flutter_test.dart';
import 'package:fairshare/core/models/split.dart';
import 'package:fairshare/core/utils/expense_split_calculator.dart';

void main() {
  group('ExpenseSplitCalculator', () {
    test('calculateEqual preserves member subset and reconciles paise cleanly', () {
      final splits = ExpenseSplitCalculator.calculateEqual(100.0, ['u1', 'u2', 'u3']);
      expect(splits.length, 3);
      expect(splits[0].amount, 33.34);
      expect(splits[1].amount, 33.33);
      expect(splits[2].amount, 33.33);
      expect(splits.fold(0.0, (s, x) => s + x.amount), closeTo(100.0, 0.001));
    });

    test('calculatePercentage reconciles penny rounding onto largest participant', () {
      final splits = ExpenseSplitCalculator.calculatePercentage(
        total: 100.0,
        pctByUser: {'u1': 33.33, 'u2': 33.33, 'u3': 33.34},
        memberOrder: ['u1', 'u2', 'u3'],
      );
      final sum = splits.fold(0.0, (s, x) => s + x.amount);
      expect(sum, closeTo(100.0, 0.001));
      expect(splits.firstWhere((s) => s.userId == 'u1').percentage, 33.33);
    });

    test('calculateShares stores shares metadata and reconciles pennies', () {
      final splits = ExpenseSplitCalculator.calculateShares(
        total: 100.0,
        sharesByUser: {'u1': 2, 'u2': 1, 'u3': 0},
        memberOrder: ['u1', 'u2', 'u3'],
      );
      expect(splits.length, 2);
      expect(splits[0].userId, 'u1');
      expect(splits[0].shares, 2.0);
      expect(splits[0].amount, 66.67);
      expect(splits[1].userId, 'u2');
      expect(splits[1].shares, 1.0);
      expect(splits[1].amount, 33.33);
    });

    test('calculateAdjustment distributes remainder equally and preserves adjustment field', () {
      final splits = ExpenseSplitCalculator.calculateAdjustment(
        total: 1000.0,
        adjByUser: {'u1': 200.0, 'u2': 0.0, 'u3': 0.0},
        participantIds: ['u1', 'u2', 'u3'],
      );
      expect(splits.length, 3);
      expect(splits[0].amount, closeTo(466.67, 0.01));
      expect(splits[0].adjustment, 200.0);
      expect(splits[1].adjustment, isNull);
      expect(splits.fold(0.0, (s, x) => s + x.amount), closeTo(1000.0, 0.001));
    });

    test('recalculateForNewTotal preserves excluded equal members, shares, percentages, and adjustments', () {
      // Equal with excluded u2
      final eq = ExpenseSplitCalculator.recalculateForNewTotal(
        splitType: SplitType.equal,
        newTotal: 1500.0,
        existingSplits: const [
          ExpenseSplit(userId: 'u1', amount: 500.0),
          ExpenseSplit(userId: 'u3', amount: 500.0),
        ],
        allMemberIds: ['u1', 'u2', 'u3'],
      );
      expect(eq.map((s) => s.userId).toList(), ['u1', 'u3']);
      expect(eq[0].amount, 750.0);
      expect(eq[1].amount, 750.0);

      // Shares
      final sh = ExpenseSplitCalculator.recalculateForNewTotal(
        splitType: SplitType.shares,
        newTotal: 300.0,
        existingSplits: const [
          ExpenseSplit(userId: 'u1', amount: 200.0, shares: 2.0),
          ExpenseSplit(userId: 'u2', amount: 100.0, shares: 1.0),
        ],
        allMemberIds: ['u1', 'u2', 'u3'],
      );
      expect(sh[0].amount, 200.0);
      expect(sh[0].shares, 2.0);
      expect(sh[1].amount, 100.0);
      expect(sh[1].shares, 1.0);

      // Exact remains stale so validation can warn cleanly
      final ex = ExpenseSplitCalculator.recalculateForNewTotal(
        splitType: SplitType.exact,
        newTotal: 900.0,
        existingSplits: const [
          ExpenseSplit(userId: 'u1', amount: 300.0),
          ExpenseSplit(userId: 'u2', amount: 200.0),
        ],
        allMemberIds: ['u1', 'u2'],
      );
      expect(ex.fold(0.0, (s, x) => s + x.amount), 500.0);
    });
  });
}
