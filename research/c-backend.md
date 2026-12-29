# HAPL C11/C17 Backend: Precedents, UB Pitfalls, and a Minimal Position

**Scope.** HAPL (Rust frontend) emits readable, portable C17 that any conforming
GCC/Clang/MSVC can compile, hosted or freestanding. Contracts (`requires`/`ensures`)
are checked by generated calls to a tiny runtime, never by C preprocessor tricks.


## 1. What precedents actually show (observation)

- **Nim** compiles via C by default [1][2], but its docs call the old C generator
  ~8,000 lines of "crufty" code [2]. Strings carry length **plus** NUL so `cstring`
  conversion is O(1) [3] — a deliberate interop tax.
- **Hare is not a C backend:** it targets QBE with a libc-free runtime [4][5].
- **Zig's CBE is a bootstrap aid, not a portable product:** recent work fixes MSVC
  layout mismatches [6], macro/intrinsic name collisions [7], TLS handling without
  libc [8], and 128-bit switches MSVC (no `__int128`) cannot compile [9].
- **V defaults to `gnu11`** [10]; its `-cg` mode keeps generated C with C line
  numbers for debuggers [11].
- **Cython** generates C inseparable from CPython's ABI [12] — "compile to C,
  inherit a host runtime," the opposite of freestanding.
- **chibicc** emits x86-64 assembly directly [13]: it teaches codegen structure,
  not safe C emission under UB rules.

*Inference:* surviving C-targeting compilers accept either a large generated-code
burden (Nim, Zig CBE) or a host runtime (Cython). HAPL budgets for the former, refuses the latter.

## 2. Undefined-behavior pitfalls, and the fix (CERT C + C11 clauses)

C11 is ISO/IEC 9899:2011 [14]; CERT C rules below restate its UB clauses.

| Hazard | Rule / clause | Required emission |
|---|---|---|
| Signed overflow | CERT INT32-C: signed overflow is UB; guards can be optimized away [15] | Safe HAPL **never** emits a bare signed `+ - *` on values not proven in-range by contracts. Emit checked helpers (see §3). |
| Div/mod by zero; `INT_MIN / -1` | INT33-C; C11 §6.5.5: quotient unrepresentable ⇒ UB for both `/` and `%` [16] | Guard `b==0` and `(a==INT_MIN && b==-1)` before any `/`/`%`, including `% -1` with `INT_MIN`. |
| Shifts | INT34-C: negative or `>= width` shift, and left-shift of negative/overflowing signed, is UB [17] | Reject at compile time if const; else runtime-check count (`0<=n<width`) and signed-left-shift representability; widen to unsigned internally. Note C integer promotions: `i8/i16` ops promote to `int`. |
| Unsequenced side effects | EXP30-C: do not depend on evaluation order [18] | Lower HAPL's defined order to one side effect per C statement, into fresh temps (`t001=…;`). Function arguments are evaluated into locals left-to-right first. Cost: more named temps, slightly worse `-O0` code — accepted. |
| Strict aliasing | EXP39-C; C11 §6.5¶7 effective-type rules [19]; GCC `-fstrict-aliasing` assumes them at `-O2+` [20] | Access objects only through their declared type. Type-punning via `memcpy` in/out (own runtime), never cast-punning. Do not emit `restrict` unless HAPL proves non-aliasing; **not** `-fno-strict-aliasing` (GCC notes it covers only part of the rules [20]). |
| Alignment | EXP36-C: never cast to a more strictly aligned pointer type [21] | `_Alignof`/`_Alignas` (C11) on fat structs/unions and allocations; unaligned loads/stores (packed input, FFI buffers) go through `memcpy` helpers. |
| Uninitialized reads | EXP33-C; C11 §6.7.9 [22] | Zero-initialize aggregates (generated `memset` via runtime) before filling tagged unions/structs; never emit a read of an inactive union member. |
| Struct layout / ABI | Sizes, padding, bit-field layout are implementation-defined (C11 §6.7.2.1, §6.2.7); Zig CBE hit exactly this on MSVC [6] | No bit-fields in any HAPL-visible/FFI layout. Emit `_Static_assert(sizeof(T)==N)`, `offsetof`, `_Alignof` per target profile so a wrong ABI fails compilation loudly instead of corrupting silently. MSVC needs `/std:c11` or `/std:c17` (pre-16.8 MSVC C is essentially C89 + extensions) [23]. |

### Representation

- **Tagged unions (pattern matching targets).** Emit
  `struct { uint32_t tag; union { …payload structs… } as; }`, fully zeroed first,
  tag written before payload, payload read only after tag check. *Cost:* worst-case
  payload size + padding (often 8–16 B overhead) — unavoidable in portable C;
  **reject** pointer-tagging/NaN-boxing (alignment and aliasing hazards, non-portable).
- **Closures.** Emit `{ fn_ptr; env_ptr; }` fat pairs (Nim's model [3]). They are
  *not* C function pointers: C callbacks receive only a plain function pointer, so
  interop needs a trampoline + `void* userdata` shim generated per callback site.
  Escaping environments must have explicit lifetime (caller-provided arena/region
  or documented heap owner) — without a GC, a silently heap-allocated closure leaks
  or dangles. **Reject** nested-function/trampoline-code generation.
- **Strings/slices.** Fat structs `{ const uint8_t *ptr; size_t len; }` by value
  (ptr+len is 16 B on LP64, copied freely). *Not* NUL-terminated unless the HAPL
  type guarantees it (an explicit subtype), so C interop needs a checked
  `hapl_cstr()` helper or a copy. String literals become `static const` arrays.
- **Generics.** Monomorphise in Rust: one concrete C type/function per instantiation,
  names mangled `hapl__<module>__<type>__<instantiation-hash>` with a reserved
  `hapl__` prefix and collision escape (Zig had to add exactly such a system [7]).
  **Reject** `_Generic`/macro-generics in emitted C: opaque to agents, uneven MSVC
  support history [23].

## 3. Arithmetic helpers, panic, and what to avoid

*Recommendation.* Ship `hapl_runtime.h` with `static inline` checked wrappers per
width/signedness (`hapl_add_i64(a,b,*out)->bool`, div/shift guards above), implemented
with unsigned arithmetic and pre-range checks portably — **not** `__builtin_*_overflow`
(GNU/Clang only) and **not** `-fwrapv`, which MSVC lacks and which changes semantics
globally. Contract/panic failure calls `hapl_fail(span_id)`; hosted builds map it to
`abort()`, freestanding builds to a supplied hook or an infinite loop. **Reject**
`setjmp/longjmp` for contracts/panics: non-local exit interacts badly with unsequenced
side effects, `volatile` rules, and agent readability, and it is unavailable/awkward
freestanding. Comptime evaluation happens entirely in the Rust frontend; emitted C
contains only constants and `_Static_assert`s — no preprocessor metaprogramming.

*Costs/failure modes.* Checked arithmetic costs a branch per op (noticeable in pure-
arithmetic pipelines at `-O0` if helpers don't inline); monomorphisation worsens C
compile times (bounded by one `.c`+`.h` per module). Test hardest: integer-promotion
surprises and `INT_MIN/-1` on `%`.

## 4. Debug info, sanitizers, warnings, freestanding

- Emit `#line <n> "<relative-path>"` before each statement group (sanitized,
  relative paths for reproducibility) plus `/* module.fn @ file:line */` comments:
  generated C stays inspectable, one statement per line [11].
- CI matrix: GCC and Clang with `-std=c17 -Wall -Wextra -Werror -Wpedantic
  -fsanitize=undefined,address -fno-sanitize-recover=all` (UBSan catches signed
  overflow, bad shifts, misaligned/null derefs [24]); MSVC with `/std:c17 /W4 /WX`.
  UBSan is a *test* oracle — production never relies on it, and MSVC has no equivalent,
  so helpers must be correct by construction, not sanitizer-proven on one compiler.
- Freestanding: depend only on `<stddef.h> <stdint.h> <limits.h> <stdbool.h>` [25]
  plus our own runtime (`memcpy/memset/memmove` supplied by us when libc is absent,
  since compilers may still emit calls), embedder allocator, no `printf`/`malloc`
  in core code. **Reject** GNU extensions (`__int128`, `typeof`, statement
  expressions, `__builtin_trap`) [7][8][9].

## 5. Minimal position (recommendation) and rejected alternatives

1. One `.c`/`.h` per HAPL module + `hapl_runtime.{c,h}`; C17, ISO mode only.
2. Checked-arithmetic and bounds helpers for all safe-mode ops; bare signed ops only
   where contracts statically prove range (and then with a comment citing the proof).
3. Temps-per-statement lowering; defined evaluation order; no `restrict`, no cast-punning.
4. Tagged-union struct, fat closure, fat slice/string as §2; no bit-fields, no pointer tagging.
5. Monomorphised generics, `hapl__` mangling, `_Static_assert` layout guards per target.
6. `hapl_fail` hook instead of `setjmp`; comptime in Rust only.
7. `#line` + human-readable comments; GCC/Clang sanitizer CI, MSVC `/std:c17 /WX` CI.
8. Freestanding-first runtime; hosted libc optional.

*Rejected:* relying on `-fwrapv`/`-fno-strict-aliasing` (non-portable, partial);
GNU dialect by default (V's path [10]); QBE/other backend (Hare's path [4], out of
scope); single-file amalgamation (compile-time and agent-navigation costs, forfeits
incremental C builds). *Residual risk (inference):* even strict C17 subsetting leaves
ABI differences (struct passing, `long` width) — mitigated, not eliminated, by the
`_Static_assert` guards and by never exposing HAPL layouts across FFI without an
explicit `repr(C)`-style opt-in.

## Sources

1. Nim Compiler User Guide — https://nim-lang.org/docs/nimc.html
2. Nim Backend Integration — https://nim-lang.org/docs/backends.html
3. Nim Manual (string/closure representation) — https://nim-lang.org/docs/manual.html
4. Hare FAQ (QBE backend, no libc dependency) — https://harelang.org/documentation/faq.html
5. Hare packaging (POSIX C11 host requirement) — https://harelang.org/documentation/install/packaging.html
6. Zig issue #31576, C backend incorrect type layouts for MSVC — https://codeberg.org/ziglang/zig/issues/31576
7. Zig PR #17824, CBE macro/intrinsic name collisions — https://github.com/ziglang/zig/pull/17824
8. Zig PR #14469, CBE TLS/linksection without libc — https://github.com/ziglang/zig/pull/14469
9. Zig PR #24575, avoiding >64-bit switches for MSVC/`__int128` absence — https://github.com/ziglang/zig/pull/24575
10. V documentation, selecting the C standard (`gnu11` default) — https://docs.vlang.io/the-default-compiler.html
11. V documentation, debugging with generated C line numbers — https://docs.vlang.io/debugging.html
12. Cython docs, source files and compilation (`.pyx`→`.c`→`.so`) — https://docs.cython.org/en/latest/src/userguide/source_files_and_compilation.html
13. chibicc repository (direct x86-64 assembly codegen) — https://github.com/rui314/chibicc
14. ISO C11 draft N1570 (WG14) — https://www.open-std.org/jtc1/sc22/wg14/www/docs/n1570.pdf
15. CERT C INT32-C — https://cmu-sei.github.io/secure-coding-standards/sei-cert-c-coding-standard/rules/integers-int/int32-c/
16. CERT C INT33-C — https://cmu-sei.github.io/secure-coding-standards/sei-cert-c-coding-standard/rules/integers-int/int33-c/
17. CERT C INT34-C — https://cmu-sei.github.io/secure-coding-standards/sei-cert-c-coding-standard/rules/integers-int/int34-c/
18. CERT C EXP30-C (evaluation order) — https://cmu-sei.github.io/secure-coding-standards/sei-cert-c-coding-standard/rules/expressions-exp/exp30-c/
19. CERT C EXP39-C (effective type/aliasing) — https://cmu-sei.github.io/secure-coding-standards/sei-cert-c-coding-standard/rules/expressions-exp/exp39-c/
20. GCC Optimize Options (`-fstrict-aliasing`, `-fno-strict-aliasing`) — https://gcc.gnu.org/onlinedocs/gcc/Optimize-Options.html
21. CERT C EXP36-C (alignment casts) — https://cmu-sei.github.io/secure-coding-standards/sei-cert-c-coding-standard/rules/expressions-exp/exp36-c/
22. CERT C EXP33-C (uninitialized memory) — https://cmu-sei.github.io/secure-coding-standards/sei-cert-c-coding-standard/rules/expressions-exp/exp33-c/
23. Microsoft Learn, `/std` (C11/C17 in MSVC ≥ VS2019 16.8) — https://learn.microsoft.com/en-us/cpp/build/reference/std-specify-language-standard-version?view=msvc-170
24. Clang UndefinedBehaviorSanitizer documentation — https://clang.llvm.org/docs/UndefinedBehaviorSanitizer.html
25. GCC Standards documentation (freestanding required headers) — https://gcc.gnu.org/onlinedocs/gcc/Standards.html
