# Goose build for haplc (ADR-0015, Goose rewrite G5). The Rust cargo
# targets are gone: the Goose compiler in src/ is the build product.
# (The legacy OCaml build lives in legacy/ocaml/Makefile.)

GOOSE ?= goose
PYTHON ?= python3
BUILD_DIR ?= target/goose

.PHONY: build test fmt clean run

build:
	$(GOOSE) build src/main.goose -o $(BUILD_DIR)/haplc

test: build
	cd tests-goose && $(GOOSE) build frontend_test.goose -o ../$(BUILD_DIR)/frontend_test && ../$(BUILD_DIR)/frontend_test
	$(PYTHON) ../research/goose-rewrite/diff_codegen.py
	$(PYTHON) ../research/goose-rewrite/driver_e2e.py

fmt:
	$(GOOSE) format src/main.goose src/haplc/*.goose

clean:
	rm -rf $(BUILD_DIR)

run: build
	./$(BUILD_DIR)/haplc $(ARGS)
