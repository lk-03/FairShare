import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../../config/theme/app_colors.dart';
import '../../../../core/models/expense.dart';
import '../../../../core/models/expense_shortcut.dart';
import '../../../../core/models/friend.dart';
import '../../../../core/models/group_member.dart';
import '../../../../core/models/split.dart';
import '../../../../core/utils/csv_member_remapper.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/widgets/category_icon.dart';
import '../../../../core/widgets/user_avatar.dart';
import '../../../../data/providers/auth_provider.dart';
import '../../../../data/providers/expenses_provider.dart';
import '../../../../data/providers/friends_provider.dart';
import '../../../../data/providers/groups_provider.dart';
import 'add_expense_sheet.dart';
import 'transaction_comments_section.dart';

class ExpenseDetailsSheet extends ConsumerWidget {
  final Expense expense;
  final String cohortId;
  final String? friendshipId;
  final Friend? friend;

  const ExpenseDetailsSheet({
    super.key,
    required this.expense,
    this.cohortId = '',
    this.friendshipId,
    this.friend,
  });

  static Future<void> show(
    BuildContext context, {
    required Expense expense,
    String cohortId = '',
    String? friendshipId,
    Friend? friend,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ExpenseDetailsSheet(
        expense: expense,
        cohortId: cohortId,
        friendshipId: friendshipId,
        friend: friend,
      ),
    );
  }

  Future<void> _handleDelete(
    BuildContext context,
    WidgetRef ref,
    Expense targetExpense,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Expense?'),
        content:
            Text('Are you sure you want to delete "${targetExpense.title}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: const Color(0xFFF43F5E)),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final is1on1 = targetExpense.is1on1 ||
        (friendshipId != null && friendshipId!.isNotEmpty);
    final fid = friendshipId ?? targetExpense.friendshipId ?? friend?.id;

    try {
      if (is1on1 && fid != null) {
        await ref
            .read(friendExpensesProvider(fid).notifier)
            .deleteExpense(targetExpense.id);
      } else {
        await ref
            .read(groupExpensesProvider(cohortId).notifier)
            .deleteExpense(targetExpense.id);
      }
      if (context.mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Deleted "${targetExpense.title}"'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to delete expense: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _handleEdit(BuildContext context, Expense targetExpense) {
    Navigator.of(context).pop();
    AddExpenseSheet.show(
      context,
      cohortId: cohortId,
      friendshipId: friendshipId ?? targetExpense.friendshipId,
      friend: friend,
      existingExpense: targetExpense,
    );
  }

  Future<void> _handleSaveAsShortcut(
    BuildContext context,
    WidgetRef ref,
    Expense targetExpense,
  ) async {
    if (cohortId.isEmpty) return;
    final colors = context.colors;
    final titleCtrl = TextEditingController(text: targetExpense.title);
    String? cadence; // null | 'weekly' | 'monthly'
    int dayOfMonth = targetExpense.createdAt.day.clamp(1, 28);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            backgroundColor: colors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: colors.border),
            ),
            title: Row(
              children: [
                Icon(Icons.bolt_rounded, color: colors.amber, size: 22),
                const SizedBox(width: 8),
                Text(
                  'Save as Shortcut',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: colors.textMain,
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: titleCtrl,
                    style: TextStyle(color: colors.textMain, fontSize: 14),
                    decoration: InputDecoration(
                      labelText: 'Shortcut Title',
                      labelStyle: TextStyle(color: colors.textSecondary),
                      filled: true,
                      fillColor: colors.screen,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'REPEAT SCHEDULE',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('One-tap only'),
                        selected: cadence == null,
                        onSelected: (_) => setDialogState(() => cadence = null),
                      ),
                      ChoiceChip(
                        label: const Text('Weekly'),
                        selected: cadence == 'weekly',
                        onSelected: (_) =>
                            setDialogState(() => cadence = 'weekly'),
                      ),
                      ChoiceChip(
                        label: const Text('Monthly'),
                        selected: cadence == 'monthly',
                        onSelected: (_) =>
                            setDialogState(() => cadence = 'monthly'),
                      ),
                    ],
                  ),
                  if (cadence == 'monthly') ...[
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Due day of month:',
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.textSecondary,
                          ),
                        ),
                        DropdownButton<int>(
                          value: dayOfMonth,
                          dropdownColor: colors.surfaceElevated,
                          items: List.generate(28, (i) => i + 1)
                              .map(
                                (d) => DropdownMenuItem(
                                  value: d,
                                  child: Text(
                                    'Day $d',
                                    style: TextStyle(color: colors.textMain),
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setDialogState(() => dayOfMonth = val);
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text('Cancel',
                    style: TextStyle(color: colors.textSecondary)),
              ),
              ElevatedButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.cyan,
                  foregroundColor: const Color(0xFF0F172A),
                ),
                child: const Text('Save',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          );
        },
      ),
    );

    final trimmedTitle = titleCtrl.text.trim();
    titleCtrl.dispose();

    if (confirmed != true || trimmedTitle.isEmpty) return;

    final now = DateTime.now();
    final baseShortcut = ExpenseShortcut(
      id: 'short_${now.millisecondsSinceEpoch}',
      cohortId: cohortId,
      title: trimmedTitle,
      category: targetExpense.category,
      customIcon: targetExpense.customIcon,
      amount: targetExpense.totalAmount,
      paidByUserId: targetExpense.paidByUserId,
      splitType: targetExpense.splitType.toDbString(),
      isMultiplePayers: targetExpense.payers.length > 1,
      paidAmounts: targetExpense.payers.length > 1
          ? {for (final p in targetExpense.payers) p.userId: p.amount}
          : null,
      includedMemberIds: targetExpense.splits.map((s) => s.userId).toList(),
      exactSplits: targetExpense.splitType == SplitType.exact
          ? {for (final s in targetExpense.splits) s.userId: s.amount}
          : null,
      percentageSplits: targetExpense.splitType == SplitType.percentage
          ? {
              for (final s in targetExpense.splits)
                if (s.percentage != null) s.userId: s.percentage!,
            }
          : null,
      sharesSplits: targetExpense.splitType == SplitType.shares
          ? {
              for (final s in targetExpense.splits)
                if (s.shares != null) s.userId: s.shares!,
            }
          : null,
      adjustmentSplits: targetExpense.splitType == SplitType.adjustment
          ? {
              for (final s in targetExpense.splits)
                if (s.adjustment != null) s.userId: s.adjustment!,
            }
          : null,
      recurrenceCadence: cadence,
      recurrenceDayOfMonth: cadence == 'monthly' ? dayOfMonth : null,
      createdAt: now,
    );

    final finalShortcut = cadence != null
        ? baseShortcut.copyWith(nextDueAt: baseShortcut.computeNextDueDate())
        : baseShortcut;

    try {
      await ref
          .read(expenseShortcutsProvider(cohortId).notifier)
          .addShortcut(finalShortcut);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              finalShortcut.isRecurring
                  ? 'Saved recurring shortcut "$trimmedTitle" (${finalShortcut.recurrenceLabel})'
                  : 'Saved 1-tap shortcut "$trimmedTitle"',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not save shortcut: $e'),
            backgroundColor: colors.crimson,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final currentUser = ref.watch(currentUserProvider);

    final is1on1 =
        expense.is1on1 || (friendshipId != null && friendshipId!.isNotEmpty);
    final fid = friendshipId ?? expense.friendshipId ?? friend?.id;
    final Expense liveExpense;
    if (is1on1 && fid != null) {
      final list = ref.watch(friendExpensesProvider(fid)).value ?? [];
      liveExpense = list.where((e) => e.id == expense.id).firstOrNull ?? expense;
    } else if (cohortId.isNotEmpty) {
      final list = ref.watch(groupExpensesProvider(cohortId)).value ?? [];
      liveExpense = list.where((e) => e.id == expense.id).firstOrNull ?? expense;
    } else {
      liveExpense = expense;
    }

    final members = (friend != null)
        ? [
            GroupMember(
              id: 'member_me',
              cohortId: friendshipId ?? '',
              userId: currentUser?.id ?? '',
              profile: currentUser,
              joinedAt: DateTime.now(),
            ),
            GroupMember(
              id: 'member_friend',
              cohortId: friendshipId ?? '',
              userId: friend!.friendUserId,
              profile: friend!.profile,
              joinedAt: DateTime.now(),
            ),
          ]
        : (cohortId.isNotEmpty ? ref.watch(groupMembersProvider(cohortId)) : <GroupMember>[]);

    final hasMultiplePayers = liveExpense.payers.length > 1;
    final payerMember = members.where((m) => m.userId == liveExpense.paidByUserId).firstOrNull;
    final isCurrentUserPayer = liveExpense.paidByUserId == currentUser?.id;
    final String heroPayerText;
    if (hasMultiplePayers) {
      final myPayer = liveExpense.payers.where((p) => p.userId == currentUser?.id).firstOrNull;
      heroPayerText = myPayer != null
          ? 'Paid by ${liveExpense.payers.length} people (inc. You)'
          : 'Paid by ${liveExpense.payers.length} people';
    } else {
      final singlePayerName = isCurrentUserPayer
          ? 'You'
          : CsvMemberRemapper.formatParticipantName(
              liveExpense.paidByUserId,
              resolvedMemberName: payerMember?.displayName,
              fallback: liveExpense.paidByName ?? 'A member',
            );
      heroPayerText = 'Paid by $singlePayerName';
    }

    final hasCreatorInfo = (liveExpense.createdByUserId != null &&
            liveExpense.createdByUserId!.isNotEmpty) ||
        (liveExpense.createdByName != null &&
            liveExpense.createdByName!.isNotEmpty);
    String? addedByLabel;
    if (hasCreatorInfo) {
      final isCreatorMe = currentUser != null &&
          liveExpense.createdByUserId == currentUser.id;
      if (isCreatorMe) {
        addedByLabel = 'You';
      } else {
        final creatorMember = members
            .where((m) => m.userId == liveExpense.createdByUserId)
            .firstOrNull;
        addedByLabel = CsvMemberRemapper.formatParticipantName(
          liveExpense.createdByUserId ?? '',
          resolvedMemberName:
              creatorMember?.displayName ?? liveExpense.createdByName,
          fallback: liveExpense.createdByName ?? 'Member',
        );
      }
    }

    final formattedDate = DateFormat('EEEE, MMM d, y • h:mm a').format(liveExpense.createdAt);

    final mediaQuery = MediaQuery.of(context);
    final availableHeight = mediaQuery.size.height - mediaQuery.padding.top;

    return Container(
      constraints: BoxConstraints(
        maxHeight: availableHeight * 0.88,
      ),
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(top: BorderSide(color: colors.border, width: 1)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        mediaQuery.viewInsets.bottom + 32,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          // Drag Handle
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: colors.textSecondary.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Header with Edit and Delete Icons
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.arrow_back_rounded, color: colors.textSecondary),
              ),
              Text(
                'Expense Details',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  color: colors.textMain,
                ),
              ),
              Row(
                children: [
                  if (cohortId.isNotEmpty)
                    IconButton(
                      onPressed: () =>
                          _handleSaveAsShortcut(context, ref, liveExpense),
                      icon: Icon(Icons.bolt_rounded, size: 20, color: colors.amber),
                      tooltip: 'Save as Shortcut',
                    ),
                  IconButton(
                    onPressed: () => _handleEdit(context, liveExpense),
                    icon: Icon(Icons.edit_outlined, size: 20, color: colors.cyan),
                    tooltip: 'Edit Expense',
                  ),
                  IconButton(
                    onPressed: () => _handleDelete(context, ref, liveExpense),
                    icon: Icon(Icons.delete_outline_rounded, size: 20, color: colors.crimson),
                    tooltip: 'Delete Expense',
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Hero Summary Card
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colors.accentPill,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: colors.border),
            ),
            child: Column(
              children: [
                CategoryIcon(category: liveExpense.category, size: 40, variant: CategoryIconVariant.solid),
                const SizedBox(height: 12),
                Text(
                  liveExpense.title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.3,
                    color: colors.textMain,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  CurrencyFormatter.formatINR(liveExpense.totalAmount),
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.5,
                    color: colors.cyan,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  heroPayerText,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: colors.textMain,
                  ),
                ),
                if (addedByLabel != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    'Added by $addedByLabel',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  formattedDate,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Notes (if any)
          if (liveExpense.notes != null && liveExpense.notes!.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.accentPill,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: colors.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.notes_rounded, size: 16, color: colors.textSecondary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      liveExpense.notes!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Paid By Section (if multi-payer)
          if (hasMultiplePayers) ...[
            Text(
              'PAID BY (${liveExpense.payers.length} PEOPLE)',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.0,
                color: colors.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: colors.accentPill,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: colors.border),
              ),
              child: ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: liveExpense.payers.length,
                separatorBuilder: (_, _) => Divider(height: 1, color: colors.border),
                itemBuilder: (context, index) {
                  final payer = liveExpense.payers[index];
                  final isMe = payer.userId == currentUser?.id;
                  final member = members.where((m) => m.userId == payer.userId).firstOrNull;
                  final name = isMe
                      ? 'You'
                      : CsvMemberRemapper.formatParticipantName(
                          payer.userId,
                          resolvedMemberName: member?.displayName,
                        );

                  return Material(
                    color: Colors.transparent,
                    child: ListTile(
                      dense: true,
                      leading: UserAvatar(
                        avatarUrl: member?.profile?.avatarUrl,
                        name: name,
                        userId: payer.userId,
                        radius: 14,
                      ),
                      title: Text(
                        name,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: colors.textMain,
                        ),
                      ),
                      trailing: Text(
                        CurrencyFormatter.formatINR(payer.amount),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: colors.emerald,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Split Breakdown Section
          Text(
            'SPLIT BREAKDOWN (${liveExpense.splitType.name.toUpperCase()})',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.0,
              color: colors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),

          if (liveExpense.splits.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.amber.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: colors.amber.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 20,
                    color: colors.amber,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Split details are missing for this expense. Tap Edit to assign who owes.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colors.textMain,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => _handleEdit(context, liveExpense),
                    style: TextButton.styleFrom(
                      foregroundColor: colors.cyan,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      minimumSize: const Size(0, 40),
                    ),
                    child: const Text(
                      'Edit',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            )
          else
            Container(
              decoration: BoxDecoration(
                color: colors.accentPill,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: colors.border),
              ),
              child: ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: liveExpense.splits.length,
              separatorBuilder: (_, _) => Divider(height: 1, color: colors.border),
              itemBuilder: (context, index) {
                final split = liveExpense.splits[index];
                final isMe = split.userId == currentUser?.id;
                final member = members.where((m) => m.userId == split.userId).firstOrNull;
                final name = isMe
                    ? 'You'
                    : CsvMemberRemapper.formatParticipantName(
                        split.userId,
                        resolvedMemberName: member?.displayName,
                      );

                final paidAmt = liveExpense.userPaidAmount(split.userId);
                final net = paidAmt - split.amount;

                String? modeDetail;
                if (liveExpense.splitType == SplitType.shares &&
                    split.shares != null) {
                  final sh = split.shares!;
                  final label = sh % 1 == 0
                      ? sh.toInt().toString()
                      : sh.toStringAsFixed(1);
                  modeDetail = '$label ${sh == 1 ? 'share' : 'shares'}';
                } else if (liveExpense.splitType == SplitType.percentage &&
                    split.percentage != null) {
                  modeDetail = '${split.percentage!.toStringAsFixed(1)}%';
                } else if (liveExpense.splitType == SplitType.adjustment &&
                    split.adjustment != null) {
                  modeDetail =
                      'Includes +${CurrencyFormatter.formatINR(split.adjustment!)} adj.';
                }

                final String subtitleText;
                if (paidAmt > 0) {
                  final prefix = modeDetail != null
                      ? 'Paid ${CurrencyFormatter.formatINR(paidAmt)} • $modeDetail'
                      : 'Paid ${CurrencyFormatter.formatINR(paidAmt)}';
                  if (net > 0.005) {
                    subtitleText =
                        '$prefix (gets back ${CurrencyFormatter.formatINR(net)})';
                  } else if (net < -0.005) {
                    subtitleText =
                        '$prefix (owes ${CurrencyFormatter.formatINR(net.abs())})';
                  } else {
                    subtitleText = '$prefix (fully settled)';
                  }
                } else {
                  subtitleText = modeDetail ?? 'Owes share';
                }

                return Material(
                  color: Colors.transparent,
                  child: ListTile(
                    dense: true,
                    leading: UserAvatar(
                      avatarUrl: member?.profile?.avatarUrl,
                      name: name,
                      userId: split.userId,
                      radius: 14,
                    ),
                    title: Text(
                      name,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: colors.textMain,
                      ),
                    ),
                    subtitle: Text(
                      subtitleText,
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.textSecondary,
                      ),
                    ),
                    trailing: Text(
                      CurrencyFormatter.formatINR(split.amount),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: colors.textMain,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (!liveExpense.isSettlement &&
              liveExpense.splits.isNotEmpty &&
              (liveExpense.totalAmount -
                          liveExpense.splits.fold(0.0, (s, sp) => s + sp.amount))
                      .abs() >
                  0.05) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: colors.amber.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.amber.withValues(alpha: 0.4)),
              ),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded,
                      size: 16, color: colors.amber),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Splits sum to ${CurrencyFormatter.formatINR(liveExpense.splits.fold(0.0, (s, sp) => s + sp.amount))} of ${CurrencyFormatter.formatINR(liveExpense.totalAmount)}. Tap Edit to rebalance.',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: colors.textMain,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 24),

          // Discussion & Notes Audit Section
          if (cohortId.isNotEmpty)
            TransactionCommentsSection(
              expenseId: liveExpense.id,
              cohortId: cohortId,
            ),
        ],
      ),
    ),
    );
  }
}
