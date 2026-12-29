# HAPL for VS Code

Syntax highlighting, editor configuration, and LSP integration for
[HAPL](https://github.com/ddawnlll/hapl) (`.hapl` files, Syntax A).

## Features

- TextMate grammar for Syntax A: `abstraction … of … opaque/struct/enum`,
  contracts (`requires`/`ensures`/`invariant`), `bind`/`mut`, `region`,
  `unsafe`, `inout`, `comptime`, string interpolation, `##` doc comments.
- Language server (diagnostics, hover types, go-to-definition,
  references) via the `haplc lsp` binary built from the Rust compiler.

## Setup

1. Build or install the compiler and put `haplc` on your `PATH`
   (or set `hapl.serverPath` below).
2. Build this extension:

   ```bash
   cd vscode
   yarn install   # or: npm install
   yarn compile   # or: npm run compile
   ```

3. Open the folder in VS Code and press `F5` (extension host), or
   package it with `npx @vscode/vsce package` and install the `.vsix`.

## Settings

- `hapl.serverPath` — path to the `haplc` binary (default `haplc`).
- `hapl.trace.server` — LSP trace verbosity (`off`/`messages`/`verbose`).

## Manual fallback (no extension build)

Any generic LSP client can talk to the server over stdio:
initialize → didOpen/didChange (full sync) → hover/definition/references,
with `publishDiagnostics` notifications. The wire format is standard
LSP 3.17 JSON-RPC with `Content-Length` framing.
