# HAPL Compiler (haplc)

Compiler for the **HAPL** (HOLY Abstractive Programming Language) - a meta-paradigm language focused on semantic correctness alongside computational correctness.

## Installation

### Dependencies
- OCaml 5.1+
- opam
- dune

### Debian Linux
```bash
sudo apt install opam
opam init
```

### Arch Linux
```bash
sudo pacman -S dune ocaml
opam init
```

### Build
```bash
make
sudo make install
```

### Windows
See: https://opam.ocaml.org/doc/Install.html#Windows
```bash
opam init 
opam install dune
dune build 
dune exec bin/main.exe
```

### Docker (Testing)
```bash
make CTR=docker ctr-test
```

---

### Overview

```mermaid
graph TB
    subgraph Frontend
        A[".hapl files"] --> B[HAPL Lexer/Parser]
        C[".zig files"] --> D[Zig Lexer/Parser]
        B --> E[HAPL Core AST]
        D --> F[Zig AST]
    end
    
    subgraph "Unified IR"
        E --> G[hapl_lower.ml]
        F --> H[zig_lower.ml]
        G --> I[HIR]
        H --> I
    end
    
    subgraph Backend
        I --> J[Optimizer]
        J --> K[translate.ml]
        K --> L[emit.ml]
        L --> M[Generated Zig]
        M --> N[zig build]
        N --> O["Binary"]
    end
```

## Compiler Pipeline

```
HAPL Source Code
    │
    ▼
┌─────────────────────────────────────────────────────────────────┐
│ PHASE 1: PREPROCESSOR                                           │
│ - Remove comments (#, ###, #d#)                                 │
│ - Handle static defines / macros                                │
│ - Normalize operators (|>>, <->, etc.)                          │
│ - Normalize unicode, validate UTF-8                             │
│ OUTPUT: Normalized source text                                  │
│ MODULE: lib/preprocessor/                                       │
└─────────────────────────────────────────────────────────────────┘
    │
    ▼
┌─────────────────────────────────────────────────────────────────┐
│ PHASE 2: LEXER                                                  │
│ - Tokenization: normalized text → tokens                        │
│ - Recognize keywords, identifiers, literals, operators          │
│ - Track source locations for error reporting                    │
│ OUTPUT: Token stream                                            │
│ MODULE: lib/parser/lexer.mll                                    │
└─────────────────────────────────────────────────────────────────┘
    │
    ▼
┌─────────────────────────────────────────────────────────────────┐
│ PHASE 3: PARSER (Menhir)                                        │
│ - Build Parsed Abstract Syntax Tree                             │
│ - Represent expressions, statements, abstractions               │
│ - Parse type annotations and contracts                          │
│ OUTPUT: Parsed AST (lib/parser/ast.ml types)                    │
│ MODULE: lib/parser/parser.mly                                   │
└─────────────────────────────────────────────────────────────────┘
    │
    ▼
┌─────────────────────────────────────────────────────────────────┐
│ PHASE 3.5: ELABORATION (Parsed AST → Core IR)          [NEW]   │
│                                                                  │
│ Key transformation:                                              │
│   • Atomic literals stay atomic: Int, Float, String, Bool, Null │
│   • All other expressions → AbsValue { of_type; repr }          │
│   • Names live in binders, not in expressions                   │
│                                                                  │
│ Core IR types:                                                   │
│   expr = Literal of literal located                             │
│        | AbsValue of abs_value located                          │
│                                                                  │
│   abs_value = { of_type: sem_ty; repr: abs_repr }               │
│                                                                  │
│ OUTPUT: Core IR with typed abstractions                         │
│ MODULE: lib/core/elaborate.ml, lib/core/core.ml                 │
└─────────────────────────────────────────────────────────────────┘
    │
    ▼
┌─────────────────────────────────────────────────────────────────┐
│ PHASE 4: SEMANTIC ANALYSIS                              [TODO]  │
│                                                                  │
│ 4.1 Type Inference & Classification                             │
│     - Infer types for all expressions                           │
│     - Classify: Primitive vs Abstraction                        │
│     - Build semantic type table                                 │
│                                                                  │
│ 4.2 Abstraction Validation                                      │
│     - Verify operation compatibility                            │
│       • Celsius + Celsius ✓                                     │
│       • Celsius + Fahrenheit ✗ (requires explicit cast)         │
│     - Check enhancement validity (25.0 |>> Celsius)             │
│     - Validate bidirectional transforms                         │
│                                                                  │
│ 4.3 Contract Analysis                                           │
│     - Analyze requires/ensures clauses                          │
│     - Attempt static proof                                      │
│     - Mark provable vs needs-runtime-check                      │
│                                                                  │
│ OUTPUT: Semantically-annotated Core IR                          │
└─────────────────────────────────────────────────────────────────┘
    │
    ▼
┌─────────────────────────────────────────────────────────────────┐
│ PHASE 5: AST OPTIMIZER (SEMANTIC-AWARE)                 [TODO]  │
│                                                                  │
│ - Constant folding (abstraction-aware)                          │
│ - Static cast evaluation                                        │
│ - Contract elimination (statically proven)                      │
│ - Abstraction unwrapping (for proven-safe code)                 │
│ - Dead code elimination                                         │
│                                                                  │
│ OUTPUT: Optimized Core IR                                       │
└─────────────────────────────────────────────────────────────────┘
    │
    ▼
┌─────────────────────────────────────────────────────────────────┐
│ PHASE 6: CODE GENERATION → ZIG                          [TODO]  │
│                                                                  │
│ - Generate Zig type definitions                                 │
│ - Generate function bindings (comptime/runtime)                 │
│ - Emit constants and comptime expressions                       │
│ - Emit runtime code with contract checks                        │
│ - Generate debug metadata                                       │
│                                                                  │
│ OUTPUT: Zig source code                                         │
│ MODULE: lib/codegen/zig_ast.ml                                  │
└─────────────────────────────────────────────────────────────────┘
    │
    ▼
┌─────────────────────────────────────────────────────────────────┐
│ PHASE 7: ZIG COMPILER (LLVM Backend)                            │
│ - Execute Zig comptime code                                     │
│ - Apply LLVM optimizations                                      │
│ - Generate machine code                                         │
│ OUTPUT: Native binary                                           │
└─────────────────────────────────────────────────────────────────┘
```

---

## Project Structure

```
lib/
├── parser/          # Lexer + Parser → Parsed AST
│   ├── ast.ml       # Parsed AST types
│   ├── lexer.mll    # ocamllex lexer
│   └── parser.mly   # Menhir grammar
├── core/            # Core IR (elaborated)
│   ├── core.ml      # Core IR types (Literal | AbsValue)
│   └── elaborate.ml # Parsed → Core transformation
├── preprocessor/    # Source normalization
└── codegen/         # Zig code generation

test/
├── parser/          # Parser tests
├── core/            # Core IR elaboration tests
└── preprocessor/    # Preprocessor tests
```

---

## Core IR Design

The Core IR separates atomic literals from abstraction values:

| Parsed AST | Core IR |
|------------|---------|
| `ELiteral (LitInt n)` | `Literal { value = LitInt n; loc }` |
| `ELiteral (LitFloat f)` | `Literal { value = LitFloat f; loc }` |
| `ELiteral (LitString s)` | `Literal { value = LitString s; loc }` |
| `ELiteral (LitBool b)` | `Literal { value = LitBool b; loc }` |
| `ELiteral LitNull` | `Literal { value = LitNull; loc }` |
| Everything else | `AbsValue { of_type; repr }` |

**Key invariant**: Names live in binder nodes (`binding`, `abstraction_decl`), not in expression nodes.

---

## Release Notes
 
### New in 0.2.0
- **Inline assembly support**
- **Zig Compiler Arguments (`ZGARGS`)**:
    - You can now pass arguments directly to the Zig backend via the `ZGARGS` environment variable.
    - Example: `ZGARGS="-target x86_64-freestanding" haplc kernel.hapl`
- **Installation**:
    - added `make install` (aliases `local-install`)
    - added `make ctr-install` (installs binary from container to `/usr/bin/haplc`)
- **VGA Kernel Example**:
    - Added `test/kernel/vga_kernel.hapl` demonstrating a bare-metal kernel writing to VGA memory.
- **Fixes**:
    - Fixed parser precedence for pipe `|` operators.
    - Fixed `comptime const` emission in Zig backend.
    - Added `make ctr-install` support for system-wide installation via docker.

---

## License

See LICENSE file.
