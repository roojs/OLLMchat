# macOS has no minimum viable build

**Status:** ✔️

### User decisions required

- 💩 Run [`.github/workflows/macos-build.yml`](../../.github/workflows/macos-build.yml) on `macos-latest` and confirm `ollmapp/ollmchat`, `ollmapp/ollmchat-cli`, and `ollmfilesd/ollmfilesd` compile.
- 💩 Launch `build/ollmapp/ollmchat` on that Mac. Confirm the GTK window opens, chat against a remote connection works, and Settings does not offer Browser.
- 💩 Confirm this report stops at compile and launch on `macos-latest`. `.dmg`, signing, and attaching a GitHub Release asset stay later.
- 💩 Confirm Apple Silicon only (`macos-latest`). Intel is out of this report.

### User reported

- 🔷 Look into what is involved in publishing an OSX package via GitHub when we do a release.
- 🔷 Create a bug report or feature report premised on a minimum viable build.
- 🔷 The minimum viable build would exclude a lot of stuff. WebKit would not be phase one.
- 🔷 Make the macOS compile a failable part of the release process. It should run, and a failure should not block the release.

### Success scenario

- `meson setup` and `ninja` on GitHub `macos-latest` produce `ollmapp/ollmchat`, `ollmapp/ollmchat-cli`, and `ollmfilesd/ollmfilesd`.
- The GTK window opens on that Mac.
- Chat against a remote Ollama or OpenAI-compatible connection works.
- The browser tool is absent. Settings does not offer Browser.
- Linux, Windows, and Android builds still compile the current WebKit / WebView2 / Android WebKit backends.
- This report does not attach a macOS file to a GitHub Release.
- A Release run starts the macOS Homebrew compile. A macOS failure does not skip Publish.

### Current behavior

- What you said
  - Look into publishing an OSX package via GitHub on release.
  - Premise the report on a minimum viable build.
  - WebKit is not phase one.
- Observable outcome
  - The tree has no Darwin Meson host, no Homebrew CI job, and no `.app` / `.dmg`.
  - Release packaging today is Debian, RPM, AppImage, Windows NSIS, and Android APK.
  - A Darwin `meson setup` would follow the non-Windows branches and ask for WebKitGTK, AT-SPI, Avahi, libseccomp, and `--pkg=linux`.

### Codebase observed behavior

- [`meson.build`](../../meson.build) defines Vala `MACOS` on Darwin, next to `WINDOWS`, `ANDROID`, and `LINUX`.
- [`meson.build`](../../meson.build) skips `subdir('libocwebkit')` on Darwin. [`ollmapp/meson.build`](../../ollmapp/meson.build) links `ocwebkit_base_lib` only when the host is not Darwin. Linux still passes `--pkg=webkitgtk-6.0`, `--pkg=atspi-2`, and `--pkg=linux`.
- [`config/meson.build`](../../config/meson.build) probes WebKitGTK only when `host_machine.system() == 'linux'`. `libseccomp` is Linux-only. Darwin FAISS links `-lomp`.
- [`libocrpc/meson.build`](../../libocrpc/meson.build) keeps Unix sockets on Darwin. Avahi, `--pkg=linux`, and [`Transport/PairPublish.vala`](../../libocrpc/Transport/PairPublish.vala) stay off Darwin. Darwin compiles [`android/PairPublish.vala`](../../libocrpc/android/PairPublish.vala). `ocrpc-vapi` gets `--define=MACOS`.
- [`libocrpc/Transport/TcpListen.vala`](../../libocrpc/Transport/TcpListen.vala) `ifaces()` returns an empty list on `MACOS`.
- [`libocrpc/Live/Buffer.vala`](../../libocrpc/Live/Buffer.vala) `from_bytes()` uses `Posix.mkstemp` plus `unlink` on `MACOS`. Linux still uses `Linux.memfd_create`.
- [`ollmapp/SettingsDialog/ConnectionsPage.vala`](../../ollmapp/SettingsDialog/ConnectionsPage.vala) constructs [`FileServerRow`](../../ollmapp/SettingsDialog/FileServerRow.vala) under `#if LINUX`.
- [`ollmapp/Application.vala`](../../ollmapp/Application.vala) and [`ollmapp/Window.vala`](../../ollmapp/Window.vala) skip `OLLMwebkit.Tool` and `OLLMwebkit.WebDriver` under `#if !MACOS`.
- System Vala VAPI dirs use `vala_system_vapidir`. Darwin points that at the Homebrew prefix.
- Darwin disables `g_ir_compiler`, same as Windows and Android.
- [`.github/workflows/macos-build.yml`](../../.github/workflows/macos-build.yml) is a Homebrew compile of the three binaries. It accepts `workflow_dispatch` and `workflow_call`.
- [`.github/workflows/release.yml`](../../.github/workflows/release.yml) calls that workflow as job **macOS** with `continue-on-error: true`. Publish does not `need` the macOS job.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

Minimum viable macOS is a native Homebrew compile of the chat app and file daemon. Browser, mDNS publish, bubblewrap, the desktop file-server settings row, `.dmg`, and Release attach stay out.

#### ✔️ Phase 1 — Darwin Meson host

- Treat `darwin` as its own host next to Linux, Windows, and Android.
- Skip `libseccomp` on Darwin the same way Windows already skips it.
- Point Vala at the Homebrew VAPI directory on Darwin.
- Disable `g_ir_compiler` on Darwin, same as Windows and Android. Homebrew GIR is not under `/usr/share/gir-1.0`, and `libocfiles` GIR stays Linux-only.

##### [`meson.build`](../../meson.build)

###### Add

```meson
elif host_machine.system() == 'darwin'
  add_project_arguments(['--define=MACOS'], language: 'vala')
```

##### [`config/meson.build`](../../config/meson.build)

###### Replace with

```meson
if host_machine.system() == 'linux'
```

around the current `libseccomp` block that today runs when the host is not Windows.

##### VAPI dirs

###### Replace with

On Darwin, use the Homebrew prefix `share/vala/vapi` in place of `/usr/share/vala/vapi`. Keep the Linux path on Linux. Files that currently gate that vapidir with `not is_windows` include [`libocrpc/meson.build`](../../libocrpc/meson.build), [`libocfiles/meson.build`](../../libocfiles/meson.build), [`liboctools/meson.build`](../../liboctools/meson.build), [`liboccoder/meson.build`](../../liboccoder/meson.build), [`libocmcp/meson.build`](../../libocmcp/meson.build), [`libocvector2/meson.build`](../../libocvector2/meson.build), [`libocbwrap/meson.build`](../../libocbwrap/meson.build), and [`ollmfilesd/meson.build`](../../ollmfilesd/meson.build).

#### ✔️ Phase 2 — leave WebKit out

- Darwin does not enter `subdir('libocwebkit')`.
- `ollmchat` does not link `libocwebkit` on Darwin.
- Application and Window skip browser tool registration and `WebDriver` setup on Darwin.
- `ollmchat-cli` stays as it is.

##### [`meson.build`](../../meson.build)

###### Replace with

```meson
  if host_machine.system() != 'darwin'
    subdir('libocwebkit')      # Browser tool — depends on libollmchat + WebKitGTK
  endif
```

##### [`ollmapp/meson.build`](../../ollmapp/meson.build)

###### Replace with

```meson
if host_machine.system() == 'windows'
  ollmchat_deps += dependency('webview2gtk-1')
elif host_machine.system() == 'linux'
  ollmchat_deps += [
    webkit_webdriver_dep,
    dependency('atspi-2'),
  ]
endif
```

```meson
link_with: host_machine.system() == 'darwin' ? [ollmchat_base_lib, ollmchatgtk_lib] : [ollmchat_base_lib, ollmchatgtk_lib, ocwebkit_base_lib],
```

Drop `--pkg=webkitgtk-6.0`, `--pkg=linux`, and `--pkg=atspi-2` from Darwin `ollmchat_vala_args`. Keep them on Linux.

##### [`ollmapp/Application.vala`](../../ollmapp/Application.vala)

###### Replace with

```vala
#if !MACOS
			typeof(OLLMwebkit.Tool).ensure();
			OLLMchat.Tool.BaseTool.register_config(typeof(OLLMwebkit.Tool));
#endif
```

```vala
#if !MACOS
				(new OLLMwebkit.Tool()).setup_tool_config_default(this.config);
#endif
```

```vala
#if !MACOS
		OLLMwebkit.WebDriver.instance = new OLLMwebkit.WebDriver();
		try {
			OLLMwebkit.WebDriver.instance.prepare();
		} catch (GLib.Error e) {
			GLib.warning("%s", e.message);
		}
#endif
```

##### [`ollmapp/Window.vala`](../../ollmapp/Window.vala)

###### Replace with

```vala
#if !MACOS
				(new OLLMwebkit.Tool()).setup_tool_config_default(config);
#endif
```

```vala
#if !MACOS
			var browser_tool = new OLLMwebkit.Tool();
			this.history_manager.register_tool(browser_tool);
			this.history_manager.notification_reply.connect((notif) => {
				if (!notif.method.has_prefix("event.browser.download.")) {
					return;
				}
				browser_tool.stack.primary.notification_reply(notif);
			});
#endif
```

#### ✔️ Phase 3 — Unix RPC without Linux-only APIs

- Darwin keeps Unix sockets and `gio-unix-2.0`.
- Pairing publish uses the existing Android / Windows stub. Homebrew has no Avahi.
- `ifaces()` returns an empty list on Darwin for this phase, same as Windows.
- Live buffers use a Darwin anonymous fd. `memfd_create` stays Linux-only.
- `--pkg=linux` stays off Darwin.
- File-server settings row stays Linux-only, matching the current Meson source list.

##### [`libocrpc/meson.build`](../../libocrpc/meson.build)

###### Replace with

```meson
is_darwin = host_machine.system() == 'darwin'
use_unix_sockets = not is_windows and not is_android
```

Keep `gio-unix-2.0` on Darwin. Require Avahi, `--pkg=linux`, and [`Transport/PairPublish.vala`](../../libocrpc/Transport/PairPublish.vala) only when `use_unix_sockets and not is_darwin`. On Darwin, compile [`android/PairPublish.vala`](../../libocrpc/android/PairPublish.vala).

##### [`libocrpc/Transport/TcpListen.vala`](../../libocrpc/Transport/TcpListen.vala)

###### Replace with

```vala
#if ANDROID || G_OS_WIN32 || MACOS
			string[] none = {};
			return none;
#else
```

##### [`libocrpc/Live/Buffer.vala`](../../libocrpc/Live/Buffer.vala)

###### Replace with

```vala
		public Buffer.from_bytes(uint8[] data, string name) throws GLib.Error
		{
#if MACOS
			var template = "/tmp/ollmrpc-XXXXXX";
			var fd = Posix.mkstemp(template);
			if (fd < 0) {
				throw new GLib.IOError.FAILED("mkstemp");
			}
			Posix.unlink(template);
			Posix.fcntl(fd, Posix.F_SETFD, Posix.FD_CLOEXEC);
#else
			var fd = Linux.memfd_create(name, Linux.MemfdFlags.CLOEXEC);
			if (fd < 0) {
				throw new GLib.IOError.FAILED("memfd_create");
			}
#endif
```

Keep the existing write / `lseek` loop after that. Darwin `SCM_RIGHTS` still uses `GLib.UnixFDMessage`.

##### [`ollmapp/SettingsDialog/ConnectionsPage.vala`](../../ollmapp/SettingsDialog/ConnectionsPage.vala)

###### Replace with

```vala
#if LINUX
```

on the four `FileServerRow` blocks that currently use `#if !ANDROID && !G_OS_WIN32`.

##### [`ollmapp/meson.build`](../../ollmapp/meson.build)

###### Keep

`FileServerRow.vala` stays inside `if host_machine.system() == 'linux'`.

#### ✔️ Phase 4 — GitHub compile smoke

- Add a compile-only workflow on `macos-latest`, same role as [`windows-build.yml`](../../.github/workflows/windows-build.yml).
- Install Homebrew Vala, Meson, Ninja, GTK 4, libadwaita, GtkSourceView 5, libgee, libsoup, GnuTLS, FAISS, tree-sitter, libgit2-glib, json-glib, and gobject-introspection.
- `meson setup build -Dtests=false -Ddocs=false -Dexamples=false -Dlocal_gguf=disabled`
- `ninja -C build ollmapp/ollmchat ollmapp/ollmchat-cli ollmfilesd/ollmfilesd`
- Do not publish a `.dmg` in this report.

##### Add

- [`.github/workflows/macos-build.yml`](../../.github/workflows/macos-build.yml) — `workflow_dispatch` and `workflow_call`, `runs-on: macos-latest`, Homebrew install, Meson compile of the three binaries.

#### ✔️ Phase 5 — Release compile that cannot block Publish

- Call [`macos-build.yml`](../../.github/workflows/macos-build.yml) from [`release.yml`](../../.github/workflows/release.yml).
- Set `continue-on-error: true` on that job, same idea as Trixie in [`x-debian.yml`](../../.github/workflows/x-debian.yml).
- Leave Publish `needs` as Debian, Fedora, openSUSE, Windows, Android, and AppImage.
- Do not attach a macOS file.

##### [`release.yml`](../../.github/workflows/release.yml)

###### Add

```yaml
  build-macos:
    name: macOS
    if: ${{ !endsWith(github.ref_name, '-packages') }}
    continue-on-error: true
    uses: ./.github/workflows/macos-build.yml
    permissions:
      contents: read
```

### LLM

- ℹ️ Investigation started 2026-12-19 from the release-packaging question, then narrowed to an MVP compile.
- ℹ️ Release docs: [`docs/creating-releases.md`](../creating-releases.md). Windows native CI shape: [`docs/plans/done/APP-5.6-DONE-windows-native-github-build.md`](../plans/done/APP-5.6-DONE-windows-native-github-build.md).
- ℹ️ Homebrew `webkitgtk` formula: `depends_on :linux`. GTK 4 Homebrew on macOS uses the Quartz backend.
- ℹ️ `macos-latest` is Apple Silicon macOS 26. Intel is `macos-26-intel`.
- 🚫 Do not start a `WKWebView` / `webkitgtk-macos` backend in this report.
- 🚫 Do not add Bonjour `PairPublish` in this report.
- 🚫 Do not bundle Homebrew dylibs, `codesign`, notarize, or staple in this report.
- 🚫 Do not classify a `.dmg` in [`release.yml`](../../.github/workflows/release.yml) until a later report produces that file.
- ✔️ 2026-12-19: Release now runs the macOS compile with `continue-on-error`. Publish does not wait on that job.
- ✔️ 2026-12-19 study: the **Proposed fix** fences are not the full Darwin compile set.
- ℹ️ Shown fences cover `MACOS` define, skip `libocwebkit`, `ollmchat` WebKit deps/`link_with`, Application/Window browser ifdefs, `TcpListen.ifaces`, `ConnectionsPage` `FileServerRow`, and a Darwin `Buffer.from_bytes` branch.
- ℹ️ Required edits that exist only as prose, with no Remove/Replace/Add hunk:
  - [`config/meson.build`](../../config/meson.build) `libseccomp` gate
  - Homebrew VAPI dir in the listed Meson files
  - [`ollmapp/meson.build`](../../ollmapp/meson.build) drop Darwin `--pkg=webkitgtk-6.0` / `--pkg=linux` / `--pkg=atspi-2`
  - [`libocrpc/meson.build`](../../libocrpc/meson.build) Avahi, `--pkg=linux`, `PairPublish` stub, `is_darwin`
  - [`.github/workflows/macos-build.yml`](../../.github/workflows/macos-build.yml)
- 🚫 [`libocrpc/Live/Buffer.vala`](../../libocrpc/Live/Buffer.vala) proposal uses `Posix.O_TMPFILE`. Darwin `fcntl.h` has no `O_TMPFILE`. Use `mkstemp` plus `unlink`, or `shm_open`.
- 🚫 [`libocrpc/meson.build`](../../libocrpc/meson.build) `ocrpc-vapi` `custom_target` does not inherit `add_project_arguments`. [`libocwebkit/meson.build`](../../libocwebkit/meson.build) already documents that. Darwin VAPI generation needs `--define=MACOS` on `ocrpc_vapi_pkgs` and `ocrpc_vapi_gen_pkgs`, same pattern as `ANDROID` / `G_OS_WIN32`.
- 💩 [`config/meson.build`](../../config/meson.build) always links `-lgomp`. Homebrew FAISS depends on `libomp`. Darwin link of `libocvector2` / `ollmfilesd` may need `-lomp`.
- 💩 Typelib `custom_target`s pass `--includedir /usr/share/gir-1.0`. Homebrew GIR is under the Homebrew prefix. `ninja ollmapp/ollmchat` may skip typelibs; a default `ninja` may not.
- 💩 [`libocfiles/meson.build`](../../libocfiles/meson.build) builds `OLLMfiles-1.0.gir` only on Linux. [`libollmchatgtk/meson.build`](../../libollmchatgtk/meson.build) typelib still `--includedir`s `libocfiles`. Same default-`ninja` risk.
- ℹ️ [`meson.build`](../../meson.build) wrappers export `LD_LIBRARY_PATH`. Success scenario launch should run `build/ollmapp/ollmchat` and rely on Meson `build_rpath`, or set `DYLD_LIBRARY_PATH`.
- ℹ️ Several Meson files already pass `--vapidir /usr/share/vala/vapi` with no Windows gate, including [`libocrpc/meson.build`](../../libocrpc/meson.build) and [`ollmfilesd/meson.build`](../../ollmfilesd/meson.build). A missing directory is often ignored. Homebrew `valac` searches its own prefix.
- ℹ️ `libocbwrap` already compiles the Windows stubs on every non-Linux host. `libollmchatgtk` already compiles `stub/Sudo.vala` off Linux. Those need no Darwin-specific source.
- ℹ️ Desktop `OLLMwebkit` references outside Android are only [`ollmapp/Application.vala`](../../ollmapp/Application.vala) and [`ollmapp/Window.vala`](../../ollmapp/Window.vala).
- 💩 Later reports: `.app` / `.dmg`, Developer ID, Release attach, WebKit, Bonjour, FileServerRow on Darwin.
- ✔️ 2026-12-19 apply: Phases 1–4 landed, including the study gaps. Darwin `Buffer.from_bytes` uses `mkstemp` plus `unlink`. `ocrpc-vapi` gets `--define=MACOS`. Darwin GIR compiler is disabled. Darwin FAISS links `-lomp`.
- ✔️ Linux `meson setup build-agent --prefix=/usr` and `ninja -C build-agent` succeeded. Existing `build/` has root-owned Meson files, so this host could not reconfigure that tree.
- ⏳ Darwin compile and GTK launch are unverified on this Linux host. The next Release run, or `macos-build.yml`, is the compile check.
- ℹ️ Apply also skipped `docs` on Darwin, pointed listed Meson VAPI dirs at `vala_system_vapidir`, and gated the seccomp example to Linux so a Darwin `meson setup` does not need `libseccomp_dep`.
