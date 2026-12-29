# HAPL — HOLY Abstractive Programming Language

A meta-paradigm programming language focused on **semantic correctness alongside
computational correctness**, together with its compiler, standard library,
documentation, website, and editor support — all in one monorepo.

HAPL code is built around *abstractions* with semantic types and contracts, so
that values carry meaning the compiler can check (for example, a `Celsius`
should not silently be added to a `Fahrenheit`). The compiler is written in
OCaml and generates Zig, which is then built into a native binary.

> **Status:** early / experimental. The compiler is at version `0.2.0`
> (`haplc --version`); APIs, syntax, and the standard library may change.

- Compiler deep-dive: [`compiler/README.md`](compiler/README.md)
- Language documentation: [`docs/`](docs/)
- Repository: [github.com/ddawnlll/hapl](https://github.com/ddawnlll/hapl) ·
  [codeberg.org/dawn_ll/hapl](https://codeberg.org/dawn_ll/hapl)

## Example

Auto-imported `print` from the standard library (`compiler/std/print.hapl`):

```hapl
from "std/print" use println

pub abstraction main of lambda():
    println("Hello")
```

Compiling and running it (see [Getting started](#getting-started)):

```bash
cd compiler
dune exec bin/main.exe -- ../your-file.hapl --run
```

More examples live in [`compiler/test/general/`](compiler/test/general/)
(match, lambdas, functions, sets) and in the
[language docs](docs/docs/basics/hello-world.md).

## Highlights

- **Abstractions & semantic types** — named abstractions such as `Celsius` /
  `Fahrenheit` whose operations are validated; incompatible mixing requires an
  explicit cast (`compiler/lib/core/semantic_types.ml`,
  `compiler/lib/core/sem_ty.ml`).
- **Contracts** — `requires` / `ensures` clauses analysed alongside types
  (`compiler/lib/core/contract.ml`).
- **Pipeline operators** — `|>`, `<|`, `|>>`, `<->`, … for composing
  transformations (`compiler/lib/preprocessor/operator_normalizer.ml`).
- **Match & lambdas** — `match … | pattern -> …`, multi-parameter lambdas.
- **Zig code generation** — the compiler emits Zig source and invokes the Zig
  toolchain; extra flags can be passed through with
  `ZGARGS="-target x86_64-freestanding" haplc kernel.hapl`.
- **Zig interop / bindings** — generated bindings for parts of the Zig standard
  library (`compiler/lib/bindings/`, `compiler/lib/gen_bindings/`), plus a
  standard library written in HAPL (`compiler/std/`: `prelude`, `print`,
  `math`, `time`, `collections`, `buffer`, `result`, `string_util`,
  `allocators`, `platform`, `builtins`, `mstring`).
- **Bare-metal example** — a VGA kernel written in HAPL
  (`compiler/test/kernel/vga_kernel.hapl`).

## Monorepo layout

| Path | What it is | Stack | Published to (Codeberg subtree) |
| --- | --- | --- | --- |
| [`compiler/`](compiler/) | The `haplc` compiler + HAPL standard library + tests | OCaml 5.1+, Dune, Menhir, ocamllex; emits Zig | `dawn_ll/haplc` |
| [`docs/`](docs/) | Language documentation site | VitePress | `dawn_ll/holy-apl-docs` |
| [`website/`](website/) | Project landing website | React 19, TypeScript, Vite, Tailwind CSS | `dawn_ll/holy-apl-website` |
| [`vscode/`](vscode/) | VS Code extension: syntax highlighting + editor config for `.hapl` | TextMate grammar, `language-configuration.json` | `dawn_ll/hapl-vscode` |
| [`scripts/`](scripts/) | Monorepo maintenance: `sync.sh` / `pull.sh` (git-subtree push/pull of each component) | Bash | — |
| [`.woodpecker/sync-repos.yml`](.woodpecker/sync-repos.yml) | CI that subtree-pushes every component on pushes to `main` | Woodpecker | — |

Each component also keeps its own README where useful
([compiler](compiler/README.md), [docs](docs/README.md),
[vscode](vscode/README.md)); this root README is the map of the whole project.

## How the compiler works

```mermaid
graph TB
    subgraph Frontend
        A[".hapl files"] --> B["Preprocessor → Lexer → Parser"]
        C[".zig files"] --> D["Zig lexer / parser"]
        B --> E["HAPL AST"]
        D --> F["Zig AST"]
    end
    subgraph "Unified IR"
        E --> G["Elaborate to Core IR"]
        F --> H["zig_lower"]
        G --> I["HIR"]
        H --> I
    end
    subgraph Backend
        I --> J["Optimise"]
        J --> K["Translate / emit"]
        K --> L["Generated Zig"]
        L --> M["zig build"]
        M --> N["Native binary"]
    end
```

Pipeline (`compiler/bin/main.ml` drives the phases):

1. **Preprocessor** (`compiler/lib/preprocessor/`) — comment stripping
   (`#`, `###`, `#d#`), static defines/macros, operator + Unicode normalisation.
2. **Lexer / parser** (`compiler/lib/parser/`) — ocamllex lexer and Menhir
   grammar producing the parsed AST; a parallel Zig front-end lives in
   `compiler/lib/parser/zig/`.
3. **Elaboration** (`compiler/lib/core/elaborate.ml`) — parsed AST → Core IR.
   Atomic literals stay `Literal`; everything else becomes a typed
   `AbsValue { of_type; repr }`. Names live in binders, not expressions.
4. **Semantic analysis** (`compiler/lib/core/`) — type inference/checking,
   semantic-type validation, contract analysis, diagnostics and warnings.
5. **Lowering / optimisation** (`lower.ml`, `hir.ml`, `optimize.ml`) — Core IR → HIR.
6. **Code generation** (`compiler/lib/codegen/`) — HIR → Zig source
   (`translate.ml`, `emit.ml`, `zig_lower.ml`), then the Zig compiler produces
   the binary.

Full detail, including the Core IR design, is in
[`compiler/README.md`](compiler/README.md).

## Getting started

### Prerequisites

| Component | Needs |
| --- | --- |
| `compiler/` | OCaml ≥ 5.1, `opam`, Dune ≥ 3.17 (deps: Menhir, Yojson, UUTF, UUNF; Alcotest for tests). Zig 0.15.1 to build/run generated programs — the provided Dockerfile installs it. |
| `docs/` | Bun (per `docs/README.md`) |
| `website/` | Node.js + Yarn (`website/yarn.lock`) |
| `vscode/` | VS Code ≥ 1.107.0 |

### Compiler

```bash
cd compiler

# Install dependencies into your opam switch
opam install . --deps-only --with-test   # installs everything in dune-project

# Build
make build                               # alias: dune build

# Run the compiler on a file
dune exec bin/main.exe -- path/to/file.hapl
make run ARGS="path/to/file.hapl --run"  # compile (and run)

# Tests
make test                                # dune runtest
make test-parser                         # or test-lexer / test-preprocessor /
                                         #     test-haplc / test-codegen
VERBOSE=1 make test                      # verbose Alcotest output

# Containerised build/test (Docker or Podman)
make ctr-test                            # CTR=docker to force Docker
make CTR=docker ctr-test

# Install system-wide: /usr/bin/haplc + stdlib in /usr/lib/haplstd
make install                             # local (opam), or:
make ctr-install                         # build in container, install to /usr/bin
```

Useful `haplc` flags (run `haplc --help` for the full list):

| Flag | Effect |
| --- | --- |
| `-o <file>` | Output file name |
| `--run` | Compile and run immediately |
| `--emit-zig` | Emit Zig source only |
| `-O` / `--optimize` | Enable optimisations |
| `-da`, `-dc`, `-do`, `-dty`, `-dh` | Dump AST / Core IR / optimised IR / types / HIR |
| `--stdpath <path>` | HAPL standard-library path (default `/usr/lib/haplstd`) |
| `ZGARGS=…` (env) | Extra arguments forwarded to the Zig backend |

On Windows, use opam's Windows setup and `dune build` /
`dune exec bin/main.exe` directly — see [`compiler/README.md`](compiler/README.md).

### Documentation site

```bash
cd docs
bun install
bun docs:dev        # VitePress dev server (docs:build / docs:preview also available)
```

### Website

```bash
cd website
yarn install
yarn dev            # Vite dev server; also: yarn build, yarn lint, yarn preview
```

### VS Code extension

Open [`vscode/`](vscode/) in VS Code and run the extension from there
(extension host / F5). It contributes the `.hapl` language definition and a
TextMate grammar (`vscode/syntaxes/hapl.tmLanguage.json`) covering keywords
(`abstraction`, `bind`, `lambda`, `function`, `requires`, `ensures`, `match`),
pipeline operators, and `#` / `###` / `#d#` comments. See
[`vscode/README.md`](vscode/README.md).

## Repository structure

```
.
├── compiler/        # haplc (OCaml) + std/ (HAPL stdlib) + test/
│   ├── bin/         # CLI frontend (main.ml)
│   ├── lib/
│   │   ├── preprocessor/   # normalisation, comments, macros
│   │   ├── parser/         # lexer (lexer.mll), Menhir grammar (parser.mly), Zig front-end
│   │   ├── core/           # Core IR, elaboration, infer/typecheck, contracts,
│   │   │                   #   semantic types, HIR lowering, optimiser
│   │   ├── codegen/        # HIR → Zig (translate, emit, zig_lower)
│   │   ├── bindings/       # Zig stdlib bindings used by generated code
│   │   └── gen_bindings/   # binding generator (Zig stdlib scrape → OCaml/HAPL)
│   ├── std/         # HAPL standard library (.hapl + print.zig)
│   └── test/        # preprocessor / lexer / parser / haplc / codegen /
│                    #   core unit tests, general + std .hapl tests, kernel example
├── docs/            # VitePress documentation (docs/docs/ = content)
├── website/         # React + TypeScript + Vite landing site
├── vscode/          # VS Code extension (TextMate grammar + language config)
├── scripts/         # sync.sh / pull.sh — subtree sync of the components
└── .woodpecker/     # CI: subtree-push each component on push to main
```

## Developing in this monorepo

The four components are also published as standalone repositories on Codeberg
(by `git subtree push --prefix=<dir> …`, see [`scripts/sync.sh`](scripts/sync.sh)):

- `compiler/` → `dawn_ll/haplc`
- `docs/` → `dawn_ll/holy-apl-docs`
- `vscode/` → `dawn_ll/hapl-vscode`
- `website/` → `dawn_ll/holy-apl-website`

```bash
./scripts/sync.sh   # subtree-push all components + push the monorepo root
./scripts/pull.sh   # subtree-pull all components back in
```

Woodpecker CI (`.woodpecker/sync-repos.yml`) runs the same subtree pushes on
every push to `main`, using the `git_push_ssh_key` secret. Day to day, just
work in the component directories above and commit to `main` as usual.

## License

MIT — see [`compiler/LICENSE`](compiler/LICENSE)
(the VS Code extension carries its own copy in [`vscode/LICENSE`](vscode/LICENSE)).
Copyright © 2025 dawn_ll.
