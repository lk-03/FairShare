import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../config/theme/app_colors.dart';
import '../../../../core/config/app_config.dart';
import '../../../../core/models/group_member.dart';
import '../../../../core/models/receipt_data.dart';
import '../../../../core/models/split.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/widgets/user_avatar.dart';
import '../../../../data/services/gemini_vision_service.dart';
import '../../../receipts/domain/services/receipt_split_calculator.dart';

class ReceiptScanResult {
  final ParsedReceiptData parsedData;
  final List<ExpenseSplit>? splits;
  final SplitType splitType;

  const ReceiptScanResult({
    required this.parsedData,
    this.splits,
    this.splitType = SplitType.exact,
  });
}

class ItemizedReceiptSheet extends ConsumerStatefulWidget {
  final List<GroupMember> members;
  final String? currentUserId;
  final ParsedReceiptData? initialParsedData;

  const ItemizedReceiptSheet({
    super.key,
    this.members = const [],
    this.currentUserId,
    this.initialParsedData,
  });

  static Future<ReceiptScanResult?> show(
    BuildContext context, {
    List<GroupMember> members = const [],
    String? currentUserId,
    ParsedReceiptData? initialParsedData,
  }) {
    return showModalBottomSheet<ReceiptScanResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ItemizedReceiptSheet(
        members: members,
        currentUserId: currentUserId,
        initialParsedData: initialParsedData,
      ),
    );
  }

  @override
  ConsumerState<ItemizedReceiptSheet> createState() => _ItemizedReceiptSheetState();
}

class _ItemizedReceiptSheetState extends ConsumerState<ItemizedReceiptSheet> {
  final ImagePicker _picker = ImagePicker();
  bool _isLoading = false;
  String? _errorMessage;
  ParsedReceiptData? _parsedData;
  Uint8List? _selectedImageBytes;

  // Itemized split state
  final Map<int, Set<String>> _itemAssignments = {};
  TaxDistributionMode _taxMode = TaxDistributionMode.proportional;

  @override
  void initState() {
    super.initState();
    if (widget.initialParsedData != null) {
      _parsedData = widget.initialParsedData;
      _initializeAssignments(widget.initialParsedData!);
    }
  }

  @override
  void dispose() {
    // Zero-storage guarantee: immediately dispose image bytes from memory
    _selectedImageBytes = null;
    super.dispose();
  }

  Future<void> _pickAndAnalyze(ImageSource source) async {
    final apiKey = AppConfig.geminiApiKey;
    if (apiKey == null || apiKey.isEmpty || apiKey.contains('placeholder')) {
      setState(() {
        _errorMessage =
            'Gemini API key is not configured in .env. Please configure GEMINI_API_KEY to enable receipt OCR.';
      });
      return;
    }

    try {
      final XFile? file = await _picker.pickImage(
        source: source,
        maxWidth: 1400,
        imageQuality: 85,
      );

      if (file == null) return;

      final bytes = await file.readAsBytes();

      // Zero-storage guarantee: remove picker temp file from device storage immediately (mobile only)
      if (!kIsWeb) {
        try {
          final f = File(file.path);
          if (await f.exists()) {
            await f.delete();
          }
        } catch (_) {
          // Best-effort local cleanup
        }
      }

      setState(() {
        _selectedImageBytes = bytes;
        _isLoading = true;
        _errorMessage = null;
      });

      final service = ref.read(geminiVisionServiceProvider);
      final result = await service.parseReceiptBytes(bytes);

      if (mounted) {
        setState(() {
          _isLoading = false;
          if (result != null) {
            _parsedData = result;
            _initializeAssignments(result);
          } else {
            _errorMessage =
                'Could not extract receipt details. Please check the image or enter details manually.';
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'Failed to process receipt image: $e';
        });
      }
    }
  }

  void _initializeAssignments(ParsedReceiptData data) {
    _itemAssignments.clear();
    final allIds = widget.members.map((m) => m.userId).toSet();
    for (var i = 0; i < data.items.length; i++) {
      // Default each item to shared by all members
      _itemAssignments[i] = Set<String>.from(allIds);
    }
  }

  void _toggleMemberAssignment(int itemIndex, String userId) {
    setState(() {
      final set = _itemAssignments.putIfAbsent(
        itemIndex,
        () => widget.members.map((m) => m.userId).toSet(),
      );

      if (set.contains(userId)) {
        set.remove(userId);
      } else {
        set.add(userId);
      }
    });
  }

  void _toggleAllAssignment(int itemIndex) {
    setState(() {
      final set = _itemAssignments.putIfAbsent(
        itemIndex,
        () => widget.members.map((m) => m.userId).toSet(),
      );

      final allIds = widget.members.map((m) => m.userId).toSet();
      if (set.length == allIds.length) {
        // If all are selected, toggle to just current user (or first member)
        final fallback = widget.currentUserId ?? (widget.members.isNotEmpty ? widget.members.first.userId : '');
        set.clear();
        if (fallback.isNotEmpty) set.add(fallback);
      } else {
        // Select all
        set.clear();
        set.addAll(allIds);
      }
    });
  }

  void _applyResult() {
    if (_parsedData == null) return;

    List<ExpenseSplit>? calculatedSplits;
    if (widget.members.isNotEmpty) {
      calculatedSplits = ReceiptSplitCalculator.calculateSplits(
        parsedData: _parsedData!,
        members: widget.members,
        itemAssignments: _itemAssignments,
        taxMode: _taxMode,
      );
    }

    // Zero-storage: dispose image bytes from memory
    _selectedImageBytes = null;

    Navigator.of(context).pop(ReceiptScanResult(
      parsedData: _parsedData!,
      splits: calculatedSplits,
      splitType: widget.members.isNotEmpty ? SplitType.exact : SplitType.equal,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryBtnBg = isDark ? colors.cyan : const Color(0xFF0369A1);
    final primaryBtnFg = isDark ? colors.screen : Colors.white;
    final subtleOnElevated =
        isDark ? colors.textSecondary : colors.textMain.withValues(alpha: 0.72);
    final mediaQuery = MediaQuery.of(context);
    final availableHeight = mediaQuery.size.height - mediaQuery.padding.top;

    return Container(
      constraints: BoxConstraints(
        maxHeight: availableHeight * 0.92,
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

            // Header
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Close',
                    icon: Icon(Icons.close_rounded, color: colors.textSecondary),
                    onPressed: () {
                      _selectedImageBytes = null;
                      Navigator.of(context).pop();
                    },
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Scan Receipt',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: colors.textMain,
                      ),
                    ),
                  ),
                  if (_parsedData != null)
                    TextButton.icon(
                      onPressed: _applyResult,
                      icon: Icon(
                        Icons.check_rounded,
                        color: colors.emerald,
                        size: 20,
                      ),
                      label: Text(
                        'Apply',
                        style: TextStyle(
                          color: colors.emerald,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Initial Source Selector (when nothing has been parsed yet)
            if (_parsedData == null && !_isLoading)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Icon(
                      Icons.document_scanner_rounded,
                      size: 64,
                      color: colors.cyan,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'AI Receipt Scanner',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Take a photo or upload a receipt to auto-extract items, taxes, and amounts with Gemini Vision. Zero cloud persistence.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: subtleOnElevated,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 24),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: () => _pickAndAnalyze(ImageSource.camera),
                            icon: const Icon(Icons.photo_camera_rounded, size: 20),
                            label: const Text('Take Photo'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: primaryBtnBg,
                              foregroundColor: primaryBtnFg,
                              minimumSize: const Size(0, 48),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              textStyle: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _pickAndAnalyze(ImageSource.gallery),
                            icon: const Icon(Icons.photo_library_rounded, size: 20),
                            label: const Text('From Gallery'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: colors.textMain,
                              side: BorderSide(color: colors.border),
                              minimumSize: const Size(0, 48),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              textStyle: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_errorMessage != null) ...[
                      const SizedBox(height: 16),
                      Semantics(
                        container: true,
                        liveRegion: true,
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: colors.crimson.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: colors.crimson.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.error_outline_rounded,
                                color: colors.crimson,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: TextStyle(
                                    color: colors.textMain,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

            // Loading state
            if (_isLoading)
              Padding(
                padding:
                    const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
                child: Column(
                  children: [
                    CircularProgressIndicator(color: colors.cyan),
                    const SizedBox(height: 20),
                    Text(
                      'Analyzing receipt with Gemini Vision...',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Extracting vendor, line items, taxes, and totals in memory',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),

            // Parsed Result Display & Itemized Assignment
            if (_parsedData != null)
              Expanded(
                child: ListView(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                  children: [
                    // Vendor & Total Header Card
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: colors.border),
                      ),
                      child: Row(
                        children: [
                          if (_selectedImageBytes != null) ...[
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.memory(
                                _selectedImageBytes!,
                                semanticLabel: 'Uploaded receipt preview',
                                width: 44,
                                height: 44,
                                fit: BoxFit.cover,
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _parsedData!.merchantName,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    color: colors.textMain,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${_parsedData!.date} · ${_parsedData!.category.toUpperCase()}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.5,
                                    color: colors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            fit: FlexFit.loose,
                            child: Text(
                              CurrencyFormatter.format(_parsedData!.totalAmount),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: colors.cyan,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Tax & Fee Distribution Toggle
                    if (widget.members.isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: colors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Tax & Surcharges',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: colors.textMain,
                                    ),
                                  ),
                                ),
                                Text(
                                  _taxMode == TaxDistributionMode.proportional
                                      ? 'Split by item share'
                                      : 'Split equally',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: colors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: SegmentedButton<TaxDistributionMode>(
                                segments: const [
                                  ButtonSegment(
                                    value: TaxDistributionMode.proportional,
                                    label: Text(
                                      'Proportional',
                                      style: TextStyle(fontSize: 12),
                                    ),
                                  ),
                                  ButtonSegment(
                                    value: TaxDistributionMode.equal,
                                    label: Text(
                                      'Equal',
                                      style: TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ],
                                selected: {_taxMode},
                                onSelectionChanged: (val) {
                                  if (val.isNotEmpty) {
                                    setState(() => _taxMode = val.first);
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // Line Items Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'LINE ITEMS (${_parsedData!.items.length})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: colors.textSecondary,
                            ),
                          ),
                        ),
                        if (_parsedData!.tax > 0)
                          Text(
                            'Tax: ${CurrencyFormatter.format(_parsedData!.tax)}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: colors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // Line Items List with interactive member assignment chips
                    ..._parsedData!.items.asMap().entries.map((entry) {
                      final idx = entry.key;
                      final item = entry.value;
                      final assigned = _itemAssignments[idx] ??
                          widget.members.map((m) => m.userId).toSet();
                      final isAllSelected = widget.members.isNotEmpty &&
                          assigned.length == widget.members.length;
                      final shareCount =
                          assigned.isNotEmpty ? assigned.length : widget.members.length;
                      final perPersonShare =
                          shareCount > 0 ? item.price / shareCount : item.price;

                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: colors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${item.quantity > 1 ? "${item.quantity}x " : ""}${item.name}',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: colors.textMain,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  CurrencyFormatter.format(item.price),
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: colors.textMain,
                                  ),
                                ),
                              ],
                            ),
                            if (widget.members.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                isAllSelected
                                    ? '${CurrencyFormatter.format(perPersonShare)} each · Shared by all (${widget.members.length})'
                                    : '${CurrencyFormatter.format(perPersonShare)} each · $shareCount member${shareCount == 1 ? "" : "s"}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: colors.cyan,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  Semantics(
                                    label: 'Assign all members to ${item.name}',
                                    child: FilterChip(
                                      label: const Text(
                                        'All',
                                        style: TextStyle(fontSize: 12),
                                      ),
                                      selected: isAllSelected,
                                      onSelected: (_) => _toggleAllAssignment(idx),
                                      backgroundColor: colors.surfaceElevated,
                                      selectedColor:
                                          colors.cyan.withValues(alpha: 0.2),
                                      checkmarkColor: colors.cyan,
                                      labelStyle: TextStyle(
                                        color: isAllSelected
                                            ? colors.cyan
                                            : colors.textSecondary,
                                        fontWeight: isAllSelected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  ...widget.members.map((m) {
                                    final isSelected = assigned.contains(m.userId);
                                    final firstName = m.displayName.split(' ').first;

                                    return Semantics(
                                      label:
                                          'Assign ${m.displayName} to ${item.name}',
                                      child: FilterChip(
                                        avatar: UserAvatar(
                                          radius: 10,
                                          name: m.displayName,
                                          avatarUrl: m.avatarUrl,
                                          userId: m.userId,
                                        ),
                                        label: Text(
                                          firstName,
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                        selected: isSelected,
                                        onSelected: (_) =>
                                            _toggleMemberAssignment(idx, m.userId),
                                        backgroundColor: colors.surfaceElevated,
                                        selectedColor:
                                            colors.cyan.withValues(alpha: 0.2),
                                        checkmarkColor: colors.cyan,
                                        labelStyle: TextStyle(
                                          color: isSelected
                                              ? colors.cyan
                                              : colors.textSecondary,
                                          fontWeight: isSelected
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                        ),
                                      ),
                                    );
                                  }),
                                ],
                              ),
                            ],
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 14),

                    // Live Member Split Summary
                    if (widget.members.isNotEmpty) ...[
                      Builder(builder: (context) {
                        final liveSplits = ReceiptSplitCalculator.calculateSplits(
                          parsedData: _parsedData!,
                          members: widget.members,
                          itemAssignments: _itemAssignments,
                          taxMode: _taxMode,
                        );

                        return Semantics(
                          container: true,
                          liveRegion: true,
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: colors.surface,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: colors.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'CALCULATED ITEM SPLITS',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.8,
                                          color: colors.textSecondary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        'Exact total: ${CurrencyFormatter.format(_parsedData!.totalAmount)}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: colors.emerald,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                ...liveSplits.map((s) {
                                  final member = widget.members.firstWhere(
                                    (m) => m.userId == s.userId,
                                    orElse: () => widget.members.first,
                                  );
                                  return Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 4),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          child: Row(
                                            children: [
                                              UserAvatar(
                                                radius: 12,
                                                name: member.displayName,
                                                avatarUrl: member.avatarUrl,
                                                userId: member.userId,
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  member.displayName,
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
                                        Text(
                                          CurrencyFormatter.format(s.amount),
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color: colors.textMain,
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }),
                              ],
                            ),
                          ),
                        );
                      }),
                      const SizedBox(height: 16),
                    ],

                    // Apply Button
                    ElevatedButton.icon(
                      onPressed: _applyResult,
                      icon: const Icon(Icons.check_circle_rounded, size: 20),
                      label: Text(
                        widget.members.isNotEmpty
                            ? 'Apply Itemized Split (${CurrencyFormatter.format(_parsedData!.totalAmount)})'
                            : 'Use These Receipt Details',
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryBtnBg,
                        foregroundColor: primaryBtnFg,
                        minimumSize: const Size(double.infinity, 50),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton(
                      onPressed: () {
                        setState(() {
                          _parsedData = null;
                          _selectedImageBytes = null;
                          _itemAssignments.clear();
                        });
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.textSecondary,
                        side: BorderSide(color: colors.border),
                        minimumSize: const Size(double.infinity, 48),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text('Scan Another Receipt'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
