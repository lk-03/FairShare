import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../config/theme/app_colors.dart';
import '../../../../core/models/expense.dart';
import '../../../../core/utils/csv_member_remapper.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/widgets/category_icon.dart';
import '../../../../core/widgets/empty_state.dart';
import '../../../../data/providers/auth_provider.dart';
import '../../../../data/providers/expenses_provider.dart';
import '../../../../data/providers/friends_provider.dart';
import '../../../../data/providers/groups_provider.dart';

class HomeRecentActivitySection extends ConsumerWidget {
  final VoidCallback onAddExpense;
  final ValueChanged<Expense> onExpenseTap;

  const HomeRecentActivitySection({
    super.key,
    required this.onAddExpense,
    required this.onExpenseTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final groupsAsync = ref.watch(groupsProvider);
    final recentExpenses = ref.watch(allRecentExpensesProvider);
    final currentUser = ref.watch(currentUserProvider);

    final isLoading = groupsAsync.isLoading && recentExpenses.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Recent Activity',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: colors.textMain,
              ),
            ),
            if (recentExpenses.isNotEmpty)
              InkWell(
                onTap: () => context.go('/activity'),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Text(
                    'See All',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: colors.cyan,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),

        // Body
        if (isLoading)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: colors.border, width: 1),
            ),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(colors.cyan),
                ),
              ),
            ),
          )
        else if (recentExpenses.isEmpty)
          EmptyState(
            icon: Icons.receipt_long_outlined,
            title: 'No Recent Activity',
            description:
                'When you or your group members add an expense or split a bill, it will appear here.',
            primaryActionLabel: 'Add an Expense',
            onPrimaryAction: onAddExpense,
            variant: EmptyStateVariant.card,
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: recentExpenses.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final item = recentExpenses[index];
              final groups = groupsAsync.value ?? [];
              final group = item.cohortId.isNotEmpty
                  ? groups.where((g) => g.id == item.cohortId).firstOrNull
                  : null;
              final members = item.cohortId.isNotEmpty
                  ? ref.watch(groupMembersProvider(item.cohortId))
                  : const [];
              final friends = item.is1on1
                  ? (ref.watch(friendsProvider).value ?? const [])
                  : const [];

              String resolveName(String userId, {String? fallbackName}) {
                if (currentUser != null && userId == currentUser.id) {
                  return 'You';
                }
                final member =
                    members.where((m) => m.userId == userId).firstOrNull;
                if (member != null) {
                  return CsvMemberRemapper.formatParticipantName(
                    userId,
                    resolvedMemberName: member.displayName,
                    fallback: fallbackName ?? 'Member',
                  );
                }
                final friendMatch =
                    friends.where((f) => f.friendUserId == userId).firstOrNull;
                if (friendMatch?.profile != null) {
                  return friendMatch!.profile!.displayName;
                }
                return CsvMemberRemapper.formatParticipantName(
                  userId,
                  resolvedMemberName: fallbackName,
                  fallback: fallbackName ?? 'Member',
                );
              }

              final isLocalGroup = group?.isLocal ?? false;
              final isPaidByMe =
                  currentUser != null && item.paidByUserId == currentUser.id;
              final hasMultiplePayers = item.payers.length > 1;

              final String payerLabel;
              if (hasMultiplePayers) {
                if (isLocalGroup) {
                  payerLabel = '${item.payers.length} people';
                } else {
                  final myPayer = currentUser != null
                      ? item.payers
                          .where((p) => p.userId == currentUser.id)
                          .firstOrNull
                      : null;
                  payerLabel = myPayer != null
                      ? '${item.payers.length} people (inc. You)'
                      : '${item.payers.length} people';
                }
              } else {
                payerLabel = isLocalGroup && isPaidByMe
                    ? (currentUser.displayName)
                    : resolveName(
                        item.paidByUserId,
                        fallbackName: item.paidByName,
                      );
              }

              final hasCreatorInfo = (item.createdByUserId != null &&
                      item.createdByUserId!.isNotEmpty) ||
                  (item.createdByName != null && item.createdByName!.isNotEmpty);
              String? addedByLabel;
              if (hasCreatorInfo) {
                final creatorId = item.createdByUserId ?? '';
                final isCreatorMe =
                    currentUser != null && creatorId == currentUser.id;
                if (isCreatorMe && !isLocalGroup) {
                  addedByLabel = 'You';
                } else if (isCreatorMe) {
                  addedByLabel = currentUser.displayName;
                } else {
                  addedByLabel = resolveName(
                    creatorId,
                    fallbackName: item.createdByName,
                  );
                }
              }

              final isSettlement = item.isSettlement;
              final isReceiver = currentUser != null &&
                  item.splits.any((s) => s.userId == currentUser.id);
              final netBalance = currentUser != null
                  ? item.userNetBalance(currentUser.id)
                  : 0.0;
              final isInvolved =
                  currentUser != null ? item.isUserInvolved(currentUser.id) : false;

              final String primaryTrailingText;
              final Color primaryTrailingColor;
              final String secondaryTrailingText;

              if (isLocalGroup) {
                primaryTrailingText = CurrencyFormatter.formatINR(item.totalAmount);
                primaryTrailingColor = colors.textMain;
                secondaryTrailingText = isSettlement ? 'settlement' : '';
              } else if (isSettlement) {
                if (isPaidByMe) {
                  primaryTrailingText =
                      'Paid ${CurrencyFormatter.formatINR(item.totalAmount)}';
                  primaryTrailingColor = colors.emerald;
                  secondaryTrailingText = 'settlement';
                } else if (isReceiver) {
                  primaryTrailingText =
                      'Got ${CurrencyFormatter.formatINR(item.totalAmount)}';
                  primaryTrailingColor = colors.emerald;
                  secondaryTrailingText = 'settlement';
                } else {
                  primaryTrailingText = CurrencyFormatter.formatINR(item.totalAmount);
                  primaryTrailingColor = colors.textSecondary;
                  secondaryTrailingText = 'settlement';
                }
              } else {
                secondaryTrailingText =
                    'total ${CurrencyFormatter.formatINR(item.totalAmount)}';
                if (netBalance > 0.005) {
                  primaryTrailingText =
                      '+${CurrencyFormatter.formatINR(netBalance)}';
                  primaryTrailingColor = colors.emerald;
                } else if (netBalance < -0.005) {
                  primaryTrailingText =
                      '-${CurrencyFormatter.formatINR(netBalance.abs())}';
                  primaryTrailingColor = colors.crimson;
                } else if (isInvolved) {
                  primaryTrailingText = '₹0.00';
                  primaryTrailingColor = colors.textSecondary;
                } else {
                  primaryTrailingText = 'not involved';
                  primaryTrailingColor = colors.textSecondary;
                }
              }

              return InkWell(
                onTap: () => onExpenseTap(item),
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: colors.border, width: 1),
                  ),
                  child: Row(
                    children: [
                      CategoryIcon(
                        category: item.category,
                        customIcon: item.customIcon,
                        size: 44,
                        variant: CategoryIconVariant.solid,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: colors.textMain,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Paid by $payerLabel',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: colors.textSecondary,
                              ),
                            ),
                            if (addedByLabel != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                'Added by $addedByLabel',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: colors.textSecondary
                                      .withValues(alpha: 0.85),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            primaryTrailingText,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: primaryTrailingColor,
                            ),
                          ),
                          if (secondaryTrailingText.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              secondaryTrailingText,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: colors.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
