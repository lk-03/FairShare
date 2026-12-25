import '../models/expense.dart';
import '../models/group_member.dart';
import '../models/split.dart';

/// Prefix used to identify unlinked/former Splitwise participants stored as shadow members.
const String shadowMemberPrefix = 'shadow_';

/// Summary of a participant appearing in imported CSV expenses for a group.
class ImportedParticipantSummary {
  final String userId;
  final String displayName;
  final bool isShadow;
  final int transactionCount;
  final double netBalance;

  const ImportedParticipantSummary({
    required this.userId,
    required this.displayName,
    required this.isShadow,
    required this.transactionCount,
    required this.netBalance,
  });
}

/// Inspects and reassigns participant identities across imported Splitwise CSV expenses.
class CsvMemberRemapper {
  static final RegExp _originalPayerRegex =
      RegExp(r'\[Original Payer:\s*([^\]]+)\]');
  static final RegExp _fsPayersRegex =
      RegExp(r'\[FS_PAYERS:\s*(\[.*?\])\]', dotAll: true);
  static final RegExp _fsShadowSplitsRegex =
      RegExp(r'\[FS_SHADOW_SPLITS:\s*(\[.*?\])\]', dotAll: true);
  static final RegExp _fsCreatedByRegex =
      RegExp(r'\[FS_CREATED_BY:\s*(.*?)\]', dotAll: true);

  /// Returns `true` if [expense] originated from a Splitwise CSV import or holds shadow IDs.
  static bool isImportedExpense(Expense expense) {
    final notes = expense.notes;
    if (notes != null &&
        (notes.contains('Imported from Splitwise') ||
            notes.contains('[FS_IMPORT_BATCH:'))) {
      return true;
    }
    if (expense.paidByUserId.startsWith(shadowMemberPrefix)) return true;
    if (expense.payers.any((p) => p.userId.startsWith(shadowMemberPrefix))) {
      return true;
    }
    if (expense.splits.any((s) => s.userId.startsWith(shadowMemberPrefix))) {
      return true;
    }
    return false;
  }

  /// Extracts a human-readable label for a [userId] (stripping `shadow_` if shadow).
  static String shadowDisplayName(String userId) {
    if (userId.startsWith(shadowMemberPrefix)) {
      return userId.substring(shadowMemberPrefix.length);
    }
    return userId;
  }

  /// Formats a participant name for display, labeling former shadow members cleanly.
  static String formatParticipantName(
    String userId, {
    String? resolvedMemberName,
    String fallback = 'Member',
  }) {
    if (resolvedMemberName != null && resolvedMemberName.trim().isNotEmpty) {
      return resolvedMemberName;
    }
    if (userId.startsWith(shadowMemberPrefix)) {
      final raw = shadowDisplayName(userId).trim();
      if (raw.isNotEmpty) {
        return '$raw (former)';
      }
    }
    return fallback;
  }

  /// Builds a valid shadow ID from a plain member display name.
  static String toShadowId(String displayName) {
    final cleaned = displayName.trim();
    if (cleaned.startsWith(shadowMemberPrefix)) return cleaned;
    return '$shadowMemberPrefix$cleaned';
  }

  /// Removes serialized payer/split metadata tags before re-encoding via batch payload builder.
  static String? stripSerializedMetadataTags(String? notes) {
    if (notes == null) return null;
    final cleaned = notes
        .replaceAll(_originalPayerRegex, '')
        .replaceAll(_fsPayersRegex, '')
        .replaceAll(_fsShadowSplitsRegex, '')
        .replaceAll(_fsCreatedByRegex, '')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .join('\n')
        .trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  /// Summarizes every distinct participant across active imported expenses in [expenses].
  static List<ImportedParticipantSummary> extractParticipants(
    List<Expense> expenses,
    List<GroupMember> members,
  ) {
    final memberNames = <String, String>{
      for (final m in members) m.userId: m.displayName,
    };

    final Map<String, int> txCounts = {};
    final Map<String, double> netBalances = {};
    final Map<String, String> fallbackNames = {};

    for (final exp in expenses) {
      if (exp.isDeleted || !isImportedExpense(exp)) continue;

      final Set<String> touchedInExpense = {};
      if (exp.paidByUserId.isNotEmpty) {
        touchedInExpense.add(exp.paidByUserId);
        if (exp.paidByName != null && exp.paidByName!.trim().isNotEmpty) {
          fallbackNames.putIfAbsent(exp.paidByUserId, () => exp.paidByName!.trim());
        }
      }

      if (exp.payers.isNotEmpty) {
        for (final p in exp.payers) {
          if (p.userId.isEmpty) continue;
          touchedInExpense.add(p.userId);
          netBalances[p.userId] = (netBalances[p.userId] ?? 0.0) + p.amount;
        }
      } else if (exp.paidByUserId.isNotEmpty) {
        netBalances[exp.paidByUserId] =
            (netBalances[exp.paidByUserId] ?? 0.0) + exp.totalAmount;
      }

      for (final s in exp.splits) {
        if (s.userId.isEmpty) continue;
        touchedInExpense.add(s.userId);
        netBalances[s.userId] = (netBalances[s.userId] ?? 0.0) - s.amount;
      }

      for (final uid in touchedInExpense) {
        txCounts[uid] = (txCounts[uid] ?? 0) + 1;
      }
    }

    final summaries = txCounts.entries.map((entry) {
      final uid = entry.key;
      final isShadow = uid.startsWith(shadowMemberPrefix);
      final name = isShadow
          ? shadowDisplayName(uid)
          : (memberNames[uid] ?? fallbackNames[uid] ?? uid);
      final rawNet = netBalances[uid] ?? 0.0;
      return ImportedParticipantSummary(
        userId: uid,
        displayName: name,
        isShadow: isShadow,
        transactionCount: entry.value,
        netBalance: (rawNet * 100).round() / 100.0,
      );
    }).toList();

    summaries.sort((a, b) {
      if (a.isShadow != b.isShadow) return a.isShadow ? -1 : 1;
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });

    return summaries;
  }

  /// Applies [reassignmentMap] (`oldUserId -> newUserId`) across imported expenses and
  /// returns only the modified [Expense] instances.
  static List<Expense> applyRemapping({
    required List<Expense> expenses,
    required Map<String, String> reassignmentMap,
    Map<String, String> displayNameByUserId = const {},
  }) {
    final effectiveMap = <String, String>{};
    for (final entry in reassignmentMap.entries) {
      if (entry.key.isNotEmpty &&
          entry.value.isNotEmpty &&
          entry.key != entry.value) {
        effectiveMap[entry.key] = entry.value;
      }
    }
    if (effectiveMap.isEmpty) return const [];

    final List<Expense> modified = [];

    for (final exp in expenses) {
      if (exp.isDeleted || !isImportedExpense(exp)) continue;

      final touchesPrimary = effectiveMap.containsKey(exp.paidByUserId);
      final touchesPayers =
          exp.payers.any((p) => effectiveMap.containsKey(p.userId));
      final touchesSplits =
          exp.splits.any((s) => effectiveMap.containsKey(s.userId));

      if (!touchesPrimary && !touchesPayers && !touchesSplits) {
        continue;
      }

      final newPrimaryPayerId =
          effectiveMap[exp.paidByUserId] ?? exp.paidByUserId;

      final List<ExpensePayer> mergedPayers = _mergePayers(
        exp.payers,
        effectiveMap,
      );
      final List<ExpenseSplit> mergedSplits = _mergeSplits(
        exp.splits,
        effectiveMap,
      );

      String? updatedPaidByName = exp.paidByName;
      if (newPrimaryPayerId != exp.paidByUserId) {
        updatedPaidByName = displayNameByUserId[newPrimaryPayerId] ??
            (newPrimaryPayerId.startsWith(shadowMemberPrefix)
                ? shadowDisplayName(newPrimaryPayerId)
                : exp.paidByName);
      }

      final cleanedNotes = stripSerializedMetadataTags(exp.notes);

      modified.add(
        exp.copyWith(
          paidByUserId: newPrimaryPayerId,
          paidByName: updatedPaidByName,
          payers: mergedPayers,
          splits: mergedSplits,
          notes: cleanedNotes,
          clearNotes: cleanedNotes == null,
          updatedAt: DateTime.now(),
        ),
      );
    }

    return modified;
  }

  static List<ExpensePayer> _mergePayers(
    List<ExpensePayer> payers,
    Map<String, String> effectiveMap,
  ) {
    final Map<String, double> byUser = {};
    final List<String> order = [];
    for (final p in payers) {
      final newUid = effectiveMap[p.userId] ?? p.userId;
      if (!byUser.containsKey(newUid)) {
        order.add(newUid);
        byUser[newUid] = p.amount;
      } else {
        byUser[newUid] = byUser[newUid]! + p.amount;
      }
    }
    return order
        .map((uid) => ExpensePayer(userId: uid, amount: byUser[uid]!))
        .toList();
  }

  static List<ExpenseSplit> _mergeSplits(
    List<ExpenseSplit> splits,
    Map<String, String> effectiveMap,
  ) {
    final Map<String, double> amountByUser = {};
    final Map<String, double?> pctByUser = {};
    final List<String> order = [];
    for (final s in splits) {
      final newUid = effectiveMap[s.userId] ?? s.userId;
      if (!amountByUser.containsKey(newUid)) {
        order.add(newUid);
        amountByUser[newUid] = s.amount;
        pctByUser[newUid] = s.percentage;
      } else {
        amountByUser[newUid] = amountByUser[newUid]! + s.amount;
        final existingPct = pctByUser[newUid];
        if (existingPct != null && s.percentage != null) {
          pctByUser[newUid] = existingPct + s.percentage!;
        } else {
          pctByUser[newUid] = null;
        }
      }
    }
    return order
        .map(
          (uid) => ExpenseSplit(
            userId: uid,
            amount: amountByUser[uid]!,
            percentage: pctByUser[uid],
          ),
        )
        .toList();
  }
}
