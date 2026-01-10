SHELL := /bin/bash
PROJECT := haplc
BIN := ./bin/main.exe
ARGS ?= --help

# Argument forwarding hack for 'run' and 'ctr-run'
ifneq (,$(filter run ctr-run,$(firstword $(MAKECMDGOALS))))
  RUN_ARGS := $(wordlist 2,$(words $(MAKECMDGOALS)),$(MAKECMDGOALS))
  ifneq (,$(RUN_ARGS))
    ARGS := $(RUN_ARGS)
  endif
  $(eval $(RUN_ARGS):;@:)
endif

# ─────────────────────────────────────────────────────────────────────────────
# Test verbosity configuration
# ─────────────────────────────────────────────────────────────────────────────
# Set VERBOSE=1 to get verbose test output from Alcotest
# Example: make VERBOSE=1 ctr-test
ifdef VERBOSE
  ALCOTEST_ARGS := --verbose
else
  ALCOTEST_ARGS :=
endif

# ─────────────────────────────────────────────────────────────────────────────
# Test executables and directories
# ─────────────────────────────────────────────────────────────────────────────
DEBUG_PREPROCESSOR := test/preprocessor/bin/debug_preprocessor.exe
DEBUG_LEXER := test/lexer/bin/debug_lexer.exe
DEBUG_PARSER := test/parser/bin/debug_parser.exe
TEST_PREPROCESSOR_DIR := test/preprocessor
TEST_LEXER_DIR := test/lexer
TEST_PARSER_DIR := test/parser
TEST_HAPLC_DIR := test/haplc
TEST_CODEGEN_DIR := test/codegen
TEST_STD_DIR := test/std

# ─────────────────────────────────────────────────────────────────────────────
# Container configuration
# ─────────────────────────────────────────────────────────────────────────────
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

# ─────────────────────────────────────────────────────────────────────────────
# Phony targets
# ─────────────────────────────────────────────────────────────────────────────
.PHONY: help print-runtime \
        local-deps local-build local-test local-test-verbose local-run local-install local-clean \
        test-preprocessor test-lexer test-parser test-haplc test-codegen debug-preprocessor debug-lexer debug-parser \
        ctr-build ctr-test ctr-test-verbose ctr-run ctr-shell ctr-clean \
        ctr-test-preprocessor ctr-test-lexer ctr-test-parser ctr-test-haplc ctr-test-codegen ctr-test-debug ctr-debug-lexer ctr-debug-parser \
        build test clean install ctr-install

# ═══════════════════════════════════════════════════════════════════════════
#                                   INSTALL
# ═══════════════════════════════════════════════════════════════════════════
install: local-install

# Install binary built in container to /usr/bin/haplc (requires sudo)
ctr-install: print-runtime ctr-build
	@echo "Installing haplc from container to /usr/bin/..."
	$(CTR) run --rm \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune build && cp _build/default/bin/main.exe haplc-linux'
	@echo "Moving to /usr/bin/haplc (sudo required)..."
	@sudo mv haplc-linux /usr/bin/haplc
	@sudo chmod +x /usr/bin/haplc
	@echo "Installing stdlib to /usr/lib/haplstd..."
	@sudo mkdir -p /usr/lib/haplstd
	@sudo cp -r std/* /usr/lib/haplstd/
	@echo "Installed /usr/bin/haplc and /usr/lib/haplstd"


# ═══════════════════════════════════════════════════════════════════════════
#                                   HELP
# ═══════════════════════════════════════════════════════════════════════════
help:
	@echo "╔════════════════════════════════════════════════════════════════════════════╗"
	@echo "║                     HAPL Compiler - Build System                           ║"
	@echo "╚════════════════════════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "Local targets:"
	@echo "  make local-deps           Install deps in current opam switch"
	@echo "  make local-build          Dune build"
	@echo "  make local-test           Run all tests"
	@echo "  make local-test-verbose   Run tests with verbose output"
	@echo "  make local-run            Run haplc"
	@echo "  make local-install        Dune install"
	@echo "  make local-clean          Dune clean"
	@echo ""
	@echo "Component tests (local):"
	@echo "  make test-preprocessor    Run preprocessor unit tests"
	@echo "  make test-lexer           Run lexer unit tests"
	@echo "  make test-parser          Run parser unit tests"
	@echo "  make test-haplc           Run haplc core unit tests"
	@echo "  make test-codegen         Run codegen tests with Zig validation"
	@echo "  make debug-preprocessor   Run preprocessor debug tool"
	@echo "  make debug-lexer          Run lexer debug tool"
	@echo "  make debug-parser         Run parser debug tool"
	@echo ""
	@echo "Container targets:"
	@echo "  make ctr-build            Build $(IMAGE)"
	@echo "  make ctr-test             Run all tests in container"
	@echo "  make ctr-test-verbose     Run tests with verbose output in container"
	@echo "  make ctr-run              Run haplc in container"
	@echo "  make ctr-shell            Interactive shell in container"
	@echo "  make ctr-clean            Remove image"
	@echo ""
	@echo "Component tests (container):"
	@echo "  make ctr-test-preprocessor  Run preprocessor unit tests in container"
	@echo "  make ctr-test-lexer         Run lexer unit tests in container"
	@echo "  make ctr-test-parser        Run parser unit tests in container"
	@echo "  make ctr-test-haplc         Run haplc core unit tests in container"
	@echo "  make ctr-test-codegen       Run codegen tests with Zig in container"
	@echo "  make ctr-test-debug         Run preprocessor debug tool in container"
	@echo "  make ctr-debug-lexer        Run lexer debug tool in container"
	@echo "  make ctr-debug-parser       Run parser debug tool in container"
	@echo ""
	@echo "Aliases:"
	@echo "  make build                Alias for local-build"
	@echo "  make test                 Alias for local-test"
	@echo "  make clean                Alias for local-clean"
	@echo "  make install              Alias for local-install (requires opam)"
	@echo "  make ctr-install          Install linux binary from container to /usr/bin/haplc"
	@echo ""
	@echo "Overrides:"
	@echo "  make CTR=docker ctr-build"
	@echo "  make CTR=podman ctr-test"
	@echo "  make CTR=docker CTR_MOUNT_SUFFIX= ctr-test   # if :Z breaks"
	@echo ""
	@echo "Verbose output:"
	@echo "  make VERBOSE=1 ctr-test   # Show detailed output for each test case"
	@echo "  make VERBOSE=1 test       # Same for local tests"

print-runtime:
	@if [ -z "$(CTR)" ]; then \
	  echo "error: neither podman nor docker found in PATH"; exit 1; \
	fi
	@echo "container runtime: $(CTR)"

# ═══════════════════════════════════════════════════════════════════════════
#                             LOCAL (HOST) WORKFLOW
# ═══════════════════════════════════════════════════════════════════════════
local-deps:
	opam install -y dune uutf uunf
	opam install -y alcotest

local-build:
	dune build

local-test:
	@echo "Running all tests..."
	dune runtest

local-test-verbose:
	@echo "Running tests with verbose output..."
	dune runtest --display=verbose

local-run:
	dune exec $(BIN)

# Run with arguments: make run ARGS="-dz test.hapl"
run:
	dune exec $(BIN) -- $(ARGS)

local-install:
	dune install

local-clean:
	dune clean

# ─────────────────────────────────────────────────────────────────────────────
# Component-specific tests (local)
# ─────────────────────────────────────────────────────────────────────────────
test-preprocessor:
	@echo "Running preprocessor unit tests..."
	dune runtest $(TEST_PREPROCESSOR_DIR)

test-haplc:
	@echo "Running haplc core unit tests..."
	dune runtest $(TEST_HAPLC_DIR)

debug-preprocessor:
	@echo "Building and running preprocessor debug tool..."
	dune build $(DEBUG_PREPROCESSOR)
	dune exec $(DEBUG_PREPROCESSOR)

test-lexer:
	@echo "Running lexer unit tests..."
	dune runtest $(TEST_LEXER_DIR)

debug-lexer:
	@echo "Building and running lexer debug tool..."
	dune build $(DEBUG_LEXER)
	dune exec $(DEBUG_LEXER)

test-parser:
	@echo "Running parser unit tests..."
	dune runtest $(TEST_PARSER_DIR)

debug-parser:
	@echo "Building and running parser debug tool..."
	dune build $(DEBUG_PARSER)
	dune exec $(DEBUG_PARSER)

test-codegen:
	@echo "Running codegen unit tests with Zig validation..."
	dune runtest $(TEST_CODEGEN_DIR)

# ═══════════════════════════════════════════════════════════════════════════
#                             CONTAINER WORKFLOW
# ═══════════════════════════════════════════════════════════════════════════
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
# 
# When VERBOSE=1 is set, tests are run with --verbose to show detailed output.
ctr-test: print-runtime ctr-build
	@echo "Running all tests in container..."
	$(CTR) run --rm -t \
	  -e VERBOSE=$(VERBOSE) \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune build && opam exec -- dune runtest'

ctr-test-verbose: print-runtime ctr-build
	@echo "Running tests with verbose output in container..."
	$(CTR) run --rm -t \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune build && opam exec -- dune runtest --display=verbose'

ctr-run: print-runtime
	@echo "Running $(PROJECT) in container..."
	$(CTR) run --rm -it \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -v "$$PWD/std:/usr/lib/haplstd:ro" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune exec $(BIN) -- $(ARGS)' || echo "\nTip: Use 'make ctr-run ARGS=\"...\"' to pass arguments."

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

# ─────────────────────────────────────────────────────────────────────────────
# Component-specific tests (container)
# ─────────────────────────────────────────────────────────────────────────────
ctr-test-preprocessor: print-runtime ctr-build
	@echo "Running preprocessor unit tests in container..."
	$(CTR) run --rm -t \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune runtest $(TEST_PREPROCESSOR_DIR)'

ctr-test-haplc: print-runtime ctr-build
	@echo "Running haplc core unit tests in container..."
	$(CTR) run --rm -t \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune runtest $(TEST_HAPLC_DIR)'

ctr-test-debug: print-runtime ctr-build
	@echo "Running preprocessor debug tool in container..."
	$(CTR) run --rm -t \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune build $(DEBUG_PREPROCESSOR) && opam exec -- dune exec $(DEBUG_PREPROCESSOR)'

ctr-test-lexer: print-runtime ctr-build
	@echo "Running lexer unit tests in container..."
	$(CTR) run --rm -t \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune runtest $(TEST_LEXER_DIR)'

ctr-debug-lexer: print-runtime ctr-build
	@echo "Running lexer debug tool in container..."
	$(CTR) run --rm -t \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune build $(DEBUG_LEXER) && opam exec -- dune exec $(DEBUG_LEXER)'

ctr-test-parser: print-runtime ctr-build
	@echo "Running parser unit tests in container..."
	$(CTR) run --rm -t \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune runtest $(TEST_PARSER_DIR)'

ctr-debug-parser: print-runtime ctr-build
	@echo "Running parser debug tool in container..."
	$(CTR) run --rm -t \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune build $(DEBUG_PARSER) && opam exec -- dune exec $(DEBUG_PARSER)'

ctr-test-codegen: print-runtime ctr-build
	@echo "Running codegen tests with Zig validation in container..."
	$(CTR) run --rm -t \
	  -e VERBOSE=$(VERBOSE) \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- dune runtest $(TEST_CODEGEN_DIR)'

ctr-gen-stdlib: print-runtime ctr-build
	@echo "Generating HAPL stdlib in container..."
	$(CTR) run --rm -t \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- make gen-stdlib'

ctr-gen-stdlib-%: print-runtime ctr-build
	@echo "Generating HAPL stdlib for std.$* in container..."
	$(CTR) run --rm -t \
	  -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	  -w /home/opam/app \
	  $(IMAGE) \
	  sh -lc 'opam exec -- make gen-stdlib-$*'

ctr-test-std: print-runtime ctr-build
	@echo "Running stdlib tests in container..."
	@for f in $(TEST_STD_DIR)/*.hapl; do \
	  echo "Testing: $$f"; \
	  $(CTR) run --rm -t \
	    -v "$$PWD:/home/opam/app$(CTR_MOUNT_SUFFIX)" \
	    -w /home/opam/app \
	    $(IMAGE) \
	    sh -lc "opam exec -- dune exec $(BIN) -- $$f --run" || exit 1; \
	done
	@echo "All stdlib tests passed!"

# ═══════════════════════════════════════════════════════════════════════════
#                             CONVENIENCE ALIASES
# ═══════════════════════════════════════════════════════════════════════════
build: local-build
test: local-test
clean: local-clean

# ═══════════════════════════════════════════════════════════════════════════
#                             ZIG STDLIB SCRAPING
# ═══════════════════════════════════════════════════════════════════════════
SCRIPTS_DIR := scripts
BINDINGS_JSON_DIR := scripts/output

.PHONY: scrape-all scrape-list scrape-clean

# Scrape a specific module (e.g., make scrape-time, make scrape-math)
scrape-%:
	@echo "Scraping std.$*..."
	$(MAKE) -C $(SCRIPTS_DIR) scrape-$*

# Scrape all stdlib
scrape-all:
	@echo "Scraping entire stdlib..."
	$(MAKE) -C $(SCRIPTS_DIR) scrape

# List scraped output files
scrape-list:
	@ls -la $(BINDINGS_JSON_DIR)/bindings_*.json 2>/dev/null || echo "No output files"

# Clean scraped files
scrape-clean:
	$(MAKE) -C $(SCRIPTS_DIR) clean

# ═══════════════════════════════════════════════════════════════════════════
#                             BINDING GENERATION
# ═══════════════════════════════════════════════════════════════════════════
GEN_BINDINGS := ./lib/gen_bindings/gen_bindings_cli.exe
GEN_OUTPUT_DIR := lib/bindings/gen
HAPL_STDLIB_DIR := std
LATEST_JSON := $(shell ls -t $(BINDINGS_JSON_DIR)/bindings_*.json 2>/dev/null | head -1)

.PHONY: gen-bindings gen-bindings-time gen-bindings-build
.PHONY: gen-stdlib gen-stdlib-time

# Build the generator
gen-bindings-build:
	@echo "Building binding generator..."
	dune build $(GEN_BINDINGS)

# Generate bindings for a specific module (e.g., make gen-bindings-time)
gen-bindings-%: gen-bindings-build
	@if [ -z "$(LATEST_JSON)" ]; then \
	  echo "No JSON files found. Run 'make scrape-$*' first."; exit 1; \
	fi
	@echo "Generating bindings for std.$* from $(LATEST_JSON)..."
	dune exec $(GEN_BINDINGS) -- $(LATEST_JSON) $* $(GEN_OUTPUT_DIR)

# Generate HAPL stdlib for a specific module
gen-stdlib-%: gen-bindings-build
	@if [ -z "$(LATEST_JSON)" ]; then \
	  echo "No JSON files found. Run 'make scrape-$*' first."; exit 1; \
	fi
	@echo "Generating HAPL stdlib for std.$* from $(LATEST_JSON)..."
	dune exec $(GEN_BINDINGS) -- $(LATEST_JSON) $* $(GEN_OUTPUT_DIR) $(HAPL_STDLIB_DIR)

# Generate all bindings from latest JSON
gen-bindings: gen-bindings-build
	@if [ -z "$(LATEST_JSON)" ]; then \
	  echo "No JSON files found. Run 'make scrape-all' first."; exit 1; \
	fi
	@echo "Generating all bindings from $(LATEST_JSON)..."
	@for mod in $$(cat $(LATEST_JSON) | grep -o '"[a-z_]*":' | tr -d '":'); do \
	  echo "  Generating std.$$mod..."; \
	  dune exec $(GEN_BINDINGS) -- $(LATEST_JSON) $$mod $(GEN_OUTPUT_DIR) || true; \
	done

# Generate all HAPL stdlib files from latest JSON
gen-stdlib: gen-bindings-build
	@if [ -z "$(LATEST_JSON)" ]; then \
	  echo "No JSON files found. Run 'make scrape-all' first."; exit 1; \
	fi
	@echo "Generating all HAPL stdlib files from $(LATEST_JSON)..."
	@for mod in $$(cat $(LATEST_JSON) | grep -o '"[a-z_]*":' | tr -d '":'); do \
	  echo "  Generating std.$$mod..."; \
	  dune exec $(GEN_BINDINGS) -- $(LATEST_JSON) $$mod $(GEN_OUTPUT_DIR) $(HAPL_STDLIB_DIR) || true; \
	done