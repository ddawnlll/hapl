# Community

HAPL is developed in the open in its Git repository; the website and
specification live alongside the compiler. Practical starting points:

- Read `spec/README.md` for the normative language definition and its
  implementation status per section.
- Build the compiler and run the suite (`cargo test` in `compiler/`)
  plus the examples in `examples/`.
- Report issues against the behaviors the spec marks as implemented;
  spec sections marked as deviations/limitations are the honest
  backlog.

There is no separate forum, chat, or package registry in v1: path
dependencies and the shipped standard library are the distribution
story (spec §7).
