# Modules example

A module is one `.hapl` file. Modules import each other explicitly:

```hapl
from "std/io" use println
from "helpers" use greet
```

- `from "std/..."` resolves under the standard-library root;
  other paths are relative to the importing file (spec §6.1).
- Only `pub` declarations can be imported, and only into files that
  name them in a `from ... use ...` line.
- Two modules may define the same top-level name: the loader qualifies
  colliding declarations per module, so each module's own references
  keep working (importing the same bound name from two modules in one
  file is ambiguous and remains an error).

The runnable multi-module project is in `examples/multi/`; build it
with `haplc build examples/multi` (falls back to the entry module).
