-- ============================================================================
-- FAIRSHARE: ENABLE SUPABASE REALTIME FOR LEDGERS, GROUPS & FRIENDSHIPS
-- ============================================================================
-- Idempotently adds core collaborative tables to the supabase_realtime
-- publication so clients receive live updates under existing RLS policies.
-- ============================================================================

DO $$
DECLARE
    v_table TEXT;
    v_tables TEXT[] := ARRAY[
        'expenses',
        'expense_splits',
        'cohorts',
        'group_members',
        'friendships'
    ];
BEGIN
    FOREACH v_table IN ARRAY v_tables LOOP
        IF NOT EXISTS (
            SELECT 1
            FROM pg_publication_tables
            WHERE pubname = 'supabase_realtime'
              AND schemaname = 'public'
              AND tablename = v_table
        ) THEN
            EXECUTE format(
                'ALTER PUBLICATION supabase_realtime ADD TABLE public.%I',
                v_table
            );
        END IF;
    END LOOP;
END $$;

-- Ensure filtered DELETE/UPDATE events carry non-PK columns (cohort_id / user_id)
ALTER TABLE public.group_members REPLICA IDENTITY FULL;
ALTER TABLE public.friendships REPLICA IDENTITY FULL;
