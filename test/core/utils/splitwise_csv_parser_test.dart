import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:fairshare/core/algorithms/debt_simplifier.dart';
import 'package:fairshare/core/models/expense.dart';
import 'package:fairshare/core/models/group_member.dart';
import 'package:fairshare/core/utils/splitwise_csv_parser.dart';
import 'package:fairshare/data/repositories/expense_repository.dart';

void main() {
  group('SplitwiseCsvParser', () {
    const sampleHeader = 'Date,Description,Category,Cost,Currency,LK,Njj,KATTU PUCHI,keith james (removed)';

    test('parses RFC 4180 CSV tokens with commas and quotes', () {
      const csv = '''Date,Description,Category,Cost,Currency,Alice,Bob
2026-03-15,"Instamart(maggi,syrup,curd,banana)",Groceries,390.00,INR,-195.00,195.00
''';
      final result = SplitwiseCsvParser.parseSplitwiseCsv(csv);
      expect(result.rows.length, 1);
      expect(result.rows.first.description, 'Instamart(maggi,syrup,curd,banana)');
      expect(result.rows.first.cost, 390.00);
      expect(result.rows.first.category, 'house');
      expect(result.rows.first.primaryPayerName, 'Bob');
    });

    test('parses single-payer equal split row accurately', () {
      const csv = '''$sampleHeader
2026-03-09,Fans,General,2800.00,INR,-700.00,2100.00,-700.00,-700.00
''';
      final result = SplitwiseCsvParser.parseSplitwiseCsv(csv);
      expect(result.rows.length, 1);
      final row = result.rows.first;
      expect(row.primaryPayerName, 'Njj');
      expect(row.payments['Njj'], 2800.00);
      expect(row.shares['LK'], 700.00);
      expect(row.shares['Njj'], 700.00);
      expect(row.shares['KATTU PUCHI'], 700.00);
      expect(row.shares['keith james (removed)'], 700.00);
    });

    test('parses multi-payer expense row accurately', () {
      const csv = '''$sampleHeader
2026-03-09,moving fees,General,150.00,INR,50.00,-150.00,50.00,50.00
''';
      final result = SplitwiseCsvParser.parseSplitwiseCsv(csv);
      expect(result.rows.length, 1);
      final row = result.rows.first;
      expect(row.payments['LK'], 50.00);
      expect(row.payments['KATTU PUCHI'], 50.00);
      expect(row.payments['keith james (removed)'], 50.00);
      expect(row.shares['Njj'], 150.00);
    });

    test('parses 2-person subgroup expense row accurately', () {
      const csv = '''$sampleHeader
2026-03-18,poori,Dining out,92.00,INR,46.00,-46.00,0.00,0.00
''';
      final result = SplitwiseCsvParser.parseSplitwiseCsv(csv);
      expect(result.rows.length, 1);
      final row = result.rows.first;
      expect(row.primaryPayerName, 'LK');
      expect(row.payments['LK'], 92.00);
      expect(row.shares['LK'], 46.00);
      expect(row.shares['Njj'], 46.00);
      expect(row.shares.containsKey('KATTU PUCHI'), isFalse);
    });

    test('detects debt settlement payment rows', () {
      const csv = '''$sampleHeader
2026-03-11,keith j. paid Njj,Payment,110.00,INR,0.00,-110.00,0.00,110.00
''';
      final result = SplitwiseCsvParser.parseSplitwiseCsv(csv);
      expect(result.rows.length, 1);
      final row = result.rows.first;
      expect(row.isPayment, isTrue);
      expect(row.category, 'settlement');
      expect(row.primaryPayerName, 'keith james (removed)');
    });

    test('skips Total balance and Ending balance summary rows without doubling balances', () {
      const csv = '''$sampleHeader
2026-03-09,Fans,General,2800.00,INR,-700.00,2100.00,-700.00,-700.00
2026-03-11,keith j. paid Njj,Payment,700.00,INR,0.00,-700.00,0.00,700.00
2026-10-12,Total balance, , ,INR,-700.00,1400.00,-700.00,0.00
2026-10-12,Ending balance, , ,INR,-700.00,1400.00,-700.00,0.00
''';
      final result = SplitwiseCsvParser.parseSplitwiseCsv(csv);
      expect(result.rows.length, 2);
      expect(result.rows.any((r) => r.description.toLowerCase().contains('balance')), isFalse);
      expect(result.cumulativeNetBalances['LK'], closeTo(-700.0, 0.01));
      expect(result.cumulativeNetBalances['Njj'], closeTo(1400.0, 0.01));
      expect(result.cumulativeNetBalances['KATTU PUCHI'], closeTo(-700.0, 0.01));
      expect(result.cumulativeNetBalances['keith james (removed)'], closeTo(0.0, 0.01));
    });

    test('converts parsed row to canonical Expense with ID mapping', () {
      const csv = '''$sampleHeader
2026-03-09,Fans,General,2800.00,INR,-700.00,2100.00,-700.00,-700.00
''';
      final result = SplitwiseCsvParser.parseSplitwiseCsv(csv);
      final mapping = {
        'LK': 'user_lk',
        'Njj': 'user_njj',
        'KATTU PUCHI': 'user_kattu',
        'keith james (removed)': 'user_keith',
      };

      final expense = SplitwiseCsvParser.toExpense(
        row: result.rows.first,
        cohortId: 'cohort_flat',
        memberNameToUserId: mapping,
      );

      expect(expense.cohortId, 'cohort_flat');
      expect(expense.title, 'Fans');
      expect(expense.totalAmount, 2800.00);
      expect(expense.paidByUserId, 'user_njj');
      expect(expense.splits.length, 4);
      expect(expense.splits.firstWhere((s) => s.userId == 'user_lk').amount, 700.00);
    });

    test('cleans member name suffix like (removed)', () {
      expect(SplitwiseCsvParser.cleanMemberName('keith james (removed)'), 'keith james');
      expect(SplitwiseCsvParser.cleanMemberName('  Alice  '), 'Alice');
    });

    test('accurately classifies active members with pending balances vs settled members', () {
      const csv = '''Date,Description,Category,Cost,Currency,Alice,Bob,Charlie
2026-03-01,Dinner,Dining,300.00,INR,200.00,-100.00,-100.00
2026-03-02,Bob paid Alice,Payment,100.00,INR,-100.00,100.00,0.00
''';
      final result = SplitwiseCsvParser.parseSplitwiseCsv(csv);
      expect(result.cumulativeNetBalances['Alice'], closeTo(100.0, 0.01));
      expect(result.cumulativeNetBalances['Bob'], closeTo(0.0, 0.01));
      expect(result.cumulativeNetBalances['Charlie'], closeTo(-100.0, 0.01));

      expect(result.activeMemberNames, containsAll(['Alice', 'Charlie']));
      expect(result.activeMemberNames.contains('Bob'), isFalse);
      expect(result.settledMemberNames, contains('Bob'));
    });

    test('preserves exact FairShare balances across Postgres round-trip with shadow member and Total balance row', () {
      const cohortId = '11111111-1111-4111-8111-111111111111';
      const uLk = '22222222-2222-4222-8222-222222222222';
      const uNjj = '33333333-3333-4333-8333-333333333333';
      const uKattu = '44444444-4444-4444-8444-444444444444';

      const csv = '''Date,Description,Category,Cost,Currency,LK,Njj,KATTU PUCHI,keith james (removed)
2026-03-09,moving fees,General,150.00,INR,50.00,-150.00,50.00,50.00
2026-03-09,porter for moving,General,400.00,INR,-100.00,-100.00,-100.00,300.00
2026-03-09,"Instamart(maggi,syrup,curd,banana)",Groceries,400.00,INR,-100.00,300.00,-100.00,-100.00
2026-03-11,keith j. paid Njj,Payment,250.00,INR,0.00,-250.00,0.00,250.00
2026-03-11,keith j. paid KATTU P.,Payment,500.00,INR,0.00,0.00,-500.00,500.00
2026-03-12,Dmart,Household supplies,1000.00,INR,-250.00,-250.00,750.00,-250.00
2026-03-13,LK paid keith,Payment,750.00,INR,750.00,0.00,0.00,-750.00
2026-10-12,Total balance, , ,INR,350.00,-450.00,100.00,0.00
''';

      final parsed = SplitwiseCsvParser.parseSplitwiseCsv(csv);
      expect(parsed.rows.length, 7);
      expect(parsed.activeMemberNames, ['LK', 'Njj', 'KATTU PUCHI']);
      expect(parsed.settledMemberNames, ['keith james (removed)']);

      final mapping = {
        'LK': uLk,
        'Njj': uNjj,
        'KATTU PUCHI': uKattu,
        'keith james (removed)': 'shadow_keith james',
      };

      final validUuids = {uLk, uNjj, uKattu};
      final List<Expense> reloadedFromDb = [];
      for (final row in parsed.rows) {
        final exp = SplitwiseCsvParser.toExpense(
          row: row,
          cohortId: cohortId,
          memberNameToUserId: mapping,
        );
        final payload = ExpenseRepository.buildBatchExpensePayload(
          exp: exp,
          cohortId: cohortId,
          proxyUserId: uLk,
          validMemberUserIds: validUuids,
        );
        // Ensure Postgres FK compliance on expenseRow and splitRows
        expect(validUuids.contains(payload.expenseRow['paid_by_user_id']), isTrue);
        for (final s in payload.splitRows) {
          expect(validUuids.contains(s['user_id']), isTrue);
        }
        // Rehydrate as fetchExpensesForCohort does via Expense.fromJson
        reloadedFromDb.add(Expense.fromJson({
          ...payload.expenseRow,
          'expense_splits': payload.splitRows,
        }));
      }

      final members = [
        GroupMember(id: 'm1', cohortId: cohortId, userId: uLk, role: 'admin', joinedAt: DateTime(2026)),
        GroupMember(id: 'm2', cohortId: cohortId, userId: uNjj, role: 'member', joinedAt: DateTime(2026)),
        GroupMember(id: 'm3', cohortId: cohortId, userId: uKattu, role: 'member', joinedAt: DateTime(2026)),
      ];

      final simplified = DebtSimplifier.calculateSimplifiedDebts(
        cohortId: cohortId,
        members: members,
        expenses: reloadedFromDb,
      );

      expect(simplified.netBalances[uLk], closeTo(350.00, 0.01));
      expect(simplified.netBalances[uNjj], closeTo(-450.00, 0.01));
      expect(simplified.netBalances[uKattu], closeTo(100.00, 0.01));
      expect(simplified.simplifiedDebts.length, 2);
      expect(simplified.simplifiedDebts.fold<double>(0.0, (s, d) => s + d.amount), closeTo(450.00, 0.01));
    });

    test('successfully parses actual .misc/export.csv (311 rows) with exact Splitwise balance parity', () {
      final file = File('.misc/export.csv');
      if (!file.existsSync()) return;

      final content = file.readAsStringSync();
      final result = SplitwiseCsvParser.parseSplitwiseCsv(content);
      expect(result.memberNames.length, 4);
      expect(result.currency, 'INR');
      expect(result.rows.length, 311);
      expect(result.rows.any((r) => r.description.toLowerCase() == 'total balance'), isFalse);
      expect(result.activeMemberNames, ['LK', 'Njj', 'KATTU PUCHI']);
      expect(result.settledMemberNames, ['keith james (removed)']);
      expect(result.cumulativeNetBalances['LK'], closeTo(-457.05, 0.01));
      expect(result.cumulativeNetBalances['Njj'], closeTo(-247.15, 0.01));
      expect(result.cumulativeNetBalances['KATTU PUCHI'], closeTo(704.20, 0.01));
      expect(result.cumulativeNetBalances['keith james (removed)'], closeTo(0.0, 0.01));

      const cohortId = '11111111-1111-4111-8111-111111111111';
      const uLk = '22222222-2222-4222-8222-222222222222';
      const uNjj = '33333333-3333-4333-8333-333333333333';
      const uKattu = '44444444-4444-4444-8444-444444444444';
      final validUuids = {uLk, uNjj, uKattu};
      final mapping = {
        'LK': uLk,
        'Njj': uNjj,
        'KATTU PUCHI': uKattu,
        'keith james (removed)': 'shadow_keith james',
      };

      final List<Expense> reloaded = [];
      for (final row in result.rows) {
        final exp = SplitwiseCsvParser.toExpense(
          row: row,
          cohortId: cohortId,
          memberNameToUserId: mapping,
        );
        final payload = ExpenseRepository.buildBatchExpensePayload(
          exp: exp,
          cohortId: cohortId,
          proxyUserId: uLk,
          validMemberUserIds: validUuids,
        );
        reloaded.add(Expense.fromJson({
          ...payload.expenseRow,
          'expense_splits': payload.splitRows,
        }));
      }

      final members = [
        GroupMember(id: 'm1', cohortId: cohortId, userId: uLk, role: 'admin', joinedAt: DateTime(2026)),
        GroupMember(id: 'm2', cohortId: cohortId, userId: uNjj, role: 'member', joinedAt: DateTime(2026)),
        GroupMember(id: 'm3', cohortId: cohortId, userId: uKattu, role: 'member', joinedAt: DateTime(2026)),
      ];

      final simplified = DebtSimplifier.calculateSimplifiedDebts(
        cohortId: cohortId,
        members: members,
        expenses: reloaded,
      );

      expect(simplified.netBalances[uLk], closeTo(-457.05, 0.02));
      expect(simplified.netBalances[uNjj], closeTo(-247.15, 0.02));
      expect(simplified.netBalances[uKattu], closeTo(704.20, 0.02));
      expect(simplified.simplifiedDebts.length, 2);
      expect(
        simplified.simplifiedDebts.firstWhere((d) => d.fromUserId == uLk).amount,
        closeTo(457.05, 0.02),
      );
      expect(
        simplified.simplifiedDebts.firstWhere((d) => d.fromUserId == uNjj).amount,
        closeTo(247.15, 0.02),
      );
    });
  });
}
