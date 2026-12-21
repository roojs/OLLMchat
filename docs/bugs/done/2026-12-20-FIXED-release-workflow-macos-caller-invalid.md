# Release workflow is invalid after the macOS caller job

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Both docs and release failed when this was pushed up.

### Success scenario

- A `main` push does not record a failed **Release** run from an invalid workflow file.
- Pushing `v1.4.27` starts the Release jobs: Android, Debian, AppImage, Windows, Fedora, openSUSE, and macOS.
- A macOS compile failure does not skip Publish.
- **X - Publish Valadoc to GitHub Pages** still publishes the Valadoc site.

### Current behavior

- What you said
  - Both docs and release failed when this was pushed up.
- Observable outcome
  - Commit `3aaefe7c` (`fix the write streaming changes and update release`) is on `origin/main`.
  - Tags `v1.4.27` and `v1.4.27-packages` point at that commit.
  - GitHub Latest is still `v1.4.26`.
  - Three **Release** runs for that commit failed in 0s with no jobs.
  - **X - Publish Valadoc to GitHub Pages** run `50564819142` succeeded, including Generate Valadoc and Deploy to GitHub Pages.

### Codebase observed behavior

- [`release.yml`](../../.github/workflows/release.yml) calls the macOS workflow and sets `continue-on-error` on that caller job:

```yaml
  build-macos:
    name: macOS
    if: ${{ !endsWith(github.ref_name, '-packages') }}
    continue-on-error: true
    uses: ./.github/workflows/macos-build.yml
    permissions:
      contents: read
```

- GitHub rejects `continue-on-error` on a reusable-workflow caller. The parser then treats the job as a normal job, so `uses` is unexpected and `runs-on` is missing.
- [`macos-build.yml`](../../.github/workflows/macos-build.yml) is a reusable workflow (`workflow_call`) with a real `runs-on: macos-latest` job.
- [`x-debian.yml`](../../.github/workflows/x-debian.yml) puts `continue-on-error: true` on **Trixie packages**, which has `runs-on`. That is the in-tree pattern.
- Publish `needs` does not include `build-macos`.

### Debugging

#### Current debug output

- GitHub Actions annotation on runs `50564817914`, `50564844166`, and `50564844193`, 2026-12-20

```
Invalid workflow file: .github/workflows/release.yml#L1
(Line: 95, Col: 5): Unexpected value 'uses', (Line: 92, Col: 5): Required property is missing: runs-on
```

- The same annotation appeared on the 2026-12-19 `main` pushes after the macOS caller was added (`50484653901`, `50489230663`).

#### Debug code added (remove when complete)

None.

### ✔️ Proposed fix

Remove `continue-on-error` from the Release caller. Put that flag on the macOS job that has `runs-on`, and turn it on only when Release calls the workflow.

#### [`release.yml`](../../.github/workflows/release.yml) — `build-macos`

##### Replace with

```yaml
  build-macos:
    name: macOS
    if: ${{ !endsWith(github.ref_name, '-packages') }}
    uses: ./.github/workflows/macos-build.yml
    with:
      continue_on_error: true
    permissions:
      contents: read
```

#### [`macos-build.yml`](../../.github/workflows/macos-build.yml) — header and job

##### Replace with

```yaml
# Compile-only smoke on Apple Silicon. Prefer a later report for .dmg / Release attach.
# Iterate with: gh workflow run macos-build.yml --ref <branch>
# Release calls this with continue_on_error, so a failure does not skip Publish.
name: X - Native macOS Homebrew compile

on:
  workflow_dispatch:
  workflow_call:
    inputs:
      continue_on_error:
        description: Do not fail the caller when the macOS compile fails
        type: boolean
        default: false

permissions:
  contents: read

jobs:
  build-macos:
    name: Native macOS Homebrew compile
    runs-on: macos-latest
    continue-on-error: ${{ inputs.continue_on_error == true }}
```

#### [`docs/creating-releases.md`](../creating-releases.md) — macOS compile sentence

##### Replace with

```markdown
6. Compiles **macOS** on `macos-latest` with Homebrew ([`macos-build.yml`](../.github/workflows/macos-build.yml)). Release calls that workflow with `continue_on_error`. A macOS failure does not skip Publish and does not attach a `.dmg`.
```

### LLM

- ℹ️ Docs run: https://github.com/roojs/OLLMchat/actions/runs/50564819142
- ℹ️ Release runs: https://github.com/roojs/OLLMchat/actions/runs/50564817914 , https://github.com/roojs/OLLMchat/actions/runs/50564844166 , https://github.com/roojs/OLLMchat/actions/runs/50564844193
- ℹ️ The earlier `v1.4.27` A11y compile failure is out of scope for this report.
- ℹ️ Agents must not run `scripts/release.sh`. After this workflow fix is on `main`, the human retry is `./scripts/release.sh --retry`.
- 🚫 Do not put `continue-on-error` back on the Release caller job.
- 🚫 Do not add `runs-on` to the Release macOS caller.
- ✔️ Applied the caller `uses`/`with` shape and moved `continue-on-error` onto the macOS job.
- ✅ 2026-12-21 — user confirmed whole report done. Release workflow caller shape is correct on `main`.
