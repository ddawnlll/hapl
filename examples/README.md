# HAPL validation examples

Each program is built and run by `compiler/tests/validation.rs`.
Build any of them with:

```bash
haplc build examples/<name>.hapl --out <exe>
haplc build            # inside examples/multi/ (a hapl.toml project)
```

| Program | Shows | Run |
|---|---|---|
| `cli-grep.hapl` | stdlib fs/io, split_lines, contains | `cli-grep <pattern> <file>` |
| `config-tool.hapl` | INI parsing into Vec[ConfigPair] | `config-tool <file> <key\|--list>` |
| `json-tool.hapl` | recursive-descent JSON parser + serializer, round-trip self-test | `json-tool test \| minify <file> \| get <file> <key>` |
| `interpreter.hapl` | expression parser/evaluator with Result error propagation | `interpreter "2 + 3 * (4 - 1)"` |
| `domain-model.hapl` | semantic types: Money/TaxRate ops, affine temperatures, validated Email, contracts + `?` | `domain-model` |
| `ffi-demo.hapl` | extern libc (`strlen`, `sqrt`) inside `unsafe` | `ffi-demo` |
| `httpd.hapl` | loopback HTTP server on socket FFI helpers | `httpd [port]` then `curl localhost:<port>/hello` |
| `freestanding.hapl` | pure computation, no I/O (freestanding compile proof) | `haplc build --freestanding` (compile-only) |
| `multi/` | multi-file `hapl.toml` project (model/pricing/main) | `cd examples/multi && haplc run` |

Benchmarks live in [`../benchmarks/`](../benchmarks/) with raw results
preserved under `benchmarks/results/`.
