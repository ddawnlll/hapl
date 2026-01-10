# Integer Types

HAPL provides a rich set of integer types that map directly to Zig's integer types.

## Standard Integer Types

| HAPL Type | Zig Type | Description |
|-----------|----------|-------------|
| `Int` | `isize` | Signed pointer-sized integer |
| `UInt` | `usize` | Unsigned pointer-sized integer |

## Fixed-Width Signed Integers

| HAPL Type | Zig Type | Range |
|-----------|----------|-------|
| `Int8` | `i8` | -128 to 127 |
| `Int16` | `i16` | -32,768 to 32,767 |
| `Int32` | `i32` | -2³¹ to 2³¹-1 |
| `Int64` | `i64` | -2⁶³ to 2⁶³-1 |
| `Int128` | `i128` | -2¹²⁷ to 2¹²⁷-1 |

## Fixed-Width Unsigned Integers

| HAPL Type | Zig Type | Range |
|-----------|----------|-------|
| `UInt8` / `U8` | `u8` | 0 to 255 |
| `UInt16` / `U16` | `u16` | 0 to 65,535 |
| `UInt32` / `U32` | `u32` | 0 to 2³²-1 |
| `UInt64` / `U64` | `u64` | 0 to 2⁶⁴-1 |
| `UInt128` / `U128` | `u128` | 0 to 2¹²⁸-1 |

## Arbitrary Bit-Width Integers

HAPL supports arbitrary bit-width integers (1-65535 bits):

| HAPL Type | Zig Type | Example |
|-----------|----------|---------|
| `IntN` | `iN` | `Int3` → `i3` (-4 to 3) |
| `UIntN` | `uN` | `UInt5` → `u5` (0 to 31) |

## Compile-Time Integers

| HAPL Type | Zig Type | Description |
|-----------|----------|-------------|
| `ConstInt` | `comptime_int` | Compile-time known integer |
| `MetaInt` | `comptime_int` | Meta-level integer constant |
| `LiteralInt` | `comptime_int` | Integer literal type |

## Special Integer Types

| HAPL Type | Zig Type | Description |
|-----------|----------|-------------|
| `Bit` | `u1` | Single bit (0 or 1) |
| `UnitInt` | `u0` | Zero-bit unsigned (always 0) |
| `ImpossibleInt` | `i0` | Zero-bit signed (cannot exist) |

## Usage Examples

```hapl
# Standard integers
abstraction count of Int = 42
abstraction size of UInt = 1024

# Fixed-width
abstraction byte of U8 = 0xFF
abstraction word of U16 = 0xFFFF
abstraction dword of U32 = 0xFFFFFFFF

# Pointer-sized for memory operations
abstraction addr of UInt = 0xB8000
abstraction offset of Int = -100

# Compile-time constants
abstraction TABLE_SIZE of ConstInt = 256
```

## Casting Between Integer Types

```hapl
# Explicit cast with |>> operator
abstraction small of U8 = (large |>> U8)

# Integer cast for signed-to-unsigned
abstraction unsigned of UInt = (signed |>> UInt)
```
