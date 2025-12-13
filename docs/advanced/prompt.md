```markdown
# Directory: advanced

## Purpose
Advanced patterns: composition, auto/property binding, metaprogramming, inline assembly, monoids.

## Syntax
#### Inline assembly: 
```hapl
Asm
| asm_template
| [output_name] constraint (-> Type)
| [input_name] constraint (value), [input_name] constraint (value)
| clobber_registers
```
## Rules
- Inline assembly is opt-in and low-level; keep abstractions intact

## Examples
- Composition pipelines, binding declarations, simple inline assembly stubs, monoid combine/identity patterns

## AI Usage
Use for: composition techniques, binding automation, metaprogramming guidance, when to use inline assembly, algebraic/monoid patterns.
```
