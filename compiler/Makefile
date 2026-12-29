# Thin wrappers around cargo for the Rust haplc.
# (The legacy OCaml build lives in legacy/ocaml/Makefile.)

.PHONY: build test fmt clippy clean run

build:
	cargo build

test:
	cargo test

fmt:
	cargo fmt

clippy:
	cargo clippy --all-targets -- -D warnings

clean:
	cargo clean

run:
	cargo run -- $(ARGS)
