#!/usr/bin/env bash
# Regression checks for defaults that depend on the composed extension set.
set -euo pipefail

for pg in 17 18 19; do
    # A default make variable is not automatically exported to shell recipes.
    # Keep local tests on the same base tag as builds and CI.
    tag="$(./scripts/pg-tag.sh "$pg")"
    if [ "$tag" != "$pg" ]; then
        echo "FAIL PG $pg: stable majors must use their GA image tags" >&2
        exit 1
    fi
    echo "PASS PG $pg: stable major resolves to its GA image tag"
    output="$(
        # Do not inherit the parent make invocation's PG_TAG override.
        unset PG_TAG MAKEFLAGS MAKEOVERRIDES MFLAGS
        make --no-print-directory -s -n test PG="$pg" REGISTRY=local
    )"
    if [[ "$output" != *"PG_TAG=\"$tag\""* ]]; then
        echo "FAIL PG $pg: make test must forward its resolved base tag" >&2
        exit 1
    fi
    echo "PASS PG $pg: make test forwards its resolved base tag"

    output="$(make --no-print-directory -s -n test-image PG="$pg" REGISTRY=local)"
    if [[ "$output" != *"PGLAYERS_PG_MAJOR=\"$pg\""* ]]; then
        echo "FAIL PG $pg: make test-image must forward the expected server major" >&2
        exit 1
    fi
    echo "PASS PG $pg: make test-image forwards the expected server major"

    output="$(./scripts/combined-config.sh "$pg" pg_duckdb pg_show_plans)"
    if ! grep -q 'pg_show_plans.is_enabled = off' <<< "$output"; then
        echo "FAIL PG $pg: mixed DuckDB/pg_show_plans image must disable automatic capture" >&2
        exit 1
    fi
    echo "PASS PG $pg: mixed DuckDB/pg_show_plans default"

    output="$(./scripts/combined-config.sh "$pg" anon pg_duckdb)"
    if ! grep -q 'duckdb.threads = 1' <<< "$output"; then
        echo "FAIL PG $pg: DuckDB/anon image must keep Rust hooks on the PostgreSQL thread" >&2
        exit 1
    fi
    echo "PASS PG $pg: mixed DuckDB/anon serial execution default"

    for ext in anon pg_duckdb pg_show_plans; do
        output="$(./scripts/combined-config.sh "$pg" "$ext")"
        if grep -qE 'pg_show_plans.is_enabled|duckdb.threads' <<< "$output"; then
            echo "FAIL PG $pg: $ext alone must retain upstream defaults" >&2
            exit 1
        fi
        echo "PASS PG $pg: $ext standalone defaults unchanged"
    done
done

# Deliberate runtime conflicts must not look like missing layer builds in the
# image manifest: CI requires count == total and an empty missing list.
tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT
export PGLAYERS_TEST_DOCKERFILE="$tmpdir/Dockerfile"
docker() {
    case "$*" in
        'image inspect local/pgx-pg_duckdb:'*)
            [ "${PGLAYERS_TEST_MISSING_IMAGE:-}" != pg_duckdb ]
            ;;
        'image inspect '*) return 0 ;;
        build\ *)
            [ "${PGLAYERS_TEST_BUILD_FAILURE:-}" != 1 ] || return 1
            while [ "$#" -gt 0 ]; do
                if [ "$1" = -f ]; then
                    cp "$2" "$PGLAYERS_TEST_DOCKERFILE"
                    return 0
                fi
                shift
            done
            return 1
            ;;
        *) printf 'FAIL unexpected Docker command: %s\n' "$*" >&2; return 1 ;;
    esac
}
export -f docker

for pg in 17 18 19; do
    make --no-print-directory -s image PG="$pg" PG_TAG="$pg" REGISTRY=local \
        EXTENSIONS='pg_duckdb pg_lake' SHELL=/bin/bash >/dev/null
    output="$(cat "$PGLAYERS_TEST_DOCKERFILE")"
    if [[ "$output" != *'LABEL org.pglayers.extensions.count=1'* \
        || "$output" != *'LABEL org.pglayers.extensions.total=1'* \
        || "$output" != *'"missing": []'* \
        || "$output" == *'COPY --from=local/pgx-pg_lake:'* ]]; then
        printf 'FAIL PG %s: conflicting layer must not count as missing:\n%s\n' "$pg" "$output" >&2
        exit 1
    fi
    echo "PASS PG $pg: intentional conflict preserves complete-image manifest"

    PGLAYERS_TEST_MISSING_IMAGE=pg_duckdb \
        make --no-print-directory -s image PG="$pg" PG_TAG="$pg" REGISTRY=local \
        EXTENSIONS='pg_duckdb pg_lake' SHELL=/bin/bash >/dev/null
    output="$(cat "$PGLAYERS_TEST_DOCKERFILE")"
    if [[ "$output" != *'LABEL org.pglayers.extensions.count=1'* \
        || "$output" != *'LABEL org.pglayers.extensions.total=2'* \
        || "$output" != *'"missing": ["pg_duckdb"]'* ]]; then
        printf 'FAIL PG %s: unavailable layer must still count as missing:\n%s\n' "$pg" "$output" >&2
        exit 1
    fi
    echo "PASS PG $pg: unavailable layer still fails complete-image manifest"
done

if PGLAYERS_TEST_BUILD_FAILURE=1 make --no-print-directory -s image PG=19 \
    REGISTRY=local EXTENSIONS=pg_duckdb SHELL=/bin/bash >/dev/null 2>&1; then
    echo 'FAIL make image hid a failed Docker build' >&2
    exit 1
fi
echo 'PASS make image propagates a failed Docker build'
