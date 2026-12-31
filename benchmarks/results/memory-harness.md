# G6 bounded-memory harness results

Binary: `C:\Users\lgtm\Documents\src\hapl\compiler\target\goose\haplc-goose`  Timeout: 30s  RSS cap: 512MB

`goose build` reserves address space per data stack (`--stack-reserve`, default 2G):
deep recursion aborts inside the reservation instead of consuming machine RAM;
peak RSS below is resident memory sampled during each run.

| case | exit | wall ms | peak RSS MB | status |
|---|---|---|---|---|
| spec\corpus\a1-semantic-domain.hapl | 0 | 15 | 7.3 | PASS |
| spec\corpus\a2-contracts-generics.hapl | 1 | 16 | 2.0 | PASS |
| spec\corpus\a3-resource-memory.hapl | 1 | 16 | 2.0 | PASS |
| spec\corpus\a4-cli-app.hapl | 0 | 31 | 9.0 | PASS |
| spec\corpus\b1-semantic-domain.hapl | 1 | 0 | 2.0 | PASS |
| spec\corpus\b2-contracts-generics.hapl | 1 | 15 | 2.0 | PASS |
| spec\corpus\b3-resource-memory.hapl | 1 | 16 | 2.0 | PASS |
| spec\corpus\b4-cli-app.hapl | 1 | 16 | 2.0 | PASS |
| compiler\std\alloc.hapl | 0 | 15 | 9.6 | PASS |
| compiler\std\collections.hapl | 0 | 32 | 7.2 | PASS |
| compiler\std\core.hapl | 0 | 31 | 7.1 | PASS |
| compiler\std\datastack.hapl | 0 | 15 | 6.7 | PASS |
| compiler\std\env.hapl | 0 | 32 | 9.0 | PASS |
| compiler\std\format.hapl | 0 | 15 | 6.5 | PASS |
| compiler\std\fs.hapl | 0 | 32 | 9.3 | PASS |
| compiler\std\io.hapl | 0 | 15 | 9.7 | PASS |
| compiler\std\iter.hapl | 0 | 31 | 9.8 | PASS |
| compiler\std\json.hapl | 0 | 32 | 11.2 | PASS |
| compiler\std\math.hapl | 0 | 15 | 7.6 | PASS |
| compiler\std\net.hapl | 0 | 32 | 9.2 | PASS |
| compiler\std\path.hapl | 0 | 15 | 8.7 | PASS |
| compiler\std\process.hapl | 0 | 31 | 9.5 | PASS |
| compiler\std\result.hapl | 0 | 16 | 6.5 | PASS |
| compiler\std\testing.hapl | 0 | 31 | 9.5 | PASS |
| compiler\std\thread.hapl | 0 | 16 | 6.2 | PASS |
| compiler\std\time.hapl | 0 | 31 | 5.5 | PASS |
| compiler\std\trap.hapl | 0 | 16 | 6.5 | PASS |
| examples\cli-grep.hapl | 0 | 31 | 9.4 | PASS |
| examples\config-tool.hapl | 0 | 16 | 8.1 | PASS |
| examples\datastructures.hapl | 0 | 31 | 8.3 | PASS |
| examples\domain-model.hapl | 0 | 31 | 10.2 | PASS |
| examples\ffi-demo.hapl | 0 | 31 | 10.2 | PASS |
| examples\freestanding.hapl | 0 | 16 | 7.4 | PASS |
| examples\httpd.hapl | 0 | 31 | 9.4 | PASS |
| examples\interpreter.hapl | 0 | 32 | 7.9 | PASS |
| examples\json-tool.hapl | 0 | 31 | 12.6 | PASS |
| examples\kernel-freestanding.hapl | 0 | 15 | 8.6 | PASS |
| examples\resources.hapl | 0 | 32 | 7.9 | PASS |
| examples/datastructures.hapl | 0 | 15 | 7.9 | PASS |
| examples/datastructures.hapl (emit-c) | 0 | 47 | 12.5 | PASS |
| pathological/deep-nesting | 1 | 16 | 8.8 | PASS |
| pathological/wide-expr | 1 | 94 | 71.6 | PASS |
| pathological/binary-garbage | 1 | 46 | 5.6 | PASS |
| pathological/unterminated-big-string | 1 | 16 | 6.9 | PASS |
| pathological/many-decls | 0 | 172 | 22.0 | PASS |

Total: 45 cases, 0 failures; max peak RSS 71.6 MB.
