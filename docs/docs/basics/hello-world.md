# Hello, world!

Every HAPL program is a module of `abstraction` declarations. The
entry point is a `main` abstraction of type `() -> Int32` whose return
value becomes the process exit code:

```hapl
from "std/io" use println

pub abstraction main of lambda() -> Int32 {
    println("Hello, World!")
    0
}
```

Build and run it with the Goose-based `haplc` compiler:

```
haplc run hello.hapl
```

`println` comes from the standard library (`std/io`); importing it
explicitly is what makes the name visible in this module (spec §6.1).
To pass values through transformations, chain calls with the pipe
operator `|>` (see the Pipeline page) instead of nesting.
