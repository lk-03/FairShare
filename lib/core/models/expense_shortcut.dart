import '../utils/expense_split_calculator.dart';
import 'expense.dart';
import 'group_member.dart';
import 'split.dart';

/// Represents a reusable group-scoped quick expense preset/shortcut
class ExpenseShortcut {
  final String id;
  final String cohortId;
  final String title;
  final String category;
  final String? customIcon;
  final double amount;
  final String? paidByUserId;
  final String splitType;
  final bool? isMultiplePayers;
  final Map<String, double>? paidAmounts;
  final List<String>? includedMemberIds;
  final Map<String, double>? exactSplits;
  final Map<String, double>? percentageSplits;
  final Map<String, double>? sharesSplits;
  final Map<String, double>? adjustmentSplits;
  final String? recurrenceCadence; // null | 'weekly' | 'monthly' | 'custom_day'
  final int? recurrenceDayOfMonth; // 1..31
  final DateTime? nextDueAt;
  final DateTime createdAt;

  const ExpenseShortcut({
    required this.id,
    required this.cohortId,
    required this.title,
    this.category = 'general',
    this.customIcon,
    required this.amount,
    this.paidByUserId,
    this.splitType = 'equal',
    this.isMultiplePayers,
    this.paidAmounts,
    this.includedMemberIds,
    this.exactSplits,
    this.percentageSplits,
    this.sharesSplits,
    this.adjustmentSplits,
    this.recurrenceCadence,
    this.recurrenceDayOfMonth,
    this.nextDueAt,
    required this.createdAt,
  });

  bool get isRecurring =>
      recurrenceCadence != null && recurrenceCadence!.trim().isNotEmpty;

  bool get isDue =>
      isRecurring && nextDueAt != null && !nextDueAt!.isAfter(DateTime.now());

  String get recurrenceLabel {
    if (!isRecurring) return '';
    if (recurrenceCadence == 'weekly') return 'Weekly';
    if (recurrenceDayOfMonth != null) {
      return 'Monthly (Day $recurrenceDayOfMonth)';
    }
    return 'Monthly';
  }

  /// Computes the next due date strictly after [from] (defaulting to now).
  DateTime computeNextDueDate({DateTime? from}) {
    final anchor = from ?? DateTime.now();
    if (recurrenceCadence == 'weekly') {
      return anchor.add(const Duration(days: 7));
    }
    final targetDay = recurrenceDayOfMonth ?? anchor.day;
    var year = anchor.year;
    var month = anchor.month + 1;
    if (month > 12) {
      month = 1;
      year += 1;
    }
    final lastDayOfMonth = DateTime(year, month + 1, 0).day;
    final clampedDay = targetDay.clamp(1, lastDayOfMonth);
    return DateTime(year, month, clampedDay, 9, 0);
  }

  /// Materializes this shortcut into an [Expense] using current group [members].
  Expense toExpense({
    required List<GroupMember> members,
    String? fallbackPaidByUserId,
    String? createdByUserId,
    String? createdByName,
  }) {
    final memberIds = members.map((m) => m.userId).toList();
    final effectivePaidBy = (paidByUserId != null &&
            paidByUserId!.isNotEmpty &&
            (memberIds.isEmpty || memberIds.contains(paidByUserId)))
        ? paidByUserId!
        : (fallbackPaidByUserId ??
            (memberIds.isNotEmpty ? memberIds.first : ''));

    final List<ExpensePayer> payers;
    if (isMultiplePayers == true &&
        paidAmounts != null &&
        paidAmounts!.isNotEmpty) {
      payers = paidAmounts!.entries
          .where((e) => e.value > 0)
          .map((e) => ExpensePayer(userId: e.key, amount: e.value))
          .toList();
    } else {
      payers = [ExpensePayer(userId: effectivePaidBy, amount: amount)];
    }

    final parsedType = SplitType.fromString(splitType);
    List<ExpenseSplit> splits = [];

    if (parsedType == SplitType.exact &&
        exactSplits != null &&
        exactSplits!.isNotEmpty) {
      splits = exactSplits!.entries
          .map((e) => ExpenseSplit(userId: e.key, amount: e.value))
          .toList();
    } else if (parsedType == SplitType.percentage &&
        percentageSplits != null &&
        percentageSplits!.isNotEmpty) {
      splits = ExpenseSplitCalculator.calculatePercentage(
        total: amount,
        pctByUser: percentageSplits!,
        memberOrder: memberIds.isNotEmpty
            ? memberIds
            : percentageSplits!.keys.toList(),
      );
    } else if (parsedType == SplitType.shares &&
        sharesSplits != null &&
        sharesSplits!.isNotEmpty) {
      splits = ExpenseSplitCalculator.calculateShares(
        total: amount,
        sharesByUser: sharesSplits!.map((k, v) => MapEntry(k, v.round())),
        memberOrder:
            memberIds.isNotEmpty ? memberIds : sharesSplits!.keys.toList(),
      );
    } else if (parsedType == SplitType.adjustment &&
        adjustmentSplits != null &&
        adjustmentSplits!.isNotEmpty) {
      final baseIds =
          (includedMemberIds != null && includedMemberIds!.isNotEmpty)
              ? includedMemberIds!
              : (memberIds.isNotEmpty
                  ? memberIds
                  : adjustmentSplits!.keys.toList());
      splits = ExpenseSplitCalculator.calculateAdjustment(
        total: amount,
        adjByUser: adjustmentSplits!,
        participantIds: baseIds,
      );
    } else {
      final targetIds =
          (includedMemberIds != null && includedMemberIds!.isNotEmpty)
              ? includedMemberIds!
                  .where((id) => memberIds.isEmpty || memberIds.contains(id))
                  .toList()
              : memberIds;
      final finalIds = targetIds.isNotEmpty ? targetIds : memberIds;
      splits = ExpenseSplitCalculator.calculateEqual(amount, finalIds);
    }

    final now = DateTime.now();
    return Expense(
      id: 'exp_${now.millisecondsSinceEpoch}',
      cohortId: cohortId,
      title: title,
      category: category,
      customIcon: customIcon,
      totalAmount: amount,
      paidByUserId: payers.isNotEmpty ? payers.first.userId : effectivePaidBy,
      payers: payers,
      splitType: parsedType,
      splits: splits,
      createdAt: now,
      updatedAt: now,
      createdByUserId: createdByUserId,
      createdByName: createdByName,
    );
  }

  factory ExpenseShortcut.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic>? splitPayload;
    if (json['split_payload'] != null && json['split_payload'] is Map<String, dynamic>) {
      splitPayload = json['split_payload'] as Map<String, dynamic>;
    } else if (json['split_payload'] is Map) {
      splitPayload = Map<String, dynamic>.from(json['split_payload'] as Map);
    }

    Map<String, double>? parseDoubleMap(dynamic raw) {
      if (raw == null || raw is! Map) return null;
      return raw.map((k, v) => MapEntry(k.toString(), (v as num).toDouble()));
    }

    List<String>? parseStringList(dynamic raw) {
      if (raw == null || raw is! List) return null;
      return raw.map((e) => e.toString()).toList();
    }

    final rawNextDue =
        splitPayload?['nextDueAt'] ?? json['nextDueAt'] ?? json['next_due_at'];

    return ExpenseShortcut(
      id: json['id'] as String? ?? '',
      cohortId: json['cohort_id'] as String? ?? json['cohortId'] as String? ?? '',
      title: json['title'] as String? ?? '',
      category: json['category'] as String? ?? 'general',
      customIcon: json['custom_icon'] as String? ?? json['customIcon'] as String?,
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      paidByUserId: json['paid_by_user_id'] as String? ?? json['paidByUserId'] as String?,
      splitType: json['split_type'] as String? ?? json['splitType'] as String? ?? 'equal',
      isMultiplePayers: splitPayload?['isMultiplePayers'] as bool? ??
          json['isMultiplePayers'] as bool?,
      paidAmounts: parseDoubleMap(splitPayload?['paidAmounts'] ?? json['paidAmounts']),
      includedMemberIds: parseStringList(
          splitPayload?['includedMemberIds'] ?? json['includedMemberIds']),
      exactSplits: parseDoubleMap(splitPayload?['exactSplits'] ?? json['exactSplits']),
      percentageSplits: parseDoubleMap(
          splitPayload?['percentageSplits'] ?? json['percentageSplits']),
      sharesSplits: parseDoubleMap(splitPayload?['sharesSplits'] ?? json['sharesSplits']),
      adjustmentSplits: parseDoubleMap(
          splitPayload?['adjustmentSplits'] ?? json['adjustmentSplits']),
      recurrenceCadence: (splitPayload?['recurrenceCadence'] ??
          json['recurrenceCadence']) as String?,
      recurrenceDayOfMonth: ((splitPayload?['recurrenceDayOfMonth'] ??
              json['recurrenceDayOfMonth']) as num?)
          ?.toInt(),
      nextDueAt: rawNextDue != null ? DateTime.tryParse(rawNextDue.toString()) : null,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString()) ?? DateTime.now()
          : (json['createdAt'] != null
              ? DateTime.tryParse(json['createdAt'].toString()) ?? DateTime.now()
              : DateTime.now()),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'cohort_id': cohortId,
      'title': title,
      'category': category,
      if (customIcon != null) 'custom_icon': customIcon,
      'amount': amount,
      'paid_by_user_id': paidByUserId,
      'split_type': splitType,
      'split_payload': {
        if (isMultiplePayers != null) 'isMultiplePayers': isMultiplePayers,
        if (paidAmounts != null) 'paidAmounts': paidAmounts,
        if (includedMemberIds != null) 'includedMemberIds': includedMemberIds,
        if (exactSplits != null) 'exactSplits': exactSplits,
        if (percentageSplits != null) 'percentageSplits': percentageSplits,
        if (sharesSplits != null) 'sharesSplits': sharesSplits,
        if (adjustmentSplits != null) 'adjustmentSplits': adjustmentSplits,
        if (recurrenceCadence != null) 'recurrenceCadence': recurrenceCadence,
        if (recurrenceDayOfMonth != null)
          'recurrenceDayOfMonth': recurrenceDayOfMonth,
        if (nextDueAt != null) 'nextDueAt': nextDueAt!.toIso8601String(),
      },
      'created_at': createdAt.toIso8601String(),
    };
  }

  ExpenseShortcut copyWith({
    String? id,
    String? cohortId,
    String? title,
    String? category,
    String? customIcon,
    double? amount,
    String? paidByUserId,
    String? splitType,
    bool? isMultiplePayers,
    Map<String, double>? paidAmounts,
    List<String>? includedMemberIds,
    Map<String, double>? exactSplits,
    Map<String, double>? percentageSplits,
    Map<String, double>? sharesSplits,
    Map<String, double>? adjustmentSplits,
    String? recurrenceCadence,
    bool clearRecurrence = false,
    int? recurrenceDayOfMonth,
    DateTime? nextDueAt,
    DateTime? createdAt,
  }) {
    return ExpenseShortcut(
      id: id ?? this.id,
      cohortId: cohortId ?? this.cohortId,
      title: title ?? this.title,
      category: category ?? this.category,
      customIcon: customIcon ?? this.customIcon,
      amount: amount ?? this.amount,
      paidByUserId: paidByUserId ?? this.paidByUserId,
      splitType: splitType ?? this.splitType,
      isMultiplePayers: isMultiplePayers ?? this.isMultiplePayers,
      paidAmounts: paidAmounts ?? this.paidAmounts,
      includedMemberIds: includedMemberIds ?? this.includedMemberIds,
      exactSplits: exactSplits ?? this.exactSplits,
      percentageSplits: percentageSplits ?? this.percentageSplits,
      sharesSplits: sharesSplits ?? this.sharesSplits,
      adjustmentSplits: adjustmentSplits ?? this.adjustmentSplits,
      recurrenceCadence: clearRecurrence
          ? null
          : (recurrenceCadence ?? this.recurrenceCadence),
      recurrenceDayOfMonth: clearRecurrence
          ? null
          : (recurrenceDayOfMonth ?? this.recurrenceDayOfMonth),
      nextDueAt: clearRecurrence ? null : (nextDueAt ?? this.nextDueAt),
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
