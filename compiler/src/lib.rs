//! HAPL compiler — Rust implementation (new, active development).
//!
//! Architecture (ADR-0007): a single crate to start; modules are split by
//! compiler phase, not by crate, until a measured need appears.
//!
//! Pipeline target (spec task `language-identity-spec`):
//! source management -> lexing -> parsing -> name resolution ->
//! HLIR -> type inference/checking -> semantic analysis ->
//! contract verification -> memory analysis -> MLIR -> C codegen.
//!
//! This skeleton provides the phase-independent foundations only:
//! source spans/files, string interning, and the structured diagnostic
//! record (ADR-0006) with its JSON renderer. No language semantics yet.

pub mod allocfree;
pub mod ast;
pub mod cgen;
pub mod check;
pub mod contracts;
pub mod diagnostic;
pub mod fmt;
pub mod hlir;
pub mod interner;
pub mod lexer;
pub mod lint;
pub mod loader;
pub mod lsp;
pub mod memory;
pub mod mlir;
pub mod parser;
pub mod pipeline;
pub mod resolve;
pub mod span;
pub mod stackuse;
pub mod ty;
