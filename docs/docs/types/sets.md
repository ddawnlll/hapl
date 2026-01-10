# Set Abstractions

Set abstractions unify enums, ADTs, and symbolic constants under one abstraction: `Set[T]`.

## Basic Syntax

```hapl
# Set (Union) of ColorTypes
abstraction Color of Set which absorbs constructor
| RGBColor which (Int, Int, Int)
| IntColor which Int
| StringColor which String

# Closed set of colors (exhaustive matching required)
abstraction Colors of closed Set[Color] which absorbs constructor
| Red which (255, 0, 0) |>> Color.RGBColor |>> Color
| Green which (0, 255, 0) |>> Color.RGBColor |>> Color
| Blue which (0, 0, 255) |>> Color.RGBColor |>> Color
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

## Lowering to Zig

Set abstractions lower to Zig enums:

```zig
const Colors = enum { Red, Green, Blue };
```
