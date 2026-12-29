# Pipelines

The pipe operator `|>` passes its left operand as the first argument
of the call on its right:

```hapl
bind result: String = name |> trim |> to_upper
```

desugars to `to_upper(trim(name))`. Pipes are left-associative and are
purely notation — the checker, contract prover, and memory analysis
see the desugared calls (spec §2). Early HAPL drafts had many pipe
spellings; v1 keeps exactly one (`|>`).
