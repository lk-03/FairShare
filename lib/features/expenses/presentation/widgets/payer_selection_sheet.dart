import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../config/theme/app_colors.dart';
import '../../../../core/models/expense_payer.dart';
import '../../../../core/models/group_member.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/expense_split_calculator.dart';
import '../../../../core/widgets/user_avatar.dart';

class PayerSelectionResult {
  final String primaryPaidByUserId;
  final List<ExpensePayer> payers;

  const PayerSelectionResult({
    required this.primaryPaidByUserId,
    required this.payers,
  });
}

class PayerSelectionSheet extends StatefulWidget {
  final List<GroupMember> members;
  final double totalAmount;
  final String initialPaidByUserId;
  final List<ExpensePayer> initialPayers;

  const PayerSelectionSheet({
    super.key,
    required this.members,
    required this.totalAmount,
    required this.initialPaidByUserId,
    this.initialPayers = const [],
  });

  static Future<PayerSelectionResult?> show(
    BuildContext context, {
    required List<GroupMember> members,
    required double totalAmount,
    required String initialPaidByUserId,
    List<ExpensePayer> initialPayers = const [],
  }) {
    return showModalBottomSheet<PayerSelectionResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PayerSelectionSheet(
        members: members,
        totalAmount: totalAmount,
        initialPaidByUserId: initialPaidByUserId,
        initialPayers: initialPayers,
      ),
    );
  }

  @override
  State<PayerSelectionSheet> createState() => _PayerSelectionSheetState();
}

class _PayerSelectionSheetState extends State<PayerSelectionSheet> {
  bool _isMultiPayer = false;
  late String _selectedSingleUserId;
  final Map<String, TextEditingController> _controllers = {};
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _selectedSingleUserId = widget.initialPaidByUserId.isNotEmpty
        ? widget.initialPaidByUserId
        : (widget.members.isNotEmpty ? widget.members.first.userId : '');

    final hasMultiple = widget.initialPayers.length > 1;
    _isMultiPayer = hasMultiple;

    for (final m in widget.members) {
      double initialVal = 0.0;
      if (hasMultiple) {
        final existing = widget.initialPayers.firstWhere(
          (p) => p.userId == m.userId,
          orElse: () => ExpensePayer(userId: m.userId, amount: 0.0),
        );
        initialVal = existing.amount;
      } else if (m.userId == _selectedSingleUserId) {
        initialVal = widget.totalAmount;
      }
      _controllers[m.userId] = TextEditingController(
        text: initialVal > 0 ? initialVal.toStringAsFixed(2) : '',
      );
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  double get _currentMultiSum {
    double sum = 0.0;
    for (final c in _controllers.values) {
      sum += double.tryParse(c.text.trim()) ?? 0.0;
    }
    return sum;
  }

  void _splitEquallyAmongPayers() {
    if (widget.members.isEmpty || widget.totalAmount <= 0) {
      setState(() {
        _errorMessage =
            'Enter an expense amount first to divide payments equally.';
      });
      return;
    }
    final equalSplits = ExpenseSplitCalculator.calculateEqual(
      widget.totalAmount,
      widget.members.map((m) => m.userId).toList(),
    );
    for (final sp in equalSplits) {
      _controllers[sp.userId]?.text = sp.amount.toStringAsFixed(2);
    }
    setState(() => _errorMessage = null);
  }

  void _clearInputs() {
    for (final c in _controllers.values) {
      c.clear();
    }
    setState(() => _errorMessage = null);
  }

  void _confirm() {
    if (!_isMultiPayer) {
      Navigator.of(context).pop(
        PayerSelectionResult(
          primaryPaidByUserId: _selectedSingleUserId,
          payers: [
            ExpensePayer(
              userId: _selectedSingleUserId,
              amount: widget.totalAmount,
            ),
          ],
        ),
      );
      return;
    }

    if (widget.totalAmount <= 0) {
      setState(() {
        _errorMessage =
            'Enter an expense amount first or select Single Person.';
      });
      return;
    }

    final sum = _currentMultiSum;
    final diff = (sum - widget.totalAmount).abs();
    if (diff > 0.05) {
      setState(() {
        _errorMessage = sum < widget.totalAmount
            ? 'Still ${CurrencyFormatter.format(widget.totalAmount - sum)} left to account for.'
            : 'Entered ${CurrencyFormatter.format(sum - widget.totalAmount)} more than the total.';
      });
      return;
    }

    final payers = <ExpensePayer>[];
    String primaryPayer = _selectedSingleUserId;
    double maxPaid = -1.0;

    for (final m in widget.members) {
      final amt = double.tryParse(_controllers[m.userId]?.text.trim() ?? '') ?? 0.0;
      if (amt > 0) {
        payers.add(ExpensePayer(userId: m.userId, amount: amt));
        if (amt > maxPaid) {
          maxPaid = amt;
          primaryPayer = m.userId;
        }
      }
    }

    if (payers.isEmpty) {
      payers.add(
        ExpensePayer(
          userId: _selectedSingleUserId,
          amount: widget.totalAmount,
        ),
      );
    }

    Navigator.of(context).pop(
      PayerSelectionResult(
        primaryPaidByUserId: primaryPayer,
        payers: payers,
      ),
    );
  }

  Widget _buildModeToggle({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    required AppThemeColors colors,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeTextColor = isDark ? colors.screen : Colors.white;

    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: '$label paid mode',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(11),
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
              decoration: BoxDecoration(
                color: selected ? colors.cyan : Colors.transparent,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Center(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: selected ? activeTextColor : colors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final checkFg = isDark ? colors.screen : Colors.white;
    final accentBadgeText = isDark ? colors.cyan : const Color(0xFF0369A1);
    final multiSum = _currentMultiSum;
    final discrepancy = widget.totalAmount - multiSum;
    final isSettled = widget.totalAmount > 0 && discrepancy.abs() <= 0.05;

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
              // Drag handle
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

              // Header Bar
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
                        'Who paid?',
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
                      tooltip: 'Confirm payer selection',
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

              // Inline error banner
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

              // Expense Summary banner
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'EXPENSE TOTAL',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: colors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            CurrencyFormatter.format(widget.totalAmount),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: colors.textMain,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: colors.cyan.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: colors.cyan.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        '${widget.members.length} Members',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: accentBadgeText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Segmented Mode Selector
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    children: [
                      _buildModeToggle(
                        label: 'Single Person',
                        selected: !_isMultiPayer,
                        onTap: () => setState(() {
                          _isMultiPayer = false;
                          _errorMessage = null;
                        }),
                        colors: colors,
                      ),
                      _buildModeToggle(
                        label: 'Multiple People',
                        selected: _isMultiPayer,
                        onTap: () => setState(() {
                          _isMultiPayer = true;
                          _errorMessage = null;
                        }),
                        colors: colors,
                      ),
                    ],
                  ),
                ),
              ),

              // Member list
              Expanded(
                child: ListView.separated(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                  itemCount: widget.members.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    color: colors.borderSubtle,
                  ),
                  itemBuilder: (context, index) {
                    final member = widget.members[index];
                    final isLast = index == widget.members.length - 1;
                    final isSelected = member.userId == _selectedSingleUserId;
                    final controller = _controllers[member.userId];

                    final row = Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 4,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Row(
                          children: [
                            UserAvatar(
                              avatarUrl: member.profile?.avatarUrl,
                              name: member.displayName,
                              userId: member.userId,
                              radius: 19,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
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
                                  Text(
                                    member.role.toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.5,
                                      color: colors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (!_isMultiPayer)
                              Container(
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isSelected
                                      ? colors.cyan
                                      : Colors.transparent,
                                  border: Border.all(
                                    color: isSelected
                                        ? colors.cyan
                                        : colors.textSecondary,
                                    width: 2,
                                  ),
                                ),
                                child: isSelected
                                    ? Icon(
                                        Icons.check,
                                        size: 16,
                                        color: checkFg,
                                      )
                                    : null,
                              )
                            else
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 92,
                                  maxWidth: 126,
                                ),
                                child: Semantics(
                                  label: 'Amount paid by ${member.displayName}',
                                  child: TextField(
                                    controller: controller,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                    textInputAction: isLast
                                        ? TextInputAction.done
                                        : TextInputAction.next,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.allow(
                                        RegExp(r'^\d*\.?\d{0,2}'),
                                      ),
                                    ],
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: colors.textMain,
                                    ),
                                    onChanged: (_) =>
                                        setState(() => _errorMessage = null),
                                    decoration: InputDecoration(
                                      prefixText: '₹ ',
                                      prefixStyle: TextStyle(
                                        color: colors.textSecondary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                      hintText: '0.00',
                                      hintStyle:
                                          TextStyle(color: colors.textSecondary),
                                      contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      isDense: true,
                                      filled: true,
                                      fillColor: colors.surface,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide:
                                            BorderSide(color: colors.border),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide:
                                            BorderSide(color: colors.border),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide:
                                            BorderSide(color: colors.cyan),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );

                    if (_isMultiPayer) return row;

                    return Semantics(
                      selected: isSelected,
                      inMutuallyExclusiveGroup: true,
                      label: '${member.displayName}, ${member.role}',
                      child: InkWell(
                        onTap: () => setState(() {
                          _selectedSingleUserId = member.userId;
                          _errorMessage = null;
                        }),
                        borderRadius: BorderRadius.circular(12),
                        child: row,
                      ),
                    );
                  },
                ),
              ),

              // Multi-payer live ticker / shortcuts footer
              if (_isMultiPayer)
                Semantics(
                  container: true,
                  liveRegion: true,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      border: Border(top: BorderSide(color: colors.border)),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  Icon(
                                    isSettled
                                        ? Icons.check_circle_rounded
                                        : Icons.info_outline_rounded,
                                    size: 16,
                                    color: isSettled
                                        ? colors.emerald
                                        : colors.amber,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'Paid: ${CurrencyFormatter.format(multiSum)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: colors.textMain,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                widget.totalAmount <= 0
                                    ? 'Enter total amount'
                                    : isSettled
                                        ? 'All accounted for'
                                        : (discrepancy > 0
                                            ? '${CurrencyFormatter.format(discrepancy)} left'
                                            : '${CurrencyFormatter.format(discrepancy.abs())} over'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: isSettled
                                      ? colors.emerald
                                      : (discrepancy > 0
                                          ? colors.amber
                                          : colors.crimson),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: _splitEquallyAmongPayers,
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: colors.cyan,
                                  side: BorderSide(color: colors.border),
                                  minimumSize: const Size(0, 44),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                child: const Text(
                                  'Split Paid Equally',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: _clearInputs,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: colors.textSecondary,
                                side: BorderSide(color: colors.border),
                                minimumSize: const Size(0, 44),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              child: const Text(
                                'Clear',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
