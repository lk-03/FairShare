import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../core/models/expense.dart';
import '../../core/models/comment.dart';
import '../../core/models/expense_shortcut.dart';
import '../../core/models/profile.dart';
import '../../core/utils/csv_member_remapper.dart';
import '../local/local_cache_service.dart';
import '../services/supabase_service.dart';
import 'profile_repository.dart';

/// Exception thrown when an expense write or validation fails to sync.
class ExpenseSyncException implements Exception {
  final String message;
  final bool isOffline;

  const ExpenseSyncException(this.message, {this.isOffline = false});

  @override
  String toString() => message;
}

/// Top-level isolate entrypoint for parsing large paginated expense batches off the UI thread.
List<Expense> _parseExpenseBatchInIsolate(Map<String, dynamic> payload) {
  final rows = payload['rows'] as List<Map<String, dynamic>>;
  final splitsByExpense =
      payload['splitsByExpense'] as Map<String, List<Map<String, dynamic>>>;
  return rows.map((raw) {
    final id = raw['id'] as String;
    return Expense.fromJson({
      ...raw,
      'splits': splitsByExpense[id] ?? const <Map<String, dynamic>>[],
    });
  }).toList();
}

typedef AtomicExpenseRpcExecutor = Future<Map<String, dynamic>> Function(
  String functionName,
  Map<String, dynamic> params,
);

typedef MemberIdResolver =
    Future<({String currentUserId, Set<String> validMemberUserIds})> Function(
  Expense expense,
  bool is1on1,
);

typedef SyncStatusCallback = void Function({
  required bool isOffline,
  String? message,
});

typedef ExpensePageFetcher = Future<List<Map<String, dynamic>>> Function(
  String filterColumn,
  String filterValue,
  int start,
  int end,
);

typedef SplitPageFetcher = Future<List<Map<String, dynamic>>> Function(
  List<String> expenseIds,
  int start,
  int end,
);

class ExpenseRepository {
  final SupabaseService supabaseService;
  final ProfileRepository profileRepository;
  final LocalCacheService cacheService;
  final SyncStatusCallback? onSyncStatus;
  @visibleForTesting
  final AtomicExpenseRpcExecutor? rpcExecutorOverride;
  @visibleForTesting
  final MemberIdResolver? memberResolverOverride;
  @visibleForTesting
  final ExpensePageFetcher? expensePageFetcherOverride;
  @visibleForTesting
  final SplitPageFetcher? splitPageFetcherOverride;
  @visibleForTesting
  final bool? isConfiguredOverride;
  @visibleForTesting
  final int expensePageSize;
  @visibleForTesting
  final int splitExpenseIdChunkSize;
  @visibleForTesting
  final int splitPageSize;

  ExpenseRepository({
    required this.supabaseService,
    required this.profileRepository,
    required this.cacheService,
    this.onSyncStatus,
    this.rpcExecutorOverride,
    this.memberResolverOverride,
    this.expensePageFetcherOverride,
    this.splitPageFetcherOverride,
    this.isConfiguredOverride,
    this.expensePageSize = 500,
    this.splitExpenseIdChunkSize = 100,
    this.splitPageSize = 1000,
  });

  bool get _isCloudConfigured =>
      isConfiguredOverride ?? supabaseService.isConfigured;

  bool _isCloudTarget(String destId, {String? expenseId, bool requireExpenseUuid = false}) {
    if (!_isCloudConfigured || !isUuid(destId) || destId.startsWith('local_')) {
      return false;
    }
    if (requireExpenseUuid && !isUuid(expenseId)) {
      return false;
    }
    return true;
  }

  static bool _isNetworkFailure(Object error) {
    if (error is TimeoutException) return true;
    final msg = error.toString().toLowerCase();
    return msg.contains('socketexception') ||
        msg.contains('clientexception') ||
        msg.contains('failed host lookup') ||
        msg.contains('network is unreachable') ||
        msg.contains('connection refused') ||
        msg.contains('connection reset') ||
        msg.contains('connection closed') ||
        msg.contains('connection terminated') ||
        msg.contains('timed out') ||
        msg.contains('xmlhttprequest') ||
        msg.contains('failed to fetch');
  }

  static bool _isMissingRpcError(Object error) {
    if (error is PostgrestException) {
      return error.code == 'PGRST202' ||
          error.code == '42883' ||
          error.message.contains('Could not find the function');
    }
    return false;
  }

  static bool _shouldRetryWithExactSplitType(
    Object error,
    Map<String, dynamic> payload,
  ) {
    if (_isNetworkFailure(error) || _isMissingRpcError(error)) return false;
    final rawSplitType = payload['split_type'] as String?;
    return rawSplitType == 'shares' || rawSplitType == 'adjustment';
  }

  static Map<String, dynamic> _applyExactSplitTypeFallback(
    Map<String, dynamic> payload,
  ) {
    final updated = Map<String, dynamic>.from(payload);
    final rawSplitType = updated['split_type'] as String?;
    final baseNotes = updated['notes'] as String?;
    final typeTag = '[FS_SPLIT_TYPE: $rawSplitType]';
    updated['split_type'] = 'exact';
    updated['notes'] = (baseNotes == null || baseNotes.isEmpty)
        ? typeTag
        : '$baseNotes\n$typeTag';
    return updated;
  }

  Future<Map<String, dynamic>> _callRpc(
    String functionName,
    Map<String, dynamic> params,
  ) async {
    if (rpcExecutorOverride != null) {
      return rpcExecutorOverride!(functionName, params);
    }
    final result = await supabaseService.client.rpc(
      functionName,
      params: params,
    );
    if (result is Map<String, dynamic>) {
      return result;
    }
    if (result is Map) {
      return Map<String, dynamic>.from(result);
    }
    throw ExpenseSyncException(
      'Unexpected server response from $functionName.',
    );
  }

  ExpenseSyncException _mapWriteException(Object error, {required String action}) {
    if (error is ExpenseSyncException) return error;
    if (_isNetworkFailure(error)) {
      return const ExpenseSyncException(
        'No internet connection. Please connect to the internet to save this expense.',
        isOffline: true,
      );
    }
    if (error is PostgrestException) {
      if (error.message.contains('EMPTY_SPLITS')) {
        return const ExpenseSyncException(
          'Cannot save an expense without split details.',
        );
      }
      return ExpenseSyncException('Failed to $action expense: ${error.message}');
    }
    return ExpenseSyncException('Failed to $action expense: $error');
  }

  Future<List<Map<String, dynamic>>> _fetchExpensePage(
    String filterColumn,
    String filterValue,
    int start,
    int end,
  ) async {
    if (expensePageFetcherOverride != null) {
      return expensePageFetcherOverride!(filterColumn, filterValue, start, end);
    }
    final res = await supabaseService.client
        .from('expenses')
        .select('*')
        .eq(filterColumn, filterValue)
        .order('created_at', ascending: false)
        .order('id', ascending: true)
        .range(start, end);
    return (res as List)
        .map((r) => Map<String, dynamic>.from(r as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> _fetchSplitPage(
    List<String> expenseIds,
    int start,
    int end,
  ) async {
    if (splitPageFetcherOverride != null) {
      return splitPageFetcherOverride!(expenseIds, start, end);
    }
    final res = await supabaseService.client
        .from('expense_splits')
        .select('*')
        .inFilter('expense_id', expenseIds)
        .order('id', ascending: true)
        .range(start, end);
    return (res as List)
        .map((r) => Map<String, dynamic>.from(r as Map))
        .toList();
  }

  Future<List<Expense>> _fetchExpensesWithSplits({
    required String filterColumn,
    required String filterValue,
  }) async {
    final List<Map<String, dynamic>> rows = [];
    final Set<String> seenExpenseIds = {};
    int offset = 0;

    while (true) {
      final end = offset + expensePageSize - 1;
      final page = await _fetchExpensePage(
        filterColumn,
        filterValue,
        offset,
        end,
      );
      for (final raw in page) {
        final id = raw['id'] as String?;
        if (id != null && seenExpenseIds.add(id)) {
          rows.add(raw);
        }
      }
      if (page.length < expensePageSize) break;
      offset += expensePageSize;
    }

    if (rows.isEmpty) {
      return [];
    }

    final expenseIds = rows
        .map((r) => r['id'] as String?)
        .whereType<String>()
        .toList();

    final Map<String, List<Map<String, dynamic>>> splitsJsonByExpense = {};
    final Set<String> seenSplitKeys = {};

    for (int i = 0; i < expenseIds.length; i += splitExpenseIdChunkSize) {
      final endIdx = (i + splitExpenseIdChunkSize) > expenseIds.length
          ? expenseIds.length
          : i + splitExpenseIdChunkSize;
      final idChunk = expenseIds.sublist(i, endIdx);

      int splitOffset = 0;
      while (true) {
        final splitEnd = splitOffset + splitPageSize - 1;
        final splitPage = await _fetchSplitPage(idChunk, splitOffset, splitEnd);

        for (final raw in splitPage) {
          final expId = raw['expense_id'] as String? ?? '';
          final userId = raw['user_id'] as String? ?? '';
          final dedupeKey = (raw['id'] as String?) ?? '$expId:$userId';
          if (!seenSplitKeys.add(dedupeKey)) continue;

          splitsJsonByExpense.putIfAbsent(expId, () => []).add({
            'user_id': userId,
            'amount': (raw['amount'] as num?)?.toDouble() ?? 0.0,
            if (raw['percentage'] != null)
              'percentage': (raw['percentage'] as num).toDouble(),
          });
        }

        if (splitPage.length < splitPageSize) break;
        splitOffset += splitPageSize;
      }
    }

    final batchPayload = {
      'rows': rows,
      'splitsByExpense': splitsJsonByExpense,
    };
    if (rows.length >= 40) {
      return compute(_parseExpenseBatchInIsolate, batchPayload);
    }
    return _parseExpenseBatchInIsolate(batchPayload);
  }

  /// Fetches all expenses and their associated splits for a specific cohort
  Future<List<Expense>> fetchExpensesForCohort(String cohortId) async {
    if (!_isCloudTarget(cohortId)) {
      return cacheService
          .getCachedExpenses(cohortId)
          .where((e) => !e.isDeleted)
          .toList();
    }

    try {
      final expenses = await _fetchExpensesWithSplits(
        filterColumn: 'cohort_id',
        filterValue: cohortId,
      );

      await cacheService.saveExpenses(cohortId, expenses);
      onSyncStatus?.call(isOffline: false);
      return expenses.where((e) => !e.isDeleted).toList();
    } catch (e, st) {
      debugPrint('[ExpenseRepository] fetchExpensesForCohort error: $e\n$st');
      onSyncStatus?.call(
        isOffline: true,
        message: _isNetworkFailure(e)
            ? 'No internet connection — showing cached expenses.'
            : 'Unable to reach server — showing cached expenses.',
      );
      return cacheService
          .getCachedExpenses(cohortId)
          .where((e) => !e.isDeleted)
          .toList();
    }
  }

  /// Fetches all expenses and their associated splits for a specific friendship (1-on-1)
  Future<List<Expense>> fetchExpensesForFriend(String friendshipId) async {
    if (!_isCloudTarget(friendshipId)) {
      return cacheService
          .getCachedFriendExpenses(friendshipId)
          .where((e) => !e.isDeleted)
          .toList();
    }

    try {
      final expenses = await _fetchExpensesWithSplits(
        filterColumn: 'friendship_id',
        filterValue: friendshipId,
      );

      await cacheService.saveFriendExpenses(friendshipId, expenses);
      onSyncStatus?.call(isOffline: false);
      return expenses.where((e) => !e.isDeleted).toList();
    } catch (e, st) {
      debugPrint('[ExpenseRepository] fetchExpensesForFriend error: $e\n$st');
      onSyncStatus?.call(
        isOffline: true,
        message: _isNetworkFailure(e)
            ? 'No internet connection — showing cached expenses.'
            : 'Unable to reach server — showing cached expenses.',
      );
      return cacheService
          .getCachedFriendExpenses(friendshipId)
          .where((e) => !e.isDeleted)
          .toList();
    }
  }

  /// Creates a new expense and its split allocations
  Future<Expense> createExpense(Expense expense) async {
    String paidByUserId = expense.paidByUserId;
    if (!isUuid(paidByUserId)) {
      final profile = await profileRepository.getCurrentProfile();
      paidByUserId = profile.id;
    }

    final effectiveExpense = expense.copyWith(paidByUserId: paidByUserId);
    final is1on1 = effectiveExpense.is1on1;
    final destId = effectiveExpense.destinationId;

    final currentExpenses = is1on1
        ? cacheService.getCachedFriendExpenses(destId)
        : cacheService.getCachedExpenses(destId);

    if (!_isCloudTarget(destId)) {
      if (is1on1) {
        await cacheService.saveFriendExpenses(
          destId,
          [effectiveExpense, ...currentExpenses],
        );
      } else {
        await cacheService.saveExpenses(
          destId,
          [effectiveExpense, ...currentExpenses],
        );
      }
      return effectiveExpense;
    }

    if (effectiveExpense.totalAmount > 0 && effectiveExpense.splits.isEmpty) {
      throw const ExpenseSyncException(
        'Cannot save an expense without split details.',
      );
    }

    try {
      final resolved = memberResolverOverride != null
          ? await memberResolverOverride!(effectiveExpense, is1on1)
          : await _resolveValidMemberIdsForExpense(
              expense: effectiveExpense,
              is1on1: is1on1,
            );

      final effectiveWithCreator =
          (effectiveExpense.createdByUserId != null &&
                  effectiveExpense.createdByUserId!.isNotEmpty)
              ? effectiveExpense
              : effectiveExpense.copyWith(
                  createdByUserId: resolved.currentUserId,
                );

      final built = buildBatchExpensePayload(
        exp: effectiveWithCreator,
        cohortId: is1on1 ? '' : effectiveWithCreator.cohortId,
        friendshipId: is1on1 ? effectiveWithCreator.friendshipId : null,
        proxyUserId: resolved.currentUserId,
        validMemberUserIds: resolved.validMemberUserIds,
        preserveSplitType: true,
      );

      final insertPayload = Map<String, dynamic>.from(built.expenseRow);
      if (!isUuid(expense.id)) {
        insertPayload.remove('id');
      }

      Map<String, dynamic> expRow;
      try {
        expRow = await _createExpenseAtomically(insertPayload, built.splitRows);
      } catch (insertErr) {
        if (_shouldRetryWithExactSplitType(insertErr, insertPayload)) {
          final fallbackPayload = _applyExactSplitTypeFallback(insertPayload);
          expRow = await _createExpenseAtomically(
            fallbackPayload,
            built.splitRows,
          );
        } else {
          rethrow;
        }
      }

      final savedExpense = Expense.fromJson({
        ...expRow,
        'splits': expense.splits.map((s) => s.toJson()).toList(),
        'payers': expense.payers.map((p) => p.toJson()).toList(),
      });

      final updatedExpenses = currentExpenses
          .where((e) => e.id != expense.id && e.id != savedExpense.id)
          .toList();

      if (is1on1) {
        await cacheService.saveFriendExpenses(
          destId,
          [savedExpense, ...updatedExpenses],
        );
      } else {
        await cacheService.saveExpenses(
          destId,
          [savedExpense, ...updatedExpenses],
        );
      }

      onSyncStatus?.call(isOffline: false);
      return savedExpense;
    } catch (e, st) {
      debugPrint('[ExpenseRepository] createExpense error: $e\n$st');
      final mapped = _mapWriteException(e, action: 'save');
      if (mapped.isOffline) {
        onSyncStatus?.call(isOffline: true, message: mapped.message);
      }
      throw mapped;
    }
  }

  Future<Map<String, dynamic>> _createExpenseAtomically(
    Map<String, dynamic> insertPayload,
    List<Map<String, dynamic>> splitRows,
  ) async {
    try {
      return await _callRpc(
        'create_expense_with_splits',
        {
          'p_expense': insertPayload,
          'p_splits': splitRows,
        },
      );
    } catch (rpcErr) {
      if (!_isMissingRpcError(rpcErr) || rpcExecutorOverride != null) {
        rethrow;
      }

      debugPrint(
        '[ExpenseRepository] create_expense_with_splits RPC missing; using guarded fallback.',
      );
      final expRow = await supabaseService.client
          .from('expenses')
          .insert(insertPayload)
          .select()
          .single();

      final savedId = expRow['id'] as String;
      if (splitRows.isNotEmpty) {
        try {
          final splitPayloads = splitRows
              .map((s) => {...s, 'expense_id': savedId})
              .toList();
          await supabaseService.client
              .from('expense_splits')
              .insert(splitPayloads);
        } catch (splitErr) {
          // Best-effort rollback so we never leave an orphan expense without splits
          try {
            await supabaseService.client
                .from('expenses')
                .delete()
                .eq('id', savedId);
          } catch (_) {}
          rethrow;
        }
      }
      return expRow;
    }
  }

  /// Resolves the current user's ID and the set of valid group member UUIDs in [cohortId].
  Future<({String currentUserId, Set<String> validMemberUserIds})>
      _resolveValidMemberIds(String cohortId) async {
    final currentProfile = await profileRepository.getCurrentProfile();
    final currentUserId = currentProfile.id;
    final Set<String> validMemberUserIds = {currentUserId};

    try {
      final membersData = await supabaseService.client
          .from('group_members')
          .select('user_id')
          .eq('cohort_id', cohortId);
      for (final m in (membersData as List)) {
        final uid = (m as Map<String, dynamic>)['user_id'] as String?;
        if (uid != null && isUuid(uid)) {
          validMemberUserIds.add(uid);
        }
      }
    } catch (_) {
      // Fallback: group_members query couldn't be resolved, rely on verified profiles
    }

    return (
      currentUserId: currentUserId,
      validMemberUserIds: validMemberUserIds,
    );
  }

  /// Batch creates expenses (e.g. from CSV import) directly into Supabase and local cache
  Future<List<Expense>> batchCreateExpenses(String cohortId, List<Expense> expenses) async {
    if (expenses.isEmpty) return [];

    // 1. Optimistically update local cache
    final existingExpenses = cacheService.getCachedExpenses(cohortId);
    final combinedExpenses = [...existingExpenses, ...expenses];
    await cacheService.saveExpenses(cohortId, combinedExpenses);

    // 2. If Supabase is unconfigured or not a UUID, return cached
    if (!supabaseService.isConfigured || !isUuid(cohortId) || cohortId.startsWith('local_')) {
      return expenses;
    }

    try {
      final resolved = await _resolveValidMemberIds(cohortId);
      final currentUserId = resolved.currentUserId;
      final validMemberUserIds = resolved.validMemberUserIds;

      final List<Map<String, dynamic>> expensePayloads = [];
      final List<Map<String, dynamic>> splitPayloads = [];

      for (final exp in expenses) {
        final built = buildBatchExpensePayload(
          exp: exp,
          cohortId: cohortId,
          proxyUserId: currentUserId,
          validMemberUserIds: validMemberUserIds,
        );
        expensePayloads.add(built.expenseRow);
        splitPayloads.addAll(built.splitRows);
      }

      // Batch insert into public.expenses in chunks of 50
      const chunkSize = 50;
      for (int i = 0; i < expensePayloads.length; i += chunkSize) {
        final chunk = expensePayloads.sublist(
          i,
          (i + chunkSize) > expensePayloads.length ? expensePayloads.length : i + chunkSize,
        );
        await supabaseService.client.from('expenses').insert(chunk);
      }

      // Batch insert into public.expense_splits in chunks
      for (int i = 0; i < splitPayloads.length; i += chunkSize) {
        final chunk = splitPayloads.sublist(
          i,
          (i + chunkSize) > splitPayloads.length ? splitPayloads.length : i + chunkSize,
        );
        await supabaseService.client.from('expense_splits').insert(chunk);
      }

      // Re-fetch and sync with Supabase
      final savedExpenses = await fetchExpensesForCohort(cohortId);
      return savedExpenses.isNotEmpty ? savedExpenses : expenses;
    } catch (e, st) {
      debugPrint('[ExpenseRepository] batchCreateExpenses error: $e\n$st');
      rethrow;
    }
  }

  /// Updates payer and split participant assignments for modified imported expenses.
  Future<List<Expense>> batchReassignExpenses(
    String cohortId,
    List<Expense> modifiedExpenses,
  ) async {
    if (modifiedExpenses.isEmpty) {
      return cacheService
          .getCachedExpenses(cohortId)
          .where((e) => !e.isDeleted)
          .toList();
    }

    final modifiedById = {for (final e in modifiedExpenses) e.id: e};
    final existingExpenses = cacheService.getCachedExpenses(cohortId);
    final updatedCache =
        existingExpenses.map((e) => modifiedById[e.id] ?? e).toList();
    await cacheService.saveExpenses(cohortId, updatedCache);

    if (!supabaseService.isConfigured ||
        !isUuid(cohortId) ||
        cohortId.startsWith('local_')) {
      return updatedCache.where((e) => !e.isDeleted).toList();
    }

    try {
      final resolved = await _resolveValidMemberIds(cohortId);
      final currentUserId = resolved.currentUserId;
      final validMemberUserIds = resolved.validMemberUserIds;

      final List<({String id, dynamic paidByUserId, dynamic notes})> rowUpdates =
          [];
      final List<String> touchedExpenseIds = [];
      final List<Map<String, dynamic>> splitPayloads = [];
      final nowIso = DateTime.now().toIso8601String();

      for (final exp in modifiedExpenses) {
        if (!isUuid(exp.id)) continue;
        final built = buildBatchExpensePayload(
          exp: exp,
          cohortId: cohortId,
          proxyUserId: currentUserId,
          validMemberUserIds: validMemberUserIds,
        );
        touchedExpenseIds.add(exp.id);
        rowUpdates.add((
          id: exp.id,
          paidByUserId: built.expenseRow['paid_by_user_id'],
          notes: built.expenseRow['notes'],
        ));
        splitPayloads.addAll(built.splitRows);
      }

      // Update expenses rows in small concurrent batches
      const updateConcurrency = 15;
      for (int i = 0; i < rowUpdates.length; i += updateConcurrency) {
        final end = (i + updateConcurrency) > rowUpdates.length
            ? rowUpdates.length
            : i + updateConcurrency;
        final batch = rowUpdates.sublist(i, end);
        await Future.wait(
          batch.map(
            (u) => supabaseService.client
                .from('expenses')
                .update({
                  'paid_by_user_id': u.paidByUserId,
                  'notes': u.notes,
                  'updated_at': nowIso,
                })
                .eq('id', u.id),
          ),
        );
      }

      // Delete old splits for touched expenses, then insert rebuilt split rows in chunks
      const chunkSize = 50;
      for (int i = 0; i < touchedExpenseIds.length; i += chunkSize) {
        final end = (i + chunkSize) > touchedExpenseIds.length
            ? touchedExpenseIds.length
            : i + chunkSize;
        await supabaseService.client
            .from('expense_splits')
            .delete()
            .inFilter('expense_id', touchedExpenseIds.sublist(i, end));
      }

      for (int i = 0; i < splitPayloads.length; i += chunkSize) {
        final end = (i + chunkSize) > splitPayloads.length
            ? splitPayloads.length
            : i + chunkSize;
        await supabaseService.client
            .from('expense_splits')
            .insert(splitPayloads.sublist(i, end));
      }

      final savedExpenses = await fetchExpensesForCohort(cohortId);
      return savedExpenses.isNotEmpty
          ? savedExpenses
          : updatedCache.where((e) => !e.isDeleted).toList();
    } catch (e, st) {
      debugPrint('[ExpenseRepository] batchReassignExpenses error: $e\n$st');
      rethrow;
    }
  }

  /// Permanently removes a batch of imported expenses from local cache and Supabase.
  Future<int> deleteImportedExpenses(
    String cohortId,
    List<String> expenseIds,
  ) async {
    if (expenseIds.isEmpty) return 0;

    final idSet = expenseIds.toSet();
    final currentExpenses = cacheService.getCachedExpenses(cohortId);
    final remaining = currentExpenses.where((e) => !idSet.contains(e.id)).toList();
    final removedCount = currentExpenses.length - remaining.length;
    await cacheService.saveExpenses(cohortId, remaining);

    if (!supabaseService.isConfigured ||
        !isUuid(cohortId) ||
        cohortId.startsWith('local_')) {
      return removedCount;
    }

    try {
      final uuidIds = expenseIds.where(isUuid).toList();
      const chunkSize = 50;
      for (int i = 0; i < uuidIds.length; i += chunkSize) {
        final end = (i + chunkSize) > uuidIds.length ? uuidIds.length : i + chunkSize;
        final chunk = uuidIds.sublist(i, end);
        await supabaseService.client
            .from('expense_splits')
            .delete()
            .inFilter('expense_id', chunk);
        await supabaseService.client
            .from('expenses')
            .delete()
            .inFilter('id', chunk);
      }
      return uuidIds.isNotEmpty ? uuidIds.length : removedCount;
    } catch (e, st) {
      debugPrint('[ExpenseRepository] deleteImportedExpenses error: $e\n$st');
      rethrow;
    }
  }

  Future<({String currentUserId, Set<String> validMemberUserIds})>
      _resolveValidMemberIdsForExpense({
    required Expense expense,
    required bool is1on1,
  }) async {
    if (!is1on1 && expense.cohortId.isNotEmpty) {
      final resolved = await _resolveValidMemberIds(expense.cohortId);
      final valid = {...resolved.validMemberUserIds};
      // Include any valid UUID participant already attached locally in case membership cache lags
      for (final s in expense.splits) {
        if (isUuid(s.userId)) valid.add(s.userId);
      }
      if (isUuid(expense.paidByUserId)) valid.add(expense.paidByUserId);
      return (currentUserId: resolved.currentUserId, validMemberUserIds: valid);
    }

    final currentProfile = await profileRepository.getCurrentProfile();
    final valid = <String>{currentProfile.id};
    if (isUuid(expense.paidByUserId)) valid.add(expense.paidByUserId);
    for (final s in expense.splits) {
      if (isUuid(s.userId)) valid.add(s.userId);
    }
    return (currentUserId: currentProfile.id, validMemberUserIds: valid);
  }

  /// Builds Supabase-safe `expenses` and `expense_splits` payloads,
  /// proxying any shadow/non-UUID participants to [proxyUserId] for FK compliance while
  /// preserving exact payer, shadow split, shares & adjustment metadata in `notes`.
  @visibleForTesting
  static ({
    Map<String, dynamic> expenseRow,
    List<Map<String, dynamic>> splitRows,
  }) buildBatchExpensePayload({
    required Expense exp,
    required String cohortId,
    String? friendshipId,
    required String proxyUserId,
    required Set<String> validMemberUserIds,
    bool preserveSplitType = false,
  }) {
    String paidByUserId = exp.paidByUserId;
    String? notesPayload = CsvMemberRemapper.stripSerializedMetadataTags(exp.notes)
        ?.replaceAll(RegExp(r'\[FS_SPLIT_META:\s*\[.*?\]\]', dotAll: true), '')
        .replaceAll(RegExp(r'\[FS_SPLIT_TYPE:\s*[a-zA-Z_]+\]'), '')
        .trim();
    if (notesPayload != null && notesPayload.isEmpty) notesPayload = null;

    String? appendNoteTag(String? base, String tag) {
      return (base == null || base.isEmpty) ? tag : '$base\n$tag';
    }

    final bool isShadowPrimaryPayer =
        !isUuid(paidByUserId) || !validMemberUserIds.contains(paidByUserId);

    if (isShadowPrimaryPayer) {
      final originalPayerNote =
          exp.paidByName != null && exp.paidByName!.isNotEmpty
              ? '[Original Payer: ${exp.paidByName}]'
              : (paidByUserId.isNotEmpty
                  ? '[Original Payer: $paidByUserId]'
                  : null);
      if (originalPayerNote != null) {
        notesPayload = appendNoteTag(notesPayload, originalPayerNote);
      }
      paidByUserId = proxyUserId;
    }

    final bool hasAnyShadowPayer = exp.payers.any(
      (p) => !isUuid(p.userId) || !validMemberUserIds.contains(p.userId),
    );
    if (exp.payers.length > 1 ||
        ((isShadowPrimaryPayer || hasAnyShadowPayer) && exp.payers.isNotEmpty)) {
      final payersJson =
          jsonEncode(exp.payers.map((p) => p.toJson()).toList());
      notesPayload = appendNoteTag(notesPayload, '[FS_PAYERS: $payersJson]');
    } else if (isShadowPrimaryPayer && exp.totalAmount > 0) {
      final payersJson = jsonEncode([
        ExpensePayer(userId: exp.paidByUserId, amount: exp.totalAmount).toJson()
      ]);
      notesPayload = appendNoteTag(notesPayload, '[FS_PAYERS: $payersJson]');
    }

    final expId = isUuid(exp.id) ? exp.id : const Uuid().v4();
    final cleanCategory = exp.category.trim().toLowerCase();

    final List<Map<String, dynamic>> splitRows = [];
    final List<Map<String, dynamic>> shadowSplits = [];
    final List<Map<String, dynamic>> splitMeta = [];

    for (final split in exp.splits) {
      if (split.shares != null || split.adjustment != null) {
        splitMeta.add({
          'user_id': split.userId,
          if (split.shares != null) 'shares': split.shares,
          if (split.adjustment != null) 'adjustment': split.adjustment,
        });
      }
      if (isUuid(split.userId) && validMemberUserIds.contains(split.userId)) {
        splitRows.add({
          'expense_id': expId,
          'user_id': split.userId,
          'amount': split.amount,
          if (split.percentage != null) 'percentage': split.percentage,
        });
      } else {
        shadowSplits.add(split.toJson());
      }
    }

    if (shadowSplits.isNotEmpty) {
      final shadowJson = jsonEncode(shadowSplits);
      notesPayload =
          appendNoteTag(notesPayload, '[FS_SHADOW_SPLITS: $shadowJson]');
    }

    if (splitMeta.isNotEmpty) {
      final metaJson = jsonEncode(splitMeta);
      notesPayload =
          appendNoteTag(notesPayload, '[FS_SPLIT_META: $metaJson]');
    }

    if ((exp.createdByUserId != null && exp.createdByUserId!.isNotEmpty) ||
        (exp.createdByName != null && exp.createdByName!.isNotEmpty)) {
      final creatorPayload = jsonEncode({
        if (exp.createdByUserId != null && exp.createdByUserId!.isNotEmpty)
          'id': exp.createdByUserId,
        if (exp.createdByName != null && exp.createdByName!.isNotEmpty)
          'name': exp.createdByName,
      });
      notesPayload =
          appendNoteTag(notesPayload, '[FS_CREATED_BY: $creatorPayload]');
    }

    final is1on1 = friendshipId != null && friendshipId.isNotEmpty;
    final expenseRow = <String, dynamic>{
      'id': expId,
      if (!is1on1 && cohortId.isNotEmpty) 'cohort_id': cohortId,
      if (is1on1) 'friendship_id': friendshipId,
      'title': exp.title,
      'category': cleanCategory,
      'custom_icon': exp.customIcon,
      'total_amount': exp.totalAmount,
      'currency': exp.currency,
      'paid_by_user_id': paidByUserId,
      'split_type': preserveSplitType ? exp.splitType.toDbString() : 'exact',
      'receipt_url': exp.receiptUrl,
      'notes': notesPayload,
      'created_at': exp.createdAt.toIso8601String(),
    };

    return (expenseRow: expenseRow, splitRows: splitRows);
  }

  /// Updates an existing expense and refreshes its splits
  Future<Expense> updateExpense(Expense expense) async {
    final is1on1 = expense.is1on1;
    final destId = expense.destinationId;

    final currentExpenses = is1on1
        ? cacheService.getCachedFriendExpenses(destId)
        : cacheService.getCachedExpenses(destId);
    final updatedList = currentExpenses.map((e) {
      return e.id == expense.id ? expense : e;
    }).toList();

    if (!_isCloudTarget(destId, expenseId: expense.id, requireExpenseUuid: true)) {
      if (is1on1) {
        await cacheService.saveFriendExpenses(destId, updatedList);
      } else {
        await cacheService.saveExpenses(destId, updatedList);
      }
      return expense;
    }

    if (expense.totalAmount > 0 && expense.splits.isEmpty) {
      throw const ExpenseSyncException(
        'Cannot save an expense without split details.',
      );
    }

    try {
      final resolved = memberResolverOverride != null
          ? await memberResolverOverride!(expense, is1on1)
          : await _resolveValidMemberIdsForExpense(
              expense: expense,
              is1on1: is1on1,
            );

      final built = buildBatchExpensePayload(
        exp: expense,
        cohortId: is1on1 ? '' : expense.cohortId,
        friendshipId: is1on1 ? expense.friendshipId : null,
        proxyUserId: resolved.currentUserId,
        validMemberUserIds: resolved.validMemberUserIds,
        preserveSplitType: true,
      );

      final updatePayload = <String, dynamic>{
        'title': built.expenseRow['title'],
        'category': built.expenseRow['category'],
        'custom_icon': built.expenseRow['custom_icon'],
        'total_amount': built.expenseRow['total_amount'],
        'paid_by_user_id': built.expenseRow['paid_by_user_id'],
        'split_type': built.expenseRow['split_type'],
        'receipt_url': built.expenseRow['receipt_url'],
        'notes': built.expenseRow['notes'],
        'created_at': built.expenseRow['created_at'],
        'updated_at': DateTime.now().toIso8601String(),
      };

      Map<String, dynamic> expRow;
      try {
        expRow = await _updateExpenseAtomically(
          expense.id,
          updatePayload,
          built.splitRows,
        );
      } catch (updateErr) {
        if (_shouldRetryWithExactSplitType(updateErr, updatePayload)) {
          final fallbackPayload = _applyExactSplitTypeFallback(updatePayload);
          expRow = await _updateExpenseAtomically(
            expense.id,
            fallbackPayload,
            built.splitRows,
          );
        } else {
          rethrow;
        }
      }

      final saved = Expense.fromJson({
        ...expRow,
        'splits': expense.splits.map((s) => s.toJson()).toList(),
        'payers': expense.payers.map((p) => p.toJson()).toList(),
      });

      final syncedList =
          updatedList.map((e) => e.id == saved.id ? saved : e).toList();
      if (is1on1) {
        await cacheService.saveFriendExpenses(destId, syncedList);
      } else {
        await cacheService.saveExpenses(destId, syncedList);
      }

      onSyncStatus?.call(isOffline: false);
      return saved;
    } catch (e, st) {
      debugPrint('[ExpenseRepository] updateExpense error: $e\n$st');
      final mapped = _mapWriteException(e, action: 'update');
      if (mapped.isOffline) {
        onSyncStatus?.call(isOffline: true, message: mapped.message);
      }
      throw mapped;
    }
  }

  Future<Map<String, dynamic>> _updateExpenseAtomically(
    String expenseId,
    Map<String, dynamic> updatePayload,
    List<Map<String, dynamic>> splitRows,
  ) async {
    try {
      return await _callRpc(
        'update_expense_with_splits',
        {
          'p_expense_id': expenseId,
          'p_expense': updatePayload,
          'p_splits': splitRows,
        },
      );
    } catch (rpcErr) {
      if (!_isMissingRpcError(rpcErr) || rpcExecutorOverride != null) {
        rethrow;
      }

      debugPrint(
        '[ExpenseRepository] update_expense_with_splits RPC missing; using sequential fallback.',
      );
      final expRow = await supabaseService.client
          .from('expenses')
          .update(updatePayload)
          .eq('id', expenseId)
          .select()
          .single();

      await supabaseService.client
          .from('expense_splits')
          .delete()
          .eq('expense_id', expenseId);

      if (splitRows.isNotEmpty) {
        await supabaseService.client
            .from('expense_splits')
            .insert(splitRows);
      }
      return expRow;
    }
  }

  /// Soft deletes an expense (moves to trash for 24-hour recovery)
  Future<void> deleteExpense(String expenseId, String cohortId) async {
    final now = DateTime.now();
    final currentExpenses = cacheService.getCachedExpenses(cohortId);
    Expense? targetExpense;
    final updated = currentExpenses.map((e) {
      if (e.id == expenseId) {
        targetExpense = e.copyWith(isDeleted: true, deletedAt: now);
        return targetExpense!;
      }
      return e;
    }).toList();

    if (!_isCloudTarget(cohortId, expenseId: expenseId, requireExpenseUuid: true)) {
      await cacheService.saveExpenses(cohortId, updated);
      return;
    }

    try {
      String? updatedNotes = targetExpense?.notes;
      final delTag = '[FS_DELETED: ${jsonEncode({'deleted_at': now.toIso8601String()})}]';
      updatedNotes = (updatedNotes == null || updatedNotes.isEmpty)
          ? delTag
          : '$updatedNotes\n$delTag';

      await supabaseService.client
          .from('expenses')
          .update({
            'notes': updatedNotes,
            'updated_at': now.toIso8601String(),
          })
          .eq('id', expenseId);

      await cacheService.saveExpenses(cohortId, updated);
      onSyncStatus?.call(isOffline: false);
    } catch (e, st) {
      debugPrint('[ExpenseRepository] deleteExpense error: $e\n$st');
      final mapped = _mapWriteException(e, action: 'delete');
      if (mapped.isOffline) {
        onSyncStatus?.call(isOffline: true, message: mapped.message);
      }
      throw mapped;
    }
  }

  /// Soft deletes a 1-on-1 friend expense
  Future<void> deleteFriendExpense(String expenseId, String friendshipId) async {
    final now = DateTime.now();
    final currentExpenses = cacheService.getCachedFriendExpenses(friendshipId);
    Expense? targetExpense;
    final updated = currentExpenses.map((e) {
      if (e.id == expenseId) {
        targetExpense = e.copyWith(isDeleted: true, deletedAt: now);
        return targetExpense!;
      }
      return e;
    }).toList();

    if (!_isCloudTarget(friendshipId, expenseId: expenseId, requireExpenseUuid: true)) {
      await cacheService.saveFriendExpenses(friendshipId, updated);
      return;
    }

    try {
      String? updatedNotes = targetExpense?.notes;
      final delTag = '[FS_DELETED: ${jsonEncode({'deleted_at': now.toIso8601String()})}]';
      updatedNotes = (updatedNotes == null || updatedNotes.isEmpty)
          ? delTag
          : '$updatedNotes\n$delTag';

      await supabaseService.client
          .from('expenses')
          .update({
            'notes': updatedNotes,
            'updated_at': now.toIso8601String(),
          })
          .eq('id', expenseId);

      await cacheService.saveFriendExpenses(friendshipId, updated);
      onSyncStatus?.call(isOffline: false);
    } catch (e, st) {
      debugPrint('[ExpenseRepository] deleteFriendExpense error: $e\n$st');
      final mapped = _mapWriteException(e, action: 'delete');
      if (mapped.isOffline) {
        onSyncStatus?.call(isOffline: true, message: mapped.message);
      }
      throw mapped;
    }
  }

  /// Restores a soft-deleted expense back to the active ledger
  Future<Expense?> restoreExpense(String expenseId, String cohortId) async {
    final currentExpenses = cacheService.getCachedExpenses(cohortId);
    Expense? restored;
    final updated = currentExpenses.map((e) {
      if (e.id == expenseId) {
        restored = e.copyWith(isDeleted: false, clearDeletedAt: true);
        return restored!;
      }
      return e;
    }).toList();

    if (restored == null) return null;

    if (!_isCloudTarget(cohortId, expenseId: expenseId, requireExpenseUuid: true)) {
      await cacheService.saveExpenses(cohortId, updated);
      return restored;
    }

    try {
      String? cleanNotes = restored?.notes;
      if (cleanNotes != null && cleanNotes.contains('[FS_DELETED:')) {
        cleanNotes = cleanNotes.replaceAll(RegExp(r'\[FS_DELETED:\s*.*?\]', dotAll: true), '').trim();
        if (cleanNotes.isEmpty) cleanNotes = null;
      }

      await supabaseService.client
          .from('expenses')
          .update({
            'notes': cleanNotes,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('id', expenseId);

      await cacheService.saveExpenses(cohortId, updated);
      onSyncStatus?.call(isOffline: false);
      return restored;
    } catch (e, st) {
      debugPrint('[ExpenseRepository] restoreExpense error: $e\n$st');
      final mapped = _mapWriteException(e, action: 'restore');
      if (mapped.isOffline) {
        onSyncStatus?.call(isOffline: true, message: mapped.message);
      }
      throw mapped;
    }
  }

  /// Permanently purges an expense from Supabase and local cache
  Future<void> purgeExpensePermanently(String expenseId, String cohortId) async {
    final currentExpenses = cacheService.getCachedExpenses(cohortId);
    final updated = currentExpenses.where((e) => e.id != expenseId).toList();

    if (!_isCloudTarget(cohortId, expenseId: expenseId, requireExpenseUuid: true)) {
      await cacheService.saveExpenses(cohortId, updated);
      return;
    }

    try {
      await supabaseService.client
          .from('expense_splits')
          .delete()
          .eq('expense_id', expenseId);
      await supabaseService.client
          .from('expenses')
          .delete()
          .eq('id', expenseId);

      await cacheService.saveExpenses(cohortId, updated);
      onSyncStatus?.call(isOffline: false);
    } catch (e, st) {
      debugPrint('[ExpenseRepository] purgeExpensePermanently error: $e\n$st');
      final mapped = _mapWriteException(e, action: 'delete');
      if (mapped.isOffline) {
        onSyncStatus?.call(isOffline: true, message: mapped.message);
      }
      throw mapped;
    }
  }

  /// Automatically purges expenses that have been in trash for > 24 hours
  Future<List<String>> purgeExpiredDeletedExpenses(String cohortId) async {
    final currentExpenses = cacheService.getCachedExpenses(cohortId);
    final now = DateTime.now();
    const twentyFourHours = Duration(hours: 24);
    final expiredIds = <String>[];

    for (final e in currentExpenses) {
      if (e.isDeleted && e.deletedAt != null) {
        if (now.difference(e.deletedAt!) >= twentyFourHours) {
          try {
            await purgeExpensePermanently(e.id, cohortId);
            expiredIds.add(e.id);
          } catch (_) {}
        }
      }
    }

    return expiredIds;
  }

  // --- Comments ---

  Future<List<TransactionComment>> fetchCommentsForExpense(String expenseId) async {
    if (!_isCloudConfigured || !isUuid(expenseId)) {
      return cacheService.getCachedComments(expenseId);
    }

    try {
      final rows = await supabaseService.client
          .from('comments')
          .select('*, profiles:user_id(*)')
          .eq('expense_id', expenseId)
          .order('created_at', ascending: true);

      final comments = (rows as List)
          .map((r) => TransactionComment.fromJson(r as Map<String, dynamic>))
          .toList();

      await cacheService.saveComments(expenseId, comments);
      onSyncStatus?.call(isOffline: false);
      return comments;
    } catch (e, st) {
      debugPrint('[ExpenseRepository] fetchCommentsForExpense error: $e\n$st');
      onSyncStatus?.call(
        isOffline: true,
        message: _isNetworkFailure(e)
            ? 'No internet connection — showing cached comments.'
            : 'Unable to reach server — showing cached comments.',
      );
      return cacheService.getCachedComments(expenseId);
    }
  }

  Future<TransactionComment> addComment(TransactionComment comment) async {
    String userId = comment.userId;
    UserProfile? profile = comment.profile;

    if (!isUuid(userId)) {
      profile = await profileRepository.getCurrentProfile();
      userId = profile.id;
    }

    final effectiveComment = comment.copyWith(userId: userId, profile: profile);
    final isCloudComment = _isCloudConfigured &&
        ((comment.expenseId != null && isUuid(comment.expenseId!)) ||
            (comment.expenseId == null &&
                comment.cohortId != null &&
                isUuid(comment.cohortId!)));

    if (!isCloudComment) {
      if (comment.expenseId != null) {
        final cached = cacheService.getCachedComments(comment.expenseId!);
        await cacheService.saveComments(
          comment.expenseId!,
          [...cached.where((c) => c.id != effectiveComment.id), effectiveComment],
        );
      }
      return effectiveComment;
    }

    try {
      final insertData = <String, dynamic>{
        if (isUuid(comment.id)) 'id': comment.id,
        if (comment.expenseId != null) 'expense_id': comment.expenseId,
        if (comment.cohortId != null) 'cohort_id': comment.cohortId,
        'user_id': userId,
        'content': comment.content,
      };

      final row = await supabaseService.client
          .from('comments')
          .insert(insertData)
          .select('*, profiles:user_id(*)')
          .single();

      final saved = TransactionComment.fromJson(row);

      if (comment.expenseId != null) {
        final cached = cacheService.getCachedComments(comment.expenseId!);
        final updated = cached
            .where((c) => c.id != comment.id && c.id != saved.id)
            .toList();
        await cacheService.saveComments(comment.expenseId!, [...updated, saved]);
      }

      onSyncStatus?.call(isOffline: false);
      return saved;
    } catch (e, st) {
      debugPrint('[ExpenseRepository] addComment error: $e\n$st');
      final mapped = _mapWriteException(e, action: 'post comment on');
      if (mapped.isOffline) {
        onSyncStatus?.call(isOffline: true, message: mapped.message);
      }
      throw mapped;
    }
  }

  // --- Shortcuts ---

  Future<List<ExpenseShortcut>> fetchShortcuts(String cohortId) async {
    if (!_isCloudTarget(cohortId)) {
      return cacheService.getCachedShortcuts(cohortId);
    }

    try {
      final rows = await supabaseService.client
          .from('expense_shortcuts')
          .select('*')
          .eq('cohort_id', cohortId)
          .order('created_at', ascending: true);

      final shortcuts = (rows as List)
          .map((r) => ExpenseShortcut.fromJson(r as Map<String, dynamic>))
          .toList();

      await cacheService.saveShortcuts(cohortId, shortcuts);
      return shortcuts;
    } catch (_) {
      return cacheService.getCachedShortcuts(cohortId);
    }
  }

  Future<ExpenseShortcut> createShortcut(ExpenseShortcut shortcut) async {
    final currentShortcuts = cacheService.getCachedShortcuts(shortcut.cohortId);

    if (!_isCloudTarget(shortcut.cohortId)) {
      await cacheService.saveShortcuts(
        shortcut.cohortId,
        [...currentShortcuts.where((s) => s.id != shortcut.id), shortcut],
      );
      return shortcut;
    }

    try {
      final payload = Map<String, dynamic>.from(shortcut.toJson());
      if (!isUuid(shortcut.id)) {
        payload.remove('id');
      }
      if (!isUuid(shortcut.paidByUserId)) {
        payload['paid_by_user_id'] = null;
      }

      final row = await supabaseService.client
          .from('expense_shortcuts')
          .insert(payload)
          .select()
          .single();

      final saved = ExpenseShortcut.fromJson(row);
      final updated = currentShortcuts
          .where((s) => s.id != shortcut.id && s.id != saved.id)
          .toList();
      await cacheService.saveShortcuts(shortcut.cohortId, [...updated, saved]);
      onSyncStatus?.call(isOffline: false);
      return saved;
    } catch (e, st) {
      debugPrint('[ExpenseRepository] createShortcut error: $e\n$st');
      throw _mapWriteException(e, action: 'save shortcut');
    }
  }

  Future<ExpenseShortcut> updateShortcut(ExpenseShortcut shortcut) async {
    final currentShortcuts = cacheService.getCachedShortcuts(shortcut.cohortId);
    final updatedCache = currentShortcuts
        .map((s) => s.id == shortcut.id ? shortcut : s)
        .toList();

    if (!_isCloudTarget(
      shortcut.cohortId,
      expenseId: shortcut.id,
      requireExpenseUuid: true,
    )) {
      await cacheService.saveShortcuts(shortcut.cohortId, updatedCache);
      return shortcut;
    }

    try {
      final payload = Map<String, dynamic>.from(shortcut.toJson());
      payload.remove('id');
      payload.remove('cohort_id');
      payload.remove('created_at');
      if (!isUuid(shortcut.paidByUserId)) {
        payload['paid_by_user_id'] = null;
      }

      final row = await supabaseService.client
          .from('expense_shortcuts')
          .update(payload)
          .eq('id', shortcut.id)
          .select()
          .single();

      final saved = ExpenseShortcut.fromJson(row);
      final synced =
          updatedCache.map((s) => s.id == saved.id ? saved : s).toList();
      await cacheService.saveShortcuts(shortcut.cohortId, synced);
      onSyncStatus?.call(isOffline: false);
      return saved;
    } catch (e, st) {
      debugPrint('[ExpenseRepository] updateShortcut error: $e\n$st');
      throw _mapWriteException(e, action: 'update shortcut');
    }
  }

  Future<void> deleteShortcut(String shortcutId, String cohortId) async {
    final currentShortcuts = cacheService.getCachedShortcuts(cohortId);
    final updated = currentShortcuts.where((s) => s.id != shortcutId).toList();

    if (!_isCloudTarget(
      cohortId,
      expenseId: shortcutId,
      requireExpenseUuid: true,
    )) {
      await cacheService.saveShortcuts(cohortId, updated);
      return;
    }

    try {
      await supabaseService.client
          .from('expense_shortcuts')
          .delete()
          .eq('id', shortcutId);
      await cacheService.saveShortcuts(cohortId, updated);
      onSyncStatus?.call(isOffline: false);
    } catch (e, st) {
      debugPrint('[ExpenseRepository] deleteShortcut error: $e\n$st');
      throw _mapWriteException(e, action: 'delete shortcut');
    }
  }
}
