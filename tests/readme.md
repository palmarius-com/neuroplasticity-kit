# Tests

`test_field_cases.ps1` runs the kit tools in fresh test repositories and
checks the behaviour fixed for the field-test findings NK-01, NK-05,
NK-06, NK-07, NK-09 and NK-15, plus the edge cases found while fixing
them. This folder sits outside `put_in_your_repo_root/`: it is not copied
into user repositories and does not touch the kit's manifest.

## Run

From the repository root:

```powershell
pwsh -NoProfile -File tests/test_field_cases.ps1 -Out <new folder>
pwsh -NoProfile -File tests/test_field_cases.ps1 -Out <new folder> -Shell powershell.exe
```

- `-Out` (required): a folder that does not exist yet. Every test
  repository, the stream logs and `report.md` go there. The script stops
  if the folder exists and deletes nothing.
- `-Kit`: the kit to test, default `put_in_your_repo_root` next to this
  folder. Another compatible kit copy works too (same baseline keys,
  with `trust.ps1`), for example one taken with
  `git archive <commit> put_in_your_repo_root`.
- `-Shell`: the shell that runs the kit tools, `pwsh.exe` (default) or
  `powershell.exe` (Windows PowerShell 5.1).
- `-Remanifest`: writes the manifest in each test copy first, for a kit
  working tree whose manifest is not up to date yet.

The harness itself runs under PowerShell 7 and under Windows PowerShell
5.1. Needs git 2.32 or later.

Exit code 0 when every case is met, 1 otherwise. The console shows a
table and the summary line `Met: n of m`; `report.md` holds the table
(expected, actual, met) and every kit tool call (also `manifest.ps1`
with `-Remanifest`) with its stdout, stderr and exit code. `report.md`
holds absolute paths and the computer name of the run: check it before
sharing it.

## How a test repository is made

One fresh repository per scenario (some scenarios hold several cases),
set up with a simplified part of
`_session/kit/procedures/setup_new_repo.md`: kit copy, `git init`, a
neutral local identity, no remote, `.gitignore` and `.gitattributes` from
the kit's templates. No `README.md` is made. Cases about a missing or
broken ignore state make that state on purpose and ask git itself
(`git check-ignore`) that it is really there. The session start case
approves the kit locally with `trust.ps1` (without `-Expect`; the
published fingerprint is not checked here).

For the whole run, inherited `GIT_*` variables are removed (`GIT_DIR`,
`GIT_WORK_TREE`, `GIT_INDEX_FILE` ...); `GIT_CONFIG_GLOBAL` points to a
file in `-Out` whose `core.excludesFile` is an empty file,
`GIT_CONFIG_NOSYSTEM=1`, and `XDG_CONFIG_HOME` and `KIT_GUARD_DIR` point
into `-Out`. A pre-check stops the run unless git reports that
`core.excludesFile` (read with `git config --global`) is that empty file
and `git check-ignore` does not ignore `_session/user/probe.txt` in an
empty repository. At the end every variable is as before;
one that was not set is removed again. Nothing is written outside `-Out`.

## What the cases cover

Every check asks for the expected exit code of the tool and reads stdout
and stderr apart.

- NK-01: `check.ps1` asks git whether the private places are ignored,
  not the comment marker of the kit block; tracked private files; the
  "Track everything" setting; Settings read only from the real section.
- NK-05: `times.ps1` counts a run once, not as running and user time.
- NK-06: an impossible journal timecode is reported by `check.ps1` and
  skipped by `start.ps1` and `times.ps1`.
- NK-07: no gap questions from `start.ps1` and the session start hook
  when time is not tracked; dated and remarked setting values.
- NK-09: the topic reminder's "log" is a word, not part of Blog or
  Katalog; changelog, syslog and Logfile still remind.
- NK-15: no line-width error for journal lines; task files still checked.

Not covered: the other tools (`task.ps1`, `renumber.ps1`,
`migrate_tasks.ps1`, `journal_stamp.ps1`, `install_guard.ps1`,
`kit_guard.ps1`), the kit-check paths of the session start hook (changed
or missing approval), macOS and Linux, and how agents act on the output.
