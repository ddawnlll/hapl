# Property binding (pattern binding)

What older drafts called property binding is pattern binding in the
current language: `bind` (and `match` arms, and `for` loops) accept
patterns that destructure tuples, variants, and structs in one step.

- Binder patterns: `bind Some(v) = opt`
- Tuple destructuring: `bind (a, b) = pair`
- Variant patterns in `match` are exhaustive-checked
  (`HAPL_TYPE_NONEXHAUSTIVE_MATCH`).

See spec §3 (patterns and binding forms) for the full pattern grammar
in spec §2. Destructuring binds are shallow aliases — they do not take
ownership of the scrutinee's buffers (spec §5.2).
