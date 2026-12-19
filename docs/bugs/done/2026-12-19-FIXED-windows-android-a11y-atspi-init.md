# Windows and Android release builds fail compiling A11y.vala

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Windows and Android builds failed on the release build.

### Success scenario

- The `v1.4.27` Windows installer job compiles `libocwebkit`.
- The `v1.4.27` Android APK job compiles `libocwebkit`.
- Linux `libocwebkit` still compiles with AT-SPI.
- Windows and Android a11y dump still call the platform `init()` (`Win32Atspi` / `AndroidAtspi`).

### Current behavior

- What you said
  - Windows and Android builds failed on the release build.
- Observable outcome
  - GitHub Actions **Release - v1.4.27** (`50442593123`) failed.
  - Debian, Fedora, openSUSE, and AppImage jobs succeeded.
  - **Windows / Windows installer** failed at **Build OLLMchat**.
  - **Android / Android APK** failed at **Build chat APK**.
  - **Publish** was skipped.

### Codebase observed behavior

- [`libocwebkit/A11y.vala`](../../../libocwebkit/A11y.vala) selects the platform tree with `using`:

```vala
#if ANDROID
using AndroidAtspi;
#elif WINDOWS
using Win32Atspi;
#else
using Atspi;
#endif
```

- Linux-only AT-SPI calls in that file already sit under `#if LINUX` (`Atspi.set_main_context`, `Atspi.exit`, bus restart).
- Before the fix, the non-Linux branches of [`wait_ready`](../../../libocwebkit/A11y.vala) and [`dump_sync`](../../../libocwebkit/A11y.vala) called `Atspi.init()`.
- [`v1.4.26`](../../../libocwebkit/A11y.vala) called unqualified `init()` so the `using` alias resolved `Atspi` / `Win32Atspi` / `AndroidAtspi`.
- [`Win32Atspi.init`](file:///home/alan/git/webview2-gtk/lib/webview2gtk/win32atspi/Win32Atspi.vala) and [`AndroidAtspi.init`](file:///home/alan/git/webkitgtk-android/lib/webkitgtkandroid/AndroidAtspi.vala) both exist as `public void init()`.
- The Linux name `Atspi` is not in scope on Windows (`--define=WINDOWS`) or Android (`--define=ANDROID`).
- After the fix, those two non-Linux sites call `init()`. Remaining `Atspi.init()` is inside `#if LINUX`.

### Debugging

#### Current debug output

- Windows job `155642177267`, Release - v1.4.27, 2026-12-19
```
../libocwebkit/A11y.vala:231.3-231.7: error: The name `Atspi' does not exist in the context of `OLLMwebkit.A11y.wait_ready'
  231 | 		Atspi.init();
../libocwebkit/A11y.vala:400.4-400.8: error: The name `Atspi' does not exist in the context of `OLLMwebkit.A11y.dump_sync'
  400 | 			Atspi.init();
Compilation failed: 2 error(s), 4 warning(s)
```

- Android job `155642177523`, Release - v1.4.27, 2026-12-19
```
../../libocwebkit/A11y.vala:231.3-231.7: error: The name `Atspi' does not exist in the context of `OLLMwebkit.A11y.wait_ready'
  231 | 		Atspi.init();
../../libocwebkit/A11y.vala:400.4-400.8: error: The name `Atspi' does not exist in the context of `OLLMwebkit.A11y.dump_sync'
  400 | 			Atspi.init();
Compilation failed: 2 error(s), 4 warning(s)
```

- After the fix, Linux `ninja -C build-agent-verify libocwebkit/libocwebkit.so` linked `libocwebkit.so`.
- After the fix, Android `ninja -C .pixiewood/bin-aarch64 libocwebkit/libocwebkit.so` compiled `A11y.vala` and linked `libocwebkit.so`.
- After the fix, `valac --define=WINDOWS` compiled `A11y.vala` / `A11yParse.vala` with `webview2gtk-1` (`Win32Atspi`).

#### Debug code added (remove when complete)

None.

### ✔️ Proposed fix

Restore the platform-neutral `init()` call on the non-Linux paths. The file-level `using` already picks `Win32Atspi` or `AndroidAtspi`. Linux `#if LINUX` paths keep `Atspi.init()`.

#### [`libocwebkit/A11y.vala`](../../../libocwebkit/A11y.vala) — `wait_ready`

##### Replace with

```vala
#else
		init();
		A11y.process_atspi_ready = true;
#endif
```

#### [`libocwebkit/A11y.vala`](../../../libocwebkit/A11y.vala) — `dump_sync`

##### Replace with

```vala
		if (!A11y.process_atspi_ready) {
			init();
			A11y.process_atspi_ready = true;
		}
```

### LLM

- ℹ️ Release run: https://github.com/roojs/OLLMchat/actions/runs/50442593123
- ℹ️ Tag `v1.4.27` at `a9dbd335`. Last successful release: `v1.4.26`.
- ℹ️ Regression window: `5e710905` (a11y fixes from other project) plus `80076900`. Those commits copied Linux `Atspi.init()` into the shared `#else` branches.
- ℹ️ `ninja -C build` could not run here: `build/.ninja_log` is root-owned. Linux verify used `build-agent-verify`.
- ℹ️ Full Windows meson was not run on this Linux host. The original CI errors were the two `Atspi` names; those compile with `--define=WINDOWS` after the fix.
- ℹ️ Agents must not run `scripts/release.sh`. After commit, the human retry is `./scripts/release.sh --retry`.
- 🚫 Do not add `#if` around a new helper. Unqualified `init()` is the existing in-tree pattern.
- 🚫 Do not rename Windows/Android APIs to `Atspi`.
- ✔️ Applied the two `init()` replacements.
- Coding-standards slugs read before the Vala edit: `docblocks`, `null-coalescing`, `temporary-variables`, `brace-placement`, `this-prefix`, `reducing-nesting`, `using-statements`, `switch-case`, `defensive-code-null-checks`, `line-length-breaking`, `method-names-new-methods`, `agent-compliance-gate`. Also `docs/code-documentation.md` because `docblocks` is in the set.
- Compliance gate: diff is two call-site identifier changes; no new locals, methods, `else`, `??`, or debug lines. `bool scroll_wait_done` is a pre-existing field.
- ✅ 2026-12-19: user asked to archive ticked reports out of `docs/bugs/`.
