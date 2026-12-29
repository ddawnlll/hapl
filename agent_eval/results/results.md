# Agent evaluation results (raw)

- mode: agent (external agent via AGENT_CMD)
- haplc: /Users/shizuka208/src/hapl/compiler/target/debug/haplc

| task | kind | baseline codes | span exact | fix applicable | repaired | steps | diag bytes | context bytes | est. context tokens |
|---|---|---|---|---|---|---|---|---|---|
| contract-disproven | repair | HAPL_CONTRACT_DISPROVEN | True | False | False | 1 | 452 | 4431 | 1107 |
| gen-fib | generation |  | None | False | False | 1 | 317 | 1080 | 270 |
| gen-wordcount | generation |  | None | False | True | 1 | 317 | 1094 | 273 |
| missing-import | repair | HAPL_RESOLVE_UNDEFINED_NAME | True | False | False | 1 | 365 | 226 | 56 |
| nonexhaustive-match | repair | HAPL_TYPE_NONEXHAUSTIVE_MATCH | None | False | False | 1 | 406 | 4431 | 1107 |
| semantic-mismatch | repair | HAPL_TYPE_MISMATCH | True | False | True | 1 | 408 | 4857 | 1214 |
| typo-name | repair | HAPL_RESOLVE_UNDEFINED_NAME | True | True | True | 1 | 596 | 4213 | 1053 |
| unknown-operator | repair | HAPL_TYPE_MISMATCH | True | False | False | 1 | 410 | 4433 | 1108 |

Token estimate = context_bytes/4 (rough proxy, recorded raw bytes are authoritative).
Span exact compares the first expected-code diagnostic's primary byte span to the needle-derived span in the broken file.
