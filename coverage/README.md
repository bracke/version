# Command coverage

Build Hostkit and Project Tools in their sibling checkouts first. Run these commands from the Version root.

```sh
alr exec -- gprbuild -P coverage/command_reports.gpr
tools/bin/command_coverage
tools/bin/command_coverage --parity
tools/bin/command_coverage -u
```

The default report compares the two command inventories in this directory,
accounting for deliberate renames, excluded commands and internal helpers.
The parity report compares command dispatch in `src/version-cli.adb` with
the first word of each case in `tools/parity/*.cases`. Use `-u` for one
uncovered command per line. The report reads the cases without executing
them.

## Comparing Version with Git

Build the reports as shown above and build Version with `alr build`. From the
repository root, use `tools/bin/parity` for all suites or filter by case filename.

```sh
tools/bin/parity --validate
tools/bin/parity status
tools/bin/parity basic tools/parity/status.cases
```

Validation checks all scheduled rows without running a case. The last command selects one setup and one case file. It prints individual
differences. Scheduled runs use the limits in `tools/parity/suites.txt` and
fail if any suite exceeds its limit. Set `V` to test another Version executable.

Each side of each comparison starts with a fresh repository. The first column
in `suites.txt` selects a procedure in `coverage/prepare_fixture.adb`. Add new
setups there and register the name in the dispatch at the end of the file.
The Ada code invokes Git and file utilities directly. The same build produces
`tools/bin/test_fixture`. Keep it beside `parity`. Use `Fixture_Programs.Install`
for hooks, editors, external diff tools and bisect probes. Use inert data for
file mode tests. Never generate a script in a test repository.

Case rows contain literal arguments, an optional input and an optional named
check, separated by ` :: `. For example, `fmt-merge-msg :: fm-tag.txt` reads a
fixture file. A dash means empty input. Inline input starts with `text:` and
uses `\n` for line feeds. Use `@oid:main` to resolve a revision or `@pack:idx`
to select a single pack index. `@change-message` passes the absolute path of
the compiled history message filter to `filter-branch`.

Keep case data trusted. The Ada runner passes each argument directly to the
program and captures both streams with a 30-second limit per invocation.
Add follow-up checks in `Observe` and multi-step scenarios in `Scenario` in
`coverage/compare_case.adb`. The two sides use separate repositories.
