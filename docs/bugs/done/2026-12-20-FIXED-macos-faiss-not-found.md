# macOS Meson setup cannot find Homebrew FAISS

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 FAISS failed on macOS.
- 🔷 FAISS is only needed for semantic search.
- 🔷 If semantic search is disabled, FAISS should not be needed.
- 🔷 Option A looks fine. It does not look like too much work.

### Success scenario

- `meson setup` on GitHub `macos-latest` finds the libraries that build needs, or the Darwin build does not ask for FAISS.
- `ninja -C build ollmapp/ollmchat ollmapp/ollmchat-cli ollmfilesd/ollmfilesd` completes on that runner.
- Linux, Windows, and Android builds still require FAISS for `libocvector2` and `ollmfilesd`.
- A macOS compile failure still does not skip Publish.

### Current behavior

- What you said
  - FAISS failed on macOS.
  - FAISS is only needed for semantic search, so disabling semantic search should remove the need for it.
- Observable outcome
  - Release `v1.4.27` job **macOS / Native macOS Homebrew compile** failed in **Build OLLMchat**.
  - **Install Homebrew dependencies** succeeded, including the FAISS 1.16.1 bottle.
  - `meson setup` stopped at `config/meson.build:65` with `C shared or static library 'faiss' not found`.

### Codebase observed behavior

- [`.github/workflows/macos-build.yml`](../../.github/workflows/macos-build.yml) installs Homebrew `faiss` and `libomp`.
- The same workflow adds only the `libomp` prefix to `LDFLAGS` and `CPPFLAGS`.
- [`config/meson.build`](../../config/meson.build) finds FAISS with `cc.find_library('faiss', required: true)` and no Homebrew `dirs`.

```meson
  faiss_dep = declare_dependency(
    dependencies: [cc.find_library('faiss', required: true)],
  )
```

- [`meson.build`](../../meson.build) already asks `brew --prefix` on Darwin for the Vala VAPI directory.
- [`libocvector2/meson.build`](../../libocvector2/meson.build) compiles `faiss_c_wrapper.cpp`, which includes `<faiss/IndexHNSW.h>`.
- [`ollmfilesd/meson.build`](../../ollmfilesd/meson.build) always depends on `ocvector2_vapi_dep` and compiles `Vector/*.vala`.
- [`meson_options.txt`](../../meson_options.txt) has no option that disables FAISS or semantic search.
- The chat app talks to semantic search over RPC. The FAISS library itself lives in `libocvector2` / `ollmfilesd`.
- Homebrew `faiss` is not keg-only. Homebrew `openblas` is keg-only because macOS ships Accelerate.
- [`config/meson.build`](../../config/meson.build) later probes `openblas` with `cc.find_library('openblas')` and no Darwin keg dirs. That probe has not run yet on this job.

### Debugging

#### Current debug output

- GitHub Actions job `156026025740` on Release run `50565697174`, 2026-12-20. FAISS bottle install:

```
==> Installing faiss
==> Pouring faiss--1.16.1.arm64_tahoe.bottle.tar.gz
🍺  /opt/homebrew/Cellar/faiss/1.16.1: 310 files, 12.5MB
```

- Same job. Meson `find_library('faiss')` link line and error:

```
Command line: `cc -L/opt/homebrew/opt/libomp/lib -I/opt/homebrew/opt/libomp/include ... -lfaiss -Wl,-undefined,dynamic_lookup` -> 1
stderr:
ld: library 'faiss' not found
clang: error: linker command failed with exit code 1 (use -v to see invocation)
...
config/meson.build:65:22: ERROR: C shared or static library 'faiss' not found
```

#### Debug code added (remove when complete)

None.

### Proposed fix

Homebrew installed FAISS. Meson looked for `-lfaiss` with only `-L/opt/homebrew/opt/libomp/lib`. Apple `ld` does not search `/opt/homebrew/lib` unless that path is passed. The FAISS bottle is in `/opt/homebrew/Cellar/faiss/1.16.1` and linked under the Homebrew prefix.

FAISS is the semantic-search library. The chat binary does not link it. `ollmfilesd` does, through `libocvector2`. There is no existing switch that drops that dependency.

#### ✔️ Option A — keep semantic search on macOS

- On Darwin, search the Homebrew prefix for `libfaiss` and FAISS headers, same `brew --prefix` already used for Vala VAPIs.
- Search `brew --prefix openblas` for OpenBLAS. That formula is keg-only, so its libs are not in `/opt/homebrew/lib`.
- Keep Linux / Windows / sysroot FAISS lookup as it is.

##### [`config/meson.build`](../../config/meson.build) — FAISS

###### Replace with

```meson
# --- FAISS (libocvector2 / ollmfilesd) ---
faiss_lib_dirs = bundle_lib_dirs
faiss_include_args = bundle_include_args
if host_machine.system() == 'darwin' and not bundle_using_sysroot
  faiss_lib_dirs += darwin_prefix / 'lib'
  faiss_include_args += '-I' + darwin_prefix / 'include'
endif
if bundle_using_sysroot or faiss_lib_dirs.length() > 0
  faiss_lib = cc.find_library('faiss', dirs: faiss_lib_dirs, required: true)
  faiss_dep = declare_dependency(
    dependencies: [faiss_lib],
    compile_args: faiss_include_args,
  )
else
  faiss_dep = declare_dependency(
    dependencies: [cc.find_library('faiss', required: true)],
  )
endif
```

##### [`config/meson.build`](../../config/meson.build) — OpenBLAS dirs

###### Add

After `openblas_dirs` is filled for sysroot / Windows prefix:

```meson
if host_machine.system() == 'darwin' and not bundle_using_sysroot
  darwin_brew_openblas = find_program('brew', required: false)
  if darwin_brew_openblas.found()
    openblas_dirs += run_command(
      darwin_brew_openblas, '--prefix', 'openblas', check: true
    ).stdout().strip() / 'lib'
  endif
endif
```

##### [`.github/workflows/macos-build.yml`](../../.github/workflows/macos-build.yml)

###### Replace with

```yaml
          export LDFLAGS="-L$(brew --prefix)/lib -L$(brew --prefix libomp)/lib -L$(brew --prefix openblas)/lib ${LDFLAGS:-}"
          export CPPFLAGS="-I$(brew --prefix)/include -I$(brew --prefix libomp)/include -I$(brew --prefix openblas)/include ${CPPFLAGS:-}"
```

#### Option B — macOS MVP without semantic search

- Do not install `faiss` on the macOS job.
- Do not build `libocvector2` on Darwin.
- Compile `ollmfilesd` without `OLLMvector2`, `Vector/*.vala`, and the FAISS VAPI.
- Codebase RPC and vector scan stay on Linux and Windows.
- This is the same kind of Darwin cut as skipping `libocwebkit`, and it touches every `ollmfilesd` file that names `OLLMvector2`.

##### [`meson.build`](../../meson.build)

###### Replace with

```meson
  if host_machine.system() != 'darwin'
    subdir('libocvector2')     # Depends on libocsqlite, libollmchat (no libocfiles)
  endif
```

##### [`ollmfilesd/meson.build`](../../ollmfilesd/meson.build)

- Drop `ocvector2_vapi_dep`, `--pkg=fiass`, `--pkg=ocvector2`, and the `libocvector2` include / vapidir / rpath on Darwin.
- Drop `Codebase.vala`, `SQT/VectorMetadata.vala`, and `Vector/*.vala` from the Darwin source list.
- Gate remaining `OLLMvector2` call sites in `ProjectManager`, `Application`, `File`, `Folder`, `DeleteManager`, `FileAlias`, `FileBase`, and `ProjectFile` with `#if !MACOS`, or compile Darwin stubs for those types.

##### [`.github/workflows/macos-build.yml`](../../.github/workflows/macos-build.yml)

###### Remove

```yaml
            faiss \
            libomp \
```

and the `libomp` `LDFLAGS` / `CPPFLAGS` lines.

### LLM

- ℹ️ macOS job: https://github.com/roojs/OLLMchat/actions/runs/50565697174/job/156026025740
- ℹ️ Prior Darwin MVP: [`docs/bugs/2026-12-19-FEATURE-macos-mvp-build.md`](2026-12-19-FEATURE-macos-mvp-build.md)
- ℹ️ `continue_on_error` caller fix: [`docs/bugs/done/2026-12-20-FIXED-release-workflow-macos-caller-invalid.md`](done/2026-12-20-FIXED-release-workflow-macos-caller-invalid.md)
- ℹ️ `eval "$(brew shellenv)"` sets `PATH`. It does not add `/opt/homebrew/lib` to the linker search path.
- ℹ️ FAISS formula is not keg-only. The failed link line never passed `-L/opt/homebrew/lib`.
- ℹ️ After FAISS is found, Option A still has to compile `faiss_c_wrapper.cpp` against Homebrew headers and link OpenBLAS or Accelerate.
- 💩 Homebrew caveats on this runner named only `libxml2` and `libffi` as keg-only. Formula API still marks `openblas` keg-only (`shadowed_by_macos`).
- 🚫 Do not treat the failure as a missing Homebrew bottle. The bottle poured.
- 🚫 Do not skip FAISS by deleting `brew install faiss` while Meson still requires `libfaiss`.
- 🚫 Do not add a defensive `required: false` FAISS probe that continues with a missing library.
- ✔️ 2026-12-20: user chose Option A. Darwin Meson now searches the Homebrew prefix for FAISS and `brew --prefix openblas` for OpenBLAS. The macOS workflow passes those prefixes in `LDFLAGS` and `CPPFLAGS`.
- ✔️ Linux `meson setup /tmp/ollmchat-faiss-check` found `faiss`. `ninja` built `libocvector2/libocvector2.so` and `ollmfilesd/ollmfilesd`.
- 🚫 Option B was not applied.
- ⏳ Darwin compile is unverified on this Linux host. The next `macos-build.yml` run is the check. That workflow is not on GitHub until this change is pushed.
- ℹ️ Agents must not run `scripts/release.sh`.
- ✅ 2026-12-21 — user confirmed whole report done. Darwin FAISS / Homebrew prefix fix is on `main`.
