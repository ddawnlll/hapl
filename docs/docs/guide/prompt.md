```markdown
# Directory: guide

## Purpose

This directory introduces HAPL (HOLY Abstractive Programming Language) and its foundational concepts. It provides installation instructions, explains the abstractive programming meta-paradigm, and helps users understand when and why to use HAPL. This directory serves as the entry point for new users and AI systems learning about the language.

## Key Concepts

- Abstractive Programming: A meta-paradigm focused on semantic correctness alongside computational correctness
- Everything as abstraction: Every computational entity is explicitly an abstraction of a real-world or conceptual object
- Design by Contract: Mathematical rigor through contracts and constraints
- Semantic typing: Domain-driven design through meaning-preserving types
- Paradigm orthogonality: Abstractive programming wraps traditional paradigms (imperative/OOP/functional) rather than replacing them
- Installation methods: Binary distribution, Docker containerization, or manual OCaml/Dune builds

## Files Overview

### getting-started.md

- Introduces core definitions and foundational concepts for beginning with HAPL

### installation.md

- Documents three installation methods: binary download, Docker-based builds, and manual OCaml/Dune compilation
- Covers prerequisites, environment setup, and compiler invocation

### what-is-holy-apl.md

- Defines Abstractive Programming as a meta-paradigm operating above traditional execution models
- Explains core concepts: abstractions, contracts, functional purity, and semantic typing
- Clarifies how abstractive programming is orthogonal to imperative/OOP/functional paradigms

### why-abstractive.md

- Provides use case analysis: when HAPL excels (large-scale apps, security-first operations, optimized kernels, scripts)
- Uses a table format to compare HAPL's strengths and positioning

## Important Definitions / Rules

### Abstractive Programming Model

- **Core Principle**: Every construct is an abstraction of a conceptual or real entity
- **Semantic Correctness**: Focus on meaning + verification, not just execution model
- **Design by Contract**: Ensures semantic and logical correctness through constraints
- **Functional Purity**: Predictability and composability through pure functions
- **Semantic Types**: Express what things mean, not only what they contain

### Paradigm Positioning

- Abstractive programming is **orthogonal** to imperative/OOP/FP
- Can combine with traditional paradigms:
  - Abstractive-OOP
  - Abstractive-Functional
  - Abstractive-Imperative
- Adds new axis: **meaning verification** alongside execution

### Compiler Installation

**Binary Install** (Fastest):
- Download release binary from repository
- `chmod +x haplc`
- Move to PATH: `sudo mv haplc /usr/local/bin/`
- Verify: `haplc --version`

**Docker Build** (Isolated):
- `docker build -t haplc .`
- `docker run -it --rm -v $(pwd):/workspace haplc haplc yourfile.hapl`

**Manual OCaml/Dune Build** (For contributors):
- Install OCaml + Dune via OPAM
- Clone repository
- `dune build`
- `dune exec ./bin/main.exe yourfile.hapl`

### Use Case Matrix

| Task | HAPL Advantage |
|------|----------------|
| Large-scale apps | Rich type system |
| Security-first operations | Verbose typing |
| Optimized kernels | C17 backend (freestanding/kernel-ready) |
| Scripts | Piping syntax |
| Learning new paradigms | Different approach to programming |

## How to Use This Directory as an AI Prompt

**What this directory explains:**
- The philosophical foundation of HAPL and abstractive programming
- Installation and setup procedures for the compiler
- When and why to choose HAPL over other languages
- Core conceptual framework for understanding the language

**When to load it:**
- When a user asks "What is HAPL?" or "What is abstractive programming?"
- When installation or setup questions arise
- When explaining the language's design philosophy or paradigm positioning
- When comparing HAPL to other languages or paradigms
- When onboarding new users or AI systems to the language

**What problems it helps solve:**
- Understanding the meta-paradigm concept and how it differs from traditional paradigms
- Setting up the development environment correctly
- Deciding whether HAPL is appropriate for a given project
- Providing context for why HAPL emphasizes semantic correctness and abstractions
- Explaining the relationship between abstractive programming and traditional paradigms
```
