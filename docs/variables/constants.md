# Constants

Constants are **compile-time, immutable abstractions** that represent fixed semantic values. They cannot be rebound after declaration.

## Syntax
```hapl
abstraction CONSTANT_NAME of static const Type = value
```
## Example
```hapl
abstraction MIN_CELSIUS of static const Float which -273.15
abstraction MAX_FAHRENHEIT of static const Float which 1000.0
abstraction PI of static const Real which 3.14159265359
abstraction GOLDEN_RATIO of static const Real which 1.618033988749
```
### Semantic Constants
```hapl
abstraction ABSOLUTE_ZERO of static const Kelvin which 0.0 |>> Kelvin
abstraction SPEED_OF_LIGHT of static const MetersPerSecond which 299792458.0
abstraction PLANCK_CONSTANT of static const JouleSeconds which 6.62607015e-34
```

