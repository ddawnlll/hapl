```markdown
# Directory: operators

## Purpose
HAPL operators perform operations on abstractions while preserving semantic integrity. All operators are abstraction-aware and maintain type safety.

## Syntax

**Binary:** `a op b`  
**Unary:** `op a`  
**Compound assignment:** `a op= b` (for `+=`, `-=`, `*=`, `/=`, `%=`, `**=`)  
**Pipe operators:** `|>`, `<|`, `|->`, `<-|`, `|>>`, `<<|`, `|=>`, `<=|`, `|>=`, `=<|`  
**Bidirectional:** `bind abstraction "name": A <-> B = { -> = fwd | <- = bwd }`

## Precedence (Highest to Lowest)

1. Unary: `!a`, `-a`
2. Exponentiation: `a ** b` (right-associative)
3. Multiplicative: `*`, `/`, `%` (left-associative)
4. Additive: `+`, `-` (left-associative)
5. Comparison: `<`, `<=`, `>`, `>=`
6. Equality: `==`, `!=`
7. Logical AND: `&&`
8. Logical OR: `||`
9. Pipe operators: `|>`, `<|`, `|->`, `<-|`, `|>>`, `<<|`, `|=>`, `<=|`, `|>=`, `=<|` (left-associative)
10. Bidirectional: `<->`

## Pipe Operators

`|>` / `<|` - Apply as first/last arg  
`|->` / `<-|` - Preserve abstraction (A -> A)  
`|>>` / `<<|` - Apply in context (preserve functor/monad)  
`|=>` / `<=|` - Auto-convert (infer transformation)  
`|>=` / `=<|` - Mutate in-place

## Rules

- All operators preserve abstraction semantics
- Comparisons require same semantic type (compiler converts compatible units)
- Logical operators use short-circuit evaluation
- Pipe operators compose left-to-right
- Bidirectional requires GetPut/PutGet laws: `backward(forward(a)) == a`, `forward(backward(b)) == b`
- Chained comparisons: `a < b < c` parses as `(a < b) && (b < c)`

## Examples

```hapl
# Pipe operators
5 |> add 3 |> multiply 2
25.0 |>> Temperature |-> normalize |>> Fahrenheit

# Bidirectional
bind abstraction "cel_fah": Celsius <-> Fahrenheit = {
    -> = lambda c: (c * 9.0/5.0 + 32.0)
    <- = lambda f: (f - 32.0) * 5.0/9.0
}
```

## AI Usage
Use for: operator syntax grammar, precedence rules, pipe operator composition, bidirectional transformation syntax, operator associativity, type-aware operator semantics.
```
