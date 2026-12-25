import 'package:intl/intl.dart';
import '../models/expense.dart';
import 'csv_member_remapper.dart';
import 'currency_formatter.dart';

/// Prefix stored on auto-generated expense edit audit comments inside `comments`.
const String auditCommentPrefix = '[FS_AUDIT] ';

/// Builds and parses chronological audit-log comments for expense edits.
class ExpenseAuditHelper {
  const ExpenseAuditHelper._();

  /// Returns `true` if [content] is a system-generated expense audit entry.
  static bool isAuditComment(String content) =>
      content.startsWith(auditCommentPrefix);

  /// Strips [auditCommentPrefix] for clean display in the timeline.
  static String stripPrefix(String content) => isAuditComment(content)
      ? content.substring(auditCommentPrefix.length).trim()
      : content;

  static String _resolveUserLabel(
    String userId,
    Map<String, String> memberNames,
  ) {
    return CsvMemberRemapper.formatParticipantName(
      userId,
      resolvedMemberName: memberNames[userId],
      fallback: 'Member',
    );
  }

  static String _describePayers(
    Expense exp,
    Map<String, String> memberNames,
  ) {
    if (exp.payers.length > 1) {
      final parts = exp.payers
          .map(
            (p) =>
                '${_resolveUserLabel(p.userId, memberNames)} (${CurrencyFormatter.format(p.amount)})',
          )
          .join(', ');
      return 'multiple ($parts)';
    }
    return _resolveUserLabel(exp.paidByUserId, memberNames);
  }

  static String _payersSignature(Expense exp) {
    if (exp.payers.isEmpty) {
      return '${exp.paidByUserId}:${exp.totalAmount.toStringAsFixed(2)}';
    }
    final normalized = exp.payers
        .map((p) => '${p.userId}:${p.amount.toStringAsFixed(2)}')
        .toList()
      ..sort();
    return normalized.join('|');
  }

  static String _splitsSignature(Expense exp) {
    final normalized = exp.splits
        .map((s) => '${s.userId}:${s.amount.toStringAsFixed(2)}')
        .toList()
      ..sort();
    return '${exp.splitType.toDbString()}#${normalized.join('|')}';
  }

  /// Compares [before] and [after] and returns a `[FS_AUDIT]` summary comment,
  /// or `null` if no meaningful expense field changed.
  static String? buildEditSummary({
    required Expense before,
    required Expense after,
    Map<String, String> memberNames = const {},
  }) {
    final changes = <String>[];

    if (before.title.trim() != after.title.trim()) {
      changes.add('title "${before.title.trim()}" → "${after.title.trim()}"');
    }

    if ((before.totalAmount - after.totalAmount).abs() > 0.005) {
      changes.add(
        'amount ${CurrencyFormatter.format(before.totalAmount)} → ${CurrencyFormatter.format(after.totalAmount)}',
      );
    }

    if (before.category.toLowerCase() != after.category.toLowerCase()) {
      changes.add('category ${before.category} → ${after.category}');
    }

    if (_payersSignature(before) != _payersSignature(after)) {
      changes.add(
        'paid by ${_describePayers(before, memberNames)} → ${_describePayers(after, memberNames)}',
      );
    }

    if (before.splitType != after.splitType) {
      changes.add(
        'split ${before.splitType.toDbString()} → ${after.splitType.toDbString()}',
      );
    } else if (_splitsSignature(before) != _splitsSignature(after)) {
      changes.add('split shares updated');
    }

    final beforeDate = DateFormat('MMM d, y').format(before.createdAt);
    final afterDate = DateFormat('MMM d, y').format(after.createdAt);
    if (beforeDate != afterDate) {
      changes.add('date $beforeDate → $afterDate');
    }

    final beforeNotes = (before.notes ?? '').trim();
    final afterNotes = (after.notes ?? '').trim();
    if (beforeNotes != afterNotes) {
      changes.add(afterNotes.isEmpty ? 'notes cleared' : 'notes updated');
    }

    if (changes.isEmpty) return null;
    return '${auditCommentPrefix}Edited: ${changes.join(' • ')}';
  }
}
