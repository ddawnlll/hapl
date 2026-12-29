# Metaprogramming

v1 has a deliberately small compile-time subset and no user macros:

- `comptime` blocks evaluate an expression at compile time where the
  checker can fold it (spec §2, §4 Tier 0/1).
- Generic abstractions are monomorphised per concrete instantiation;
  there is no macro expansion, quotation, or staged evaluation.

Programs that need code generation should generate HAPL source with an
external tool and compile the result; the compiler itself does not
rewrite user token streams (the legacy token-rewriting preprocessor
was removed with the OCaml compiler).
