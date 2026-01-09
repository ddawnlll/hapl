```markdown
# Directory: variables

## Purpose
Variables in HAPL are abstractions. Default immutable; use `bind` for mutation. Supports constants, collections (arrays/lists/vectors), and semantic bindings.

## Declaration
**Simple:** `abstraction name of Type = value`  
**Structured:** `abstraction name of Type which | field1: value1 | field2: value2`

## Types
**Constants:** `abstraction NAME of static const Type = value` (compile-time, immutable)  
**Mutable:** Use `bind name = value` or `bind name.field = value` for rebinding  
**Binding:** `bind abstraction name : Input -> Output which lambda x: expr` (attaches semantic meaning)

## Collections
**Arrays:** `[Type : size]` - Fixed-size, contiguous. `abstraction arr of [Int : 4] which [1,2,3,4]`  
**Lists:** `[Type]` - Dynamic-size, growable. `abstraction list of [Int] which [1,2,3]`  
**Vectors:** `Vector[Type : dim]` - Mathematical (direction+magnitude). `abstraction v of Vector[Float : 3] which [1.5,2.0,-0.5]`

## Rules
- Default immutable; `bind` creates semantic rebindings preserving type integrity
- Compound operators: `bind x += 5`, `bind x.field *= 2`
- Lambda rebinding: `bind x.field = lambda a: a + 10`
- Bidirectional binding: `bind name : A <-> B which | -> = fwd | <- = bwd`
- Constraints: `requires lambda input: condition` (precondition) and `ensures lambda output: condition` (postcondition) on bindings

## Examples
```hapl
# Declaration
abstraction temp of Celsius = 25.0
abstraction person of Person which | Name: "John" | Age: 20

# Constants
abstraction PI of static const Real = 3.14159

# Mutation
bind counter = 10
bind person.Age += 1

# Collections
abstraction arr of [Int : 3] which [1,2,3]
abstraction list of [Int] which [1,2,3,4]
abstraction velocity of Vector[Float : 3] which [1.5,2.0,-0.5]
```

## AI Usage
Use for: variable declaration syntax, immutability/mutation patterns, collection types (arrays/lists/vectors), constants, semantic bindings, constraints.
```
