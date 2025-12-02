# Comparison Operators

## Overview

Comparison operators in HAPL establish semantic relationships between abstractions, not merely numeric inequality. Each comparison preserves the semantic meaning of the abstractions being compared and ensures type-level guarantees about the relationship between values.

Unlike traditional languages where comparisons are purely syntactic operations on primitive types, HAPL's comparison operators are **abstraction-aware**. The compiler verifies that comparisons make semantic sense for the abstractions involved, preventing meaningless comparisons like comparing a Temperature to a Distance.

## Syntax

### Equality Operators
```hapl
a == b    # Semantic equality (abstractions must match)
a != b    # Semantic inequality
```

### Ordering Operators
```hapl
a < b     # Less than
a <= b    # Less than or equal to
a > b     # Greater than
a >= b    # Greater than or equal to
```

## Examples

### Temperature Comparison
```hapl
abstraction temp1 of Celsius = 100.0
abstraction temp2 of Fahrenheit = 212.0

# Semantic comparison - compiler converts to common unit
temp1 == temp2  # true (both represent same temperature)
temp1 < temp2   # false
```

### Money Comparison
```hapl
abstraction price_usd of USD = 100.0
abstraction price_eur of EUR = 85.0

# Compiler error: Cannot compare different currency abstractions
# price_usd < price_eur  # ❌ Type error

# Must convert first
abstraction price_eur_in_usd of USD which price_eur |>> USD
price_usd < price_eur_in_usd  # ✓ Valid comparison
```

### Collection Comparison
```hapl
abstraction list1 of List<Int> = [1, 2, 3]
abstraction list2 of List<Int> = [1, 2, 3]
abstraction list3 of List<Int> = [1, 2, 4]

list1 == list2  # true (element-wise equality)
list1 != list3  # true
list1 < list3   # true (lexicographic: [1,2,3] < [1,2,4])
```

### Chained Comparisons
```hapl
abstraction a of Int = 1
abstraction b of Int = 5
abstraction c of Int = 10

# All of these work
a < b && b < c           # true
a < b < c                # Syntax sugar for: (a < b) && (b < c)

# With temperature abstractions
abstraction temp_low of Celsius = 0.0
abstraction temp_mid of Celsius = 25.0
abstraction temp_high of Celsius = 100.0

temp_low < temp_mid < temp_high  # true
```

### Pattern Matching with Comparisons
```hapl
bind abstraction "temperature_category" : Temperature -> String which
    lambda temp:
        match temp which
        | t when t < (0.0 |>> Celsius)   => "Freezing"
        | t when t < (20.0 |>> Celsius)  => "Cold"
        | t when t < (30.0 |>> Celsius)  => "Warm"
        | _                               => "Hot"
```

### Type Safety
```hapl
abstraction distance of Meters = 100.0
abstraction duration of Seconds = 10.0

# Compiler error: Cannot compare Distance to Duration
# distance < duration  # ❌ Type error: incompatible abstractions

# Must derive a comparable abstraction first
abstraction speed of MetersPerSecond which distance / duration
speed < (15.0 |>> MetersPerSecond)  # ✓ Valid
```

## Compiler Guarantees

### Type Safety
Comparisons are only valid between values of the same semantic abstraction.

### Semantic Coherence
The comparison respects the semantic meaning of the abstraction, not just its underlying representation.

### Mathematical Laws

**For Equality (`==`, `!=`):**
- **Reflexive**: `a == a` is always true
- **Symmetric**: If `a == b` then `b == a`
- **Transitive**: If `a == b` and `b == c` then `a == c`

**For Ordering (`<`, `<=`, `>`, `>=`):**
- **Transitive**: If `a < b` and `b < c` then `a < c`
- **Antisymmetric**: If `a <= b` and `b <= a` then `a == b`
- **Total**: For any `a, b`: either `a < b`, `a == b`, or `a > b`

### Unit Consistency
When comparing values with different but compatible units, the compiler ensures proper conversion and semantic equivalence.
```hapl
abstraction temp_c of Celsius = 100.0
abstraction temp_f of Fahrenheit = 212.0

temp_c == temp_f  # Compiler converts and compares: true
```