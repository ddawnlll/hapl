# Importing libraries

## Overview

The `@include` directive allows you to import code from other HAPL files into your current module. This enables code reuse, modular design, and better organization of larger programs. HAPL supports both simple function imports and module-based imports, giving you flexibility in how you structure your codebase.

Imported files can expose public abstractions (functions) or entire modules that encapsulate multiple related functions. The `pub` keyword makes declarations visible to importing modules.

## Reference

**Directive**: `@include(path)`

- **path**: String literal specifying the relative path to the HAPL file to import (without `.hapl` extension)
- **Returns**: Either individual public abstractions or a complete module, depending on the source file structure
- **Scope**: Imported content becomes available in the current file's scope

**Public Declaration**: `pub`

- Used to mark abstractions or modules as exportable
- Only `pub` declarations are accessible to importing files
- Can be applied to both individual abstractions and module declarations

## Syntax

### Basic Import Syntax

```hapl
@include("path/to/file")
```

### Public Declaration Syntax

```hapl
# Export a single abstraction
pub abstraction function_name of lambda params:
    # function body

# Export a module
pub module module_name
    | abstraction func1 of lambda params: body
    | abstraction func2 of lambda params: body
```

### Using Imported Content

```hapl
# Direct usage (simple import)
value |> imported_function

# Module access
ModuleName.function_name

# Assigning to local binding
abstraction LocalName of module = @include("path")
```

## Examples

### Simple

```hapl
# lib/math_util.hapl
pub abstraction add of lambda a of Int, b of Int:
    a + b
```

```hapl
# main.hapl
@include("lib/math_util")

2 |> 3 |> add => (printf <| "Sum of 2+3 is %i")
```

**Explanation**: The `add` function is imported directly into the namespace and can be used immediately with the pipe operator.

### Module

```hapl
# lib/math_util.hapl
pub module math_util
    | abstraction add of lambda a of Int, b of Int:
        a + b
```

```hapl
# main.hapl
abstraction MathUtil of module = @include("lib/math_util")

2 |> 3 |> MathUtil.add => (printf <| "Sum of 2+3 is %i")
```

**Explanation**: The module is imported and bound to a local name `MathUtil`, and its functions are accessed using dot notation.

### Multiple Functions

```hapl
# lib/math_util.hapl
pub module math_util
    | abstraction add of lambda a of Int, b of Int:
        a + b
    | abstraction subtract of lambda a of Int, b of Int:
        a - b
    | abstraction multiply of lambda a of Int, b of Int:
        a * b
    | abstraction divide of lambda a of Int, b of Int:
        a / b
```

```hapl
# main.hapl
abstraction Math of module = @include("lib/math_util")

10 |> 5 |> Math.add => (printf <| "10 + 5 = %i")
10 |> 5 |> Math.subtract => (printf <| "10 - 5 = %i")
10 |> 5 |> Math.multiply => (printf <| "10 * 5 = %i")
10 |> 5 |> Math.divide => (printf <| "10 / 5 = %i")
```

### Nested Modules

```hapl
# lib/utils/string_util.hapl
pub module string_util
    | abstraction concat of lambda a of String, b of String:
        a ++ b
    | abstraction length of lambda s of String:
        s.len()
```

```hapl
# main.hapl
abstraction StrUtil of module = @include("lib/utils/string_util")

"Hello" |> " World" |> StrUtil.concat => (printf <| "%s")
"Hello" |> StrUtil.length => (printf <| "Length: %i")
```

### Private vs Public

```hapl
# lib/calculator.hapl
# Private helper function (not exported)
abstraction internal_validate of lambda n of Int:
    n > 0

# Public interface
pub module calculator
    | abstraction safe_divide of lambda a of Int, b of Int:
        internal_validate(b) ? (a / b) : 0
```

```hapl
# main.hapl
abstraction Calc of module = @include("lib/calculator")

# This works
10 |> 2 |> Calc.safe_divide => (printf <| "Result: %i")

# This would fail - internal_validate is not public
# 5 |> internal_validate
```

## Compiler Guarantees

1. **Compile-time Resolution**: All imports are resolved at compile time. Missing files or circular dependencies result in compilation errors, not runtime failures.

2. **Type Safety**: Imported functions maintain full type information. The compiler verifies type compatibility across module boundaries.

3. **No Runtime Overhead**: The `@include` directive is a compile-time construct. There is no runtime cost for importing or accessing module functions.

4. **Namespace Isolation**: Private abstractions (those without `pub`) are not accessible to importing modules, ensuring proper encapsulation.

5. **Path Verification**: The compiler validates that all import paths exist and are accessible during the compilation phase.

6. **Circular Dependency Detection**: The compiler detects and rejects circular imports, preventing infinite compilation loops.

7. **Single Definition Rule**: Each imported module is guaranteed to be included exactly once, even if multiple files import it.

## Summary

HAPL's import system provides a clean and type-safe way to organize code across multiple files. Key features include:

- **Simple imports** for directly accessing individual functions
- **Module imports** for organized collections of related functions
- **Public/private control** through the `pub` keyword
- **Compile-time guarantees** for type safety and dependency resolution
- **Zero runtime overhead** with full optimization across module boundaries

The import system encourages modular design while maintaining HAPL's core principles of clarity, type safety, and performance.