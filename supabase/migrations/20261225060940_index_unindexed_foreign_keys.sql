DO $$
DECLARE r record;
DECLARE idx_name text;
BEGIN
  FOR r IN
    SELECT c.conrelid, c.conname,
           string_agg(format('%I', a.attname), ', ' ORDER BY u.ord) AS column_list,
           c.conrelid::regclass AS table_name
    FROM pg_constraint c
    CROSS JOIN LATERAL unnest(c.conkey) WITH ORDINALITY u(attnum, ord)
    JOIN pg_attribute a ON a.attrelid=c.conrelid AND a.attnum=u.attnum
    WHERE c.contype='f'
      AND c.connamespace='public'::regnamespace
      AND NOT EXISTS (
        SELECT 1 FROM pg_index i
        WHERE i.indrelid=c.conrelid
          AND i.indisvalid
          AND i.indpred IS NULL
          AND i.indexprs IS NULL
          AND i.indkey[0:cardinality(c.conkey)-1]=c.conkey
      )
    GROUP BY c.conrelid,c.conname
  LOOP
    idx_name := 'fkidx_' || substr(md5(r.table_name::text || ':' || r.conname),1,16);
    EXECUTE format('CREATE INDEX IF NOT EXISTS %I ON %s (%s)', idx_name, r.table_name, r.column_list);
  END LOOP;
END $$;