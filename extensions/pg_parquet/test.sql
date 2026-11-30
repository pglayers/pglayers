-- pg_parquet integration tests (requires shared_preload_libraries = 'pg_parquet')
CREATE EXTENSION IF NOT EXISTS pg_parquet;

-- Test: extension loaded and the parquet schema with its inspection functions exists
SELECT CASE
    WHEN (SELECT count(*) FROM pg_extension WHERE extname = 'pg_parquet') = 1
     AND to_regprocedure('parquet.schema(text)') IS NOT NULL
    THEN 'PASS pg_parquet: extension loaded'
    ELSE 'FAIL pg_parquet: extension loaded'
END;

DROP TABLE IF EXISTS pgx_parquet_src, pgx_parquet_dst, pgx_parquet_inferred;
DROP TYPE IF EXISTS pgx_parquet_dim;
CREATE TYPE pgx_parquet_dim AS (w int, h int);
CREATE TABLE pgx_parquet_src (
    id int,
    name text,
    price numeric(10,2),
    tags text[],
    dim pgx_parquet_dim,
    created timestamptz
);
INSERT INTO pgx_parquet_src VALUES
    (1, 'alpha', 9.99,  ARRAY['a', 'b'], ROW(1, 2),    '2026-01-01 10:00:00+00'),
    (2, 'beta',  19.50, ARRAY['c'],      ROW(3, 4),    '2026-02-01 11:30:00+00'),
    (3, NULL,    NULL,  NULL,            NULL,         NULL);

-- Test: COPY TO / COPY FROM round trip preserves rows, arrays and composites
COPY pgx_parquet_src TO '/tmp/pglayers_pg_parquet.parquet' WITH (format 'parquet', compression 'zstd');
CREATE TABLE pgx_parquet_dst (LIKE pgx_parquet_src);
COPY pgx_parquet_dst FROM '/tmp/pglayers_pg_parquet.parquet' WITH (format 'parquet');
SELECT CASE
    WHEN (SELECT count(*) FROM pgx_parquet_dst) = 3
     AND NOT EXISTS (SELECT * FROM pgx_parquet_src EXCEPT SELECT * FROM pgx_parquet_dst)
     AND NOT EXISTS (SELECT * FROM pgx_parquet_dst EXCEPT SELECT * FROM pgx_parquet_src)
    THEN 'PASS pg_parquet: COPY round trip (arrays, composites, NULLs)'
    ELSE 'FAIL pg_parquet: COPY round trip (arrays, composites, NULLs)'
END;

-- Test: file metadata reports the row count and the requested compression
SELECT CASE
    WHEN (SELECT num_rows FROM parquet.file_metadata('/tmp/pglayers_pg_parquet.parquet')) = 3
     AND (SELECT bool_and(compression ILIKE 'zstd%')
          FROM parquet.metadata('/tmp/pglayers_pg_parquet.parquet'))
    THEN 'PASS pg_parquet: file metadata (num_rows, zstd compression)'
    ELSE 'FAIL pg_parquet: file metadata (num_rows, zstd compression)'
END;

-- Test: COPY (query) TO + CREATE TABLE ... WITH (load_from) infers columns and loads rows
COPY (SELECT id, name, (sum(price) OVER (ORDER BY id))::numeric(10,2) AS running FROM pgx_parquet_src)
    TO '/tmp/pglayers_pg_parquet_query.parquet' WITH (format 'parquet');
CREATE TABLE pgx_parquet_inferred () WITH (load_from = '/tmp/pglayers_pg_parquet_query.parquet');
SELECT CASE
    WHEN (SELECT count(*) FROM pgx_parquet_inferred) = 3
     AND (SELECT array_agg(attname::text ORDER BY attnum) FROM pg_attribute
          WHERE attrelid = 'pgx_parquet_inferred'::regclass AND attnum > 0)
         = ARRAY['id', 'name', 'running']
     AND (SELECT running FROM pgx_parquet_inferred WHERE id = 2) = 29.49
    THEN 'PASS pg_parquet: schema inference with load_from'
    ELSE 'FAIL pg_parquet: schema inference with load_from'
END;

DROP TABLE pgx_parquet_src, pgx_parquet_dst, pgx_parquet_inferred;
DROP TYPE pgx_parquet_dim;
