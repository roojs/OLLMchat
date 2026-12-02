# Android build

How to build the OLLMchat Android remote chat POC locally and in GitHub Actions,
plus background on what is implemented today versus the full desktop application.

**Current port status:** [`docs/plans/done/9.0-DONE-android-poc-summary.md`](plans/done/9.0-DONE-android-poc-summary.md) — archived POC summary. **Completion backlog:** closed — [`docs/bugs/done/2026-07-18-CLOSED-android-poc-completion.md`](bugs/done/2026-07-18-CLOSED-android-poc-completion.md). Active Android bug: [`docs/bugs/2026-09-02-android-add-model-search-popover-layout.md`](bugs/2026-09-02-android-add-model-search-popover-layout.md) (add-model popover layout).

## Summary

Running the full application on Android is possible in principle, because GTK 4
has an Android backend, but it is not currently feasible as a small packaging or
CI change. The repository is a desktop Vala/GTK application with Linux and
Windows release packaging. Android would require a porting track covering the
UI, native dependency stack, packaging, and several Linux-specific runtime
features.

The practical near-term path is:

1. Keep Android as an experimental investigation.
2. Build and test the existing remote-only desktop configuration in CI.
3. Ship a stripped-down Android proof-of-concept that avoids the desktop window
   and its tool/project/vector setup.
4. Treat GGUF/libllama as optional for mobile and disable it for early Android
   experiments.

The current Android deliverable is the **remote chat POC** packaged as a debug
APK through Pixiewood. A separate GTK-only shell POC remains available locally
for minimal backend validation.

## Current application shape

OLLMchat is built with Meson and Vala. The main application uses GTK 4,
Libadwaita, and GtkSourceView. The project also builds reusable libraries for
LLM API access, markdown rendering, project/file management, MCP tools, vector
search, and the GTK chat UI.

The existing release automation builds:

- Linux AppImage for x86_64
- Debian packages for amd64
- a Windows NSIS installer

The repository includes a Pixiewood-based Android packaging path. GitHub Actions
sets `PIXIEWOOD_USE_PIXIE=1`. That downloads the published `.pixie` libraries
from `https://roojs.github.io/pixiewood-pkgs/release.pins` and
`https://roojs.github.io/pixiewood-pkgs/unstable.pins` (e.g. fontconfig),
with `gtk` replaced by the newest Knowles generic `gtk` package (`android/pixie-gtk.pins`
sets `track: latest`; `scripts/android/resolve-pixie-gtk-pins.sh` fills url and
`inputs` at fetch time). Chat POC builds never check out `subprojects/gtk` or
`.pixiewood/gtk-subproject-bootstrap` (`refuse-gtk-subproject.sh`). `webkitgtk-android` is
`android/pixie-webkit.pins` (0.1.7). The chat APK script stops if that variable is unset, or if the Meson
directory was configured to compile the GTK stack from source:

```bash
scripts/android/build-chat-poc-apk.sh
```

(`PIXIEWOOD_USE_PIXIE=1` is set inside that script.)

### Pixie GTK — do not work around this

**Chat POC / CI always use `PIXIEWOOD_USE_PIXIE=1`.** The stack (GTK, GLib, …) comes only from `.pixiewood/pixie` prebuilts. Enforcement is in `scripts/android/refuse-gtk-subproject.sh` and `refuse-pixie-source-hack.sh`.

**Never attempt** (for chat APKs): checking out or patching `subprojects/gtk`; maintaining `.pixiewood/gtk-subproject-bootstrap`; editing GTK C sources (e.g. `gtkimcontextandroid.c`) in this tree; bypass env vars; unsetting pixie on chat build scripts; “temporary” local GTK builds mixed with pixie Meson.

**Do instead:** publish or pin a new Knowles gtk pixie (`android/pixie-gtk.pins`, `resolve-pixie-gtk-pins.sh`, `fetch-pixie-deps.sh`). To compile GTK from source on purpose, use `scripts/android/build-source-diff-apk.sh` only (pixie off, separate APK).

Each run reads the published pin list. `.pixiewood/pixie` is replaced when
that list differs from the last download. `PIXIEWOOD_REFRESH_SUBPROJECTS=1`
downloads again even when the list matches.

`release.pins` in the repository root is the pin list for the Android libraries
this project publishes: `ocrpc` and `ocsqlite`. A version tag uploads those
two `.pixie` files, commits `release.pins` on `main`, and starts the
Valadoc GitHub Pages workflow. That workflow copies `release.pins` and
`snapshot.pins` into the documentation site, so the OllMchat-published list is at
`https://roojs.github.io/OLLMchat/release.pins`. The Pixiewood stack also merges
`https://roojs.github.io/pixiewood-pkgs/unstable.pins` (fontconfig and other
packages not on `release.pins`). pixie-pkg reads pin lists from GitHub Pages:

```bash
pixie-pkg fetch --dest "$HOME/ollmchat-pixie" \
  --pins https://roojs.github.io/OLLMchat/release.pins
```

## Minimal Android proof of concept

### Remote chat POC (primary)

The Android target is `ollmchat-android-poc`, implemented in
`ollmapp/AndroidPoc.vala`. It intentionally does not instantiate
`OllmchatApplication` or `OllmchatWindow`.

The POC window only provides:

- server URL
- optional API key
- model name
- prompt text
- response output

It sends one remote-only chat request through `OLLMchat.Call.ChatCompletions`
and does not initialize:

- history/session management
- tool registries
- vector search
- MCP stdio servers
- project/file management
- command execution
- model pulling
- settings pages

This is the correct application surface for the first mobile target. It keeps
Android focused on "can GTK launch and can remote chat work?" instead of trying
to port the full desktop app at once.

When Meson is cross-building for `host_machine.system() == 'android'`, that
target is declared with `android_exe_type: 'application'` so Android can load it
as an application shared object. The Android host selects this build. There is
no separate POC option.

Build the debug APK locally with:

```bash
scripts/android/build-chat-poc-apk.sh
```

**Build trees outside the clone:** the standard layout is
`android/local-build.local.env` (in-repo `.pixiewood/` and `.android-tools/`,
SDK at `$HOME/Android/Sdk`). A machine that keeps those trees elsewhere has
one gitignored file, `android/local-build.env`, setting `OLLMCHAT_ANDROID_SDK`,
`OLLMCHAT_PIXIEWOOD`, and `OLLMCHAT_ANDROID_TOOLS`. Optional
`OLLMCHAT_JAVA_HOME` points Gradle at a JDK 17 or newer (with `javac`)
when `java` on `PATH` is older. `ensure-build-dirs.sh`
canonicalizes those paths and passes the real build directory to Meson. The
in-clone names stay symlinks to that directory. `glib-mkenums` in
`android/pixiewood-extra.cross` uses `@GLOBAL_SOURCE_ROOT@` so the script is
found from the clone when the build directory lives on another disk.

`build-chat-poc-apk.sh` bootstraps the Android command-line SDK/NDK under
`.android-sdk/` when needed, clones Pixiewood under `.android-tools/`, and runs
prepare, generate, and build through `android/pixiewood-chat-poc.xml`. Extra
Meson wraps, GTK patches, and cross options for libsoup, json-glib, gee,
sqlite, openssl, glib-networking, and related dependencies live under
`android/pixiewood-wraps/` and `android/pixiewood-extra.cross`.

Chat POC does **not** patch or compile GTK in this repository. GTK comes from the
Knowles generic pixie package (`pixie-gtk.pins` → `resolve-pixie-gtk-pins.sh`).
IME behaviour (e.g. numeric keyboard from `Gtk.InputPurpose`) is fixed in that
pixie GTK build upstream, not via local `android-bugs.patch` or C edits in-tree.

`android/pixiewood-wraps/gtk/gtk.wrap` is only for optional
`build-source-diff-apk.sh` (unpatched upstream checkout). Do not reintroduce
`<patch>android-bugs</patch>` on chat manifests.

### Host prerequisites

Local APK builds use the same host packages as the **Release - Android** GitHub
Actions workflow (`.github/workflows/release-android.yml`). On Debian/Ubuntu,
install them once:

```bash
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
  build-essential \
  ca-certificates \
  curl \
  git \
  gir1.2-appstream \
  glslc \
  adwaita-icon-theme \
  humanity-icon-theme \
  shared-mime-info \
  libadwaita-1-dev \
  libglib-object-introspection-perl \
  libglib-perl \
  libglib2.0-dev-bin \
  libgtk-4-dev \
  libgtksourceview-5-dev \
  libipc-run-perl \
  libjson-perl \
  libset-scalar-perl \
  libtext-template-perl \
  libxml-libxml-perl \
  libxml-libxslt-perl \
  libxml2-utils \
  meson \
  nasm \
  ninja-build \
  openjdk-17-jdk \
  pkg-config \
  python3 \
  sassc \
  unzip \
  valac
```

**TLS / HTTPS:** Remote chat needs **glib-networking** with an **OpenSSL**
backend. The OpenSSL Meson wrap runs a one-time `generator.sh` on the build
host during the first configure. That step requires **`nasm`** and
**`libtext-template-perl`**. Without them, configure fails while building the
`openssl` subproject. After a successful run, generated files live under
`subprojects/openssl-3.0.8/` and are reused from the subprojects cache on later
builds.

At runtime, GIO looks for TLS backends under `GIO_MODULE_DIR`. The Android
cross-build bakes in `/lib/arm64-v8a/gio/modules`, which does not exist on
device. Before any network I/O, `main()` calls
`ollmapp_configure_android_gio_tls_modules()` (`ollmapp/android/android-gio-tls.c`)
to scan GIO TLS modules under `g_get_system_data_dirs()/gio/modules` (GTK extracts APK
assets to `filesDir/` on startup; GIO modules are staged under
`assets/share/gio/modules/` at build time). CA trust is applied per `Soup.Session` via
`AndroidConnectionTls` / `GTlsFileDatabase` (bundled
`assets/share/ssl/certs/ca-certificates.crt`). See
[`docs/android-tls.md`](android-tls.md). The Pixiewood build enables Gradle
`packaging.jniLibs.useLegacyPackaging` so native libraries are extracted to a
real filesystem path.

**GTK icons:** Header bar and other UI widgets use symbolic icon names from the
Adwaita icon theme (`sidebar-show-symbolic`, `list-add-symbolic`, …). Pixiewood
only ships `bin`, `lib`, and glib schemas in APK assets, not icon themes — the
same class of problem as Windows before `sqgipkg.json` bundled
`adwaita-icon-theme`. The Android build reads `android/icons/manifest` (tab-separated
list of dest path, source theme, source path), symlinks each SVG from the build
host’s `/usr/share/icons/` into a staging tree, then copies with `cp -rL` into
`assets/share/icons/Adwaita/` (~tens of KB, not the full theme). File-type
icons are a separate folder, `share/icons/hicolor/scalable/mimetypes`.
`scripts/install-mime-icons.sh` copies the host Humanity mime SVGs into that
folder (`apt install humanity-icon-theme`). Desktop `meson install` uses the
same script, and the Android package ships that folder without an
`index.theme`. GTK keeps its built-in hicolor index, which already
lists `scalable/mimetypes` and supplies `image-missing`. A replacement
index hides that icon and the lookup recurses until the process dies.
The file grid only sets the icon name.
The APK also ships the host `shared-mime-info` cache at
`assets/share/mime/mime.cache`. Add a manifest
row when Android-shipped UI references a new `icon_name`. GTK extracts assets
with the rest of `assets/share/` before `main()`.
`AndroidApplication` sets `Gtk.Settings.gtk_icon_theme_name = "Adwaita"` (see
[`docs/bugs/done/2026-06-17-FIXED-android-icon-theme-gsettings.md`](bugs/done/2026-06-17-FIXED-android-icon-theme-gsettings.md)).

After a local or CI APK build, verify packaging with:

```bash
scripts/android/verify-apk.sh
```

This checks that the chat `.so` files, `assets/share/gio/modules/libgioopenssl.so`,
and every path listed in `android/icons/manifest` are present. Android does not
install nested `lib/ABI/gio/modules/*.so` from jniLibs, so that path must not be
used for TLS modules.

Before pushing Android Meson or wrap changes, run the local cross checks (SDK
under `.android-sdk/` must already exist — the APK script installs it on first
run):

```bash
scripts/android/verify-cross-configure.sh
scripts/android/verify-cross-compile.sh --with-app
```

That script pair matches the CI cross-configure and Vala compile path more
closely than configure alone.

### Vala / gee-0.8 on Android cross-builds

Android builds disable GObject introspection, so Vala `--pkg` wiring differs
from desktop. **Do not cargo-cult `--pkg=gee-0.8` onto every target.**

| Target kind | `dependency('gee-0.8')` | `--pkg=gee-0.8` | `--vapidir …/libgee-0.20.8/gee` |
|-------------|-------------------------|-----------------|----------------------------------|
| `library()` / `executable()` (e.g. `libollmchat`, `ollmchat-android-poc`) | yes | **no** — the from-source wrap makes Meson pass `gee-0.8.vapi`; a second `--pkg` causes *Gee already contains definition* | no |
| Root `add_project_arguments` on Android (`meson.build`) | n/a | **no** (same reason) | pixie only: `share/vala/vapi` from the gee pkg-config prefix. The GitHub runner has no `libgee-dev`, so `--pkg gee-0.8` fails without that directory |
| `custom_target` vapi generators (`ocmarkdown-vapi`, `ocsqlite-vapi`, `ollamaweb-vapi`, `ocrpc-vapi`) | n/a | **yes** | **yes** on Android — `gee_vapi_dir` is the libgee checkout, or the pixie `share/vala/vapi` when gee comes from pkg-config |

Host GTK toolkit vapis (`gtk4`, `libadwaita-1`, `gtksourceview-5`) are **not**
produced by the Android wraps (introspection is off). `gtk4.vapi` ships with
`valac`. `libadwaita-1.vapi` and `gtksourceview-5.vapi` need the matching
`-dev` packages on the GitHub runner — see R17. Adding `--pkg=` for another
host GTK library without the Debian package will pass on a desktop and fail in
CI.

When adding new Android Vala targets, mirror `ollmapp/meson.build` (the
`host_machine.system() == 'android'` block): list `dependency('gee-0.8')` in `dependencies`
and omit `--pkg=gee-0.8` from `vala_args`.

Successful debug builds produce APKs under:

```text
.pixiewood/android/app/build/outputs/apk/debug/app-arm64-v8a-debug.apk
```

**Debug stripped (release tags only):** GitHub Release builds set
`PIXIEWOOD_STRIP_DEBUG=1`, which passes `-Dstrip=true` to Meson while keeping
`--buildtype debug`. Pixiewood strips native libraries during `meson install`
before Gradle packages the APK. Tag releases run `assembleDebug` and
`assembleRelease` (one native tree) and attach `ollmchat-<tag>.apk` and
`ollmchat-<tag>-debug.apk` (for example `ollmchat-v1.3.0.apk`). Release Gradle
APKs use the debug keystore for sideload until a release signing secret exists.
Manual **Release - Android** workflow
runs and local builds pass `-Dstrip=false` on every reconfigure so native debug
symbols are kept for testing (Meson otherwise retains `strip=true` from a prior
release configure).

To reproduce the release-style APK locally:

```bash
PIXIEWOOD_STRIP_DEBUG=1 scripts/android/build-chat-poc-apk.sh
```

### APK shell POC (local only)

The earlier `ollmchat-android-shell-poc` target in `ollmapp/AndroidShellPoc.vala`
links GTK and Libadwaita only. It validated the GTK Android backend, Meson
application target, Pixiewood generation, Gradle, and debug APK packaging before
the remote-chat stack was wired in.

It is still buildable locally for minimal backend checks:

```bash
scripts/android/build-shell-poc-apk.sh
```

CI no longer builds this target. Use the chat POC workflow instead.

## GGUF / local inference

There are no references to "guff" in the repository. The matching component is
GGUF support through libllama:

- Meson option: `-Dlocal_gguf=disabled|auto|enabled`
- Sources: `libollmchat/GGUF.vala` and `libollmchat/CallLocal/*`
- Release packaging already disables it for AppImage builds
- Debian packaging ships split libraries plus `-dev` packages, and `ollmchat-remote-only`

Disabling GGUF is already supported and should be the default for any Android
experiment. It removes libllama from the problem, but it does not remove the
larger Android blockers.

## GTK on Android

GTK 4 has an Android backend, but upstream describes it as experimental. It can
run GTK demos, but there are still rough edges around input, rendering, and
application integration. Current GTK Android packaging also requires Android
specific build handling; for Meson applications this includes building the app
target with an Android application executable type, for example:

```meson
executable(
  'ollmchat',
  sources,
  android_exe_type: 'application',
)
```

Pixiewood / gtk-android-builder generates Android packaging around Meson GTK
applications. The remote chat POC now builds a debug arm64 APK with Libadwaita,
`libollmchat`, and its network stack. The full desktop app still needs more
feature gating and dependency work.

## Main Android blockers

### Desktop UI and toolkit dependencies

The main UI depends on GTK 4, Libadwaita, and GtkSourceView. The widgets and
workflows are desktop oriented, including multi-pane layouts, project browsing,
source editing, settings dialogs, and file/tool permission flows. Even if the
application compiles, it would need mobile usability work.

### Native dependency stack

An Android build would need Android-compatible builds of the native dependency
chain. The chat POC already bundles GTK, Libadwaita, libsoup, json-glib, gee,
sqlite, libxml2, and the trimmed `libollmchat` stack through Pixiewood wraps and
subprojects.

Remaining gaps for a full app include at least:

- GtkSourceView
- libgit2-glib
- tree-sitter
- FAISS and OpenBLAS, unless vector search is disabled or replaced

The current production Linux bundle path is AppImage through sqgipkg. Windows is a native MSYS2 build, not a Linux cross-compile.

### Linux-specific runtime features

Some parts of the app assume a desktop Linux environment:

- bubblewrap / `bwrap` sandboxing for command execution
- libseccomp user notification experiments and evidence reporting
- Unix sockets and forked daemon behavior in `ollmfilesd`
- stdio subprocess MCP servers
- desktop filesystem and project-root assumptions
- desktop install metadata such as `.desktop` files and XDG paths

These features would need to be disabled, replaced, or redesigned for Android.

### Local services and model management

The normal desktop workflow often talks to a local Ollama service and may pull
models through the settings UI. Android experiments should start remote-only
against an existing HTTP LLM endpoint instead of trying to run local model
services or GGUF inference on device.

## GitHub Actions

### Remote-only desktop build

GitHub Actions can compile the remote-only desktop configuration on demand
(**X - Meson compile check, remote-only (no packages)**). That checks the
no-GGUF path still builds without libllama packages.

### Android build workflow

The **Release** workflow also builds this APK and, on a tag, attaches it to
the GitHub Release next to the desktop packages.

**Release - Android** builds the remote chat POC on demand (same job, no
publish):

1. Open GitHub Actions.
2. Choose **Release - Android**.
3. Click **Run workflow** and select the branch to test.
4. Optionally enable **Rebuild SDK and Pixiewood/GTK caches from scratch** when
   you need a cold build.
5. Download `ollmchat-poc-debug.apk` from the completed run (uploaded
   as a direct `.apk`, not a zip).

The workflow is deliberately manual-only (`workflow_dispatch`) because it
downloads the Android SDK/NDK and builds a large GTK Android dependency stack.
It should not run on every pull request until cost and reliability are known.

The job provides:

- host packages listed under **Host prerequisites** above (including `nasm` and
  `libtext-template-perl` for the OpenSSL TLS stack)
- Android SDK and NDK setup through `scripts/android/install-sdk.sh`
- Meson with Android application target support; `scripts/android/ensure-meson.sh`
  downloads and extracts Debian's current `meson_*_all.deb` under
  `.android-tools/` when the system Meson is too old
- Pixiewood packaging through `android/pixiewood-chat-poc.xml` (GTK stack plus
  openssl/glib-networking for HTTPS via libsoup)
- restore/save caching for the SDK, Pixiewood/GTK tree, and Gradle
- a CI check that the APK contains `libollmchat-android-poc.so`,
  `libollmchat.so`, `assets/share/gio/modules/libgioopenssl.so`, and curated icons
  from `android/icons/manifest` under `assets/share/icons/Adwaita/`

The workflow does not yet run:

- emulator or device smoke tests
- release signing
- AAB packaging
- universal or x86 APK variants (CI builds arm64 only)

Possible future triggers:

- keep `workflow_dispatch` while iterating on device behavior
- add `pull_request` only after the job is stable and the runtime cost is known

Tag releases already attach the APK via **Release**; iterate with **Release - Android**.

Normal Linux builds should continue to work with the distro Meson shipped by
Ubuntu 24.04. A newer Meson is only required when cross-building the Android
application target, because that path needs `android_exe_type`.

## Recommended next steps

1. Run **Release - Android** from GitHub Actions and install the debug APK
   on a device or emulator.
2. Exercise remote chat against a reachable HTTP LLM endpoint on a real device.
3. Add Meson options to disable Android-hostile subsystems independently:
   vector search, command execution sandboxing, MCP stdio, and `ollmfilesd`.
4. Extend Android wraps or subproject handling for any libraries needed beyond
   the current chat POC stack. **Browser tool:** with `PIXIEWOOD_USE_PIXIE=1`
   the build links `webkitgtk-android-1` from
   `android/pixie-webkit.pins` and copies
   `WebViewHost` Java from that package. A from-source build still uses
   `android/pixiewood-wraps/webkitgtk-android/` (see [`5.0.2`](plans/done/5.0.2-DONE-android-webkit-control.md)).
5. Reintroduce larger desktop features only after the app launches and basic
   chat works reliably on device.

## Status

Remote-only/no-GGUF builds are already supported and are appropriate for CI.
The first Android packaging milestone is complete: the remote chat POC builds a
debug arm64 APK with Pixiewood, `libollmchat`, and its network dependencies.
The next milestone is reliable on-device remote chat and incremental feature
gating—not porting the full desktop application.
