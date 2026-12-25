import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../config/theme/app_colors.dart';
import '../../../../core/models/expense.dart';
import '../../../../core/models/expense_shortcut.dart';
import '../../../../core/models/friend.dart';
import '../../../../core/models/group_member.dart';
import '../../../../core/models/profile.dart';
import '../../../../core/models/split.dart';
import '../../../../core/utils/cart_matching_helper.dart';
import '../../../../core/utils/category_detector.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/expense_split_calculator.dart';
import '../../../../core/widgets/category_icon.dart';
import '../../../../data/providers/auth_provider.dart';
import '../../../../data/providers/expenses_provider.dart';
import '../../../../data/providers/friends_provider.dart';
import '../../../../data/providers/groups_provider.dart';
import '../../../../data/providers/needs_provider.dart';
import 'adjust_split_sheet.dart';
import 'cross_off_cart_sheet.dart';
import 'itemized_receipt_sheet.dart';
import 'payer_selection_sheet.dart';

class AddExpenseSheet extends ConsumerStatefulWidget {
  final String cohortId;
  final String? friendshipId;
  final Friend? friend;
  final Expense? existingExpense;
  final ExpenseShortcut? initialShortcut;
  final bool autoOpenScanner;

  const AddExpenseSheet({
    super.key,
    this.cohortId = '',
    this.friendshipId,
    this.friend,
    this.existingExpense,
    this.initialShortcut,
    this.autoOpenScanner = false,
  });

  static Future<Expense?> show(
    BuildContext context, {
    String cohortId = '',
    String? friendshipId,
    Friend? friend,
    Expense? existingExpense,
    ExpenseShortcut? initialShortcut,
    bool autoOpenScanner = false,
  }) {
    return showModalBottomSheet<Expense>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AddExpenseSheet(
        cohortId: cohortId,
        friendshipId: friendshipId,
        friend: friend,
        existingExpense: existingExpense,
        initialShortcut: initialShortcut,
        autoOpenScanner: autoOpenScanner,
      ),
    );
  }

  @override
  ConsumerState<AddExpenseSheet> createState() => _AddExpenseSheetState();
}

class _AddExpenseSheetState extends ConsumerState<AddExpenseSheet> {
  late final TextEditingController _titleController;
  late final TextEditingController _amountController;
  late final TextEditingController _notesController;

  late String _category;
  late String _paidByUserId;
  List<ExpensePayer> _payers = [];
  late SplitType _splitType;
  List<ExpenseSplit> _splits = [];
  Set<String>? _equalMemberIds;
  DateTime _selectedDate = DateTime.now();
  List<String> _scannedReceiptItemNames = [];
  String? _errorMessage;
  bool _isLoading = false;

  final List<String> _categories = [
    'dining',
    'house',
    'transport',
    'trip',
    'utilities',
    'event',
    'custom',
  ];

  @override
  void initState() {
    super.initState();
    final exp = widget.existingExpense;
    _titleController = TextEditingController(text: exp?.title ?? '');
    _amountController = TextEditingController(
      text: exp != null && exp.totalAmount > 0
          ? exp.totalAmount.toStringAsFixed(2)
          : '',
    );
    _notesController = TextEditingController(text: exp?.notes ?? '');
    _category = exp?.category ?? 'dining';
    _splitType = exp?.splitType ?? SplitType.equal;
    _splits = List<ExpenseSplit>.from(exp?.splits ?? const []);
    _payers = List<ExpensePayer>.from(exp?.payers ?? const []);
    _selectedDate = exp?.createdAt ?? DateTime.now();

    if (exp != null &&
        exp.splitType == SplitType.equal &&
        exp.splits.isNotEmpty) {
      _equalMemberIds = exp.splits.map((s) => s.userId).toSet();
    }

    final currentUser = ref.read(currentUserProvider);
    final members = _resolveMembers();
    final fallbackUserId = members.isNotEmpty ? members.first.userId : '';
    _paidByUserId = exp?.paidByUserId ?? (currentUser?.id ?? fallbackUserId);

    if (_payers.isEmpty && _paidByUserId.isNotEmpty && exp != null) {
      _payers = [ExpensePayer(userId: _paidByUserId, amount: exp.totalAmount)];
    }

    _titleController.addListener(_onTitleChanged);

    if (widget.initialShortcut != null && exp == null) {
      _applyShortcut(widget.initialShortcut!, members, updateControllers: true);
    }

    if (widget.existingExpense == null &&
        widget.friend == null &&
        widget.cohortId.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref
              .read(expenseShortcutsProvider(widget.cohortId).notifier)
              .loadShortcuts();
        }
      });
    }

    if (widget.autoOpenScanner) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _openReceiptScanner();
        }
      });
    }
  }

  void _applyShortcut(
    ExpenseShortcut shortcut,
    List<GroupMember> members, {
    bool updateControllers = true,
  }) {
    final currentUser = ref.read(currentUserProvider);
    final materialized = shortcut.toExpense(
      members: members,
      fallbackPaidByUserId: currentUser?.id,
    );
    if (updateControllers) {
      _titleController.text = materialized.title;
      _amountController.text = materialized.totalAmount > 0
          ? materialized.totalAmount.toStringAsFixed(2)
          : '';
    }
    _category = _categories.contains(materialized.category)
        ? materialized.category
        : 'dining';
    _paidByUserId = materialized.paidByUserId;
    _payers = List<ExpensePayer>.from(materialized.payers);
    _splitType = materialized.splitType;
    _splits = List<ExpenseSplit>.from(materialized.splits);
    _equalMemberIds = materialized.splitType == SplitType.equal
        ? materialized.splits.map((s) => s.userId).toSet()
        : null;
    _errorMessage = null;
  }

  List<GroupMember> _resolveMembers() {
    if (widget.friend != null) {
      final currentUser = ref.read(currentUserProvider);
      final myId = currentUser?.id ?? 'local_user';
      final myMember = GroupMember(
        id: 'member_me',
        cohortId: widget.friendshipId ?? '',
        userId: myId,
        profile: currentUser ??
            UserProfile(
              id: 'local_user',
              fullName: 'You',
              createdAt: DateTime.fromMillisecondsSinceEpoch(0),
            ),
        joinedAt: DateTime.now(),
      );
      final friendMember = GroupMember(
        id: 'member_friend',
        cohortId: widget.friendshipId ?? '',
        userId: widget.friend!.friendUserId,
        profile: widget.friend!.profile,
        joinedAt: DateTime.now(),
      );
      return [myMember, friendMember];
    }
    return ref.read(groupMembersProvider(widget.cohortId));
  }

  void _onTitleChanged() {
    final detected = CategoryDetector.detectCategory(_titleController.text);
    if (detected != null && detected != _category) {
      setState(() {
        _category = detected;
      });
    }
  }

  @override
  void dispose() {
    _titleController.removeListener(_onTitleChanged);
    _titleController.dispose();
    _amountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  double get _totalAmount => double.tryParse(_amountController.text.trim()) ?? 0.0;

  List<String> _effectiveEqualMemberIds(List<GroupMember> members) {
    final allIds = members.map((m) => m.userId).toList();
    if (_equalMemberIds == null) return allIds;
    return allIds.where(_equalMemberIds!.contains).toList();
  }

  void _recalculateSplitsForAmount(
    List<GroupMember> members,
    double newTotal,
  ) {
    final allIds = members.map((m) => m.userId).toList();
    if (newTotal <= 0) {
      if (_splitType == SplitType.equal) {
        _splits = _effectiveEqualMemberIds(members)
            .map((uid) => ExpenseSplit(userId: uid, amount: 0.0))
            .toList();
      }
      return;
    }

    if (_splitType == SplitType.equal) {
      _splits = ExpenseSplitCalculator.calculateEqual(
        newTotal,
        _effectiveEqualMemberIds(members),
      );
    } else if (_splits.isNotEmpty) {
      _splits = ExpenseSplitCalculator.recalculateForNewTotal(
        splitType: _splitType,
        newTotal: newTotal,
        existingSplits: _splits,
        allMemberIds: allIds,
      );
    }
  }

  Future<void> _openPayerSheet(List<GroupMember> members) async {
    final result = await PayerSelectionSheet.show(
      context,
      members: members,
      totalAmount: _totalAmount,
      initialPaidByUserId: _paidByUserId,
      initialPayers: _payers,
    );

    if (result != null) {
      setState(() {
        _errorMessage = null;
        _paidByUserId = result.primaryPaidByUserId;
        _payers = result.payers;
      });
    }
  }

  Future<void> _openSplitSheet(List<GroupMember> members) async {
    final List<ExpenseSplit> initialSplits;
    if (_splitType == SplitType.equal) {
      final selectedIds = _effectiveEqualMemberIds(members);
      initialSplits = _totalAmount > 0
          ? ExpenseSplitCalculator.calculateEqual(_totalAmount, selectedIds)
          : selectedIds
              .map((uid) => ExpenseSplit(userId: uid, amount: 0.0))
              .toList();
    } else if (_splits.isNotEmpty) {
      initialSplits = _splits;
    } else {
      initialSplits = ExpenseSplitCalculator.calculateEqual(
        _totalAmount,
        members.map((m) => m.userId).toList(),
      );
    }

    final result = await AdjustSplitSheet.show(
      context,
      members: members,
      totalAmount: _totalAmount,
      initialSplitType: _splitType,
      initialSplits: initialSplits,
    );

    if (result != null) {
      setState(() {
        _errorMessage = null;
        _splitType = result.splitType;
        _splits = result.splits;
        if (result.splitType == SplitType.equal) {
          _equalMemberIds = result.splits.map((s) => s.userId).toSet();
        }
      });
    }
  }

  Future<void> _openReceiptScanner() async {
    final members = _resolveMembers();
    final currentUser = ref.read(currentUserProvider);
    final result = await ItemizedReceiptSheet.show(
      context,
      members: members,
      currentUserId: currentUser?.id,
    );
    if (result != null) {
      setState(() {
        _errorMessage = null;
        if (_titleController.text.isEmpty) {
          _titleController.text = result.parsedData.merchantName;
        }
        _amountController.text =
            result.parsedData.totalAmount.toStringAsFixed(2);
        _category = _categories.contains(result.parsedData.category)
            ? result.parsedData.category
            : 'dining';
        _scannedReceiptItemNames =
            result.parsedData.items.map((i) => i.name).toList();

        if (result.splits != null && result.splits!.isNotEmpty) {
          _splitType = result.splitType;
          _splits = result.splits!;
        } else if (_splitType == SplitType.equal) {
          _splits = ExpenseSplitCalculator.calculateEqual(
            result.parsedData.totalAmount,
            _effectiveEqualMemberIds(members),
          );
        }
      });
    }
  }

  void _openCategoryPicker() {
    final colors = context.colors;
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: colors.border)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Select Category',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: colors.textMain,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: _categories.map((c) {
                  final isSelected = c == _category;
                  final displayLabel = c[0].toUpperCase() + c.substring(1);
                  return Semantics(
                    button: true,
                    selected: isSelected,
                    label: '$displayLabel category',
                    child: InkWell(
                      onTap: () {
                        setState(() => _category = c);
                        Navigator.pop(context);
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? colors.cyan.withValues(alpha: 0.15)
                              : colors.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isSelected ? colors.cyan : colors.border,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CategoryIcon(category: c, size: 20),
                            const SizedBox(width: 8),
                            Text(
                              displayLabel,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: isSelected
                                    ? colors.cyan
                                    : colors.textMain,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }

  void _showNotesDialog() {
    final colors = context.colors;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colors.border),
        ),
        title: Text(
          'Add Notes',
          style: TextStyle(color: colors.textMain, fontWeight: FontWeight.w700),
        ),
        content: Semantics(
          label: 'Expense notes',
          child: TextField(
            controller: _notesController,
            autofocus: true,
            maxLines: 3,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() {}),
            style: TextStyle(color: colors.textMain),
            decoration: InputDecoration(
              hintText: 'Enter expense notes or details...',
              hintStyle: TextStyle(color: colors.textSecondary),
              filled: true,
              fillColor: colors.surface,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: colors.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: colors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: colors.cyan, width: 1.5),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              setState(() {});
              Navigator.pop(ctx);
            },
            child: Text('Done', style: TextStyle(color: colors.cyan)),
          ),
        ],
      ),
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
    }
  }

  void _setError(String message) {
    setState(() => _errorMessage = message);
  }

  Future<void> _submit(List<GroupMember> members) async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      _setError('Please enter a description for the expense.');
      return;
    }

    final total = _totalAmount;
    if (total <= 0) {
      _setError('Please enter a valid amount greater than 0.');
      return;
    }

    if (members.isEmpty) {
      _setError('No group members available to split this expense.');
      return;
    }

    if (_splitType == SplitType.equal) {
      final selectedIds = _effectiveEqualMemberIds(members);
      if (selectedIds.isEmpty) {
        _setError('Select at least one member to split equally.');
        return;
      }
      _splits = ExpenseSplitCalculator.calculateEqual(total, selectedIds);
    } else if (_splits.isEmpty) {
      _splits = ExpenseSplitCalculator.calculateEqual(
        total,
        members.map((m) => m.userId).toList(),
      );
    } else {
      final allIds = members.map((m) => m.userId).toList();
      _splits = ExpenseSplitCalculator.recalculateForNewTotal(
        splitType: _splitType,
        newTotal: total,
        existingSplits: _splits,
        allMemberIds: allIds,
      );
      final splitSum = _splits.fold(0.0, (sum, s) => sum + s.amount);
      if ((splitSum - total).abs() > 0.05) {
        _setError(
          'Split amounts (${CurrencyFormatter.format(splitSum)}) do not match the total (${CurrencyFormatter.format(total)}). Tap "Change split" to adjust.',
        );
        return;
      }
    }

    if (_splits.isEmpty) {
      _setError('Could not determine expense splits.');
      return;
    }

    if (_paidByUserId.isEmpty) {
      _paidByUserId = members.first.userId;
    }

    if (_payers.isEmpty) {
      _payers = [ExpensePayer(userId: _paidByUserId, amount: total)];
    } else if (_payers.length > 1) {
      final payerSum = _payers.fold(0.0, (sum, p) => sum + p.amount);
      if ((payerSum - total).abs() > 0.05) {
        _setError(
          'The paid amounts (${CurrencyFormatter.format(payerSum)}) do not match the total (${CurrencyFormatter.format(total)}). Tap who paid to adjust.',
        );
        return;
      }
    } else {
      _payers = [ExpensePayer(userId: _paidByUserId, amount: total)];
    }

    // Detect matching uncompleted House Cart items if creating a new expense
    if (widget.existingExpense == null &&
        widget.friend == null &&
        widget.cohortId.isNotEmpty) {
      final needsAsync = ref.read(groupNeedsProvider(widget.cohortId));
      final uncompletedNeeds =
          (needsAsync.value ?? []).where((n) => !n.isCompleted).toList();
      if (uncompletedNeeds.isNotEmpty) {
        final matches = CartMatchingHelper.findMatchingCartItems(
          expenseTitle: title,
          itemNames: _scannedReceiptItemNames,
          notes: _notesController.text.trim(),
          uncompletedCartItems: uncompletedNeeds,
        );

        if (matches.isNotEmpty && mounted) {
          final currentUserId = ref.read(currentUserProvider)?.id ?? '';
          final itemsToCrossOff = await CrossOffCartSheet.show(
            context,
            matchedItems: matches,
            members: members,
            currentUserId: currentUserId,
          );

          for (final itemId in itemsToCrossOff) {
            await ref
                .read(groupNeedsProvider(widget.cohortId).notifier)
                .toggleNeed(itemId);
          }
        }
      }
    }

    setState(() {
      _errorMessage = null;
      _isLoading = true;
    });

    try {
      final payerName = members
          .firstWhere(
            (m) => m.userId == _paidByUserId,
            orElse: () => GroupMember(
              id: _paidByUserId,
              cohortId: widget.cohortId,
              userId: _paidByUserId,
              originalCsvName: 'Someone',
              joinedAt: DateTime.now(),
            ),
          )
          .displayName;

      final is1on1 = widget.friend != null ||
          (widget.friendshipId != null && widget.friendshipId!.isNotEmpty);
      final destFriendshipId = widget.friendshipId ?? widget.friend?.id;
      final trimmedNotes = _notesController.text.trim();

      if (widget.existingExpense != null) {
        final updated = widget.existingExpense!.copyWith(
          title: title,
          category: _category,
          totalAmount: total,
          paidByUserId: _paidByUserId,
          payers: _payers,
          splitType: _splitType,
          splits: _splits,
          notes: trimmedNotes.isNotEmpty ? trimmedNotes : null,
          clearNotes: trimmedNotes.isEmpty,
          createdAt: _selectedDate,
          updatedAt: DateTime.now(),
          paidByName: payerName,
        );
        if (is1on1 && destFriendshipId != null) {
          await ref
              .read(friendExpensesProvider(destFriendshipId).notifier)
              .updateExpense(updated);
        } else {
          await ref
              .read(groupExpensesProvider(widget.cohortId).notifier)
              .updateExpense(updated);
        }
        if (mounted) Navigator.of(context).pop(updated);
      } else {
        final currentUser = ref.read(currentUserProvider);
        final newExpense = Expense(
          id: 'exp_${DateTime.now().millisecondsSinceEpoch}',
          cohortId: widget.cohortId,
          friendshipId: is1on1 ? destFriendshipId : null,
          title: title,
          category: _category,
          totalAmount: total,
          paidByUserId: _paidByUserId,
          payers: _payers,
          splitType: _splitType,
          splits: _splits,
          createdAt: _selectedDate,
          updatedAt: DateTime.now(),
          notes: trimmedNotes.isNotEmpty ? trimmedNotes : null,
          paidByName: payerName,
          createdByUserId: currentUser?.id,
          createdByName: currentUser?.displayName,
          receiptUrl: null,
        );
        final saved = is1on1 && destFriendshipId != null
            ? await ref
                .read(friendExpensesProvider(destFriendshipId).notifier)
                .addExpense(newExpense)
            : await ref
                .read(groupExpensesProvider(widget.cohortId).notifier)
                .addExpense(newExpense);
        if (mounted) Navigator.of(context).pop(saved);
      }
    } catch (e) {
      if (mounted) {
        _setError(e.toString());
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  String _getPayerLabel(List<GroupMember> members, String currentUserId) {
    if (_payers.length > 1) {
      return '${_payers.length} people';
    }
    if (_paidByUserId == currentUserId) {
      return 'you';
    }
    final m = members.firstWhere(
      (mem) => mem.userId == _paidByUserId,
      orElse: () => GroupMember(
        id: _paidByUserId,
        cohortId: widget.cohortId,
        userId: _paidByUserId,
        originalCsvName: 'Someone',
        joinedAt: DateTime.now(),
      ),
    );
    return m.displayName;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryBtnBg = isDark ? colors.cyan : const Color(0xFF0369A1);
    final primaryBtnFg = isDark ? colors.screen : Colors.white;
    final subtleTextColor =
        isDark ? colors.textSecondary : colors.textMain.withValues(alpha: 0.72);

    final members = widget.friend != null
        ? _resolveMembers()
        : ref.watch(groupMembersProvider(widget.cohortId));
    final cohorts = ref.watch(groupsProvider).value ?? [];
    final currentCohort =
        cohorts.where((c) => c.id == widget.cohortId).firstOrNull;
    final currentUser = ref.watch(currentUserProvider);
    final currentUserId = currentUser?.id ?? '';

    final payerLabel = _getPayerLabel(members, currentUserId);
    final splitLabel = switch (_splitType) {
      SplitType.equal => 'equally',
      SplitType.exact => 'unequally',
      SplitType.percentage => 'by percentage',
      SplitType.shares => 'by shares',
      SplitType.adjustment => 'by adjustment',
      SplitType.itemized => 'itemized',
    };

    final equalSelectedIds = _effectiveEqualMemberIds(members);
    final int participantCount = _splitType == SplitType.equal
        ? equalSelectedIds.length
        : (_splits.isNotEmpty
            ? _splits.where((s) => s.amount > 0).length
            : members.length);
    final double perPerson =
        _splitType == SplitType.equal && participantCount > 0 && _totalAmount > 0
            ? _totalAmount / participantCount
            : 0.0;
    final double customSplitSum = _splits.fold(0.0, (s, sp) => s + sp.amount);
    final bool hasCustomMismatch = _splitType != SplitType.equal &&
        _totalAmount > 0 &&
        _splits.isNotEmpty &&
        (customSplitSum - _totalAmount).abs() > 0.05;

    final String summaryText;
    if (_splitType == SplitType.equal) {
      summaryText = perPerson > 0
          ? '$participantCount ${participantCount == 1 ? 'person' : 'people'} (${CurrencyFormatter.format(perPerson)} / person)'
          : '$participantCount ${participantCount == 1 ? 'person' : 'people'}';
    } else if (hasCustomMismatch) {
      summaryText =
          'Split mismatch (${CurrencyFormatter.format(customSplitSum)} of ${CurrencyFormatter.format(_totalAmount)})';
    } else {
      summaryText =
          '$participantCount ${participantCount == 1 ? 'person' : 'people'} • Custom split';
    }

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
              // Drag Handle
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

              // Top App Bar
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Close',
                      icon:
                          Icon(Icons.close_rounded, color: colors.textSecondary),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: Text(
                        widget.existingExpense != null
                            ? 'Edit expense'
                            : 'Add an expense',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
              ),

              // Main Scrollable Body
              Expanded(
                child: ListView(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  children: [
                    // Group Indicator Pill
                    Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: colors.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'With ',
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.textSecondary,
                              ),
                            ),
                            Flexible(
                              child: Text(
                                widget.friend != null
                                    ? widget.friend!.displayName
                                    : (currentCohort?.name ?? 'Group'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: colors.cyan,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),

                    if (widget.existingExpense == null &&
                        widget.friend == null &&
                        widget.cohortId.isNotEmpty)
                      Builder(
                        builder: (context) {
                          final shortcuts = ref
                                  .watch(expenseShortcutsProvider(widget.cohortId))
                                  .value ??
                              const <ExpenseShortcut>[];
                          if (shortcuts.isEmpty) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: shortcuts.map((shortcut) {
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ActionChip(
                                      avatar: CategoryIcon(
                                        category: shortcut.category,
                                        size: 16,
                                      ),
                                      label: Text(
                                        '${shortcut.title} · ${CurrencyFormatter.formatINR(shortcut.amount)}',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: colors.textMain,
                                        ),
                                      ),
                                      backgroundColor: colors.surface,
                                      side: BorderSide(
                                        color: shortcut.isDue
                                            ? colors.amber.withValues(alpha: 0.7)
                                            : colors.border,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      onPressed: () {
                                        setState(() {
                                          _applyShortcut(shortcut, members);
                                        });
                                      },
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          );
                        },
                      ),

                    // Description & Category Row
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Semantics(
                          button: true,
                          label: 'Select expense category: $_category',
                          child: Tooltip(
                            message: 'Change category',
                            child: InkWell(
                              onTap: _openCategoryPicker,
                              borderRadius: BorderRadius.circular(16),
                              child: Container(
                                width: 50,
                                height: 50,
                                decoration: BoxDecoration(
                                  color: colors.surface,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: colors.border),
                                ),
                                child: Center(
                                  child: CategoryIcon(
                                    category: _category,
                                    size: 24,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Semantics(
                            label: 'Expense description',
                            child: TextField(
                              controller: _titleController,
                              textInputAction: TextInputAction.next,
                              onChanged: (_) {
                                if (_errorMessage != null) {
                                  setState(() => _errorMessage = null);
                                }
                              },
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: colors.textMain,
                              ),
                              decoration: InputDecoration(
                                hintText: 'Enter a description',
                                hintStyle: TextStyle(
                                  color: colors.textSecondary,
                                  fontWeight: FontWeight.normal,
                                  fontSize: 15,
                                ),
                                filled: true,
                                fillColor: colors.surface,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 14,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  borderSide: BorderSide(color: colors.border),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  borderSide: BorderSide(color: colors.border),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  borderSide: BorderSide(
                                    color: colors.cyan,
                                    width: 1.5,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    Divider(color: colors.borderSubtle, height: 24),

                    // Hero Amount Input
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Column(
                        children: [
                          Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ExcludeSemantics(
                                child: Text(
                                  '₹',
                                  style: TextStyle(
                                    fontSize: 32,
                                    fontWeight: FontWeight.w700,
                                    color: colors.cyan,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 110,
                                  maxWidth: 240,
                                ),
                                child: IntrinsicWidth(
                                  child: Semantics(
                                    label: 'Expense amount in Indian Rupees',
                                    child: TextField(
                                      controller: _amountController,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                      textInputAction: TextInputAction.done,
                                      inputFormatters: [
                                        FilteringTextInputFormatter.allow(
                                          RegExp(r'^\d*\.?\d{0,2}'),
                                        ),
                                      ],
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 42,
                                        fontWeight: FontWeight.w800,
                                        color: colors.textMain,
                                        letterSpacing: -1,
                                      ),
                                      onChanged: (value) {
                                        final newTotal =
                                            double.tryParse(value.trim()) ??
                                                0.0;
                                        setState(() {
                                          _errorMessage = null;
                                          _recalculateSplitsForAmount(
                                            members,
                                            newTotal,
                                          );
                                        });
                                      },
                                      decoration: InputDecoration(
                                        hintText: '0.00',
                                        hintStyle: TextStyle(
                                          color: colors.textSecondary
                                              .withValues(alpha: 0.65),
                                          fontWeight: FontWeight.w800,
                                        ),
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: colors.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: colors.border),
                            ),
                            child: Text(
                              'INR (Indian Rupee)',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: colors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Natural-Language Payment & Distribution Card
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: hasCustomMismatch
                              ? colors.amber.withValues(alpha: 0.6)
                              : colors.border,
                        ),
                      ),
                      child: Column(
                        children: [
                          Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Paid by ',
                                style: TextStyle(
                                  fontSize: 15,
                                  color: colors.textSecondary,
                                ),
                              ),
                              Semantics(
                                button: true,
                                label: 'Paid by $payerLabel, tap to change',
                                child: InkWell(
                                  onTap: () => _openPayerSheet(members),
                                  borderRadius: BorderRadius.circular(8),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minHeight: 48,
                                      minWidth: 48,
                                    ),
                                    child: Center(
                                      widthFactor: 1,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 6,
                                        ),
                                        child: Text(
                                          payerLabel,
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            color: colors.cyan,
                                            decoration:
                                                TextDecoration.underline,
                                            decorationColor: colors.cyan,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Text(
                                ' and split ',
                                style: TextStyle(
                                  fontSize: 15,
                                  color: colors.textSecondary,
                                ),
                              ),
                              Semantics(
                                button: true,
                                label: 'Split $splitLabel, tap to change',
                                child: InkWell(
                                  onTap: () => _openSplitSheet(members),
                                  borderRadius: BorderRadius.circular(8),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minHeight: 48,
                                      minWidth: 48,
                                    ),
                                    child: Center(
                                      widthFactor: 1,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 6,
                                        ),
                                        child: Text(
                                          splitLabel,
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            color: colors.cyan,
                                            decoration:
                                                TextDecoration.underline,
                                            decorationColor: colors.cyan,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Divider(color: colors.borderSubtle, height: 1),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  summaryText,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: hasCustomMismatch
                                        ? colors.amber
                                        : colors.textSecondary,
                                    fontWeight: hasCustomMismatch
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Semantics(
                                button: true,
                                label: 'Change split options',
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () => _openSplitSheet(members),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minHeight: 48,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            'Change split',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: colors.cyan,
                                            ),
                                          ),
                                          Icon(
                                            Icons.chevron_right_rounded,
                                            size: 16,
                                            color: colors.cyan,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Quick Utility Strip: Date, Notes, Receipt
                    Wrap(
                      alignment: WrapAlignment.spaceEvenly,
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        Semantics(
                          button: true,
                          label:
                              'Expense date ${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}, tap to change',
                          child: InkWell(
                            onTap: _pickDate,
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surface,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: colors.border),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.calendar_today_rounded,
                                    size: 15,
                                    color: colors.textSecondary,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '${_selectedDate.day}/${_selectedDate.month}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: colors.textMain,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Semantics(
                          button: true,
                          label: _notesController.text.isNotEmpty
                              ? 'Edit expense note'
                              : 'Add expense note',
                          child: InkWell(
                            onTap: _showNotesDialog,
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surface,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: colors.border),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.sticky_note_2_rounded,
                                    size: 15,
                                    color: colors.textSecondary,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _notesController.text.isNotEmpty
                                        ? 'Note added'
                                        : 'Add note',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: colors.textMain,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Semantics(
                          button: true,
                          label: 'Scan itemized receipt',
                          child: InkWell(
                            onTap: _openReceiptScanner,
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surface,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: colors.border),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.photo_camera_rounded,
                                    size: 15,
                                    color: colors.cyan,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Receipt',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: colors.cyan,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),

                    // Scanned Receipt Itemized Badge
                    if (_scannedReceiptItemNames.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: colors.cyan.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.receipt_long_rounded,
                              color: colors.cyan,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Receipt scanned (${_scannedReceiptItemNames.length} items itemized)',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: colors.textMain,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Clear scanned receipt items',
                              icon: Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: colors.textSecondary,
                              ),
                              onPressed: () => setState(
                                () => _scannedReceiptItemNames = [],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                  ],
                ),
              ),

              // Inline Validation Error Banner (always visible inside sheet)
              if (_errorMessage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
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

              // Bottom Primary CTA
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                child: Column(
                  children: [
                    ElevatedButton(
                      onPressed: _isLoading ? null : () => _submit(members),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryBtnBg,
                        foregroundColor: primaryBtnFg,
                        minimumSize: const Size(double.infinity, 52),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 14,
                        ),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: _isLoading
                          ? SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: primaryBtnFg,
                              ),
                            )
                          : const Text(
                              'Save Expense',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 12,
                          color: subtleTextColor,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            'Instant sync across all group members',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: subtleTextColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
