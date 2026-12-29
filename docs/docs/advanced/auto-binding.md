# Auto-binding

HAPL has no implicit "auto-binding" of free names: every value used in a
program is either a local introduced by `bind`, a parameter, or a
top-level declaration imported from its defining module.

- Locals: `bind x: T = expr` (immutable) and `bind mut x: T = expr`
  (mutable), with pattern destructuring in `bind` (spec §3).
- Imports are explicit: `from "path" use name1, name2 as alias` binds
  those names locally; referencing a non-`pub` or unimported
  declaration from another module is an error (spec §6.1).

There is no global environment, no dynamic scope, and no auto-import
beyond what a module lists in its `from ... use ...` lines.
