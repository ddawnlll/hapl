SHELL := /bin/bash

PROJECT := haplc
BIN     := ./bin/main.exe

# Container tool selection:
# - default: auto-detect (podman first, then docker)
# - override: make CTR=docker ctr-build
# - override: make CTR=podman ctr-test
CTR ?= $(shell command -v podman 2>/dev/null || command -v docker 2>/dev/null || echo "")

IMAGE := haplc:dev
DOCKERFILE := Dockerfile

# Mount flags:
# - Podman on SELinux often benefits from :Z.
# - Docker may not accept :Z depending on setup, so allow override:
#     make CTR=docker CTR_MOUNT_SUFFIX= ctr-test
CTR_MOUNT_SUFFIX ?= :Z

.PHONY: help print-runtime \
        local-deps local-build local-test local-run local-install local-clean \
        ctr-build ctr-test ctr-run ctr-shell ctr-clean

help:
	@echo "Local targets:"
	@echo "  make local-deps     - install deps in current opam switch"
	@echo "  make local-build    - dune build"
	@echo "  make local-test     - dune runtest"
	@echo "  make local-run      - dune exec $(BIN)"
	@echo "  make local-install  - dune install"
	@echo "  make local-clean    - dune clean"
	@echo ""
	@echo "Container targets:"
	@echo "  make ctr-build      - build $(IMAGE)"
	@echo "  make ctr-test       - dune build + dune runtest in container"
	@echo "  make ctr-run        - run $(PROJECT) in container"
	@echo "  make ctr-shell      - interactive shell in container"
	@echo "  make ctr-clean      - remove image"
	@echo ""
	@echo "Overrides:"
	@echo "  make CTR=docker ctr-build"
	@echo "  make CTR=podman ctr-test"
	@echo "  make CTR=docker CTR_MOUNT_SUFFIX= ctr-test   # if :Z breaks"

print-runtime:
	@if [ -z "$(CTR)" ]; then \
	  echo "error: neither podman nor docker found in PATH"; exit 1; \
	fi
	@echo "container runtime: $(CTR)"

# -----------------------
# Local (host) workflow
# -----------------------

local-deps:
	opam install -y dune uutf uunf
	opam install -y alcotest

local-build:
	dune build

local-test:
	dune runtest

local-run:
	dune exec $(BIN)

local-install:
	dune install

local-clean:
	dune clean

# -----------------------
# Container workflow
# -----------------------

ctr-build: print-runtime
	@if [ "$(CTR)" = "docker" ]; then \
	  DOCKER_BUILDKIT=$(BUILDKIT) $(CTR) build -t $(IMAGE) -f $(DOCKERFILE) . ; \
	else \
	  $(CTR) build -t $(IMAGE) -f $(DOCKERFILE) . ; \
	fi

# Fast dev loop: run using the already-built image and mount source.
# Dune cache is already in the image via cache mounts at build time;
# mounting your project avoids rebuild of image for each edit.
ctr-test: print-runtime
	$(CTR) run --rm -t \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune build && opam exec -- dune runtest'

ctr-run: print-runtime
	$(CTR) run --rm -it \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune exec $(BIN)'

ctr-shell: print-runtime
	$(CTR) run --rm -it \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -l

ctr-clean: print-runtime
	-$(CTR) rmi $(IMAGE)


