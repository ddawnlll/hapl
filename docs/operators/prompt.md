# Directory: operators

## Purpose
HAPL operators perform operations on abstractions while preserving semantic integrity. All operators are abstraction-aware and maintain type safety.

## Operator Categories

**Arithmetic:** `+`, `-`, `*`, `/`, `%`, `**`, unary `-` (negation)  
**Comparison:** `==`, `!=`, `<`, `<=`, `>`, `>=`  
**Logical:** `!` (NOT), `&&` (AND), `||` (OR)  
**Pipe:** `|>`, `<|`, `|->`, `|>>`, `|=>`, `|>=`  
**Bidirectional:** `<->` with `->` (forward) and `<-` (backward)

## Syntax Structure

**Binary:** `a op b`  
**Unary:** `op a`  
**Compound assignment:** `a op= b` (for `+=`, `-=`, `*=`, `/=`, `%=`, `**=`)  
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
9. Pipe operators: `|>`, `<|`, `|->`, `|>>`, `|=>`, `|>=` (left-associative)
10. Bidirectional: `<->`

## Pipe Operators

`|>` - Apply as first arg (left→right)  
`<|` - Apply as last arg (right→left)  
`|->` - Preserve abstraction (A -> A)  
`|>>` - Enhance abstraction (lift into richer type)  
`|=>` - Auto-convert (infer transformation)  
`|>=` - Mutate in-place

## Bidirectional Syntax

```hapl
bind abstraction "name": A <-> B = {
    -> = lambda x: forward_expr
    <- = lambda y: backward_expr
    ensures round_trip_laws
}
```

## Rules

- All operators preserve abstraction semantics
- Comparisons require same semantic type (compiler converts compatible units)
- Logical operators use short-circuit evaluation
- Pipe operators compose left-to-right
- Bidirectional requires GetPut/PutGet laws: `backward(forward(a)) == a`, `forward(backward(b)) == b`
- Chained comparisons: `a < b < c` parses as `(a < b) && (b < c)`

## AI Usage
Use for: operator syntax grammar, precedence rules, pipe operator composition, bidirectional transformation syntax, operator associativity, type-aware operator semantics.

