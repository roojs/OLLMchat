# libocrpc — shared bin RPC wire types (OLLMrpc namespace)
#
# NOTE: Placeholder namespace.vala files (NamespaceDoc only) live in docs/meson.build
# valadoc input only — not here. See docs/code-documentation.md § Valadoc build.

valac = meson.get_compiler('vala')
is_windows = host_machine.system() == 'windows'
is_android = host_machine.system() == 'android'
is_darwin = host_machine.system() == 'darwin'
use_unix_sockets = not is_windows and not is_android

ocrpc_deps = [
  dependency('gee-0.8'),
  dependency('gio-2.0'),
  dependency('glib-2.0'),
  dependency('gobject-2.0'),
  dependency('json-glib-1.0'),
  dependency('libsoup-3.0'),
  valac.find_library('posix'),
  dependency('libffi'),
  dependency('gmodule-2.0'),
]

ocrpc_vapi_pkgs = [
  '--pkg=json-glib-1.0',
  '--pkg=libsoup-3.0',
  '--pkg=posix',
  '--pkg=libffi',
  '--pkg=gmodule-2.0',
]

ocrpc_vapi_gen_pkgs = [
  '--pkg', 'json-glib-1.0',
  '--pkg', 'libsoup-3.0',
  '--pkg', 'posix',
  '--pkg', 'libffi',
  '--pkg', 'gmodule-2.0',
  '--pkg', 'gio-2.0',
  '--pkg', 'gobject-2.0',
  '--pkg', 'glib-2.0',
  '--pkg', 'gee-0.8',
]

# GnuTLS mints Transport.Cert on desktop. Android has no GnuTLS wrap;
# pixiewood already builds OpenSSL (glib-networking backend).
ocrpc_c_src = []
cert_src = files('Transport/Cert.vala')
if is_android
  ocrpc_deps += dependency('openssl')
  ocrpc_c_src += files('android/cert-openssl.c')
  cert_src = files('android/Cert.vala')
else
  ocrpc_deps += dependency('gnutls')
  ocrpc_vapi_pkgs += '--pkg=gnutls'
  ocrpc_vapi_gen_pkgs += ['--pkg', 'gnutls']
endif

transport_socket_src = files(['windows/Transport/SocketListen.vala'])
client_boot_src = files(['windows/ClientBoot.vala'])
gi_src = files(['windows/Gi.vala', 'windows/GiMock.vala'])

# HttpClient bin encode: gio-unix (Linux/Android) or gio-windows (Win32 streams).
# Unix-domain sockets / GI typelib stay behind use_unix_sockets (not Android).
if is_windows
  ocrpc_deps += dependency('gio-windows-2.0')
  ocrpc_vapi_pkgs += '--pkg=gio-windows-2.0'
  ocrpc_vapi_gen_pkgs += [
    '--pkg', 'gio-windows-2.0',
  ]
else
  ocrpc_deps += dependency('gio-unix-2.0')
  ocrpc_vapi_pkgs += '--pkg=gio-unix-2.0'
  ocrpc_vapi_gen_pkgs += [
    '--pkg', 'gio-unix-2.0',
  ]
endif

# 2.0 when that pc exists. 1.0 otherwise. Windows and Android do not
# link either library; the 1.0 lookup is optional there.
girepository_2 = dependency('girepository-2.0', version: '>=2.86', required: false)
if girepository_2.found()
  girepository_dep = girepository_2
  girepository_vapi = '--pkg=girepository-2.0'
else
  girepository_dep = dependency('gobject-introspection-1.0', required: use_unix_sockets)
  girepository_vapi = '--pkg=gobject-introspection-1.0'
endif

if use_unix_sockets
  ocrpc_deps += girepository_dep
  ocrpc_vapi_pkgs += girepository_vapi
  ocrpc_vapi_gen_pkgs += ['--pkg', girepository_vapi.substring(6)]
  transport_socket_src = files(['Transport/SocketListen.vala'])
  client_boot_src = files(['ClientBoot.vala'])
  gi_src = files(['Gi.vala', 'GiMock.vala'])
  if not is_darwin
    ocrpc_deps += dependency('avahi-gobject')
    ocrpc_vapi_pkgs += '--pkg=avahi-gobject'
    ocrpc_vapi_pkgs += '--pkg=linux'
    ocrpc_vapi_gen_pkgs += ['--pkg', 'avahi-gobject']
    ocrpc_vapi_gen_pkgs += ['--pkg', 'linux']
    transport_socket_src += files(['Transport/PairPublish.vala'])
  endif
  if girepository_2.found()
    ocrpc_vapi_pkgs += '--define=GIREPOSITORY_2'
    ocrpc_vapi_gen_pkgs += ['--define', 'GIREPOSITORY_2']
    gi_src = files(['Gi2.vala', 'GiMock2.vala'])
  endif
endif

if is_android
  ocrpc_vapi_pkgs += '--define=ANDROID'
  ocrpc_vapi_gen_pkgs += ['--define', 'ANDROID']
endif
if is_windows
  ocrpc_vapi_pkgs += '--define=G_OS_WIN32'
  ocrpc_vapi_gen_pkgs += ['--define', 'G_OS_WIN32']
endif
if is_darwin
  ocrpc_vapi_pkgs += '--define=MACOS'
  ocrpc_vapi_gen_pkgs += ['--define', 'MACOS']
endif

# aarch64 passes va_list by value. Android compiles android/namespace.vala
# so args() can advance the cursor. Desktop keeps namespace.vala.
namespace_src = files('namespace.vala')
if is_android
  namespace_src = files('android/namespace.vala')
endif

ocrpc_core_src = namespace_src + files([
  'Bin/namespace.vala',
  'Bin/Stream.vala',
  'Bin/StreamValue.vala',
  'Bin/Serializable.vala',
  'Bin/TypeOverride.vala',
  'Bin/Json.vala',
  'Transport/Session.vala',
  'Transport/Connection.vala',
  'Transport/Listen.vala',
  'Transport/TcpListen.vala',
  'Transport/HttpReply.vala',
  'Transport/HttpServer.vala',
  'Transport/HttpClient.vala',
  'Transport/HttpStream.vala',
  'Transport/ReplyInputStream.vala',
  'Transport/TlsClient.vala',
  'Http/Route.vala',
  'Daemon.vala',
  'Error.vala',
  'Notification.vala',
  'Request.vala',
  'Ffi.vala',
  'Response.vala',
  'RpcErrorCode.vala',
  'MockDispatch.vala',
])

ocrpc_core_src += cert_src

if use_unix_sockets
  live_src = files([
    'Live/namespace.vala',
    'Live/Interface.vala',
    'Live/Buffer.vala',
    'Live/BufferStream.vala',
    'Live/BufferListen.vala',
    'Live/Remote.vala',
    'Live/Subscription.vala',
    'Live/Subscribe.vala',
    'Live/Callback.vala',
    'Live/Hook.vala',
    'Live/Invoke.vala',
  ])
else
  live_src = files([
    'Live/namespace.windows.vala',
    'Live/Interface.vala',
  ])
endif

ocrpc_core_src += live_src
ocrpc_core_src += gi_src

client_split_src = files([
  'Client/namespace.vala',
  'Client/PendingWrite.vala',
  'Client/Session.vala',
  'Client/SocketSessionBase.vala',
  'Client/HttpBin.vala',
  'Client/HttpJson.vala',
  'Client/TlsSession.vala',
])
if is_android
  client_split_src += files('Client/SocketSession.android.vala')
else
  client_split_src += files('Client/SocketSession.vala')
endif

ocrpc_src = ocrpc_core_src + client_split_src + transport_socket_src + client_boot_src
if is_windows
  ocrpc_src += files(['windows/CreatePipe.vala'])
endif
if is_android or is_windows or is_darwin
  ocrpc_src += files('android/PairPublish.vala')
endif

ocrpc_base_lib = library('ocrpc',
  dependencies: ocrpc_deps,
  sources: ocrpc_src + ocrpc_c_src,
  include_directories: include_directories('.'),
  vala_header: 'ocrpc.h',
  vala_vapi: 'ocrpc-meson.vapi',
  vala_args: [
    '--target-glib=auto',
  ] + ocrpc_vapi_pkgs + [
    '--vapidir', meson.current_source_dir(),
    # Before the system vapidir: valac 0.56.16 (Ubuntu 24.04, Android CI)
    # has no Soup.ServerMessage.get_tls_peer_certificate.
    '--vapidir', meson.current_source_dir() / '../vapi',
    '--vapidir', vala_system_vapidir,
  ],
  # Meson Vala: install:true alone installs only the .so. Secondary outputs
  # (header, vapi) need matching install_dir slots — true = default path,
  # false = skip (ocrpc.vapi comes from custom_target below).
  install: true,
  install_dir: [true, true, false],
)

ocrpc_vapi = custom_target('ocrpc-vapi',
  output: 'ocrpc.vapi',
  input: ocrpc_src,
  command: [
    valac_exe,
    '-C', '--debug',
    '--target-glib=auto',
    '--vapidir', meson.current_build_dir(),
    '--vapidir', meson.current_source_dir(),
    '--vapidir', meson.current_source_dir() / '../vapi',
    '--vapidir', vala_system_vapidir,
  ] + (is_android ? ['--vapidir', gee_vapi_dir] : []) + ocrpc_vapi_gen_pkgs + [
    '--library', 'ocrpc',
    '--header', meson.current_build_dir() / 'ocrpc.h',
    '--vapi', '@OUTPUT@',
    '@INPUT@',
  ],
  depends: [ocrpc_base_lib],
  build_by_default: true,
  install: true,
  install_dir: get_option('datadir') / 'vala' / 'vapi',
)

ocrpc_vapi_dep = declare_dependency(
  link_args: ['-L' + meson.current_build_dir(), '-locrpc'],
  sources: [ocrpc_vapi[0]],
)
