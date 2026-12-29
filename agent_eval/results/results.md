# Agent evaluation results (raw)

- mode: golden-ceiling (golden patches — ceiling, not model performance)
- haplc: /Users/shizuka208/src/hapl/compiler/target/debug/haplc

| task | kind | baseline codes | span exact | fix applicable | repaired | steps | diag bytes | context bytes | est. context tokens |
|---|---|---|---|---|---|---|---|---|---|
| contract-disproven | repair | HAPL_CONTRACT_DISPROVEN | True | False | True | 1 | 452 | 3759 | 939 |
| gen-fib | generation |  | None | False | True | 1 | 317 | 944 | 236 |
| gen-wordcount | generation |  | None | False | True | 1 | 317 | 958 | 239 |
| missing-import | repair | HAPL_RESOLVE_UNDEFINED_NAME | True | False | True | 1 | 365 | 226 | 56 |
| nonexhaustive-match | repair | HAPL_TYPE_NONEXHAUSTIVE_MATCH | None | False | True | 1 | 406 | 3759 | 939 |
| semantic-mismatch | repair | HAPL_TYPE_MISMATCH | True | False | True | 1 | 408 | 4185 | 1046 |
| typo-name | repair | HAPL_RESOLVE_UNDEFINED_NAME | True | True | True | 1 | 596 | 3541 | 885 |
| unknown-operator | repair | HAPL_TYPE_MISMATCH | True | False | True | 1 | 410 | 3761 | 940 |

Token estimate = context_bytes/4 (rough proxy, recorded raw bytes are authoritative).
Span exact compares the first expected-code diagnostic's primary byte span to the needle-derived span in the broken file.
