# Agent instructions

Use Ada 2022 for automation, including builds, tests, fixture generators,
benchmarks, release checks and CI helpers. Do not create, generate, restore
or run scripts. This includes temporary wrappers and inline interpreter
commands. Use the existing compiled tools and pass arguments directly.
If a tool is missing, implement it in Ada and document how to build and
test it. Keep test inputs as data and use compiled helpers for executable
fixtures. Keep script syntax samples confined to parser input.
Use `Version.Git_Fixtures` for direct test commands and `Integration_Scenarios`
for multi-step comparisons. Install executable fixtures with `Fixture_Programs.Install`.
Validate parity data with `tools/bin/parity --validate` after building the coverage tools.

This crate enforces GNAT 15 through Alire with `gnat_native = "=15.2.1"` in
every active manifest. Do not run plain system GNAT, GPRBuild, GNATprove,
GNATdoc, or related `gnat*` tools from `PATH`.

Use Alire-selected tools:

```sh
alr exec -- gnatls --version
alr build
cd tests && alr exec -- gprbuild -P tests.gpr
alr exec -- gprbuild -P tools/tools.gpr
```

The compiler version command must report `GNATLS 15.x`.

See `CLAUDE.md` for the full repository guidance.
