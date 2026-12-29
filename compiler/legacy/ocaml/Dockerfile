# syntax=docker/dockerfile:1.5
FROM docker.io/ocaml/opam:debian-12-ocaml-5.1

WORKDIR /home/opam/app

# Install Zig compiler 0.15.1 for codegen testing
USER root
RUN apt-get update && apt-get install -y wget xz-utils && \
    wget -q https://ziglang.org/download/0.15.1/zig-x86_64-linux-0.15.1.tar.xz -O /tmp/zig.tar.xz && \
    tar -xf /tmp/zig.tar.xz -C /opt && \
    ln -s /opt/zig-x86_64-linux-0.15.1/zig /usr/local/bin/zig && \
    rm /tmp/zig.tar.xz && \
    apt-get clean && rm -rf /var/lib/apt/lists/*
USER opam

# Avoid opam sandbox issues in containers. [web:362]
RUN opam-sandbox-disable

# Copy only dependency metadata first for better layer caching. [web:425]
COPY --chown=opam:opam dune-project haplc.opam ./
COPY --chown=opam:opam lib/dune lib/
COPY --chown=opam:opam bin/dune bin/
COPY --chown=opam:opam test/preprocessor/lib/dune test/preprocessor/lib/
COPY --chown=opam:opam test/preprocessor/bin/dune test/preprocessor/bin/
COPY --chown=opam:opam test/haplc/lib/dune test/haplc/lib/
COPY --chown=opam:opam test/lexer/lib/dune test/lexer/lib/
COPY --chown=opam:opam test/lexer/bin/dune test/lexer/bin/
COPY --chown=opam:opam test/parser/lib/dune test/parser/lib/
COPY --chown=opam:opam test/parser/bin/dune test/parser/bin/
COPY --chown=opam:opam test/codegen/lib/dune test/codegen/lib/
COPY --chown=opam:opam lib/parser/dune lib/parser/
COPY --chown=opam:opam lib/gen_bindings/dune lib/gen_bindings/
# If you later add *.opam.locked, copy it here too.

# Cache opam downloads + dune cache between builds. [web:401]
RUN --mount=type=cache,target=/home/opam/.opam/download-cache,sharing=locked,uid=1000,gid=1000 \
    --mount=type=cache,target=/home/opam/.cache/dune,sharing=shared,uid=1000,gid=1000 \
    opam update -y && \
    opam install -y . --deps-only --with-test

# Now copy the rest of the source code (changes here won't invalidate deps layer).
COPY --chown=opam:opam . .

RUN --mount=type=cache,target=/home/opam/.cache/dune,sharing=shared,uid=1000,gid=1000 \
    opam exec -- dune build

RUN --mount=type=cache,target=/home/opam/.cache/dune,sharing=shared,uid=1000,gid=1000 \
    opam exec -- dune runtest --force 2>&1 | head -200

CMD ["opam","exec","--","dune","exec","./bin/main.exe"]

