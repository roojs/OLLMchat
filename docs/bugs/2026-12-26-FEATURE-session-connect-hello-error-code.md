# Session connect keeps only the hello error message

**Status:** ✔️

### User decisions required

None.

### User reported

- 🔷 Create a bug report in OLLMchat.
- 🔷 Do not test strings.
- 🔷 Ok, let’s add the error code storage.
- 🔷 Hold on. Why are we storing the code and not the error?
- 🔷 Replace `connect_error` with the error object.
- 🔷 `connect_error` should be nullable. Do not create dummy errors.
- 🔷 Can we add `OLLMrpc.Error.from_glib(GLib.Error e)`?
- 🔷 Revert the live code. Keep it in a single phase in the plan.
- 🔷 Use standard Vala ctor syntax for the `from_glib` wrap.
- 🔷 Use a ternary for the empty hello error message.
- 🔷 Drop the pointless temporary variables.
- 🔷 `from_glib` is a constructor. Call it with `new`.
- 🔷 Do not assign `connect_error`, then patch `message` afterwards.
- 🔷 Why did you suddenly add an argument?
- 🔷 Keep the fallback. Put `{ message = … }` after the ctor.
- 🔷 Section 9 was hiding the caller changes.
- 🔷 Follow coding standards. Show what is getting replaced.
- 🔷 This is approved.

### Success scenario

- After `connect` fails, the session keeps an `OLLMrpc.Error` on `connect_error`.
- A hello error reply keeps that wire error, so a caller can test `connect_error.code == CERT_NOT_REGISTERED`.
- Callers that show the failure read `connect_error.message`.
- A timeout, handshake failure, or version refusal stores an `OLLMrpc.Error` with that message.
- A successful `connect` leaves `connect_error` null.
- `connect_error` is null before the first failure. The session does not allocate an empty dummy error.
- `OLLMrpc.Error.from_glib` builds the transport wrap from a caught `GLib.Error`.

### Current behavior

- What you said
  - Create a bug report in OLLMchat.
  - Do not test strings.
  - Replace `connect_error` with the error object.
  - `connect_error` should be nullable. Do not create dummy errors.
  - Can we add `OLLMrpc.Error.from_glib(GLib.Error e)`?
  - Revert the live code. Keep it in a single phase in the plan.
- Tool calls
  - Read `libocrpc/Client/Session.vala` `connect_error` and `finish_hello`.
  - Read `libocrpc/Client/TlsSession.vala` `connect`.
  - Read `libocrpc/Client/SocketSessionBase.vala` `connect`.
  - Read `libocrpc/Error.vala`.
  - Read `libocrpc/RpcErrorCode.vala` `CERT_NOT_REGISTERED`.
- Observable outcome
  - `connect_error` is a string.
  - `hello.error` is dropped after `finish_hello`. Only `hello.error.message` is kept.
  - Callers print `connect_error` as the failure text.

### Codebase observed behavior

- [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) keeps the last connect failure as a string.

```vala
		public string connect_error { get; protected set; default = ""; }
```

- Same file `finish_hello` copies `hello.error.message` and drops the object.

```vala
			if (hello.error != null) {
				this.connect_error = hello.error.message != ""
					? hello.error.message : "could not start or reach the filesystem daemon (ollmfilesd)";
```

- Same file `issue_call` already wraps a transport `GLib.Error` as `OLLMrpc.Error`.

```vala
				var transport_error = new Error.INTERNAL_ERROR(e.message);
				transport_error.domain = e.domain.to_string();
				transport_error.gerror_code = e.code;
```

- [`libocrpc/Error.vala`](../../libocrpc/Error.vala) is the wire error object. `code` is the JSON-RPC number. `message` is the text. There is no `from_glib`.
- [`libocrpc/Client/TlsSession.vala`](../../libocrpc/Client/TlsSession.vala) `connect` writes `e.message` into `connect_error`.
- [`libocrpc/Client/SocketSessionBase.vala`](../../libocrpc/Client/SocketSessionBase.vala) `connect` does the same.
- [`libocrpc/Client/HttpBin.vala`](../../libocrpc/Client/HttpBin.vala) `connect` writes `e.message` on a transport failure. It still ignores `hello.error`.
- [`ollmapp/Window.vala`](../../ollmapp/Window.vala), [`ollmapp/ollmchat-cli.vala`](../../ollmapp/ollmchat-cli.vala), and [`ollmapp/SettingsDialog/FileConnectionRow.vala`](../../ollmapp/SettingsDialog/FileConnectionRow.vala) read `connect_error` as a string.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

Edits are **Remove** / **Replace with** / **Add** from the tree. Verify surrounding context before applying.

#### Why

- The hello reply already carries an `OLLMrpc.Error`.
- Keeping only the message drops `code`, so a caller cannot test `CERT_NOT_REGISTERED` without matching text.
- `connect_error` is the field callers already read after a failed `connect`.
- Boot, socket, handshake, timeout, and version refusal have no wire error. Those paths wrap the same `OLLMrpc.Error` type.
- `Error.from_glib` is that wrap: `INTERNAL_ERROR`, `message`, `domain`, and `gerror_code`.
- Callers that print the failure read `connect_error.message`.
- Callers that test `CERT_NOT_REGISTERED` read `connect_error.code`.
- `connect_error` is nullable. Success and the default leave it null. No dummy `Error(0, "")`.
- The only new constructor is `Error.from_glib`. Call sites use `new Error.from_glib(e)`.

#### ✔️ Phase 1 — keep the hello error, wrap `GLib.Error` with `from_glib`

##### 1. [`libocrpc/Error.vala`](../../libocrpc/Error.vala) — `from_glib`

**Why:** connect and `issue_call` need one wrap from a caught `GLib.Error`.

**Where:** after the `Error.INTERNAL_ERROR` constructor, before `Error.NOT_IMPLEMENTED`.

**Depends on:** none.

#### Add — wrap a caught `GLib.Error`

```vala
		/**
		 * Wrap a caught {@link GLib.Error} as an {@link RpcErrorCode.INTERNAL_ERROR} wire error.
		 *
		 * Copies {@link GLib.Error.message}, the domain quark string, and the GLib code.
		 *
		 * @param e caught {@link GLib.Error}
		 */
		public Error.from_glib(GLib.Error e)
		{
			Object(
				code: (int) RpcErrorCode.INTERNAL_ERROR,
				message: e.message,
				domain: e.domain.to_string(),
				gerror_code: e.code
			);
		}
```

##### 2. [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) — `connect_error`

**Why:** the session keeps the error object.

**Where:** `connect_error` property and its docblock.

**Depends on:** none.

#### Remove

```vala
		/**
		 * Last {@link connect} failure (boot, socket, handshake, or hello).
		 * Empty when {@link connected} is true.
		 */
		public string connect_error { get; protected set; default = ""; }
```

#### Replace with — last connect failure is the error object

```vala
		/**
		 * Last {@link connect} failure (boot, socket, handshake, or hello).
		 *
		 * Null when {@link connected} is true, and before the first failure.
		 * A hello error reply keeps that {@link OLLMrpc.Error}.
		 */
		public OLLMrpc.Error? connect_error { get; protected set; default = null; }
```

##### 3. [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) — `finish_hello`

**Why:** this is where the hello `Response` is still in hand. Timeout uses `from_glib`. Version refusal has no `GLib.Error`. Success clears the object.

**Where:** each `connect_error` string write in `finish_hello`.

**Depends on:** §1, §2.

#### Remove — timeout wrap

```vala
				this.connect_error = e.message != ""
					? e.message
					: "could not start or reach the filesystem daemon (ollmfilesd)";
				GLib.critical("connect hello %s id=%d: %s",
					hello_request.method, hello_request.id, this.connect_error);
```

#### Replace with — timeout wrap

```vala
				this.connect_error = new Error.from_glib(e) {
					message = e.message != ""
						? e.message
						: "could not start or reach the filesystem daemon (ollmfilesd)"
				};
				GLib.critical("connect hello %s id=%d: %s",
					hello_request.method, hello_request.id, this.connect_error.message);
```

#### Remove — hello error string

```vala
				this.connect_error = hello.error.message != ""
					? hello.error.message : "could not start or reach the filesystem daemon (ollmfilesd)";

				GLib.critical("hello failed id=%d: %s", hello_request.id, this.connect_error);
```

#### Replace with — keep the hello error object

```vala
				hello.error.message = hello.error.message != ""
					? hello.error.message
					: "could not start or reach the filesystem daemon (ollmfilesd)";
				this.connect_error = hello.error;
				GLib.critical("hello failed id=%d: %s", hello_request.id, this.connect_error.message);
```

#### Remove — version refusal string

```vala
				this.connect_error = "The server is " + daemon.version + ". This client is " + client_version + ".";
				GLib.critical("hello version id=%d: %s", hello_request.id, this.connect_error);
```

#### Replace with — version refusal wrap

```vala
				this.connect_error = new Error.INTERNAL_ERROR(
					"The server is " + daemon.version + ". This client is " + client_version + ".");
				GLib.critical("hello version id=%d: %s", hello_request.id, this.connect_error.message);
```

#### Remove — clear on hello success

```vala
			this.connect_error = "";
```

#### Replace with — clear on hello success

```vala
			this.connect_error = null;
```

##### 4. [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) — `issue_call`

**Why:** the existing three-line wrap becomes `from_glib`.

**Where:** the `wait_response` catch in `issue_call`.

**Depends on:** §1.

#### Remove

```vala
				var transport_error = new Error.INTERNAL_ERROR(e.message);
				transport_error.domain = e.domain.to_string();
				transport_error.gerror_code = e.code;
				this.failed(request, transport_error);
```

#### Replace with — transport wrap

```vala
				this.failed(request, new Error.from_glib(e));
```

##### 5. [`libocrpc/Client/TlsSession.vala`](../../libocrpc/Client/TlsSession.vala) — `connect`

**Why:** TLS `connect` writes the same field.

**Where:** already-connected clear, boot catch, socket catch, handshake catch.

**Depends on:** §1, §2.

#### Remove — already-connected clear

```vala
				this.connect_error = "";
```

#### Replace with — already-connected clear

```vala
				this.connect_error = null;
```

#### Remove — boot failure wrap

```vala
					this.connect_error = e.message != ""
						? e.message
						: "could not start or reach the filesystem daemon (ollmfilesd)";
					GLib.critical("connect %s: %s",
						this.socket_path, this.connect_error);
```

#### Replace with — boot failure wrap

```vala
					this.connect_error = new Error.from_glib(e) {
						message = e.message != ""
							? e.message
							: "could not start or reach the filesystem daemon (ollmfilesd)"
					};
					GLib.critical("connect %s: %s",
						this.socket_path, this.connect_error.message);
```

#### Remove — socket failure wrap

```vala
					this.connect_error = e.message;
					GLib.critical("connect %s: %s",
						this.socket_path, this.connect_error);
```

#### Replace with — socket failure wrap

```vala
					this.connect_error = new Error.from_glib(e);
					GLib.critical("connect %s: %s",
						this.socket_path, this.connect_error.message);
```

#### Remove — handshake failure wrap

```vala
					this.connect_error = e.message;
					GLib.critical("connect %s: %s", this.socket_path, this.connect_error);
```

#### Replace with — handshake failure wrap

```vala
					this.connect_error = new Error.from_glib(e);
					GLib.critical("connect %s: %s", this.socket_path, this.connect_error.message);
```

##### 6. [`libocrpc/Client/SocketSessionBase.vala`](../../libocrpc/Client/SocketSessionBase.vala) — `connect`

**Why:** the cleartext socket path writes the same field.

**Where:** already-connected clear, boot catch, TCP catch, unix refusal, unix catch, handshake catch.

**Depends on:** §1, §2.

#### Remove — already-connected clear

```vala
				this.connect_error = "";
```

#### Replace with — already-connected clear

```vala
				this.connect_error = null;
```

#### Remove — boot failure wrap

```vala
					this.connect_error = e.message != ""
						? e.message
						: "could not start or reach the filesystem daemon (ollmfilesd)";
					GLib.critical("connect %s: %s",
						this.socket_path, this.connect_error);
```

#### Replace with — boot failure wrap

```vala
					this.connect_error = new Error.from_glib(e) {
						message = e.message != ""
							? e.message
							: "could not start or reach the filesystem daemon (ollmfilesd)"
					};
					GLib.critical("connect %s: %s",
						this.socket_path, this.connect_error.message);
```

#### Remove — TCP failure wrap

```vala
					this.connect_error = e.message;
					GLib.critical("connect %s: %s",
						this.socket_path, this.connect_error);
```

#### Replace with — TCP failure wrap

```vala
					this.connect_error = new Error.from_glib(e);
					GLib.critical("connect %s: %s",
						this.socket_path, this.connect_error.message);
```

#### Remove — unix sockets refusal

```vala
				this.connect_error = "unix sockets are not available";
				GLib.critical("connect %s: %s",
					this.socket_path, this.connect_error);
```

#### Replace with — unix sockets refusal wrap

```vala
				this.connect_error = new Error.INTERNAL_ERROR("unix sockets are not available");
				GLib.critical("connect %s: %s",
					this.socket_path, this.connect_error.message);
```

#### Remove — unix socket failure wrap

```vala
					this.connect_error = e.message;
					GLib.critical("connect %s: %s",
						this.socket_path, this.connect_error);
```

#### Replace with — unix socket failure wrap

```vala
					this.connect_error = new Error.from_glib(e);
					GLib.critical("connect %s: %s",
						this.socket_path, this.connect_error.message);
```

#### Remove — handshake failure wrap

```vala
					this.connect_error = e.message;
					GLib.critical("connect %s: %s", this.socket_path, this.connect_error);
```

#### Replace with — handshake failure wrap

```vala
					this.connect_error = new Error.from_glib(e);
					GLib.critical("connect %s: %s", this.socket_path, this.connect_error.message);
```

##### 7. [`libocrpc/Client/HttpBin.vala`](../../libocrpc/Client/HttpBin.vala) — `connect`

**Why:** HTTP connect shares `connect_error`. Hello-error handling stays as it is.

**Where:** already-connected clear, transport catch, success clear.

**Depends on:** §1, §2.

#### Remove — already-connected clear

```vala
				this.connect_error = "";
```

#### Replace with — already-connected clear

```vala
				this.connect_error = null;
```

#### Remove — transport failure wrap

```vala
				this.connect_error = e.message;
				GLib.critical("connect %s: %s", this.base_url, this.connect_error);
```

#### Replace with — transport failure wrap

```vala
				this.connect_error = new Error.from_glib(e);
				GLib.critical("connect %s: %s", this.base_url, this.connect_error.message);
```

#### Remove — success clear

```vala
			this.connect_error = "";
```

#### Replace with — success clear

```vala
			this.connect_error = null;
```

##### 8. [`libocrpc/Client/HttpJson.vala`](../../libocrpc/Client/HttpJson.vala) — `connect`

**Why:** JSON HTTP connect also clears `connect_error`.

**Where:** already-connected clear, then the success clear after `this.connected = true`.

**Depends on:** §2.

#### Remove — already-connected clear

```vala
				this.connect_error = "";
```

#### Replace with — already-connected clear

```vala
				this.connect_error = null;
```

#### Remove — success clear

```vala
			this.connect_error = "";
```

#### Replace with — success clear

```vala
			this.connect_error = null;
```

##### 9. Callers that print `connect_error`

**Why:** the field is no longer a string. Each read uses `connect_error.message`. `msg` stays where the same text is used more than once.

**Where:** each in-tree read of session `connect_error`.

**Depends on:** §2.

#### Remove — [`ollmapp/Window.vala`](../../ollmapp/Window.vala)

```vala
				var msg = this.project_manager.rpc.connect_error;
```

#### Replace with — [`ollmapp/Window.vala`](../../ollmapp/Window.vala)

```vala
				var msg = this.project_manager.rpc.connect_error.message;
```

#### Remove — [`ollmapp/ollmchat-cli.vala`](../../ollmapp/ollmchat-cli.vala)

```vala
				unowned string msg = this.project_manager.rpc.connect_error;
```

#### Replace with — [`ollmapp/ollmchat-cli.vala`](../../ollmapp/ollmchat-cli.vala)

```vala
				var msg = this.project_manager.rpc.connect_error.message;
```

#### Remove — [`ollmapp/SettingsDialog/FileConnectionRow.vala`](../../ollmapp/SettingsDialog/FileConnectionRow.vala) check failure

```vala
				GLib.debug("file connection check: %s", rpc.connect_error);
				this.check_button.sensitive = true;
				this.expander.subtitle = "Requested: " + rpc.connect_error;
```

#### Replace with — [`ollmapp/SettingsDialog/FileConnectionRow.vala`](../../ollmapp/SettingsDialog/FileConnectionRow.vala) check failure

```vala
				GLib.debug("file connection check: %s", rpc.connect_error.message);
				this.check_button.sensitive = true;
				this.expander.subtitle = "Requested: " + rpc.connect_error.message;
```

#### Remove — [`ollmapp/SettingsDialog/FileConnectionRow.vala`](../../ollmapp/SettingsDialog/FileConnectionRow.vala) reconnect alert

```vala
					message = (remote ? "File server: " : "Filesystem daemon: ")
						+ rpc.connect_error
```

#### Replace with — [`ollmapp/SettingsDialog/FileConnectionRow.vala`](../../ollmapp/SettingsDialog/FileConnectionRow.vala) reconnect alert

```vala
					message = (remote ? "File server: " : "Filesystem daemon: ")
						+ rpc.connect_error.message
```

#### Remove — [`ollmapp/SettingsDialog/FileConnectionRow.vala`](../../ollmapp/SettingsDialog/FileConnectionRow.vala) unreachable

```vala
				this.expander.subtitle = "Unreachable: " + rpc.connect_error;
```

#### Replace with — [`ollmapp/SettingsDialog/FileConnectionRow.vala`](../../ollmapp/SettingsDialog/FileConnectionRow.vala) unreachable

```vala
				this.expander.subtitle = "Unreachable: " + rpc.connect_error.message;
```

#### Remove — [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala)

Both `connect failed` checks:

```vala
		this.check(command_line, connected, "connect failed " + rpc.connect_error);
```

#### Replace with — [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala)

Both `connect failed` checks:

```vala
		this.check(command_line, connected, "connect failed " + rpc.connect_error.message);
```

#### Remove — [`tests/stacked-review-scenario-test.vala`](../../tests/stacked-review-scenario-test.vala)

```vala
		this.check(command_line, connected, "connect failed " + rpc.connect_error);
```

#### Replace with — [`tests/stacked-review-scenario-test.vala`](../../tests/stacked-review-scenario-test.vala)

```vala
		this.check(command_line, connected, "connect failed " + rpc.connect_error.message);
```

#### Remove — [`examples/oc-vector-search.vala`](../../examples/oc-vector-search.vala)

```vala
			var msg = this.rpc.connect_error;
```

#### Replace with — [`examples/oc-vector-search.vala`](../../examples/oc-vector-search.vala)

```vala
			var msg = this.rpc.connect_error.message;
```

#### Remove — [`examples/oc-vector-index.vala`](../../examples/oc-vector-index.vala)

```vala
			var msg = this.rpc.connect_error;
```

#### Replace with — [`examples/oc-vector-index.vala`](../../examples/oc-vector-index.vala)

```vala
			var msg = this.rpc.connect_error.message;
```

#### Remove — [`examples/oc-test-source-diff.vala`](../../examples/oc-test-source-diff.vala) connect failure

```vala
					var msg = manager.rpc.connect_error;
```

#### Replace with — [`examples/oc-test-source-diff.vala`](../../examples/oc-test-source-diff.vala) connect failure

```vala
					var msg = manager.rpc.connect_error.message;
```

#### Remove — [`examples/oc-test-source-diff.vala`](../../examples/oc-test-source-diff.vala) file-server warning

```vala
							GLib.warning("file server: %s", rpc.connect_error);
```

#### Replace with — [`examples/oc-test-source-diff.vala`](../../examples/oc-test-source-diff.vala) file-server warning

```vala
							GLib.warning("file server: %s", rpc.connect_error.message);
```

#### Remove — [`libocrpc/namespace.vala`](../../libocrpc/namespace.vala)

```vala
 *     GLib.error("%s", rpc.connect_error);
```

#### Replace with — [`libocrpc/namespace.vala`](../../libocrpc/namespace.vala)

```vala
 *     GLib.error("%s", rpc.connect_error.message);
```

#### Remove — [`libocrpc/android/namespace.vala`](../../libocrpc/android/namespace.vala)

```vala
 *     GLib.error("%s", rpc.connect_error);
```

#### Replace with — [`libocrpc/android/namespace.vala`](../../libocrpc/android/namespace.vala)

```vala
 *     GLib.error("%s", rpc.connect_error.message);
```

#### Remove — [`libocrpc/Client/namespace.vala`](../../libocrpc/Client/namespace.vala)

```vala
 *     GLib.error("%s", rpc.connect_error);
```

#### Replace with — [`libocrpc/Client/namespace.vala`](../../libocrpc/Client/namespace.vala)

```vala
 *     GLib.error("%s", rpc.connect_error.message);
```

##### 10. [`CHANGELOG.md`](../../CHANGELOG.md)

**Why:** the public `connect_error` type and `from_glib` are user-visible.

**Where:** `## [1.4.29]`, insert **Added** and **Changed** above the existing **Fixed** heading.

**Depends on:** §1, §2.

#### Add — **Added** and **Changed** above **Fixed**

```markdown
### Added

- After `connect`, the session keeps the last failure as `connect_error`. Callers can test `connect_error.code == CERT_NOT_REGISTERED` without matching the message.
- `OLLMrpc.Error.from_glib` wraps a caught `GLib.Error` as an `INTERNAL_ERROR` wire error, including `domain` and `gerror_code`.

### Changed

- `Session.connect_error` is the last connect `OLLMrpc.Error`, or null after success. Callers read `connect_error.message` for the text.

```

### LLM

- ℹ️ Argus controller `Bootstrap.use` calls `Session.connect`. Argus callers that treat `connect_error` as a string need the same `.message` read. That tree is outside this workspace.
- ℹ️ `FilesdClient.try_connection` still returns `hello.error.code`. That helper has no session field.
- ℹ️ `from_glib` matches the current `issue_call` wrap: wire `code` stays `INTERNAL_ERROR`. `gerror_code` keeps the GLib number.
- ℹ️ `from_glib` is a named constructor, same as `Error.INTERNAL_ERROR`. Call sites use `new Error.from_glib(e)`. The body is `Object(code: …, message: …, domain: …, gerror_code: …)`.
- ℹ️ `from_glib` takes only the caught `GLib.Error`. No fallback argument.
- ℹ️ Timeout and boot keep the filesd fallback with a ctor initializer: `new Error.from_glib(e) { message = e.message != "" ? e.message : "…" }`.
- ℹ️ `Connection.reply_error` keeps `RpcErrorCode.to_error(error_code)` because the RPC code is a separate argument.
- ℹ️ ollmfilesd catches that only copy `e.message` stay as they are in this phase.
- ℹ️ `tests/source-diff/deletion-bands-current.vala` and `deletion-bands-baseline.vala` still read `connect_error` as a string. They are fixtures, not the live example.
- 🚫 Do not make callers match `connect_error.message` to detect `CERT_NOT_REGISTERED`.
- 🚫 Do not change `HttpBin.connect` hello-error handling in this report. That path currently ignores `hello.error`.
- 🚫 Do not allocate a dummy `Error(0, "")` for the success or default state.
- 🚫 Do not map a caught `RpcErrorCode` domain onto `Error.code` inside `from_glib` unless that is approved.
- ✔️ Phase 1 applied. `connect_error` is nullable `OLLMrpc.Error`. `Error.from_glib` is in the tree.
- ✔️ `ninja -C build` still fails on root-owned `build/meson-private/cmake_girepository-2.0/CMakeCache.txt`. `ninja -C build-default` succeeded. `ninja -C build-default docs/valadoc` succeeded.
- ⏳ User verify: a rejected hello leaves `connect_error.code == CERT_NOT_REGISTERED`.
- Paths: `libocrpc/Error.vala`, `libocrpc/Client/Session.vala`, `libocrpc/Client/TlsSession.vala`, `libocrpc/Client/SocketSessionBase.vala`, `libocrpc/Client/HttpBin.vala`, `libocrpc/Client/HttpJson.vala`, `CHANGELOG.md`.
