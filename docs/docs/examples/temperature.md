# Temperature (semantic types example)

The motivating example for semantic types: `Celsius` and
`Fahrenheit` are distinct opaque types over `Float64`, so mixing them
is a type error rather than a wrong number:

```hapl
pub abstraction Celsius of Float64 opaque
pub abstraction Fahrenheit of Float64 opaque

pub abstraction boiling of lambda(c: Celsius) -> Bool {
    c.raw >= 100.0
}
```

(This is illustrative syntax from `examples/domain-model.hapl`, which
ships the full runnable version with `Money`/`TaxRate` arithmetic,
checked operators, and explicit validated constructors.) Conversion
goes through named functions (`celsius_to_fahrenheit`), never through
implicit coercion, and `.raw` is accessible only inside the defining
module (spec §3, §6.1).
