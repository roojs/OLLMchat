# libocwebkit — OLLMwebkit browser tool (WebKitGTK / webview2-gtk + OLLMchat.Tool)
#
# NOTE: If you add/remove/change source files here, update docs/meson.build
# valadoc input list (libocwebkit section). See docs/code-documentation.md.

valac = meson.get_compiler('vala')
is_android_cross = host_machine.system() == 'android'
is_windows = host_machine.system() == 'windows'

ocwebkit_deps = [
  dependency('gee-0.8'),
  dependency('gio-2.0'),
  dependency('glib-2.0'),
  dependency('gobject-2.0'),
  dependency('json-glib-1.0'),
  dependency('gtk4'),
  dependency('libsoup-3.0'),
  valac.find_library('posix'),
]

ocwebkit_platform_vala_args = []
ocwebkit_vapi_platform_pkgs = []
if is_windows
  ocwebkit_deps += dependency('webview2gtk-1')
  ocwebkit_platform_vala_args += ['--pkg=webview2gtk-1']
  ocwebkit_vapi_platform_pkgs += ['--pkg', 'webview2gtk-1']
  if webview2gtk_prefix != ''
    ocwebkit_platform_vala_args += ['--vapidir', webview2gtk_prefix / 'lib']
    ocwebkit_vapi_platform_pkgs += ['--vapidir', webview2gtk_prefix / 'lib']
  endif
elif is_android_cross
  # Subproject library already injects its generated .vapi into valac inputs
  # for the shared library. Do not also pass --pkg=webkitgtk-android-1 there
  # (duplicate definitions). The ocwebkit.vapi custom_target does not get that
  # injection, so it still needs --pkg + --vapidir.
  webkitgtk_android_dep = dependency('webkitgtk-android-1')
  ocwebkit_deps += webkitgtk_android_dep
  # The wrap injects its VAPI into the library compile. The pixie file is a
  # pkg-config package, so valac has to be pointed at the sysroot VAPI.
  if webkitgtk_android_dep.type_name() == 'pkgconfig'
    webkitgtk_android_vapidir = webkitgtk_android_dep.get_variable(pkgconfig: 'prefix') / 'share' / 'vala' / 'vapi'
    ocwebkit_platform_vala_args += ['--vapidir', webkitgtk_android_vapidir]
  else
    webkitgtk_android_vapidir = meson.current_build_dir() / '..' / 'subprojects' / 'webkitgtk-android'
  endif
  ocwebkit_vapi_platform_pkgs += [
    '--pkg', 'webkitgtk-android-1',
    '--vapidir', webkitgtk_android_vapidir,
  ]
else
  # Link WebKit with interactions; optional navigator-policy from .so probe.
  ocwebkit_deps += [
    webkit_webdriver_dep,
    dependency('atspi-2'),
  ]
  ocwebkit_platform_vala_args += [
    '--pkg=webkitgtk-6.0',
    '--pkg=atspi-2',
  ]
  ocwebkit_vapi_platform_pkgs += [
    '--pkg', 'webkitgtk-6.0',
    '--pkg', 'atspi-2',
  ]
  if webkit_have_navigator_policy
    ocwebkit_platform_vala_args += [
      '--pkg=webkitgtk-webdriver',
      '--define=HAVE_WEBKIT_NAVIGATOR_WEBDRIVER_POLICY',
    ]
    ocwebkit_vapi_platform_pkgs += ['--pkg', 'webkitgtk-webdriver']
  endif
endif

ocwebkit_src = files([
  'namespace.vala',
  'A11y.vala',
  'A11yParse.vala',
  'Browser.vala',
  'BrowserStack.vala',
  'Cloudflare.vala',
  'Request.vala',
  'Tool.vala',
  'WebDriverValue.vala',
])
if is_windows
  ocwebkit_src += files(
    'cdp/WebDriver.vala',
    'windows/WebViewAuto.vala',
  )
elif is_android_cross
  ocwebkit_src += files(
    'cdp/WebDriver.vala',
    'android/WebViewAuto.vala',
  )
else
  ocwebkit_src += files(
    'linux/BackupSpi.vala',
    'linux/WebDriver.vala',
    'linux/WebViewAuto.vala',
  )
endif

lib_build_rpath = ':'.join([
  meson.current_build_dir(),
  meson.current_build_dir() / '..' / 'libollmchat',
  meson.current_build_dir() / '..' / 'libocsqlite',
  meson.current_build_dir() / '..' / 'libocrpc',
  meson.current_build_dir() / '..' / 'libollamaweb',
])

ocwebkit_lib_deps = [ocwebkit_deps, ollmchat_vapi_dep]

ocwebkit_vala_args = [
  '--pkg=ollmchat',
  '--pkg=gtk4',
  '--pkg=libsoup-3.0',
  '--pkg=json-glib-1.0',
  '--pkg=sqlite3',
  '--pkg=ocsqlite',
  '--vapidir', meson.current_build_dir() / '..' / 'libollmchat',
  '--vapidir', meson.current_build_dir() / '..' / 'libocsqlite',
  '--vapidir', meson.current_build_dir() / '..' / 'libocrpc',
  '--vapidir', meson.current_build_dir() / '..' / 'libollamaweb',
] + ocwebkit_platform_vala_args
if not is_windows
  ocwebkit_vala_args += ['--vapidir', '/usr/share/vala/vapi']
endif

ocwebkit_base_lib = library('ocwebkit',
  dependencies: ocwebkit_lib_deps,
  link_with: [ollmchat_base_lib],
  sources: ocwebkit_src,
  vala_header: 'ocwebkit.h',
  vala_vapi: 'ocwebkit-meson.vapi',
  build_rpath: lib_build_rpath,
  include_directories: [
    include_directories('..' / 'libollmchat'),
  ],
  vala_args: ocwebkit_vala_args,
  install: true,
)

ocwebkit_vapi_cmd = [
  valac_exe,
  '-C', '--debug',
  '--target-glib=auto',
  '--vapidir', meson.current_source_dir() / '../vapi',
  '--vapidir', meson.current_build_dir(),
  '--vapidir', meson.current_build_dir() / '..' / 'libollmchat',
  '--vapidir', meson.current_build_dir() / '..' / 'libocsqlite',
  '--vapidir', meson.current_build_dir() / '..' / 'libocrpc',
  '--vapidir', meson.current_build_dir() / '..' / 'libollamaweb',
]
if not is_windows
  ocwebkit_vapi_cmd += ['--vapidir', '/usr/share/vala/vapi']
endif
# custom_target does not inherit add_project_arguments --define=*
if is_android_cross
  ocwebkit_vapi_cmd += ['--vapidir', gee_vapi_dir]
  ocwebkit_vapi_cmd += ['--define=ANDROID']
elif is_windows
  ocwebkit_vapi_cmd += ['--define=G_OS_WIN32', '--define=WINDOWS']
else
  ocwebkit_vapi_cmd += ['--define=LINUX']
endif
# custom_target valac does not inherit add_project_arguments — pass the same
# #if defines as meson.build so Win32Atspi / WebView2Gtk (not Linux Atspi) win.
if is_windows
  ocwebkit_vapi_cmd += ['--define=G_OS_WIN32', '--define=WINDOWS']
elif is_android_cross
  ocwebkit_vapi_cmd += ['--define=ANDROID']
else
  ocwebkit_vapi_cmd += ['--define=LINUX']
  if webkit_have_navigator_policy
    ocwebkit_vapi_cmd += ['--define=HAVE_WEBKIT_NAVIGATOR_WEBDRIVER_POLICY']
  endif
endif
ocwebkit_vapi_cmd += [
  '--pkg', 'posix',
  '--pkg', 'json-glib-1.0',
  '--pkg', 'gobject-2.0',
  '--pkg', 'glib-2.0',
  '--pkg', 'gio-2.0',
  '--pkg', 'gee-0.8',
  '--pkg', 'gtk4',
  '--pkg', 'libsoup-3.0',
  '--pkg', 'sqlite3',
  '--pkg', 'ocrpc',
  '--pkg', 'ocsqlite',
  '--pkg', 'ollamaweb',
  '--pkg', 'ollmchat',
] + ocwebkit_vapi_platform_pkgs + [
  '--library', 'ocwebkit',
  '--header', meson.current_build_dir() / 'ocwebkit.h',
  '--vapi', '@OUTPUT@',
  '@INPUT@',
]

ocwebkit_vapi = custom_target('ocwebkit-vapi',
  output: 'ocwebkit.vapi',
  input: ocwebkit_src,
  command: ocwebkit_vapi_cmd,
  depends: [ocwebkit_base_lib],
  build_by_default: true,
  install: true,
  install_dir: get_option('datadir') / 'vala' / 'vapi',
)

ocwebkit_vapi_dep = declare_dependency(
  link_args: ['-L' + meson.current_build_dir(), '-locwebkit'],
  sources: [ocwebkit_vapi[0]],
)

if not is_android_cross and get_option('oc_test_webkit')
  subdir('examples')
endif
