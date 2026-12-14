-- pgnodemx integration tests (requires shared_preload_libraries = 'pgnodemx').
-- Another extension can define public.fips_mode() in a combined image.
CREATE SCHEMA IF NOT EXISTS pgnodemx_test;
CREATE EXTENSION IF NOT EXISTS pgnodemx WITH SCHEMA pgnodemx_test;

SELECT CASE
    WHEN (SELECT count(*) FROM pg_extension WHERE extname = 'pgnodemx') = 1
    THEN 'PASS pgnodemx: extension loads'
    ELSE 'FAIL pgnodemx: extension loads'
END;

-- cgroup mode is reported (legacy / unified / etc.)
SELECT CASE
    WHEN pgnodemx_test.cgroup_mode() IS NOT NULL
    THEN 'PASS pgnodemx: cgroup_mode() returns a value'
    ELSE 'FAIL pgnodemx: cgroup_mode() returns a value'
END;

-- environment variable readout works
SELECT CASE
    WHEN pgnodemx_test.envvar_text('PGDATA') IS NOT NULL
    THEN 'PASS pgnodemx: envvar_text reads an environment variable'
    ELSE 'FAIL pgnodemx: envvar_text reads an environment variable'
END;
