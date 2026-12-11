-- Migration: Add idempotent client_id columns + scoped partial unique indexes,
-- and safely migrate Expenses.amount & Investments.amount to NUMERIC(19, 2).
--
-- Schema ownership:
-- - This migration owns uk_books_user_client_id, uk_categories_user_client_id,
--   uk_expenses_user_client_id, and uk_investments_user_client_id partial unique
--   indexes: (user_id, client_id) WHERE client_id IS NOT NULL.
-- - JPA entities omit @UniqueConstraint for client_id so Hibernate ddl-auto=update
--   does not attempt to create conflicting non-partial unique constraints.
--
-- Safety guarantees:
-- 1. Aborts immediately if table resolution finds 0 or >1 candidate tables (no LIMIT 1).
-- 2. Aborts if any existing amount row is NaN/Infinity/-Infinity before numeric conversion.
-- 3. Aborts if any existing amount row has >2 fractional digits (never truncates/rounds).
-- 4. Skips ALTER COLUMN amount TYPE when the column is already numeric(19,2).
-- 5. Preserves all existing row IDs, PKs, FKs, and NULL client_id rows.
-- 6. Safely rerunnable (idempotent).

DO $$
DECLARE
    v_schema text := CURRENT_SCHEMA;
    v_table_names text[] := ARRAY['books', 'categories', 'expenses', 'investments'];
    v_target text;
    v_match_count integer;
    v_candidates text;
    v_resolved_table text;
    v_resolved_oid oid;
    v_books_table text;
    v_categories_table text;
    v_expenses_table text;
    v_expenses_oid oid;
    v_investments_table text;
    v_investments_oid oid;
    v_amount_type text;
    v_non_finite_count bigint;
    v_invalid_count bigint;
BEGIN
    FOREACH v_target IN ARRAY v_table_names LOOP
        SELECT
            COUNT(*),
            COALESCE(string_agg(quote_ident(c.relname), ', ' ORDER BY c.relname), '[none]'),
            CASE WHEN COUNT(*) = 1 THEN MAX(c.relname) ELSE NULL END,
            CASE WHEN COUNT(*) = 1 THEN MAX(c.oid) ELSE NULL END
        INTO v_match_count, v_candidates, v_resolved_table, v_resolved_oid
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = v_schema
          AND c.relkind IN ('r', 'p')
          AND lower(c.relname) = v_target;

        IF v_match_count = 0 THEN
            RAISE EXCEPTION 'Migration aborted: no table matching "%" found in schema "%".',
                v_target, v_schema;
        ELSIF v_match_count > 1 THEN
            RAISE EXCEPTION 'Migration aborted: ambiguous table resolution for "%" in schema "%" (% matches: %).',
                v_target, v_schema, v_match_count, v_candidates;
        END IF;

        IF v_target = 'books' THEN
            v_books_table := v_resolved_table;
        ELSIF v_target = 'categories' THEN
            v_categories_table := v_resolved_table;
        ELSIF v_target = 'expenses' THEN
            v_expenses_table := v_resolved_table;
            v_expenses_oid := v_resolved_oid;
        ELSIF v_target = 'investments' THEN
            v_investments_table := v_resolved_table;
            v_investments_oid := v_resolved_oid;
        END IF;
    END LOOP;

    -- 1. Add client_id columns + partial unique indexes across all 4 tables
    EXECUTE format('ALTER TABLE %I.%I ADD COLUMN IF NOT EXISTS client_id VARCHAR(64)', v_schema, v_books_table);
    EXECUTE format('CREATE UNIQUE INDEX IF NOT EXISTS uk_books_user_client_id ON %I.%I (user_id, client_id) WHERE client_id IS NOT NULL', v_schema, v_books_table);

    EXECUTE format('ALTER TABLE %I.%I ADD COLUMN IF NOT EXISTS client_id VARCHAR(64)', v_schema, v_categories_table);
    EXECUTE format('CREATE UNIQUE INDEX IF NOT EXISTS uk_categories_user_client_id ON %I.%I (user_id, client_id) WHERE client_id IS NOT NULL', v_schema, v_categories_table);

    EXECUTE format('ALTER TABLE %I.%I ADD COLUMN IF NOT EXISTS client_id VARCHAR(64)', v_schema, v_expenses_table);
    EXECUTE format('CREATE UNIQUE INDEX IF NOT EXISTS uk_expenses_user_client_id ON %I.%I (user_id, client_id) WHERE client_id IS NOT NULL', v_schema, v_expenses_table);

    -- 2. Safely migrate Expenses.amount to NUMERIC(19, 2) if not already numeric(19,2)
    SELECT lower(pg_catalog.format_type(a.atttypid, a.atttypmod))
    INTO v_amount_type
    FROM pg_attribute a
    WHERE a.attrelid = v_expenses_oid
      AND a.attname = 'amount'
      AND a.attnum > 0
      AND NOT a.attisdropped;

    IF v_amount_type IS NULL THEN
        RAISE EXCEPTION 'Migration aborted: %.% is missing expected "amount" column.', v_schema, v_expenses_table;
    ELSIF v_amount_type <> 'numeric(19,2)' THEN
        EXECUTE format(
            'SELECT COUNT(*) FROM %I.%I WHERE amount IS NOT NULL AND lower(trim(amount::text)) IN (''nan'', ''infinity'', ''-infinity'', ''+infinity'', ''inf'', ''-inf'', ''+inf'')',
            v_schema, v_expenses_table
        ) INTO v_non_finite_count;
        IF v_non_finite_count > 0 THEN
            RAISE EXCEPTION 'Migration aborted: %.% has % row(s) with non-finite amount (NaN/Infinity).',
                v_schema, v_expenses_table, v_non_finite_count;
        END IF;

        EXECUTE format(
            'SELECT COUNT(*) FROM %I.%I WHERE amount IS NOT NULL AND amount::numeric <> ROUND(amount::numeric, 2)',
            v_schema, v_expenses_table
        ) INTO v_invalid_count;
        IF v_invalid_count > 0 THEN
            RAISE EXCEPTION 'Migration aborted: %.% has % row(s) with >2 decimal places in amount; refusing to silently round.',
                v_schema, v_expenses_table, v_invalid_count;
        END IF;

        EXECUTE format(
            'ALTER TABLE %I.%I ALTER COLUMN amount TYPE NUMERIC(19, 2) USING ROUND(amount::numeric, 2)',
            v_schema, v_expenses_table
        );
    END IF;

    -- 3. Add client_id column + partial unique index for Investments and safely migrate amount
    EXECUTE format('ALTER TABLE %I.%I ADD COLUMN IF NOT EXISTS client_id VARCHAR(64)', v_schema, v_investments_table);
    EXECUTE format('CREATE UNIQUE INDEX IF NOT EXISTS uk_investments_user_client_id ON %I.%I (user_id, client_id) WHERE client_id IS NOT NULL', v_schema, v_investments_table);

    SELECT lower(pg_catalog.format_type(a.atttypid, a.atttypmod))
    INTO v_amount_type
    FROM pg_attribute a
    WHERE a.attrelid = v_investments_oid
      AND a.attname = 'amount'
      AND a.attnum > 0
      AND NOT a.attisdropped;

    IF v_amount_type IS NULL THEN
        RAISE EXCEPTION 'Migration aborted: %.% is missing expected "amount" column.', v_schema, v_investments_table;
    ELSIF v_amount_type <> 'numeric(19,2)' THEN
        EXECUTE format(
            'SELECT COUNT(*) FROM %I.%I WHERE amount IS NOT NULL AND lower(trim(amount::text)) IN (''nan'', ''infinity'', ''-infinity'', ''+infinity'', ''inf'', ''-inf'', ''+inf'')',
            v_schema, v_investments_table
        ) INTO v_non_finite_count;
        IF v_non_finite_count > 0 THEN
            RAISE EXCEPTION 'Migration aborted: %.% has % row(s) with non-finite amount (NaN/Infinity).',
                v_schema, v_investments_table, v_non_finite_count;
        END IF;

        EXECUTE format(
            'SELECT COUNT(*) FROM %I.%I WHERE amount IS NOT NULL AND amount::numeric <> ROUND(amount::numeric, 2)',
            v_schema, v_investments_table
        ) INTO v_invalid_count;
        IF v_invalid_count > 0 THEN
            RAISE EXCEPTION 'Migration aborted: %.% has % row(s) with >2 decimal places in amount; refusing to silently round.',
                v_schema, v_investments_table, v_invalid_count;
        END IF;

        EXECUTE format(
            'ALTER TABLE %I.%I ALTER COLUMN amount TYPE NUMERIC(19, 2) USING ROUND(amount::numeric, 2)',
            v_schema, v_investments_table
        );
    END IF;
END $$;
