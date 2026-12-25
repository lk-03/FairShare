-- ============================================================================
-- FAIRSHARE: ENABLE SUPABASE REALTIME FOR COMMENTS
-- ============================================================================
-- Idempotently adds public.comments to supabase_realtime so live expense
-- discussion replies appear automatically for all group members.
-- ============================================================================

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = 'comments'
    ) THEN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.comments;
    END IF;
END $$;
