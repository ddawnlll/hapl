# AI / agent workflows

HAPL is designed to be driven by both humans and autonomous agents
without any AI service being required to compile or test a program:

- `haplc check --json <file>` emits structured diagnostics
  (schema 1): stable `HAPL_<DOMAIN>_<NAME>` codes, byte spans, and
  machine-applicable fixes where available.
- `haplc query context|symbols|type|definition|references|contract
  <file>:<byte>` answers "what is here, what type, what governs it".
- `haplc fix [--dry-run|--safe] <file>` preview/apply safe fixes;
  `haplc explain <CODE>` prints the registered explanation/help.
- The LSP (`haplc lsp`, stdio) serves diagnostics, hover, definition,
  and completion-independent queries to editors and agents.

The repository's `agent_eval/` harness measures first-attempt repair
and generation on seeded tasks (golden-ceiling self-test and external
`$AGENT_CMD` runs, raw results preserved in
`agent_eval/results/results.md`). Compiling, testing, and using HAPL
never requires network access or a model API key.
