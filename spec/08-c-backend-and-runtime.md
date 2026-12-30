# 8. C Backend, Runtime & ABI

Status: implemented (2026-12-29) — ADR-0005 ratified; one C translation unit per module under a common header (see §8.1).

## 8.1 Output contract

- One `.c`/`.h` pair per compilation (v1: merged modules, see §6.1
  limitation) + `hapl_runtime.{c,h}` (checked arithmetic,
  bounds, `hapl_fail`, minimal memory helpers). C17, ISO mode (`-std=c17`),
  no GNU extensions, no `__int128`, no statement expressions, no `typeof`.
- Deterministic: same input ⇒ byte-identical output (sorted declarations,
  no timestamps, relative paths in `#line`).
- Readable/inspectable: `#line <n> "<relpath>"` per statement group plus
  `/* module.fn @ file:line:col */` comments. One HAPL statement ≈ one C line group.
- `--emit-c <dir>` emits C without invoking a C compiler. `build` then compiles
  via a user-selectable toolchain (`--cc clang|gcc|cl`, default: discover `cc`),
  honouring `-O0/-O2/-Os`, debug info, and sanitizer flags in dev profile.

## 8.2 Representations (normative)

| HAPL | C representation |
|---|---|
| `Int8…Int64, UInt8…UInt64` | `int8_t…uint64_t` |
| `ISize / UIntSize` | `intptr_t / uintptr_t` |
| `Float32 / Float64` | `float / double` |
| `Bool` | `bool` (`<stdbool.h>`) |
| `Char` | `uint32_t` (Unicode scalar) |
| opaque `T of R` | `typedef struct { R v; } T;` (+ per-type `make`/op functions) |
| struct | `struct <Mod>__<Name> { … }` declaration-order fields (unless `repr(C)`, same rule) |
| enum | tagged struct `{ uint32_t tag; union { payloads… } }`; recursive payloads via pointer into region |
| `[T; N]` | `T name[N];` inside containing struct / local array |
| `[T]` slice | `struct { T* ptr; uintptr_t len; }` |
| `String` | `struct { char* ptr; uintptr_t len; uintptr_t cap; }` (UTF-8, not NUL-assumed) |
| `Optional[T]` | tagged struct (tag + payload) — `repr(transparent)` not assumed |
| `Result[T,E]` | tagged struct (tag 0=Ok payload T slot, 1=Err payload E slot) |
| closure | fat struct `{ void* env; Ret (*fn)(void* env, Args…); }` |
| function (top-level) | plain C function; env may be NULL |
| `Vec[T]` | slice + capacity (stdlib header struct) |

Symbol mangling: `hapl__<module-path-escaped>__<name>` (+ instantiation suffix for
monomorphised generics, e.g. `hapl__app__min_of__Int64`). Names colliding with C
keywords or runtime symbols get a suffix; the mangler is total (no escaping holes).

Layout and linkage (normative summary; details §6.4): the shipped
layout model is LP64 (8-byte pointers/sizes, `String`/`Vec` = 24-byte
fat structs, slices/closures = 16, enums = tag+union mirroring
emission). `sizeof`/`alignof`/`offsetof` intrinsics constant-fold to
this model at run positions and emit real `sizeof`/`_Alignof`/
`offsetof` expressions inside `_Static_assert` (emitted for every
HAPL `static_assert` in its module file), so the C compiler checks
the assert against the actual target ABI. Linkage: `pub` non-generic
functions and externs are emitted with external linkage and declared
in the common header (stable `hapl__<name>` symbols — the v1 C ABI);
plain non-pub functions, generic instantiations, and call-site adapters are `static` (prototypes only in their defining module's header); methods, lambdas, operator implementations, comparison helpers, and env adapters use external linkage for cross-module linking but are not stable ABI.

## 8.3 Arithmetic & safety lowering

- All safe-code integer ops go through `static inline` checked helpers in
  `hapl_runtime.h` (portable unsigned implementations): add/sub/mul/div/mod/shifts
  with overflow, div-by-zero, `INT_MIN/-1`, and shift-range checks → `hapl_fail`.
  Bare ops only where Tier-1 proof (04) discharges the range, with a C comment
  citing the proof site. Unsigned "wrapping" ops use the explicitly named helpers.
- Bounds checks on indexing/slicing likewise; proven-in-range ⇒ bare access + comment.
- Evaluation order: statement temporaries in HAPL order (§3.4); no reliance on C
  sequencing. No `restrict`, no aliasing assumptions, no type-punning casts
  (byte access via `unsigned char` copies / `memcpy`).
- `_Static_assert` layout guards per target for `repr(C)` types and enum tags;
  platform ABI differences beyond these guards are implementation-defined (§8.5).

## 8.4 Runtime & failure

`hapl_fail(span_id, kind)` is the single failure hook: hosted builds `abort()`
after printing the diagnostic; freestanding builds call an embedder-supplied
function (default: infinite loop) — no libc dependency in core runtime code.
Core runtime depends only on `<stddef.h> <stdint.h> <limits.h> <stdbool.h>` and
self-supplied `memcpy/memset/memmove` when libc is absent (compilers may still
emit those calls). Default allocator: bump arena over a user/static buffer;
hosted layer may wrap `malloc` behind the same allocator vtable. No exceptions,
no `setjmp/longjmp`, no `printf` in core. Comptime never appears in C (03 §6.3).

## 8.4a Allocator interface, trap handler, nostdlib linking

The runtime C ABI (`hapl_runtime.h`) exports an explicit allocator
interface: `hapl_set_allocator(alloc, free, ctx)` /
`hapl_reset_allocator()`. When installed, `hapl_alloc`, string buffers,
vec buffers, argv buffers, and thread boxes route through it; the
slab/arena substrate is the default allocator itself. Allocation
failure (NULL return) traps through `hapl_fail` (spec §5.5).

`hapl_set_trap_handler(fn, ctx)` installs the trap handler invoked by
`hapl_fail` with a borrowed `hapl_String` view of the message (no
allocation in the trap path; handlers must not retain or free it). If
the handler returns, the default action (hosted abort, freestanding
halt) still runs. From HAPL the handler is installed with
`std/trap.set_trap_handler`.

Driver linking: `--freestanding` compiles the runtime with
`-DHAPL_FREESTANDING` (bump arena, no libc I/O calls; the freestanding
runtime object must reference only compiler-emitted
memcpy/memmove/memset/strlen-class symbols — this is test-enforced).
`--nostdlib` additionally links without the default C runtime
(gcc/clang `-nostdlib`, MSVC `/NODEFAULTLIB`), for kernel-style linking; on Mach-O arm64 the generated code provides a `start` entry shim (calls `main`, then the exit syscall) under `HAPL_NOSTDLIB_ENTRY`, while ELF x86_64/aarch64 targets use a generated `_start` shim (other ELF archs require an embedder-supplied `_start`). Linking is driven from the emitted C (`--emit-c`) or a custom link step; it skips `-lm` and `-pthread` on the gcc path and disables stack-protector/clash-protection/builtin synthesis in freestanding mode.

Pointer/volatile/asm lowering (inside `unsafe` only, spec §5.7a):
`&place`/`&mut place` emit `&(place)`; plain deref loads emit `(*p)`;
stores emit `(*p = v)`; volatile accesses emit
`(*(volatile T*)p)` / `(*(volatile T*)p = v)` so optimisers cannot
elide or merge MMIO; pointer arithmetic emits plain C pointer
arithmetic (element scaling is C's). Inline assembly emits GNU-style
`__asm__ volatile("..." :: "r"(...) : "memory")` — gcc/clang targets
only; MSVC `cl` accepts the surrounding C but not GNU asm syntax.

Atomics/TLS/callback lowering (spec §5.8): atomic operations emit
GCC/Clang `__atomic_load_n` / `__atomic_store_n` /
`__atomic_fetch_add` / `__atomic_compare_exchange_n` (strong) /
`__atomic_thread_fence` with `__ATOMIC_*` ordering constants — MSVC
`cl` does not provide these builtins and atomic programs are
gcc/clang-only in v1. `thread_local` globals emit C11 `_Thread_local`
(extern declarations and definitions). Capture-free function values
passed to plain-convention extern callbacks lower to the raw function
pointer (`.fn` field); env-first conventions (thread spawn, trap
handler) pass `(env, fn)` pairs. `hapl_cpu_id` defaults to 0 and is
weak-overridable on ELF/Mach-O targets.

Compact references lower to `hapl_compact_from_ptr` /
`hapl_compact_to_ptr` runtime calls (32-bit offset representation;
`CompactPtr[T]` is a `uint32_t` opaque wrapper). Data stacks lower
to `hapl_datastack_*` runtime calls over a caller buffer.
Stack-usage reporting (§5.9) is compiler-side only and emits no code.

## 8.5 Implementation-defined behaviour (honest list)

Struct passing/return conventions and `long` width vary by ABI — mitigated by
fixed-width types and asserts, not eliminated. Float formatting in `Display`
(stdlib) follows a documented shortest-round-trip algorithm, platform-independent.
`ISize`/`UIntSize` widths follow the target pointer width. Hash iteration order
(stdlib) is unspecified unless a sorted container is used. Anything not listed
here and not defined in §2–§7 is a spec bug to be filed, not a freedom to exploit.
