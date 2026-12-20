project('ollmchat', 'vala', 'c', 'cpp',
  version: '1.4.28',
  license: 'LGPL',
  default_options: [
    'default_library=shared',
    'c_std=gnu11',
    'cpp_std=c++11',
    'prefix=/usr'
  ]
)

gnome = import('gnome')
fs = import('fs')

android_shell_poc = get_option('android_shell_poc')
android_cross_build = host_machine.system() == 'android'
android_app = android_cross_build and not android_shell_poc

# libocvector2.so is the daemon FAISS lib; app uses liboctools/CodebaseSearch (RPC).
ocfiles_lib = 'ocfiles'
occoder_lib = 'occoder'
octools_lib = 'octools'
ocmcp_lib = 'ocmcp'

# Android + Windows + Darwin: skip GIR typelibs (ocfiles has no vala_gir on
# Windows or Darwin; dependents would fail looking for OLLMfiles-1.0.gir).
# App does not need typelibs. Homebrew GIR is not under /usr/share/gir-1.0.
if android_cross_build or host_machine.system() == 'windows' or host_machine.system() == 'darwin'
  g_ir_compiler = disabler()
else
  g_ir_compiler = find_program('g-ir-compiler')
  gir_typelib_script = meson.project_source_root() / 'scripts/compile-gir-typelib.sh'
  gir_fix_sed = meson.project_source_root() / 'scripts/fix-gir-dep-names.sed'
  if not fs.exists(gir_typelib_script)
    error('GIR typelib helper missing (add to git): ' + gir_typelib_script)
  endif
  if not fs.exists(gir_fix_sed)
    error('GIR name fix-up missing (add to git): ' + gir_fix_sed)
  endif
endif

valac = meson.get_compiler('vala')
valac_exe = find_program('valac')
cc = meson.get_compiler('c')

# Optional libc fast path for ASCII caseless search (DummyFileBuffer.index_of_caseless).
have_strcasestr = cc.has_function(
  'strcasestr',
  args: '-D_GNU_SOURCE',
  prefix: '#include <string.h>',
)
strcasestr_vala_args = []
if have_strcasestr
  strcasestr_vala_args += '--define=HAVE_STRCASESTR'
endif

add_project_arguments(['--vapidir', meson.current_source_dir() / 'vapi'], language: 'vala')
add_project_arguments(['--vapidir', meson.current_source_dir() / '../vapi'], language: 'vala')
add_project_arguments(['--vapidir', meson.current_build_dir()], language: 'vala')  # Add build dir for generated VAPIs
add_project_arguments(['--target-glib=auto'], language: 'vala')

# System Vala VAPIs. Homebrew keeps them under the brew prefix.
vala_system_vapidir = '/usr/share/vala/vapi'
if host_machine.system() == 'darwin'
  darwin_prefix = '/opt/homebrew'
  darwin_brew = find_program('brew', required: false)
  if darwin_brew.found()
    darwin_prefix = run_command(darwin_brew, '--prefix', check: true).stdout().strip()
  endif
  vala_system_vapidir = darwin_prefix / 'share' / 'vala' / 'vapi'
  add_project_arguments(['--vapidir', vala_system_vapidir], language: 'vala')
endif

# Vala #if G_OS_WIN32 is not set automatically when cross-compiling on Linux.
# LINUX / WINDOWS / ANDROID / MACOS match Snappr / libocwebkit #if (WebKitGTK vs
# webview2-gtk vs webkitgtk-android). Darwin MVP has no WebKit backend.
if host_machine.system() == 'windows'
  add_project_arguments(['--define=G_OS_WIN32', '--define=WINDOWS'], language: 'vala')
elif host_machine.system() == 'android'
  add_project_arguments(['--define=ANDROID'], language: 'vala')
elif host_machine.system() == 'linux'
  add_project_arguments(['--define=LINUX'], language: 'vala')
elif host_machine.system() == 'darwin'
  add_project_arguments(['--define=MACOS'], language: 'vala')
endif

webview2gtk_prefix = get_option('webview2gtk_prefix')
# Do not use meson.add_env here — MSYS2 Meson lacks it. Callers must export
# PKG_CONFIG_PATH=<prefix>/lib/pkgconfig (see scripts/ci/windows-msys2-build.sh).

gee_vapi_dir = meson.project_source_root() / 'subprojects/libgee-0.20.8/gee'
android_valac_pkg_config_args = []

if android_cross_build
  # GIO TLS for libsoup HTTPS: static gioopenssl, loaded with
  # g_io_openssl_load. The pixie sysroot already ships gioopenssl.pc.
  # Compile the glib-networking subproject only when that package is absent.
  if not dependency('gioopenssl', required: false).found()
    subproject('glib-networking')
  endif

  # The from-source wrap checks out subprojects/libgee-0.20.8 and Meson feeds
  # that VAPI to library() compiles. The pixie package is pkg-config, so valac
  # looks up gee-0.8 by name. The runner does not install libgee-dev; the
  # VAPI is in the sysroot.
  gee_dep = dependency('gee-0.8')
  if gee_dep.type_name() == 'pkgconfig'
    pixie_prefix = gee_dep.get_variable(pkgconfig: 'prefix')
    gee_vapi_dir = pixie_prefix / 'share' / 'vala' / 'vapi'
    add_project_arguments(['--vapidir', gee_vapi_dir], language: 'vala')
    # Meson does not forward the cross pkg-config to valac, so valac's
    # [Version (since = ...)] check queries host pkg-config (e.g. Ubuntu
    # 24.04 libadwaita-1 1.5.0 vs pixie 1.10.0). Point valac at the pixie
    # pkg-config wrapper when present, else disable host since-checks.
    pixie_pkg_config = pixie_prefix / 'share' / 'pixiewood' / 'pkg-config-wrapper'
    if fs.exists(pixie_pkg_config)
      android_valac_pkg_config_args = ['--pkg-config=' + pixie_pkg_config]
    else
      android_valac_pkg_config_args = ['--disable-since-check']
    endif
  else
    android_valac_pkg_config_args = ['--disable-since-check']
  endif
  add_project_arguments(android_valac_pkg_config_args, language: 'vala')

  # GObject introspection is disabled on Android, so Meson does not attach
  # --pkg lines for C-library deps to library() targets. Bundled vapis under
  # vapi/ still need explicit --pkg flags at compile time.
  # gee-0.8 is omitted here: Meson already passes gee-0.8.vapi as an input to
  # library() and executable() compiles via dependency('gee-0.8'). Adding
  # --pkg=gee-0.8 here duplicates the vapi ("Gee already contains definition")
  # or fails lookup ("Package gee-0.8 not found"). See docs/android-build.md
  # (Vala / gee-0.8). Custom vapi targets are the exception — they need
  # --vapidir gee_vapi_dir plus --pkg=gee-0.8 in their custom_target command,
  # not on executables. gee_vapi_dir is the libgee checkout, or the pixie
  # share/vala/vapi when the dependency is pkg-config.
  add_project_arguments([
    '--pkg=json-glib-1.0',
    '--pkg=libsoup-3.0',
    '--pkg=libxml-2.0',
  ], language: 'vala')
endif

if android_cross_build
  bundle_sysroot = ''
  bundle_windows_prefix = ''
else
  subdir('config')
endif

sqgi_vala_args = []
if bundle_sysroot != ''
  sqgi_vala_args += [
    '--vapidir', bundle_sysroot / 'usr' / 'share' / 'vala' / 'vapi',
    '--girdir', bundle_sysroot / 'usr' / 'share' / 'gir-1.0',
  ]
endif
if bundle_windows_prefix != ''
  sqgi_vala_args += [
    '--vapidir', bundle_windows_prefix / 'share' / 'vala' / 'vapi',
    '--girdir', bundle_windows_prefix / 'share' / 'gir-1.0',
  ]
endif
if sqgi_vala_args.length() > 0
  add_project_arguments(sqgi_vala_args, language: 'vala')
endif

# Build libraries in dependency order
if android_shell_poc
  subdir('ollmapp')         # Minimal Android APK shell target only
elif android_app
  subdir('libocmarkdown')
  subdir('libocmarkdowngtk')
  subdir('libocsqlite')
  subdir('libocrpc')
  subdir('libocfiles')       # Depends on libocsqlite + libocrpc; no tree-sitter
  subdir('libollamaweb')
  subdir('libollmchat')
  subdir('libocwebkit')      # Browser tool — webkitgtk-android backend
  subdir('libollmchatgtk')
  subdir('liboccoder')       # Same sources as desktop (see liboccoder/meson.build)
  subdir('ollmapp')         # Remote-chat Android APK target
  subdir('examples')        # oc-test-source-diff only; that file stops after it
else
  subdir('libocsqlite')      # No dependencies
  subdir('libocrpc')         # Binary RPC wire types — no OLLMfiles dependency
  subdir('libocmarkdown')    # No dependencies
  subdir('libollamaweb')     # No dependencies on libollmchat (Phase 1)
  subdir('libochf')          # Hugging Face Hub catalog — depends on libocrpc
  subdir('libocmarkdowngtk') # Depends on libocmarkdown
  subdir('libocfiles')       # Depends on libocsqlite
  subdir('libollmchat')      # Depends on libocsqlite
  if host_machine.system() != 'darwin'
    subdir('libocwebkit')      # Browser tool — depends on libollmchat + WebKitGTK
  endif
  subdir('libocvector2')     # Depends on libocsqlite, libollmchat (no libocfiles)
  subdir('libocbwrap')       # bwrap / overlay / seccomp — full on Linux, stubs elsewhere
  subdir('ollmfilesd')       # Headless file daemon — Unix socket on Unix, TCP on Windows
  subdir('libocmcp')         # Depends on libollmchat, libocfiles
  subdir('liboctools')       # Depends on libollmchat, libocfiles
  subdir('liboccoder')       # Depends on libocsqlite, libocfiles, libollmchat
  subdir('libollmchatgtk')   # Depends on libollmchat, libocmarkdown, libocmarkdowngtk, libocsqlite
  subdir('ollmapp')         # Primary application - depends on all libraries
  if get_option('examples')
    subdir('examples')          # RPC vector CLIs and minimal repros only
  endif
  if get_option('tests')
    subdir('tests')             # RPC tests always; legacy example tests skip if target missing
  endif
endif

# Create wrapper scripts in top-level build directory for easier access
# These wrappers set up LD_LIBRARY_PATH and execute the real binaries from examples/
wrapper_template = '''#!/bin/bash
# Wrapper script for @EXECUTABLE@
# This script sets up the library path and runs the actual executable

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXECUTABLE="@EXECUTABLE_PATH@"

# Set LD_LIBRARY_PATH as fallback (rpath should work, but this ensures compatibility)
export LD_LIBRARY_PATH="@LIB_PATH@${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
@OLLMFILESD_EXPORT@

# Execute the real binary with all arguments
exec "$EXECUTABLE" "$@"
'''

# List of executables and their paths
if android_shell_poc
  executables_info = [
    ['ollmchat-android-shell-poc', 'ollmapp/ollmchat-android-shell-poc'],
  ]
elif android_app
  executables_info = [
    ['ollmchat-android-poc', 'ollmapp/ollmchat-android-poc'],
    ['oc-test-source-diff', 'examples/oc-test-source-diff'],
  ]
else
  executables_info = [
    ['ollmchat.bin', 'ollmapp/ollmchat'],  # Wrapper for testing ollama chat with latest code
  ]
  executables_info += [['ollmchat-cli', 'ollmapp/ollmchat-cli']]
  if get_option('examples')
    executables_info += [
      ['oc-hf', 'examples/oc-hf'],
      ['oc-vector-index', 'examples/oc-vector-index'],
      ['oc-vector-search', 'examples/oc-vector-search'],
    ]
  endif
endif

# Library paths for LD_LIBRARY_PATH
lib_path = ':'.join([
  meson.current_build_dir() / 'libocsqlite',
  meson.current_build_dir() / 'libocrpc',
  meson.current_build_dir() / 'libocmarkdown',
  meson.current_build_dir() / 'libollamaweb',
  meson.current_build_dir() / 'libochf',
  meson.current_build_dir() / 'libocmarkdowngtk',
  meson.current_build_dir() / 'libocfiles',
  meson.current_build_dir() / 'liboccoder',
  meson.current_build_dir() / 'libollmchat',
  meson.current_build_dir() / 'libollmchatgtk',
  meson.current_build_dir() / 'liboctools',
  meson.current_build_dir() / 'libocmcp'
])

ollmfilesd_export = 'export OLLM_OLLMFILESD="' + meson.current_build_dir() / 'ollmfilesd' / 'ollmfilesd' + '"'

# Create wrapper scripts in top-level build directory
foreach exe_info : executables_info
  exe_name = exe_info[0]
  exe_path = exe_info[1]
  wrapper_content = wrapper_template.replace('@EXECUTABLE@', exe_name)
  wrapper_content = wrapper_content.replace('@EXECUTABLE_PATH@', meson.current_build_dir() / exe_path)
  wrapper_content = wrapper_content.replace('@LIB_PATH@', lib_path)
  wrapper_content = wrapper_content.replace('@OLLMFILESD_EXPORT@', ollmfilesd_export)
  
  wrapper_script = custom_target('wrapper-script-' + exe_name,
    output: exe_name,
    input: [],
    command: [
      find_program('bash'),
      '-c',
      'cat > @OUTPUT@ << \'EOF\'\n' + wrapper_content + 'EOF\nchmod +x @OUTPUT@'
    ],
    build_by_default: true,
    install: false,
    build_always_stale: false
  )
endforeach

if get_option('docs') and not android_cross_build and host_machine.system() != 'darwin'
  subdir('docs')             # Depends on all source files
endif

# Post-install script to update icon cache and desktop database when the host
# tools are available. Minimal CI/package builders may not install both.
if host_machine.system() == 'linux' and not android_cross_build
  meson.add_install_script('scripts/install-mime-icons.sh')
endif

if not android_cross_build
  gnome.post_install(
    gtk_update_icon_cache: find_program('gtk-update-icon-cache', required: false).found(),
    update_desktop_database: find_program('update-desktop-database', required: false).found()
  )
endif
