# syntax=docker/dockerfile:1
ARG PG_MAJOR=17
ARG PG_TAG=${PG_MAJOR}
ARG LAYOUT=classic
ARG EXT_VERSION=v0.6.2

# Stage 1: cargo-pgrx + sources (PG-independent, cached across PG versions)
FROM rust:trixie AS rust-builder
ARG EXT_VERSION

RUN git clone --branch ${EXT_VERSION} --depth 1 \
    https://github.com/CrunchyData/pg_parquet.git /tmp/ext

WORKDIR /tmp/ext

# Raise an older pgrx 0.19.x pin to 0.19.5 (CVE-2026-6460 fix, PG 19.0 support)
RUN --mount=type=cache,target=/usr/local/cargo/registry \
    sed -i -E 's/^(pgrx(-tests)? = "=)0\.19\.[0-4]"/\10.19.5"/' Cargo.toml \
    && cargo update -p pgrx -p pgrx-tests \
    && cargo install cargo-pgrx --locked \
        --version "$(sed -n -E 's/^pgrx = "=(.*)"/\1/p' Cargo.toml)"

# Stage 2: Build extension (PG-specific)
FROM postgres:${PG_TAG} AS builder
ARG PG_MAJOR
ENV RUSTUP_HOME=/usr/local/rustup CARGO_HOME=/usr/local/cargo PATH=/usr/local/cargo/bin:$PATH

RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    apt-get update && apt-get install -y --no-install-recommends \
    build-essential ca-certificates pkg-config cmake clang libclang-dev \
    libssl-dev libicu-dev patchelf \
    postgresql-server-dev-${PG_MAJOR}

COPY --from=rust-builder /usr/local/cargo /usr/local/cargo
COPY --from=rust-builder /usr/local/rustup /usr/local/rustup
COPY --from=rust-builder /tmp/ext /tmp/ext

WORKDIR /tmp/ext

RUN --mount=type=cache,target=/usr/local/cargo/registry \
    cargo pgrx init "--pg${PG_MAJOR}=$(which pg_config)" \
    && cargo pgrx package --pg-config "$(which pg_config)" \
        --no-default-features --features "pg${PG_MAJOR}" \
    && mkdir -p /output \
    && cp -a target/release/pg_parquet-pg${PG_MAJOR}/* /output/ \
    && find /output -name '*.so' -exec strip --strip-unneeded {} \;

# --- Layout selection ---
# Classic: files at standard PG paths (PG 17)
FROM scratch AS classic
COPY --from=builder /output/ /

# Isolated: flat /lib/ + /share/extension/ layout (PG 18+, CNPG-compatible)
FROM builder AS normalizer
ARG PG_MAJOR
RUN mkdir -p /isolated/lib /isolated/share/extension && \
    find /output/usr/lib/postgresql/${PG_MAJOR}/lib -maxdepth 1 -type f \
        -exec cp -a {} /isolated/lib/ \; && \
    cp -a /output/usr/share/postgresql/${PG_MAJOR}/extension/* \
        /isolated/share/extension/ && \
    for so in /isolated/lib/*.so; do patchelf --set-rpath '$ORIGIN' "$so"; done

FROM scratch AS isolated
COPY --from=normalizer /isolated/ /

FROM ${LAYOUT}
