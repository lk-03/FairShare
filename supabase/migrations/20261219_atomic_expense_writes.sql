-- ============================================================================
-- FAIRSHARE: ATOMIC EXPENSE + SPLITS RPCs (PHASE 17 MILESTONE 1)
-- ============================================================================
-- Ensures creating or updating an expense and its expense_splits rows occurs
-- inside a single PostgreSQL transaction. Prevents orphaned expenses with zero
-- splits when partial network or validation failures happen.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.create_expense_with_splits(
    p_expense JSONB,
    p_splits JSONB DEFAULT '[]'::JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
    v_expense public.expenses%ROWTYPE;
    v_total_amount NUMERIC(12, 2);
    v_notes TEXT;
    v_splits_arr JSONB := COALESCE(p_splits, '[]'::JSONB);
    v_splits_count INT;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'UNAUTHENTICATED: Must be signed in to create expenses.';
    END IF;

    IF jsonb_typeof(v_splits_arr) != 'array' THEN
        RAISE EXCEPTION 'INVALID_SPLITS: Splits payload must be a JSON array.';
    END IF;

    v_total_amount := COALESCE((p_expense->>'total_amount')::NUMERIC(12, 2), 0);
    v_notes := NULLIF(p_expense->>'notes', '');
    v_splits_count := jsonb_array_length(v_splits_arr);

    IF v_total_amount > 0
       AND v_splits_count = 0
       AND COALESCE(v_notes, '') NOT LIKE '%[FS_SHADOW_SPLITS:%' THEN
        RAISE EXCEPTION 'EMPTY_SPLITS: Expense with positive amount must include at least one split.';
    END IF;

    INSERT INTO public.expenses (
        id,
        cohort_id,
        friendship_id,
        title,
        category,
        custom_icon,
        total_amount,
        currency,
        paid_by_user_id,
        split_type,
        receipt_url,
        notes,
        created_at,
        updated_at
    )
    VALUES (
        COALESCE(NULLIF(p_expense->>'id', '')::UUID, gen_random_uuid()),
        NULLIF(p_expense->>'cohort_id', '')::UUID,
        NULLIF(p_expense->>'friendship_id', '')::UUID,
        COALESCE(p_expense->>'title', ''),
        COALESCE(NULLIF(p_expense->>'category', ''), 'general'),
        NULLIF(p_expense->>'custom_icon', ''),
        v_total_amount,
        COALESCE(NULLIF(p_expense->>'currency', ''), 'INR'),
        (p_expense->>'paid_by_user_id')::UUID,
        COALESCE(NULLIF(p_expense->>'split_type', ''), 'equal'),
        NULLIF(p_expense->>'receipt_url', ''),
        v_notes,
        COALESCE(NULLIF(p_expense->>'created_at', '')::TIMESTAMPTZ, NOW()),
        COALESCE(NULLIF(p_expense->>'updated_at', '')::TIMESTAMPTZ, NOW())
    )
    RETURNING * INTO v_expense;

    IF v_splits_count > 0 THEN
        INSERT INTO public.expense_splits (
            expense_id,
            user_id,
            amount,
            percentage
        )
        SELECT
            v_expense.id,
            (s->>'user_id')::UUID,
            (s->>'amount')::NUMERIC(12, 2),
            NULLIF(s->>'percentage', '')::NUMERIC(6, 2)
        FROM jsonb_array_elements(v_splits_arr) AS s;
    END IF;

    RETURN to_jsonb(v_expense);
END;
$$;

CREATE OR REPLACE FUNCTION public.update_expense_with_splits(
    p_expense_id UUID,
    p_expense JSONB,
    p_splits JSONB DEFAULT '[]'::JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
    v_expense public.expenses%ROWTYPE;
    v_total_amount NUMERIC(12, 2);
    v_notes TEXT;
    v_splits_arr JSONB := COALESCE(p_splits, '[]'::JSONB);
    v_splits_count INT;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'UNAUTHENTICATED: Must be signed in to update expenses.';
    END IF;

    IF jsonb_typeof(v_splits_arr) != 'array' THEN
        RAISE EXCEPTION 'INVALID_SPLITS: Splits payload must be a JSON array.';
    END IF;

    v_total_amount := COALESCE((p_expense->>'total_amount')::NUMERIC(12, 2), 0);
    v_notes := NULLIF(p_expense->>'notes', '');
    v_splits_count := jsonb_array_length(v_splits_arr);

    IF v_total_amount > 0
       AND v_splits_count = 0
       AND COALESCE(v_notes, '') NOT LIKE '%[FS_SHADOW_SPLITS:%' THEN
        RAISE EXCEPTION 'EMPTY_SPLITS: Expense with positive amount must include at least one split.';
    END IF;

    UPDATE public.expenses
    SET
        title = COALESCE(p_expense->>'title', title),
        category = COALESCE(NULLIF(p_expense->>'category', ''), category),
        custom_icon = NULLIF(p_expense->>'custom_icon', ''),
        total_amount = v_total_amount,
        paid_by_user_id = COALESCE(NULLIF(p_expense->>'paid_by_user_id', '')::UUID, paid_by_user_id),
        split_type = COALESCE(NULLIF(p_expense->>'split_type', ''), split_type),
        receipt_url = NULLIF(p_expense->>'receipt_url', ''),
        notes = v_notes,
        created_at = COALESCE(NULLIF(p_expense->>'created_at', '')::TIMESTAMPTZ, created_at),
        updated_at = COALESCE(NULLIF(p_expense->>'updated_at', '')::TIMESTAMPTZ, NOW())
    WHERE id = p_expense_id
    RETURNING * INTO v_expense;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'EXPENSE_NOT_FOUND_OR_FORBIDDEN: Expense % not found or access denied.', p_expense_id;
    END IF;

    DELETE FROM public.expense_splits
    WHERE expense_id = p_expense_id;

    IF v_splits_count > 0 THEN
        INSERT INTO public.expense_splits (
            expense_id,
            user_id,
            amount,
            percentage
        )
        SELECT
            p_expense_id,
            (s->>'user_id')::UUID,
            (s->>'amount')::NUMERIC(12, 2),
            NULLIF(s->>'percentage', '')::NUMERIC(6, 2)
        FROM jsonb_array_elements(v_splits_arr) AS s;
    END IF;

    RETURN to_jsonb(v_expense);
END;
$$;

REVOKE ALL ON FUNCTION public.create_expense_with_splits(JSONB, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_expense_with_splits(JSONB, JSONB) TO authenticated;

REVOKE ALL ON FUNCTION public.update_expense_with_splits(UUID, JSONB, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.update_expense_with_splits(UUID, JSONB, JSONB) TO authenticated;
