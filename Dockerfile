# syntax=docker/dockerfile:1.5
FROM docker.io/ocaml/opam:debian-12-ocaml-5.1

WORKDIR /home/opam/app

# Avoid opam sandbox issues in containers. [web:362]
RUN opam-sandbox-disable

# Copy only dependency metadata first for better layer caching. [web:425]
COPY --chown=opam:opam dune-project haplc.opam ./
COPY --chown=opam:opam lib/dune lib/
COPY --chown=opam:opam bin/dune bin/
COPY --chown=opam:opam test/dune test/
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
    opam exec -- dune runtest

CMD ["opam","exec","--","dune","exec","./bin/main.exe"]

