# Fedora release RPM build 404s the previous humanity-icon-theme

**Status:** ✔️

### User decisions required

- 💩 Commit this fix, then run `./scripts/release.sh --retry` so `v1.4.25` rebuilds. Agents cannot tag.

### User reported

- 🔷 The GitHub release build failed on Fedora.

### Success scenario

- The Fedora 44 RPM job downloads the current Tumbleweed `humanity-icon-theme` package.
- `v1.4.25` Release gets past **Fedora / Fedora 44 RPMs** and Publish runs.

### Current behavior

- Release run [48690994595](https://github.com/roojs/OLLMchat/actions/runs/48690994595) for `v1.4.25`.
- **Fedora / Fedora 44 RPMs** failed in **Build RPMs**. Every other package job succeeded. Publish was skipped.
- After `dnf` finished, the log is `curl: (22) The requested URL returned error: 404`.

### Codebase observed behavior

- [`scripts/ci/build-rpm.sh`](../../scripts/ci/build-rpm.sh) lists `https://download.opensuse.org/tumbleweed/repo/oss/noarch/` and keeps the first `humanity-icon-theme-*.noarch.rpm` name.
- That index lists `humanity-icon-theme-0.6.16-1.8.noarch.rpm` (3 Jul 2026) before `humanity-icon-theme-0.6.16-1.9.noarch.rpm` (7 Dec 2026).
- openSUSE installs `humanity-icon-theme` from its own repo and does not use this download.

### Debugging

#### Current debug output

- Job log `149666024517`, 2026-12-11 01:33 UTC.

```text
Complete!
curl: (22) The requested URL returned error: 404
##[error]Process completed with exit code 22.
```

#### Debug code added (remove when complete)

None.

### Proposed fix

#### Remove — first listed RPM name in [`scripts/ci/build-rpm.sh`](../../scripts/ci/build-rpm.sh)

```bash
    humanity_rpm="${humanity_list%%$'\n'*}"
```

#### Replace with

```bash
    humanity_rpm="$(printf '%s\n' "$humanity_list" | sort -uV | tail -n 1)"
```

#### Add — immediately before the `curl` of that RPM

```bash
    echo "Installing ${humanity_rpm}"
```

### LLM

- ✔️ Applied. The script also prints the chosen filename before `curl`.
- ℹ️ `sort -V` picks `1.9` over `1.8`. A mirror that has dropped `1.8` no longer 404s the download.
- ℹ️ Retry is `./scripts/release.sh --retry` after the fix is on `main`. That retags `v1.4.25` and `v1.4.25-packages`.
