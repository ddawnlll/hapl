# Importing libraries

## Overview

The module import construct allows you to bring code from other HAPL files into your current module. This enables code reuse, modular design, and better organization of larger programs. HAPL supports both simple function imports and module-based imports, giving you flexibility in how you structure your codebase.

Imported files can expose public abstractions (functions) or entire modules that encapsulate multiple related functions. The `pub` keyword makes declarations visible to importing modules.

## Reference

**Import Syntax**: `abstraction Name of module from "path"`

- **Name**: Local binding for the imported module
- **path**: String literal specifying the relative path to the HAPL file (without `.hapl` extension)
- **Returns**: A module abstraction containing all public exports
- **Scope**: Imported module becomes available in the current file's scope under the specified name

**Alternative Simple Import**: `from "path" use function_name`

- **path**: String literal specifying the relative path to the HAPL file
- **function_name**: Specific function to import directly into namespace
- **Scope**: Imported function becomes available directly without module prefix

**Public Declaration**: `pub`

- Used to mark abstractions or modules as exportable
- Only `pub` declarations are accessible to importing files
- Can be applied to both individual abstractions and module declarations

## Syntax

### Module Import Syntax

```hapl
abstraction ModuleName of module from "path/to/file"
```

### Simple Import Syntax (Direct Function Import)

```hapl
from "path/to/file" use function_name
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

# Module access with dot notation
ModuleName.function_name

# Pipeline usage
value |> ModuleName.function_name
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
from "lib/math_util" use add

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
abstraction MathUtil of module from "lib/math_util"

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
abstraction Math of module from "lib/math_util"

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
abstraction StrUtil of module from "lib/utils/string_util"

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
        if internal_validate(b) then (a / b) else 0
```

```hapl
# main.hapl
abstraction Calc of module from "lib/calculator"

# This works
10 |> 2 |> Calc.safe_divide => (printf <| "Result: %i")

# This would fail - internal_validate is not public
# 5 |> internal_validate
```

### Multiple Imports

```hapl
# main.hapl
# Import entire modules
abstraction Math of module from "lib/math_util"
abstraction Strings of module from "lib/string_util"

# Import specific functions directly
from "lib/validators" use validate_email
from "lib/formatters" use format_currency

# Use them together
"user@example.com" 
    |> validate_email 
    |> (printf <| "Valid: %b")

1234.56 
    |> format_currency 
    |> (printf <| "Price: %s")

10 |> 5 |> Math.add => (printf <| "Sum: %i")
```

### Result Types with Imported Modules

```hapl
# lib/math_util.hapl
pub module math_util
    | abstraction divide of lambda a of Int, b of Int -> Result[Int, String]:
        if b == 0 
            then Err("Division by zero")
            else Ok(a / b)
```

```hapl
# main.hapl
abstraction Math of module from "lib/math_util"

abstraction result of Result[Int, String] = 10 |> 2 |> Math.divide

match result:
    | Ok(value) -> value |> (printf <| "Result: %i")
    | Err(msg) -> msg |> (printf <| "Error: %s")
```

**Explanation**: `Ok` and `Err` are type constructors for the `Result` sum type. They follow PascalCase naming convention (like type constructors in Rust and Haskell) to distinguish them from regular functions. No special symbols needed.

## Compiler Guarantees

1. **Compile-time Resolution**: All imports are resolved at compile time. Missing files or circular dependencies result in compilation errors, not runtime failures.

2. **Type Safety**: Imported functions maintain full type information. The compiler verifies type compatibility across module boundaries.

3. **No Runtime Overhead**: Module imports are compile-time constructs. There is no runtime cost for importing or accessing module functions.

4. **Namespace Isolation**: Private abstractions (those without `pub`) are not accessible to importing modules, ensuring proper encapsulation.

5. **Path Verification**: The compiler validates that all import paths exist and are accessible during the compilation phase.

6. **Circular Dependency Detection**: The compiler detects and rejects circular imports, preventing infinite compilation loops.

7. **Single Definition Rule**: Each imported module is guaranteed to be included exactly once, even if multiple files import it.

8. **Semantic Consistency**: Imported modules are proper abstractions - they follow the same rules as all other HAPL abstractions, with no special compiler directives.

## Design Philosophy

HAPL's import system reflects its core principle that **everything is an abstraction**:

- **No Magic Symbols**: Instead of special directives like `@include`, HAPL uses natural language constructs (`module from` and `from...use`)
- **Consistent Syntax**: Module imports follow the same pattern as all other abstraction declarations
- **Type Constructors**: Variants like `Ok` and `Err` are regular type constructors, not special compiler constructs
- **Explicit and Clear**: The syntax makes it immediately obvious what you're importing and how you'll access it
- **Two Import Styles**: 
  - `abstraction Name of module from "path"` for organized module imports
  - `from "path" use function` for direct function imports (like Python's `from...import`)

This design ensures that HAPL's import system is both powerful and semantically transparent - there's no "magic" happening behind the scenes.

## Summary

HAPL's import system provides a clean and type-safe way to organize code across multiple files. Key features include:

- **Semantic imports** using `abstraction Name of module from "path"` syntax
- **Simple imports** using `from "path" use function_name` for direct access
- **Module-based organization** for collections of related functions
- **Public/private control** through the `pub` keyword
- **Compile-time guarantees** for type safety and dependency resolution
- **Zero runtime overhead** with full optimization across module boundaries
- **No special symbols** - everything follows HAPL's abstraction-first philosophy

The import system encourages modular design while maintaining HAPL's core principles of semantic clarity, type safety, and performance.