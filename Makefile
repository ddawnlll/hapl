SHELL := /bin/bash
PROJECT := haplc
BIN     := ./bin/main.exe
DEBUG_BIN := ./test/debug_preprocessor.exe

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
        local-deps local-build local-test local-test-debug local-test-verbose local-run local-install local-clean \
        ctr-build ctr-test ctr-test-debug ctr-test-verbose ctr-run ctr-shell ctr-clean

help:
	@echo "╔════════════════════════════════════════════════════════════╗"
	@echo "║              HAPL Compiler - Build System                 ║"
	@echo "╚════════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "Local targets:"
	@echo "  make local-deps         - install deps in current opam switch"
	@echo "  make local-build        - dune build"
	@echo "  make local-test         - dune runtest (all tests)"
	@echo "  make local-test-debug   - run debug analysis tool"
	@echo "  make local-test-verbose - run tests with verbose output"
	@echo "  make local-run          - dune exec $(BIN)"
	@echo "  make local-install      - dune install"
	@echo "  make local-clean        - dune clean"
	@echo ""
	@echo "Container targets:"
	@echo "  make ctr-build          - build $(IMAGE)"
	@echo "  make ctr-test           - dune build + dune runtest in container"
	@echo "  make ctr-test-debug     - run debug analysis in container"
	@echo "  make ctr-test-verbose   - run tests with verbose output in container"
	@echo "  make ctr-run            - run $(PROJECT) in container"
	@echo "  make ctr-shell          - interactive shell in container"
	@echo "  make ctr-clean          - remove image"
	@echo ""
	@echo "Test-specific targets:"
	@echo "  make test-preprocessor  - run only preprocessor tests (local)"
	@echo "  make test-haplc         - run only haplc tests (local)"
	@echo "  make ctr-test-preprocessor - run only preprocessor tests (container)"
	@echo "  make ctr-test-haplc     - run only haplc tests (container)"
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
	@echo "Running all tests..."
	dune runtest

local-test-debug:
	@echo "Building and running debug analysis..."
	dune build $(DEBUG_BIN)
	dune exec $(DEBUG_BIN)

local-test-verbose:
	@echo "Running tests with verbose output..."
	dune runtest --display=verbose

test-preprocessor:
	@echo "Running preprocessor tests only..."
	dune build @test/preprocessor_tests
	dune exec test/preprocessor_tests.exe

test-haplc:
	@echo "Running haplc tests only..."
	dune build @test/test_haplc
	dune exec test/test_haplc.exe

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
	@echo "Building container image..."
	@if [ "$(CTR)" = "docker" ]; then \
	  DOCKER_BUILDKIT=$(BUILDKIT) $(CTR) build -t $(IMAGE) -f $(DOCKERFILE) . ; \
	else \
	  $(CTR) build -t $(IMAGE) -f $(DOCKERFILE) . ; \
	fi

# Fast dev loop: run using the already-built image and mount source.
# Dune cache is already in the image via cache mounts at build time;
# mounting your project avoids rebuild of image for each edit.
ctr-test: print-runtime ctr-build
	@echo "Running all tests in container..."
	$(CTR) run --rm -t \
	  -v "$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune build && opam exec -- dune runtest'

ctr-test-debug: print-runtime ctr-build
	@echo "Running debug analysis in container..."
	$(CTR) run --rm -t \
	  -v "$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune build $(DEBUG_BIN) && opam exec -- dune exec $(DEBUG_BIN)'

ctr-test-verbose: print-runtime ctr-build
	@echo "Running tests with verbose output in container..."
	$(CTR) run --rm -t \
	  -v "$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune build && opam exec -- dune runtest --display=verbose'

ctr-test-preprocessor: print-runtime ctr-build
	@echo "Running preprocessor tests in container..."
	$(CTR) run --rm -t \
	  -v "$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune build @test/preprocessor_tests && opam exec -- dune exec test/preprocessor_tests.exe'

ctr-test-haplc: print-runtime ctr-build
	@echo "Running haplc tests in container..."
	$(CTR) run --rm -t \
	  -v "$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune build @test/test_haplc && opam exec -- dune exec test/test_haplc.exe'

ctr-run: print-runtime
	@echo "Running $(PROJECT) in container..."
	$(CTR) run --rm -it \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune exec $(BIN)'

ctr-shell: print-runtime
	@echo "Starting interactive shell in container..."
	$(CTR) run --rm -it \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -l

ctr-clean: print-runtime
	@echo "Removing container image..."
	-$(CTR) rmi $(IMAGE)

# -----------------------
# Convenience aliases
# -----------------------
.PHONY: build test test-debug clean
build: local-build
test: local-test
test-debug: local-test-debug
clean: local-clean