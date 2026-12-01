-- Descricao: Ajusta todas as sequences (serial e identity) para o MAX da coluna
--            que elas alimentam, evitando "duplicate key" depois de um restore.
-- Testado em: PostgreSQL 18.x
-- Uso: psql -d <base> -f sql/manutencao/corrigir_sequences_apos_restore.sql
-- Atencao: Faz SELECT MAX() em cada tabela (pode ser lento em tabelas grandes)
--          e altera sequences. Sequences decrescentes sao ignoradas.
DO $$
DECLARE
    rec RECORD;
    max_id BIGINT;
    seq_last BIGINT;
    seq_called BOOLEAN;
    proximo BIGINT;
BEGIN
    FOR rec IN
        SELECT
            n.nspname AS schema_name,
            c.relname AS table_name,
            a.attname AS column_name,
            nseq.nspname AS sequence_schema,
            s.relname AS sequence_name,
            ps.seqincrement AS incremento
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        JOIN pg_attribute a ON a.attrelid = c.oid
        JOIN pg_depend d ON d.refobjid = c.oid AND d.refobjsubid = a.attnum
        JOIN pg_class s ON s.oid = d.objid
        JOIN pg_namespace nseq ON nseq.oid = s.relnamespace
        JOIN pg_sequence ps ON ps.seqrelid = s.oid
        WHERE d.classid = 'pg_class'::regclass
          AND d.deptype = ANY(ARRAY['a', 'i'])      -- 'a' = serial/OWNED BY, 'i' = identity
          AND c.relkind = ANY(ARRAY['r', 'p'])      -- tabelas comuns e particionadas
          AND s.relkind = 'S'
          AND a.attnum > 0
          AND NOT a.attisdropped
          AND ps.seqincrement > 0
          AND n.nspname NOT IN ('pg_catalog', 'information_schema')
          -- AND n.nspname = 'public'      -- descomente para limitar a um schema
    LOOP
        EXECUTE format('SELECT MAX(%I) FROM %I.%I', rec.column_name, rec.schema_name, rec.table_name)
            INTO max_id;

        CONTINUE WHEN max_id IS NULL;

        EXECUTE format('SELECT last_value, is_called FROM %I.%I', rec.sequence_schema, rec.sequence_name)
            INTO seq_last, seq_called;

        proximo := CASE WHEN seq_called THEN seq_last + rec.incremento ELSE seq_last END;

        IF proximo <= max_id THEN
            PERFORM setval(format('%I.%I', rec.sequence_schema, rec.sequence_name)::regclass, max_id, true);
            RAISE NOTICE 'Corrigida sequence %.% (tabela %.%.%): proximo valor = %',
                rec.sequence_schema, rec.sequence_name,
                rec.schema_name, rec.table_name, rec.column_name,
                max_id + rec.incremento;
        END IF;
    END LOOP;
END $$;
