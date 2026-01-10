# Set Abstractions

Set abstractions unify enums, ADTs, and symbolic constants under one abstraction: `Set[T]`.

## Basic Syntax

```hapl
# Set (Union) of ColorTypes
abstraction ColorTypes of Set[Type]
| RGBColor of (Int, Int, Int)  # Define variant with type
| IntColor of Int              # 'of' specifies the underlying type
| StringColor of String

# Sets can also define elements with fixed values
abstraction PrimaryColors of Set[Color]
| Red which (255, 0, 0)        # 'which' specifies the value
| Green which (0, 255, 0)
| Blue which (0, 0, 255)

# You can combine both for precise control
abstraction NamedColor of Set[Color]
| Crimson of (Int, Int, Int) which (220, 20, 60)
```

## Set Types

| Type | Description |
|------|-------------|
| `Set[T]` | Default closed set |
| `closed Set[T]` | Exhaustive matching required |
| `open Set[T]` | Extensions allowed in other modules |

## Absorption Rules

| Rule | Description |
|------|-------------|
| `absorbs constructor` | Elements become zero-cost constructors |
| `absorbs value` | Elements have underlying values but distinct identity |

## Key Invariant

**Identity ≠ Value**: Two abstractions in a Set are never equal by value, only by identity.

```hapl
R(255) != G(255)  # Different identities
R(255).value == G(255).value  # Same underlying value
```

## Pattern Matching

```hapl
match color:
| Red -> "red"
| Green -> "green"
| Blue -> "blue"
```

For closed Sets, the match must cover all elements (exhaustive).

## Bidirectional Transforms

Sets often need to convert to and from other types. HAPL supports bidirectional transforms:

```hapl
bind abstraction (Int, Int, Int) <-> Color.RGBColor which
  | ->: lambda rgb: Color.RGBColor(rgb)
  | <-: lambda color: color.value
```

## Dependent Match Types

Sets can define elements whose type depends on another field:

```hapl
abstraction Color of Type which
| colorType: ColorTypes
| value: match Self.colorType:
    | RGBColor -> (Int, Int, Int)
    | IntColor -> Int
    | StringColor -> String
```

## Lowering to Zig

Set abstractions lower to Zig enums or tagged unions depending on their complexity:

```zig
const Colors = enum { Red, Green, Blue };
```
