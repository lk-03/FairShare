import '../models/split.dart';

/// Pure split-calculation engine shared across expense creation and editing sheets.
/// Guarantees penny-exact reconciliation so split totals match [total] to ₹0.01.
class ExpenseSplitCalculator {
  const ExpenseSplitCalculator._();

  static double _round2(double value) => (value * 100).round() / 100.0;

  /// Distributes [total] equally across [memberIds], assigning any sub-paisa
  /// remainder to the first member so the sum matches [total].
  static List<ExpenseSplit> calculateEqual(
    double total,
    List<String> memberIds,
  ) {
    if (memberIds.isEmpty || total <= 0) return const [];
    final count = memberIds.length;
    final base = (total / count * 100).floor() / 100.0;
    final remainder = double.parse((total - (base * count)).toStringAsFixed(2));

    return memberIds.asMap().entries.map((entry) {
      final idx = entry.key;
      final uid = entry.value;
      final amt = idx == 0 ? _round2(base + remainder) : base;
      return ExpenseSplit(userId: uid, amount: amt);
    }).toList();
  }

  /// Calculates exact split amounts from [pctByUser] (0-100 scale) across [memberOrder]
  /// with penny reconciliation onto the largest split so total matches [total].
  static List<ExpenseSplit> calculatePercentage({
    required double total,
    required Map<String, double> pctByUser,
    required List<String> memberOrder,
  }) {
    final activeIds = <String>[];
    final rawByUser = <String, double>{};
    for (final uid in memberOrder) {
      final pct = pctByUser[uid] ?? 0.0;
      if (pct > 0) {
        activeIds.add(uid);
        rawByUser[uid] = (total * pct) / 100.0;
      }
    }
    if (activeIds.isEmpty) return const [];

    final reconciled = _reconcilePennies(rawByUser, total, activeIds);
    return activeIds
        .map(
          (uid) => ExpenseSplit(
            userId: uid,
            amount: reconciled[uid] ?? 0.0,
            percentage: pctByUser[uid],
          ),
        )
        .toList();
  }

  /// Calculates proportional amounts from integer [sharesByUser] across [memberOrder]
  /// with penny reconciliation and persists each member's [ExpenseSplit.shares].
  static List<ExpenseSplit> calculateShares({
    required double total,
    required Map<String, int> sharesByUser,
    required List<String> memberOrder,
  }) {
    int totalShares = 0;
    final activeIds = <String>[];
    for (final uid in memberOrder) {
      final sh = sharesByUser[uid] ?? 0;
      if (sh > 0) {
        totalShares += sh;
        activeIds.add(uid);
      }
    }
    if (totalShares <= 0 || activeIds.isEmpty) return const [];

    final rawByUser = <String, double>{
      for (final uid in activeIds) uid: (total * sharesByUser[uid]!) / totalShares,
    };
    final reconciled = _reconcilePennies(rawByUser, total, activeIds);
    return activeIds
        .map(
          (uid) => ExpenseSplit(
            userId: uid,
            amount: reconciled[uid] ?? 0.0,
            shares: sharesByUser[uid]!.toDouble(),
          ),
        )
        .toList();
  }

  /// Distributes `(total - sum(adjByUser))` equally across [participantIds], then adds
  /// each member's extra adjustment and reconciles pennies.
  static List<ExpenseSplit> calculateAdjustment({
    required double total,
    required Map<String, double> adjByUser,
    required List<String> participantIds,
  }) {
    if (participantIds.isEmpty) return const [];
    final adjSum = participantIds.fold(
      0.0,
      (sum, uid) => sum + (adjByUser[uid] ?? 0.0),
    );
    final remainder = total - adjSum;
    final base = remainder / participantIds.length;

    final rawByUser = <String, double>{
      for (final uid in participantIds) uid: base + (adjByUser[uid] ?? 0.0),
    };
    final reconciled = _reconcilePennies(rawByUser, total, participantIds);
    return participantIds.map((uid) {
      final adj = adjByUser[uid] ?? 0.0;
      return ExpenseSplit(
        userId: uid,
        amount: reconciled[uid] ?? 0.0,
        adjustment: adj.abs() > 0.001 ? _round2(adj) : null,
      );
    }).toList();
  }

  /// Recomputes [existingSplits] when [newTotal] changes while preserving user selections
  /// (`equal`), percentages (`percentage`), shares (`shares`), or adjustments (`adjustment`).
  /// For `exact` and `itemized`, existing explicit amounts are kept untouched.
  static List<ExpenseSplit> recalculateForNewTotal({
    required SplitType splitType,
    required double newTotal,
    required List<ExpenseSplit> existingSplits,
    required List<String> allMemberIds,
  }) {
    if (newTotal <= 0) return const [];

    switch (splitType) {
      case SplitType.equal:
        final selectedIds = existingSplits.isNotEmpty
            ? existingSplits
                .map((s) => s.userId)
                .where(allMemberIds.contains)
                .toList()
            : allMemberIds;
        final targetIds = selectedIds.isNotEmpty ? selectedIds : allMemberIds;
        return calculateEqual(newTotal, targetIds);

      case SplitType.percentage:
        if (existingSplits.isEmpty) return calculateEqual(newTotal, allMemberIds);
        final pctByUser = <String, double>{};
        final order = <String>[];
        for (final s in existingSplits) {
          if (s.percentage != null && s.percentage! > 0) {
            order.add(s.userId);
            pctByUser[s.userId] = s.percentage!;
          }
        }
        if (order.isEmpty) return existingSplits;
        return calculatePercentage(
          total: newTotal,
          pctByUser: pctByUser,
          memberOrder: order,
        );

      case SplitType.shares:
        if (existingSplits.isEmpty) return calculateEqual(newTotal, allMemberIds);
        final sharesByUser = <String, int>{};
        final order = <String>[];
        for (final s in existingSplits) {
          final sh = s.shares?.round() ?? 0;
          if (sh > 0) {
            order.add(s.userId);
            sharesByUser[s.userId] = sh;
          }
        }
        if (order.isEmpty) return existingSplits;
        return calculateShares(
          total: newTotal,
          sharesByUser: sharesByUser,
          memberOrder: order,
        );

      case SplitType.adjustment:
        if (existingSplits.isEmpty) return calculateEqual(newTotal, allMemberIds);
        final adjByUser = <String, double>{};
        final participants = <String>[];
        double adjSum = 0.0;
        for (final s in existingSplits) {
          participants.add(s.userId);
          final adj = s.adjustment ?? 0.0;
          adjByUser[s.userId] = adj;
          adjSum += adj;
        }
        if (adjSum > newTotal + 0.01) {
          // New total is smaller than fixed adjustments; keep stale splits so validation flags it
          return existingSplits;
        }
        return calculateAdjustment(
          total: newTotal,
          adjByUser: adjByUser,
          participantIds: participants,
        );

      case SplitType.exact:
      case SplitType.itemized:
        return existingSplits;
    }
  }

  static Map<String, double> _reconcilePennies(
    Map<String, double> rawByUser,
    double targetTotal,
    List<String> order,
  ) {
    final rounded = <String, double>{};
    double sum = 0.0;
    for (final uid in order) {
      final val = _round2((rawByUser[uid] ?? 0.0).clamp(0.0, double.infinity));
      rounded[uid] = val;
      sum += val;
    }

    final diff = _round2(targetTotal - sum);
    if (diff.abs() >= 0.009 && order.isNotEmpty) {
      String targetUid = order.first;
      double maxAmt = rounded[targetUid] ?? 0.0;
      for (final uid in order) {
        final amt = rounded[uid] ?? 0.0;
        if (amt > maxAmt) {
          maxAmt = amt;
          targetUid = uid;
        }
      }
      rounded[targetUid] =
          _round2(((rounded[targetUid] ?? 0.0) + diff).clamp(0.0, double.infinity));
    }

    return rounded;
  }
}
