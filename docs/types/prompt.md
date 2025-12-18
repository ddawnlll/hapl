```markdown
# Directory: types

## Purpose
HAPL's type system is abstraction-based: every type is an abstraction with semantic meaning. Types support inference, constraints, interfaces, and kind hierarchies.

## Type Definitions

**Atomic types:** `@atomic("TypeName")` - Built-ins: `Int`, `Bool`, `Char`, `Float`, `String`  
**Custom types:** `abstraction TypeName of type which | field1: Type1 | field2: Type2`  
**MetaType:** Describes types themselves with `kind`, `properties`, `constraints`  
**Kinds:** `*` (concrete), `* -> *` (type constructor), `* -> * -> *` (multi-param)

## Type Implementations

**Interface:** `abstraction InterfaceName of Interface which | method: (T -> U) abstracts SemanticMeaning`  
**Implementation:** `abstraction TypeName of type which | method: lambda ... which abstracts InterfaceName`  
**Existential:** `abstraction Name of existential which | Type: Interface | impl: Type which abstracts Interface`

## Constraints

**`requires` (precondition):** `requires lambda input: condition` - Validates input values  
**`ensures` (postcondition):** `ensures lambda output: condition` - Validates output values  
**On types:** `abstraction T of Float which val ensures val >= 0.0`  
**On functions:** `bind abstraction name : Input -> Output of requires lambda x: ... ensures lambda y: ... lambda x: body`  
**Compiler verifies:** Constraints checked at compile-time when possible, runtime otherwise

## Which vs With

**`which`:** Complete definition/redefinition - all fields required  
**Syntax:** `abstraction name of Type which | f1: v1 | f2: v2`  
**`with`:** Partial update - only specified fields change  
**Syntax:** `name = Type with | f1: new_value`  
**Rules:** `which` requires exhaustiveness, `with` preserves unspecified fields

## Type Inference

**Full inference:** `abstraction name which expression`  
**Type hint:** `abstraction name of Type which expression`  
**Partial hint:** `abstraction name of Container[_] which expression`  
**Generic inference:** `lambda x of T -> T: expr` infers `forall T <: Constraint. (T -> T)`

## Rules

- All types are abstractions with semantic meaning
- Type inference finds most general (principal) type
- Constraints verified at compile-time
- `abstracts` keyword establishes interface relationships
- Kinds classify types: concrete (`*`) vs constructors (`* -> *`)
- `which` = complete, `with` = partial update
- Inference preserves abstraction semantics (Celsius stays Celsius)

## AI Usage
Use for: type definition syntax, interface/implementation patterns, constraint syntax, type inference rules, which/with semantics, kind hierarchies, existential types.
```
