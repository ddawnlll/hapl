```markdown
# Directory: modules

## Purpose
Module system and imports via `@include`, with public/private visibility.

## Syntax
- Import: `@include("path/to/file")`
- Export abstraction: `pub abstraction name ...`
- Export module: `pub module name | abstraction ...`
- Bind module: `abstraction Local of module = @include("path")`
- Access: `Module.func` or direct use when imported into scope

## Rules
- Only `pub` items are importable; private remain hidden
- Imports resolved at compile time; circular imports rejected
- Single definition rule: module included once

## Examples
- Simple import and use; module import with dot access; multiple exported functions

## AI Usage
Use for: import/export syntax, module organization, visibility, and compile-time guarantees.
```
