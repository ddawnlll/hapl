# Data transformations

Common transforms in the v1 standard library:

- Strings (`std/io`): `trim`, `split_lines`, `starts_with`,
  `contains_str`, `to_upper`/`to_lower` (ASCII + Latin-1/Latin
  Extended-A incl. ß→SS, ſ→S, ı→I, İ→i̇ specials), UTF-8 validation
  and decoding.
- Slices (`std/iter`, `std/collections`): map/filter/fold, search,
  max, sorting helpers.
- Parsing (`std/json`, `std/io`): JSON value parse/render, integer and
  float parsing with explicit `Optional`/`Result` failure channels.

Transforms are ordinary functions: semantic types are preserved
through them, and validating constructors are the sanctioned way to
turn untrusted text into domain types (spec §3).
