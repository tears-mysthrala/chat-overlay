FROM hexpm/elixir:1.20.5-erlang-29.2.1-alpine-3.25.1@sha256:9bca0fa8815d98b0c91341a85d267c46583c23d0e207d3f1d2264c5f2414cc1b AS build
WORKDIR /build
ENV MIX_ENV=prod CHAT_STORAGE=json_demo
RUN mix local.hex 2.5.1 --force && mix local.rebar rebar3 https://builds.hex.pm/installs/1.18.4/rebar3-3.25.1-otp-28 --sha512 992fd755b7926fae455e5e07d9d195f4d3e7f181609eed1b9cabfe548624df10d148cd4b59bda40bebb185d3d68f9a9fd68a70b294101c8ad9cf0fadcc683d24 --force
COPY mix.exs mix.lock ./
COPY config config
RUN mix deps.get --only prod && mix hex.audit && mix deps.compile
COPY lib lib
COPY priv priv
COPY scripts/inventory.exs scripts/inventory.exs
COPY vendor/licenses vendor/licenses
RUN mix compile --warnings-as-errors && mix run --no-start scripts/inventory.exs /inventory && mix release

FROM build AS validation
ENV MIX_ENV=test
COPY .formatter.exs ./
COPY test test
COPY test_postgres test_postgres
COPY scripts scripts
# CI runs the suite explicitly after building so failures still produce evidence.
RUN mix format --check-formatted && mix compile --warnings-as-errors

FROM alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e
# APK pineados exactos (SUP-03): verificados en el repo v3.25 el 2026-12-26.
# Política de upgrade: si un rebuild falla por pin obsoleto, NO se quita el pin;
# se actualiza a la revisión nueva en PR con justificación, rebuild, re-escaneo
# (audit_image.py) y registro en docs/dependencies.md.
RUN apk add --no-cache \
    ca-certificates=20261020-r0 libstdc++=15.2.0-r9 ncurses-libs=6.6_p20261114-r0 liblksctp=1.0.19-r5 \
    busybox=1.38.0-r13 busybox-binsh=1.38.0-r13 ssl_client=1.38.0-r13 \
    apk-tools=3.0.15-r0 libapk=3.0.15-r0 \
    zlib=1.4-r0 libcrypto3=3.5.10-r0 libssl3=3.5.10-r0
WORKDIR /app
COPY --from=build --chown=65532:65532 /build/_build/prod/rel/chat_overlay ./
COPY mix.lock /app/share/mix.lock
COPY --from=build /inventory /app/share
USER 65532:65532
ENV HOME=/tmp CHAT_BIND=0.0.0.0 CHAT_PORT=4100 RELEASE_DISTRIBUTION=none RELEASE_TMP=/tmp ERL_CRASH_DUMP=/dev/null
EXPOSE 4100
CMD ["/app/bin/chat_overlay", "start"]
