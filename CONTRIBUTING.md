# Contributing

Thanks for helping. praetorian is small on purpose: bash, the tools macOS
ships, and nothing to install. Please keep it that way.

## Before you open a pull request

1. Run the checks. Everything goes through pinned containers, so the only
   requirement is Podman or Docker (`CONTAINER_ENGINE` picks one):

   ```sh
   ci/check                 # lint, format, secrets, workflows, tests
   ci/check lint tests      # a subset
   ci/check fix-format      # apply shfmt's formatting
   ```

   `ci/check` finds the files to check by glob (`praetorian`,
   `praetorian-sudo-setup`, `praetorian-schedule`, `lib/*.sh`, `ci/*`,
   `tests/*.bats`, `tests/stubs/*`): a new file there is checked without
   editing it. A new script at the top of the repository has to be added
   to that list in `ci/check`.

2. On a Mac, also run the tests under macOS's own `/bin/bash` 3.2 and BSD
   tools (fetches bats-core at a pinned commit into a temp directory,
   installs nothing):

   ```sh
   ci/macos-tests
   ```

   The tests run in parallel, two per processor; `ci/macos-tests --jobs 1`
   runs them one at a time.

3. Add or update tests in `tests/*.bats` for any behavior change. The
   fakes in `tests/stubs/` replace `brew`, `port`, `sudo` and friends:
   the tests never run the real ones. A new `.bats` file is picked up by
   both runners automatically. Check that a new test fails when the
   condition it covers is broken (negate it, move a limit by one): a test
   that passes either way protects nothing.

4. Add a line to the "Unreleased" section at the top of
   [CHANGELOG.md](CHANGELOG.md) (create it above the latest version when
   it isn't there). When releasing, rename "Unreleased" to the new
   version and its date, and bump `PRAETORIAN_VERSION` in `praetorian`
   and the "Latest release" heading of the README together: the first
   numbered entry of the CHANGELOG, `PRAETORIAN_VERSION` and the README
   must match (a test checks all three).

GitHub Actions runs `ci/check` and `ci/macos-tests` on every pull request
(each push to its branch) and on `main` once merged. A merge needs the
`quality-gate` job, which fails when a job that had tests to run didn't
run them. A branch without a pull request isn't checked by CI: run both
locally before opening one.

## Commit messages

One commit per file (or per directory when the files go together, such
as `tests/stubs/`), with a one-line subject and no body:

```
ADDING --> <path> {<what it is>}
UPDATING --> <path> {<what changed>, <what else changed>}
```

`ADDING` for a new file, `UPDATING` for a change. The braces say what
changed, not how. Examples from the history:

```
ADDING --> lib/doctor.sh {--doctor read-only health check with quoted fix commands, formula_external_users}
UPDATING --> ci/check {Pick the first container engine whose daemon answers}
UPDATING --> tests/stubs/brew {info --json=v2, installed on request, uninstall, info --cask, per-formula dependents}
```

## Conventions

The full list is in the README, section
[Conventions](README.md#conventions). The essentials:

- bash 3.2 compatible: no associative arrays, no `mapfile`, no
  `declare -g`, no negative array indices.
- `set -euo pipefail`; a planned exit is `finish <code>`, never `exit`.
- A function whose failure must stop the session is never called on the
  left of `||` or `&&`, or in an `if`: bash turns `set -e` off inside it.
- `shfmt -i 4 -ci`, and ShellCheck at `--severity=style` with no finding
  (a `disable` only on the line that needs it, with the reason).
- Code, comments, documentation and terminal output in English.
- Every block explains why, what was *not* done, and how to unblock it
  (`block` in `lib/ui.sh`).
- In tests, every `[[ … ]]` assertion ends with `|| false`: under macOS's
  bash 3.2, a failing `[[ ]]` that isn't the test's last command doesn't
  fail the test.

## Don't run Homebrew developer commands

Never run `brew cat`, `brew linkage` or any other command from Homebrew's
`dev-cmd/`, in praetorian or while investigating a problem: one such
command silently turns on developer mode, and the next `brew update`
moves Homebrew to its unreleased `main` branch (see decision 13 in the
README). Use `brew info`, `brew list`, `brew deps` instead.

Don't run the real `praetorian`, `brew`, `port` or `sudo` from the tests
either: use the fakes.

## Security issues

Not in a public issue or pull request: see [SECURITY.md](SECURITY.md).

## License

By contributing, you agree that your contribution is licensed under the
GPL-3.0-or-later, like the rest of the project (see [LICENSE](LICENSE)).
