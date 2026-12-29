# ADR-0001: One declaration form; reduced pipes; no token-rewriting preprocessor

Status: implemented (2026-12-29) — Syntax A adopted via spec/candidate-evaluation.md; parser+formatter in compiler/src/parser.rs and fmt.rs; conformance: tests/frontend.rs (corpus parse).

## Context

Legacy HAPL has ≥5 entry-point idioms and 4 overlapping declaration concepts
(`abstraction`, `bind abstraction`, `function`, `lambda`) plus `of`/`which`/`with`,
ten pipe spellings with reversed variants and reversed assignments (`=+` …), and a
preprocessor that rewrites operators/macros before lexing (audit §4.7, §5). Two Menhir
grammars accumulated ~100 shift/reduce conflicts resolved arbitrarily (tracked
`build_output.txt`). Docs grammar and parser grammar describe different languages.

## Decision (proposed)

- Exactly one top-level declaration form for values, functions, and types, with
  modifiers (`pub`, `mut`, `static`?) rather than distinct keywords per concept.
  `which` (exhaustive construction) and `with` (partial update) survive as
  construction/update operators inside that form, not as declaration syntax.
- One primary composition operator `|>`; at most one additional semantic pipe is
  permitted, and only if the candidate corpus shows a real readability win.
  All other legacy pipes (`|->`, `|>>`, `|=>`, `|>=`, `<->`, reversed forms,
  reversed assignments) are removed; their jobs become named functions,
  explicit conversions (ADR-0002), and ordinary assignment.
- No preprocessor stage. Comments and strings are lexer concerns. Compile-time
  computation is a language/`comptime` mechanism over the AST, never token rewriting,
  so source ↔ AST ↔ formatter round-trips faithfully.
- Parser: hand-written recursive descent + Pratt expression parsing in Rust
  (recoverable errors, no LALR conflict-by-fiat). Final confirmation in task 3.

## Alternatives rejected

Preserving legacy syntax for compatibility (goal contract subordinates it to coherence);
keeping the full pipe family (each spelling is a chance for agents/humans to err);
LALR grammar (conflict history above).

## Consequences

Migration is breaking by design; legacy examples become corpus inputs to translate,
not a compatibility target. Formatter/LSP/syntax highlighting all derive from one grammar.
