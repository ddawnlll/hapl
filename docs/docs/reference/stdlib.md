# Standard library reference

All modules live in `compiler/std/` and are imported as
`from "std/<name>" use ...`. Only names listed in a module's `pub`
declarations and imported by the referencing file are visible
(spec §6.1).

| Module | Contents |
|---|---|
| `core` | Error/option/result types, `Comparable`, `OrderedInt`, `MemoryOrder`, `CompactPtr`, conversions |
| `io` | `print`/`println`, UTF-8 validation/decode, `trim`, `split_lines`, `to_upper`/`to_lower`, numeric parsing/formatting |
| `fs` | File read/write/exists returning `Result` values |
| `env` | Program arguments, environment lookup |
| `math` | Checked integer helpers (gcd, pow, saturating ops) |
| `collections` | Slice search/max/sort helpers |
| `time` | Monotonic clock (`now_ns`/`now_ms`), `sleep_ms`, `elapsed_*`, `deadline_passed` |
| `result` | Generic `Result`/`Optional` combinators |
| `iter` | `map_slice`/`filter_slice`/`fold_slice`, `Iterator` protocol, `VecIter` |
| `testing` | Assertion helpers used by `haplc test` programs |
| `path` | Path join/split/extension helpers |
| `format` | String formatting helpers |
| `process` | Run-and-capture subprocesses, `cwd`, `exit_with` |
| `net` | TCP listen/accept/read/write over the runtime sockets |
| `alloc` | Allocation accounting (`total` bytes) on the hosted runtime |
| `thread` | Thread spawn/join (`spawn_int`/`join_int`), `yield_now`, `current_thread_id`, `cpu_id` (per-CPU index) |
| `trap` | Configurable runtime trap handler (`set_trap_handler`) |
| `datastack` | Explicit bump data stack over a caller buffer (`init_data_stack`, `ds_alloc`, `ds_mark`/`ds_rewind`) |
| `json` | JSON value representation, parse and render |

Exact signatures are normative in the module sources themselves;
behavioral contracts (traps vs `Result`) follow spec §4–§5.
