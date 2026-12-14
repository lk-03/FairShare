import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../config/theme/app_colors.dart';
import '../../../../core/models/expense.dart';
import '../../../../core/models/group.dart';
import '../../../../core/models/group_member.dart';
import '../../../../core/utils/csv_member_remapper.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../data/providers/auth_provider.dart';
import '../../../../data/providers/expenses_provider.dart';
import '../../../../data/providers/groups_provider.dart';

/// Bottom sheet allowing users to fix mistaken CSV member mappings or link
/// shadow members to newly joined group members after an import.
class ReassignCsvMembersSheet extends ConsumerStatefulWidget {
  final Group group;

  const ReassignCsvMembersSheet({
    super.key,
    required this.group,
  });

  static Future<void> show(
    BuildContext context, {
    required Group group,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ReassignCsvMembersSheet(group: group),
    );
  }

  @override
  ConsumerState<ReassignCsvMembersSheet> createState() =>
      _ReassignCsvMembersSheetState();
}

class _ReassignCsvMembersSheetState
    extends ConsumerState<ReassignCsvMembersSheet> {
  final Map<String, String> _selectedTargets = {};
  bool _isSaving = false;

  Future<void> _applyChanges(
    List<ImportedParticipantSummary> participants,
    List<GroupMember> members,
    String? currentUserName,
    String? currentUserId,
  ) async {
    final Map<String, String> effectiveMap = {};
    for (final p in participants) {
      final chosen = _selectedTargets[p.userId] ?? p.userId;
      if (chosen != p.userId) {
        effectiveMap[p.userId] = chosen;
      }
    }
    if (effectiveMap.isEmpty) return;

    final displayNameByUserId = <String, String>{
      for (final m in members)
        m.userId: m.userId == currentUserId && currentUserName != null
            ? currentUserName
            : m.displayName,
    };

    setState(() => _isSaving = true);
    try {
      final updatedCount = await ref
          .read(groupExpensesProvider(widget.group.id).notifier)
          .reassignImportedMembers(
            reassignmentMap: effectiveMap,
            displayNameByUserId: displayNameByUserId,
          );

      ref.invalidate(groupMembersProvider(widget.group.id));
      ref.invalidate(groupMemberBalancesProvider(widget.group.id));

      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Updated member assignments across $updatedCount imported transaction${updatedCount == 1 ? '' : 's'}.',
          ),
          backgroundColor: context.colors.emerald,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to update assignments: $e'),
          backgroundColor: AppColors.rose,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _confirmAndDeleteImported(List<Expense> importedExpenses) async {
    final colors = context.colors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colors.border),
        ),
        title: Text(
          'Remove Imported Transactions',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: colors.textMain,
          ),
        ),
        content: Text(
          'This will permanently delete all ${importedExpenses.length} imported CSV transaction${importedExpenses.length == 1 ? '' : 's'} in "${widget.group.name}" so you can re-import cleanly.\n\nManual expenses created inside FairShare will not be touched.',
          style: TextStyle(
            fontSize: 13,
            color: colors.textSecondary,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Cancel', style: TextStyle(color: colors.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.crimson,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              'Remove All',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isSaving = true);
    try {
      final ids = importedExpenses.map((e) => e.id).toList();
      final removedCount = await ref
          .read(groupExpensesProvider(widget.group.id).notifier)
          .deleteImportedExpenses(ids);

      ref.invalidate(groupMemberBalancesProvider(widget.group.id));

      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Removed $removedCount imported transaction${removedCount == 1 ? '' : 's'}. You can re-import anytime.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to remove imported transactions: $e'),
          backgroundColor: AppColors.rose,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  List<({String value, String label, bool isShadowOption})> _buildOptionsFor(
    ImportedParticipantSummary participant,
    List<ImportedParticipantSummary> allParticipants,
    List<GroupMember> members,
    String? currentUserId,
    String? currentUserName,
  ) {
    final Map<String, ({String value, String label, bool isShadowOption})>
        options = {};

    for (final m in members) {
      final isMe = m.userId == currentUserId;
      final name = isMe ? '${currentUserName ?? m.displayName} (You)' : m.displayName;
      options[m.userId] = (value: m.userId, label: name, isShadowOption: false);
    }

    for (final p in allParticipants) {
      if (p.isShadow && !options.containsKey(p.userId)) {
        options[p.userId] = (
          value: p.userId,
          label: 'Shadow: ${p.displayName}',
          isShadowOption: true,
        );
      }
    }

    if (!options.containsKey(participant.userId)) {
      options[participant.userId] = (
        value: participant.userId,
        label: participant.isShadow
            ? 'Shadow: ${participant.displayName}'
            : '${participant.displayName} (Unlisted)',
        isShadowOption: participant.isShadow,
      );
    }

    if (!participant.isShadow) {
      final shadowFallback = CsvMemberRemapper.toShadowId(participant.displayName);
      if (!options.containsKey(shadowFallback)) {
        options[shadowFallback] = (
          value: shadowFallback,
          label: 'Convert to Shadow (${participant.displayName})',
          isShadowOption: true,
        );
      }
    }

    return options.values.toList();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final currentUser = ref.watch(currentUserProvider);
    final members = ref.watch(groupMembersProvider(widget.group.id));
    final expenses = ref.watch(groupExpensesProvider(widget.group.id)).value ?? [];

    final importedExpenses = expenses
        .where((e) => !e.isDeleted && CsvMemberRemapper.isImportedExpense(e))
        .toList();
    final participants = CsvMemberRemapper.extractParticipants(
      importedExpenses,
      members,
    );

    final bool hasChanges = participants.any((p) {
      final target = _selectedTargets[p.userId] ?? p.userId;
      return target != p.userId;
    });

    final targetCounts = <String, int>{};
    for (final p in participants) {
      final target = _selectedTargets[p.userId] ?? p.userId;
      targetCounts[target] = (targetCounts[target] ?? 0) + 1;
    }
    final bool hasMergedTargets = targetCounts.values.any((c) => c > 1);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.9,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceElevated,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 12,
            bottom: MediaQuery.of(context).viewInsets.bottom + 24,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: colors.borderSubtle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: colors.cyan.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.manage_accounts_rounded,
                      color: colors.cyan,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Modify CSV Assignments',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: colors.textMain,
                          ),
                        ),
                        Text(
                          '${importedExpenses.length} imported transaction${importedExpenses.length == 1 ? '' : 's'} in "${widget.group.name}"',
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: colors.textSecondary),
                    onPressed:
                        _isSaving ? null : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (participants.isEmpty) ...[
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: colors.border),
                  ),
                  child: Text(
                    'No imported CSV participants found in this group yet.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ] else ...[
                Text(
                  'Reassign a shadow member to a real roommate account, fix a wrong member mapping, or unlink someone back to a shadow member.',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.textSecondary,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 14),
                Material(
                  color: colors.screen,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: colors.border),
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: participants.length,
                    separatorBuilder: (_, _) =>
                        Divider(color: colors.border, height: 1),
                    itemBuilder: (context, index) {
                      final p = participants[index];
                      final options = _buildOptionsFor(
                        p,
                        participants,
                        members,
                        currentUser?.id,
                        currentUser?.displayName,
                      );
                      final selected = _selectedTargets[p.userId] ?? p.userId;
                      final validSelected = options.any((o) => o.value == selected)
                          ? selected
                          : p.userId;

                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    p.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: colors.textMain,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Row(
                                    children: [
                                      Text(
                                        p.isShadow ? 'Shadow • ' : 'Mapped • ',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: p.isShadow
                                              ? colors.cyan
                                              : colors.emerald,
                                        ),
                                      ),
                                      Flexible(
                                        child: Text(
                                          CurrencyFormatter.formatINR(
                                            p.netBalance,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: p.netBalance.abs() < 0.01
                                                ? colors.textSecondary
                                                : (p.netBalance > 0
                                                    ? colors.emerald
                                                    : AppColors.rose),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  Text(
                                    '${p.transactionCount} txn${p.transactionCount == 1 ? '' : 's'}',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: colors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Icon(
                              Icons.arrow_forward_rounded,
                              size: 14,
                              color: colors.textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 4,
                              child: Container(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                decoration: BoxDecoration(
                                  color: colors.surface,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: validSelected != p.userId
                                        ? colors.cyan
                                        : colors.border,
                                  ),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    value: validSelected,
                                    isExpanded: true,
                                    dropdownColor: colors.surface,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: colors.textMain,
                                    ),
                                    items: options.map((opt) {
                                      return DropdownMenuItem<String>(
                                        value: opt.value,
                                        child: Text(
                                          opt.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: opt.isShadowOption
                                                ? FontWeight.w700
                                                : FontWeight.w600,
                                            color: opt.isShadowOption
                                                ? colors.cyan
                                                : colors.textMain,
                                          ),
                                        ),
                                      );
                                    }).toList(),
                                    onChanged: _isSaving
                                        ? null
                                        : (newVal) {
                                            if (newVal != null) {
                                              setState(() {
                                                _selectedTargets[p.userId] =
                                                    newVal;
                                              });
                                            }
                                          },
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                if (hasMergedTargets) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.amber.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppColors.amber.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          size: 16,
                          color: AppColors.amber,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Two imported entries point to the same member. Applying will combine their imported splits under that member.',
                            style: TextStyle(
                              fontSize: 11,
                              color: colors.textMain,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                ElevatedButton.icon(
                  onPressed: (!hasChanges || _isSaving)
                      ? null
                      : () => _applyChanges(
                            participants,
                            members,
                            currentUser?.displayName,
                            currentUser?.id,
                          ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colors.cyan,
                    foregroundColor: Colors.black,
                    disabledBackgroundColor: colors.border,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: _isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.black,
                          ),
                        )
                      : const Icon(Icons.check_rounded, size: 18),
                  label: Text(
                    _isSaving ? 'Updating Ledger...' : 'Apply Changes',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: _isSaving || importedExpenses.isEmpty
                      ? null
                      : () => _confirmAndDeleteImported(importedExpenses),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.crimson,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                  label: const Text(
                    'Remove All Imported Transactions',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
