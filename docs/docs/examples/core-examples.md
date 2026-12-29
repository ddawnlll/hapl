# Core examples

Runnable programs live in the repository's `examples/` directory
(each builds with `haplc build <file>` and most run under the test
suite in `compiler/tests/validation.rs`):

- `domain-model.hapl` — semantic types: UserId/OrderId, Money/TaxRate
  with checked operators and explicit conversions.
- `interpreter.hapl` — a small expression interpreter (values, errors).
- `httpd.hapl` — an HTTP server over loopback sockets (`std/net`).
- `cli-grep.hapl`, `config-tool.hapl`, `json-tool.hapl` — CLI tools
  built on `std/process`, `std/fs`, `std/json`.
- `datastructures.hapl`, `resources.hapl` — collections and
  file/thread resource handling self-checks.
- `ffi-demo.hapl`, `freestanding.hapl`, `multi/` — FFI interop,
  freestanding builds, and a multi-module project.

Start with `domain-model.hapl` for the semantic-type story.
