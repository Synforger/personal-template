# How this repository is verified

`task ci` is the full gate suite of the template itself (see `CONTRIBUTING.md`):

- the shipped list: every file of `_core/` is on a line of `_core/.tooling/template/paths.base.txt`, and the
  root's copies equal `_core/`'s (`.tooling/local-ci/check_paths_list.py`)
- the docs check over the template's own documents
- the contract table `tests/contracts.txt`: every bats file is tied to a promise
- the bats suite (`brew install bats-core`, go-task), which builds throwaway repositories under the test's
  temporary folder

A change to the shipped `_core/.github/workflows/ci.yml` runs nowhere in this repository: the template's own
`.github/workflows/ci.yml` has the same shape, setup action included.
