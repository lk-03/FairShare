import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../config/theme/app_colors.dart';
import '../../../../core/models/group_member.dart';
import '../../../../core/models/split.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/expense_split_calculator.dart';
import '../../../../core/widgets/user_avatar.dart';

class AdjustSplitResult {
  final SplitType splitType;
  final List<ExpenseSplit> splits;

  const AdjustSplitResult({
    required this.splitType,
    required this.splits,
  });
}

class AdjustSplitSheet extends StatefulWidget {
  final List<GroupMember> members;
  final double totalAmount;
  final SplitType initialSplitType;
  final List<ExpenseSplit> initialSplits;

  const AdjustSplitSheet({
    super.key,
    required this.members,
    required this.totalAmount,
    this.initialSplitType = SplitType.equal,
    this.initialSplits = const [],
  });

  static Future<AdjustSplitResult?> show(
    BuildContext context, {
    required List<GroupMember> members,
    required double totalAmount,
    SplitType initialSplitType = SplitType.equal,
    List<ExpenseSplit> initialSplits = const [],
  }) {
    return showModalBottomSheet<AdjustSplitResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AdjustSplitSheet(
        members: members,
        totalAmount: totalAmount,
        initialSplitType: initialSplitType,
        initialSplits: initialSplits,
      ),
    );
  }

  @override
  State<AdjustSplitSheet> createState() => _AdjustSplitSheetState();
}

class _AdjustSplitSheetState extends State<AdjustSplitSheet> {
  late SplitType _currentType;
  String? _errorMessage;

  // Mode 1: Equal
  final Set<String> _selectedEqualMemberIds = {};

  // Mode 2: Exact (Unequally)
  final Map<String, TextEditingController> _exactControllers = {};

  // Mode 3: Percentages
  final Map<String, TextEditingController> _percentControllers = {};

  // Mode 4: Shares
  final Map<String, int> _shares = {};

  // Mode 5: Adjustments
  final Map<String, TextEditingController> _adjustmentControllers = {};

  @override
  void initState() {
    super.initState();
    _currentType = widget.initialSplitType;
    final hasExplicitShares = widget.initialSplits.any((s) => s.shares != null);

    for (final m in widget.members) {
      _selectedEqualMemberIds.add(m.userId);

      final existing = widget.initialSplits.firstWhere(
        (s) => s.userId == m.userId,
        orElse: () => ExpenseSplit(userId: m.userId, amount: 0.0),
      );

      _shares[m.userId] =
          hasExplicitShares ? (existing.shares?.round() ?? 0) : 1;

      _exactControllers[m.userId] = TextEditingController(
        text: existing.amount > 0 ? existing.amount.toStringAsFixed(2) : '',
      );

      final pct = existing.percentage ??
          (widget.totalAmount > 0
              ? (existing.amount / widget.totalAmount) * 100
              : 0.0);
      _percentControllers[m.userId] = TextEditingController(
        text: pct > 0 ? pct.toStringAsFixed(1) : '',
      );

      final adj = existing.adjustment ?? 0.0;
      _adjustmentControllers[m.userId] = TextEditingController(
        text: adj > 0
            ? (adj % 1 == 0 ? adj.toInt().toString() : adj.toStringAsFixed(2))
            : '',
      );
    }

    if (widget.initialSplits.isNotEmpty && _currentType == SplitType.equal) {
      final preservedIds = widget.initialSplits
          .where((s) => widget.totalAmount <= 0 || s.amount > 0)
          .map((s) => s.userId)
          .toSet();
      if (preservedIds.isNotEmpty) {
        _selectedEqualMemberIds
          ..clear()
          ..addAll(preservedIds);
      }
    }
  }

  @override
  void dispose() {
    for (final c in _exactControllers.values) {
      c.dispose();
    }
    for (final c in _percentControllers.values) {
      c.dispose();
    }
    for (final c in _adjustmentControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  double get _exactSum {
    double s = 0.0;
    for (final c in _exactControllers.values) {
      s += double.tryParse(c.text.trim()) ?? 0.0;
    }
    return s;
  }

  double get _percentSum {
    double s = 0.0;
    for (final c in _percentControllers.values) {
      s += double.tryParse(c.text.trim()) ?? 0.0;
    }
    return s;
  }

  int get _totalShares {
    int s = 0;
    for (final v in _shares.values) {
      s += v;
    }
    return s;
  }

  double get _adjustmentSum {
    double s = 0.0;
    for (final c in _adjustmentControllers.values) {
      s += double.tryParse(c.text.trim()) ?? 0.0;
    }
    return s;
  }

  double _calculateMemberAdjustmentTotal(String userId) {
    if (widget.members.isEmpty) return 0.0;
    final adjSum = _adjustmentSum;
    final remainder = widget.totalAmount - adjSum;
    final base = remainder > 0 ? remainder / widget.members.length : 0.0;
    final myAdj =
        double.tryParse(_adjustmentControllers[userId]?.text.trim() ?? '') ??
            0.0;
    return base + myAdj;
  }

  void _toggleAllEqual(bool selectAll) {
    setState(() {
      _errorMessage = null;
      if (selectAll) {
        _selectedEqualMemberIds.addAll(widget.members.map((m) => m.userId));
      } else {
        _selectedEqualMemberIds.clear();
      }
    });
  }

  void _setError(String message) {
    setState(() => _errorMessage = message);
  }

  void _confirm() {
    final List<String> memberOrder = widget.members.map((m) => m.userId).toList();
    final List<ExpenseSplit> splits;

    switch (_currentType) {
      case SplitType.equal:
        final orderedSelected = memberOrder
            .where(_selectedEqualMemberIds.contains)
            .toList();
        if (orderedSelected.isEmpty) {
          _setError('Select at least one member to split equally.');
          return;
        }
        splits = widget.totalAmount > 0
            ? ExpenseSplitCalculator.calculateEqual(
                widget.totalAmount,
                orderedSelected,
              )
            : orderedSelected
                .map((uid) => ExpenseSplit(userId: uid, amount: 0.0))
                .toList();
        break;

      case SplitType.exact:
        if (widget.totalAmount <= 0) {
          _setError('Enter an expense amount first before entering exact amounts.');
          return;
        }
        final sum = _exactSum;
        if ((sum - widget.totalAmount).abs() > 0.05) {
          _setError(
            sum < widget.totalAmount
                ? '${CurrencyFormatter.format(widget.totalAmount - sum)} left to distribute.'
                : '${CurrencyFormatter.format(sum - widget.totalAmount)} over the total amount.',
          );
          return;
        }
        splits = [
          for (final m in widget.members)
            if ((double.tryParse(_exactControllers[m.userId]?.text.trim() ?? '') ??
                    0.0) >
                0)
              ExpenseSplit(
                userId: m.userId,
                amount: double.parse(
                  (double.tryParse(_exactControllers[m.userId]?.text.trim() ?? '') ??
                          0.0)
                      .toStringAsFixed(2),
                ),
              ),
        ];
        break;

      case SplitType.percentage:
        if (widget.totalAmount <= 0) {
          _setError('Enter an expense amount first before splitting by percentage.');
          return;
        }
        final pctSum = _percentSum;
        if ((pctSum - 100.0).abs() > 0.05) {
          _setError(
            pctSum < 100.0
                ? '${(100.0 - pctSum).toStringAsFixed(1)}% remaining to assign.'
                : '${(pctSum - 100.0).toStringAsFixed(1)}% over 100%.',
          );
          return;
        }
        final pctByUser = <String, double>{
          for (final m in widget.members)
            m.userId:
                double.tryParse(_percentControllers[m.userId]?.text.trim() ?? '') ??
                    0.0,
        };
        splits = ExpenseSplitCalculator.calculatePercentage(
          total: widget.totalAmount,
          pctByUser: pctByUser,
          memberOrder: memberOrder,
        );
        break;

      case SplitType.shares:
        if (widget.totalAmount <= 0) {
          _setError('Enter an expense amount first before splitting by shares.');
          return;
        }
        if (_totalShares <= 0) {
          _setError('At least one member must have 1 share.');
          return;
        }
        splits = ExpenseSplitCalculator.calculateShares(
          total: widget.totalAmount,
          sharesByUser: _shares,
          memberOrder: memberOrder,
        );
        break;

      case SplitType.adjustment:
        if (widget.totalAmount <= 0) {
          _setError('Enter an expense amount first before entering adjustments.');
          return;
        }
        final adjSum = _adjustmentSum;
        if (adjSum > widget.totalAmount + 0.01) {
          _setError(
            'Adjustments exceed total amount by ${CurrencyFormatter.format(adjSum - widget.totalAmount)}.',
          );
          return;
        }
        if (memberOrder.isEmpty) return;
        final adjByUser = <String, double>{
          for (final m in widget.members)
            m.userId: double.tryParse(
                  _adjustmentControllers[m.userId]?.text.trim() ?? '',
                ) ??
                0.0,
        };
        splits = ExpenseSplitCalculator.calculateAdjustment(
          total: widget.totalAmount,
          adjByUser: adjByUser,
          participantIds: memberOrder,
        );
        break;

      case SplitType.itemized:
        splits = ExpenseSplitCalculator.calculateEqual(
          widget.totalAmount,
          memberOrder,
        );
        break;
    }

    Navigator.of(context).pop(AdjustSplitResult(
      splitType: _currentType,
      splits: splits,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mediaQuery = MediaQuery.of(context);
    final availableHeight = mediaQuery.size.height - mediaQuery.padding.top;

    return Padding(
      padding: EdgeInsets.only(bottom: mediaQuery.viewInsets.bottom),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: availableHeight * 0.88,
        ),
        margin: const EdgeInsets.only(top: 8),
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: colors.border, width: 1),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Grab handle
              Center(
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 10),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              // Top bar
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Close',
                      icon: Icon(Icons.close_rounded, color: colors.textSecondary),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'Adjust split',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Confirm split',
                      icon: Icon(
                        Icons.check_rounded,
                        color: colors.emerald,
                        size: 26,
                      ),
                      onPressed: _confirm,
                    ),
                  ],
                ),
              ),

              // Inline Validation Error Banner (always visible inside sheet)
              if (_errorMessage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 4),
                  child: Semantics(
                    container: true,
                    liveRegion: true,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: colors.crimson.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: colors.crimson.withValues(alpha: 0.5),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            size: 18,
                            color: colors.crimson,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: colors.textMain,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              // Tab bar for Splitwise-style 5 modes
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  children: [
                    _buildTabItem(SplitType.equal, 'Equally', '=', colors),
                    _buildTabItem(SplitType.exact, 'Unequally', '₹', colors),
                    _buildTabItem(SplitType.percentage, 'Percent', '%', colors),
                    _buildTabItem(SplitType.shares, 'Shares', 'x:y', colors),
                    _buildTabItem(SplitType.adjustment, 'Adjust', '+', colors),
                  ],
                ),
              ),

              // Explanatory Mode Description Card
              _buildExplanationCard(colors),

              // Member list with mode-specific controls
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                  itemCount: widget.members.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    color: colors.borderSubtle,
                  ),
                  itemBuilder: (context, index) {
                    final member = widget.members[index];
                    final isLast = index == widget.members.length - 1;
                    final isEqualRow = _currentType == SplitType.equal;
                    final isChecked =
                        _selectedEqualMemberIds.contains(member.userId);

                    final rowContent = Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Row(
                          children: [
                            UserAvatar(
                              avatarUrl: member.profile?.avatarUrl,
                              name: member.displayName,
                              userId: member.userId,
                              radius: 18,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    member.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: colors.textMain,
                                    ),
                                  ),
                                  if (_currentType == SplitType.adjustment) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      CurrencyFormatter.format(
                                        _calculateMemberAdjustmentTotal(
                                          member.userId,
                                        ),
                                      ),
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: colors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            _buildMemberControl(member, isLast: isLast, colors: colors),
                          ],
                        ),
                      ),
                    );

                    if (!isEqualRow) return rowContent;

                    return Semantics(
                      checked: isChecked,
                      label: 'Include ${member.displayName} in equal split',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          setState(() {
                            _errorMessage = null;
                            if (isChecked) {
                              _selectedEqualMemberIds.remove(member.userId);
                            } else {
                              _selectedEqualMemberIds.add(member.userId);
                            }
                          });
                        },
                        child: rowContent,
                      ),
                    );
                  },
                ),
              ),

              // Bottom summary footer
              _buildBottomFooter(colors),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTabItem(
    SplitType type,
    String label,
    String symbol,
    AppThemeColors colors,
  ) {
    final isActive = _currentType == type;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeTextColor = isDark ? colors.screen : Colors.white;

    return Expanded(
      child: Semantics(
        button: true,
        selected: isActive,
        label: '$label split mode',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(11),
            onTap: () => setState(() {
              _currentType = type;
              _errorMessage = null;
            }),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
              decoration: BoxDecoration(
                color: isActive ? colors.cyan : Colors.transparent,
                borderRadius: BorderRadius.circular(11),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: isActive ? activeTextColor : colors.textSecondary,
                      ),
                    ),
                    Text(
                      symbol,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: isActive
                            ? activeTextColor.withValues(alpha: 0.85)
                            : colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildExplanationCard(AppThemeColors colors) {
    final IconData icon1;
    final IconData icon2;
    final String title;
    final String description;

    switch (_currentType) {
      case SplitType.equal:
        icon1 = Icons.drag_handle_rounded;
        icon2 = Icons.balance_rounded;
        title = 'Split equally';
        description =
            'Everyone pays an equal share of the total bill. Toggle members to include or exclude them.';
        break;
      case SplitType.exact:
        icon1 = Icons.currency_rupee_rounded;
        icon2 = Icons.edit_note_rounded;
        title = 'Split by exact amounts';
        description =
            'Specify exactly how much each person owes. The sum of all shares must match the total bill.';
        break;
      case SplitType.percentage:
        icon1 = Icons.percent_rounded;
        icon2 = Icons.pie_chart_outline_rounded;
        title = 'Split by percentages';
        description =
            'Enter the percentage split for each person. Total percentages must add up to 100%.';
        break;
      case SplitType.shares:
        icon1 = Icons.pie_chart_rounded;
        icon2 = Icons.call_split_rounded;
        title = 'Split by shares';
        description =
            'Enter the number of shares each person owes. FairShare will divide the bill proportionally.';
        break;
      case SplitType.adjustment:
        icon1 = Icons.tune_rounded;
        icon2 = Icons.balance_rounded;
        title = 'Split by adjustment';
        description =
            'Enter adjustments to reflect who owes extra; FairShare will distribute the remainder equally.';
        break;
      case SplitType.itemized:
        icon1 = Icons.receipt_long_rounded;
        icon2 = Icons.checklist_rounded;
        title = 'Itemized split';
        description = 'Items and taxes are split according to receipt line items.';
        break;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.border),
        ),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: colors.cyan.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon1, color: colors.cyan, size: 18),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: colors.emerald.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon2, color: colors.emerald, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: colors.textMain,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              description,
              style: TextStyle(
                fontSize: 12,
                color: colors.textSecondary,
                height: 1.3,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMemberControl(
    GroupMember member, {
    required bool isLast,
    required AppThemeColors colors,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final checkFg = isDark ? colors.screen : Colors.white;

    switch (_currentType) {
      case SplitType.equal:
        final isChecked = _selectedEqualMemberIds.contains(member.userId);
        return Semantics(
          label: 'Include ${member.displayName} in split',
          child: Checkbox(
            value: isChecked,
            activeColor: colors.cyan,
            checkColor: checkFg,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
            side: BorderSide(color: colors.textSecondary, width: 1.5),
            onChanged: (val) {
              setState(() {
                _errorMessage = null;
                if (val == true) {
                  _selectedEqualMemberIds.add(member.userId);
                } else {
                  _selectedEqualMemberIds.remove(member.userId);
                }
              });
            },
          ),
        );

      case SplitType.exact:
        return ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 88, maxWidth: 124),
          child: Semantics(
            label: 'Exact amount for ${member.displayName}',
            child: TextField(
              controller: _exactControllers[member.userId],
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              textInputAction:
                  isLast ? TextInputAction.done : TextInputAction.next,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
              ],
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: colors.textMain,
              ),
              onChanged: (_) => setState(() => _errorMessage = null),
              decoration: InputDecoration(
                prefixText: '₹ ',
                prefixStyle: TextStyle(color: colors.textSecondary, fontSize: 13),
                hintText: '0.00',
                hintStyle: TextStyle(color: colors.textSecondary),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                isDense: true,
                filled: true,
                fillColor: colors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colors.cyan, width: 1.5),
                ),
              ),
            ),
          ),
        );

      case SplitType.percentage:
        return ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 78, maxWidth: 108),
          child: Semantics(
            label: 'Percentage for ${member.displayName}',
            child: TextField(
              controller: _percentControllers[member.userId],
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              textInputAction:
                  isLast ? TextInputAction.done : TextInputAction.next,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
              ],
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: colors.textMain,
              ),
              onChanged: (_) => setState(() => _errorMessage = null),
              decoration: InputDecoration(
                suffixText: ' %',
                suffixStyle: TextStyle(color: colors.textSecondary, fontSize: 13),
                hintText: '0.0',
                hintStyle: TextStyle(color: colors.textSecondary),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                isDense: true,
                filled: true,
                fillColor: colors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colors.cyan, width: 1.5),
                ),
              ),
            ),
          ),
        );

      case SplitType.shares:
        final currentShares = _shares[member.userId] ?? 1;
        return Container(
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Decrease shares for ${member.displayName}',
                icon: const Icon(Icons.remove, size: 18),
                color: colors.textSecondary,
                onPressed: () {
                  if (currentShares > 0) {
                    setState(() {
                      _errorMessage = null;
                      _shares[member.userId] = currentShares - 1;
                    });
                  }
                },
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Semantics(
                  label: '$currentShares shares for ${member.displayName}',
                  child: Text(
                    '$currentShares',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: colors.cyan,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Increase shares for ${member.displayName}',
                icon: const Icon(Icons.add, size: 18),
                color: colors.textSecondary,
                onPressed: () {
                  setState(() {
                    _errorMessage = null;
                    _shares[member.userId] = currentShares + 1;
                  });
                },
              ),
            ],
          ),
        );

      case SplitType.adjustment:
        return ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 92, maxWidth: 126),
          child: Semantics(
            label: 'Adjustment amount for ${member.displayName}',
            child: TextField(
              controller: _adjustmentControllers[member.userId],
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              textInputAction:
                  isLast ? TextInputAction.done : TextInputAction.next,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
              ],
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: colors.textMain,
              ),
              onChanged: (_) => setState(() => _errorMessage = null),
              decoration: InputDecoration(
                prefixText: '+ ',
                prefixStyle: TextStyle(
                  color: colors.cyan,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
                hintText: '0.00',
                hintStyle: TextStyle(
                  color: colors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                isDense: true,
                filled: true,
                fillColor: colors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colors.cyan, width: 1.5),
                ),
              ),
            ),
          ),
        );

      case SplitType.itemized:
        return const SizedBox.shrink();
    }
  }

  Widget _buildBottomFooter(AppThemeColors colors) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final checkFg = isDark ? colors.screen : Colors.white;

    Widget content;
    switch (_currentType) {
      case SplitType.equal:
        final count = _selectedEqualMemberIds.length;
        final perHead =
            count > 0 && widget.totalAmount > 0 ? widget.totalAmount / count : 0.0;
        final allChecked = count == widget.members.length && count > 0;

        content = Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.totalAmount > 0
                        ? '~${CurrencyFormatter.format(perHead)} / person'
                        : 'Select participants',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: colors.textMain,
                    ),
                  ),
                  Text(
                    '($count ${count == 1 ? 'person' : 'people'})',
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Semantics(
              checked: allChecked,
              label: 'Select all members',
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => _toggleAllEqual(!allChecked),
                child: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'All',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: colors.textSecondary,
                        ),
                      ),
                      Semantics(
                        label: 'Select all members',
                        child: Checkbox(
                          value: allChecked,
                          activeColor: colors.cyan,
                          checkColor: checkFg,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(4),
                          ),
                          onChanged: (val) => _toggleAllEqual(val == true),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
        break;

      case SplitType.exact:
        final sum = _exactSum;
        final diff = widget.totalAmount - sum;
        final isSettled = widget.totalAmount > 0 && diff.abs() <= 0.05;

        content = Row(
          children: [
            Expanded(
              child: Text(
                '${CurrencyFormatter.format(sum)} of ${CurrencyFormatter.format(widget.totalAmount)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colors.textMain,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                isSettled
                    ? '✓ All settled'
                    : (diff > 0
                        ? '${CurrencyFormatter.format(diff)} left'
                        : '${CurrencyFormatter.format(diff.abs())} over'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isSettled
                      ? colors.emerald
                      : (diff > 0 ? colors.amber : colors.crimson),
                ),
              ),
            ),
          ],
        );
        break;

      case SplitType.percentage:
        final sum = _percentSum;
        final diff = 100.0 - sum;
        final isSettled = diff.abs() <= 0.05;

        content = Row(
          children: [
            Expanded(
              child: Text(
                '${sum.toStringAsFixed(1)}% of 100%',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colors.textMain,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                isSettled
                    ? '✓ 100% split'
                    : (diff > 0
                        ? '${diff.toStringAsFixed(1)}% left'
                        : '${diff.abs().toStringAsFixed(1)}% over'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isSettled
                      ? colors.emerald
                      : (diff > 0 ? colors.amber : colors.crimson),
                ),
              ),
            ),
          ],
        );
        break;

      case SplitType.shares:
        final totShares = _totalShares;
        final perShare = totShares > 0 && widget.totalAmount > 0
            ? widget.totalAmount / totShares
            : 0.0;

        content = Row(
          children: [
            Expanded(
              child: Text(
                '$totShares total shares',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colors.textMain,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                totShares > 0
                    ? '(~${CurrencyFormatter.format(perShare)} / share)'
                    : '(0 shares)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: colors.cyan,
                ),
              ),
            ),
          ],
        );
        break;

      case SplitType.adjustment:
        final adjSum = _adjustmentSum;
        final remainder = widget.totalAmount - adjSum;
        final isOver = adjSum > widget.totalAmount + 0.01;

        content = Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${CurrencyFormatter.format(adjSum)} in adjustments',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colors.textMain,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    'of ${CurrencyFormatter.format(widget.totalAmount)} total',
                    style: TextStyle(
                      fontSize: 11,
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                isOver
                    ? '${CurrencyFormatter.format(adjSum - widget.totalAmount)} over'
                    : '✓ Remainder ${CurrencyFormatter.format(remainder)}',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isOver ? colors.crimson : colors.emerald,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
        break;

      case SplitType.itemized:
        return const SizedBox.shrink();
    }

    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(top: BorderSide(color: colors.border)),
        ),
        child: content,
      ),
    );
  }
}
