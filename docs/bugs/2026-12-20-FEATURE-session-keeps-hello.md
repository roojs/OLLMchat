# The session drops the hello reply after connect

**Status:** ✔️

### User decisions required

- 💩 Argus firewall hello still returns a version string. `finish_hello` no longer copies that string, so `firewall_send` `Session.connect` fails until that Argus hello returns a daemon. That Argus edit is outside this tree.
- 💩 Argus can drop the second hello and read `session.hello`. That edit stays in the Argus tree.

### User reported

- 🔷 Store the Hello response somewhere where the consumers of the RPC layer can access it.
- 🔷 There is a lot of around the houses in Argus now to try and keep hold of it.
- 🔷 How common is it for the hello to return a string now?
- 🔷 Most things have been upgraded to stop sending the old way.
- 🔷 All the servers have been upgraded now, so skip supporting the string anymore.

### Success scenario

- After a successful `connect`, a caller reads the hello daemon on the session that connected.
- That daemon carries the server `version`, and `session_uuid` when the reply was a resume.
- Hello returns an `OLLMrpc.Daemon`. `finish_hello` no longer copies a string retval onto `version`.
- A later successful hello or resume on the same session replaces the stored daemon.
- `HttpBin.connect` fills the same property.
- `HttpJson.connect` leaves the default daemon. That session does not send hello.
- Dummy test hellos that reply with an empty `Response` still connect.
- Argus can stop sending a second `RPC-Daemon.hello` just to keep the daemon.

### Current behavior

- What you said
  - Store the Hello response where RPC consumers can read it.
  - Argus currently goes around the houses to keep hold of it.
  - How common is a string hello reply now? Most callers have been upgraded off that shape.
  - All the servers have been upgraded. Skip supporting the string anymore.
- Observable outcome
  - `connect` returns a bool.
  - The hello reply is used inside the library and then discarded.
  - Argus `Controller.Session.connect` sends a second `RPC-Daemon.hello` after the library hello, and stores that second reply on `greeted`.

### Codebase observed behavior

- [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) `finish_hello` waits for the hello `Response`, builds an `OLLMrpc.Daemon` from an object or a version string, compares versions, stores `session_uuid`, then returns. The daemon is a local.

```vala
			var daemon = new OLLMrpc.Daemon();
			if (hello.retval.holds(typeof(OLLMrpc.Daemon))) {
				daemon = (OLLMrpc.Daemon) hello.retval.get_object();
			}
			if (hello.retval.holds(typeof(string)) && hello.retval.get_string() != "") {
				daemon.version = hello.retval.get_string();
			}
```

- Same file, `connect` is declared to return `bool`. Callers never receive the hello `Response`.
- [`libocrpc/Client/SocketSessionBase.vala`](../../libocrpc/Client/SocketSessionBase.vala) and [`libocrpc/Client/TlsSession.vala`](../../libocrpc/Client/TlsSession.vala) both end `connect` with `finish_hello`.
- [`libocrpc/Daemon.vala`](../../libocrpc/Daemon.vala) is the hello wire type. It holds `version` and `session_uuid`, and `compare` is the version check callers already use.
- [`libocrpc/Client/HttpBin.vala`](../../libocrpc/Client/HttpBin.vala) `connect` calls hello and discards the reply.

```vala
			try {
				yield this.http.call(hello_request);
			} catch (GLib.Error e) {
```

- [`libocrpc/Client/HttpJson.vala`](../../libocrpc/Client/HttpJson.vala) `connect` does not send hello.
- [`tests/rpc/values-test.vala`](../../tests/rpc/values-test.vala) dummy hello replies with an empty `Response`. `finish_hello` already treats that as a default daemon with version `0.0.0`.
- Argus [`controller/Session.vala`](../../../argusrm/controller/Session.vala) subclasses `TlsSession`. After `base.connect`, it calls `RPC-Daemon.hello` again because the library hello does not hand the daemon back.

```vala
			var opened = yield base.connect(hello_request, boot);
			if (!opened) {
				return false;
			}
			OLLMrpc.Response response;
			try {
				response = yield this.call(new OLLMrpc.Request() {
					method = "RPC-Daemon.hello",
					args = OLLMrpc.args("iss", 1, "argus-controller", Argus.VERSION)
				});
```

- Argus callers read `live.greeted` for version compares and for `task.peer`. Examples: [`controller/store/TaskTarget.vala`](../../../argusrm/controller/store/TaskTarget.vala), [`controller/dialog/PackageMachines.vala`](../../../argusrm/controller/dialog/PackageMachines.vala).
- Argus [`docs/bugs/done/2026-12-17-CLOSED-session-connection-check.md`](../../../argusrm/docs/bugs/done/2026-12-17-CLOSED-session-connection-check.md) kept that second hello in the wrapper so this library stayed unchanged. This request reverses that.
- Current `ollmfilesd` hello and resume always return the daemon object.

```vala
				retval = OLLMrpc.val("o", this)
```

- Argus [`server/Daemon.vala`](../../../argusrm/server/Daemon.vala) hello still returns a version string for `argus-agent`, and for a client older than `0.1.148`. A current controller hello receives the object. Resume always returns the object.

```vala
			if (client == "argus-agent" || first_object.compare(theirs, 3) > 0) {
				retval = OLLMrpc.val("s", mine.version);
			}
```

- Argus agents still read that hello with `get_string`. They call hello themselves. They do not use `Session.connect`.
- Argus [`server/Application.vala`](../../../argusrm/server/Application.vala) `firewall_send` does use `Session.connect`. [`server/Net/FirewallServer.vala`](../../../argusrm/server/Net/FirewallServer.vala) hello still returns a string.

```vala
				retval = OLLMrpc.val("s", Argus.VERSION)
```

- [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) is the only production reader of a string hello retval in this tree. That branch is for an older server, and for a hello that still answers `s`.
- RPC dummy hellos in this tree reply with an empty `Response`. They do not return a version string.
- gnome-shell-rpc [`src/server/rpc/Daemon.vala`](../../../gnome-shell-rpc/src/server/rpc/Daemon.vala) hello returns the daemon object.
- If `finish_hello` stops copying a string retval, a firewall hello leaves `daemon.version` at `0.0.0`. The client sends `Argus.VERSION`. `compare` at depth 2 then refuses the connect.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### ✔️ Proposed fix

Store the daemon from a hello object retval. Do not add a helper. Do not store the raw `Response`. Drop the string retval branch in `finish_hello`.

`HttpBin.connect` takes a daemon object retval onto `this.hello`. It does not gain the socket version gate in this change.

`disconnect` leaves the last successful hello in place, matching Argus `greeted`.

An empty dummy hello reply still connects. That path already builds a default daemon.

No new methods.

#### 1. [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) — public `hello` daemon

**Where:** after `connect_error`, before `live_handles`.

#### Add

```vala
		/**
		 * Daemon from the hello or resume that followed the last
		 * successful {@link connect}.
		 *
		 * Empty until that reply arrives. {@link disconnect} leaves
		 * the last successful value in place.
		 */
		public OLLMrpc.Daemon hello { get; protected set; default = new OLLMrpc.Daemon(); }
```

#### 2. [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) — `finish_hello` keeps the daemon and drops the string retval

**Where:** `finish_hello`, the daemon unpack after `client_version`.

#### Remove

```vala
			var daemon = new OLLMrpc.Daemon();
			if (hello.retval.holds(typeof(OLLMrpc.Daemon))) {
				daemon = (OLLMrpc.Daemon) hello.retval.get_object();
			}
			if (hello.retval.holds(typeof(string)) && hello.retval.get_string() != "") {
				daemon.version = hello.retval.get_string();
			}
```

#### Replace with

```vala
			var daemon = new OLLMrpc.Daemon();
			if (hello.retval.holds(typeof(OLLMrpc.Daemon))) {
				daemon = (OLLMrpc.Daemon) hello.retval.get_object();
			}
			this.hello = daemon;
```

#### 3. [`libocrpc/Client/HttpBin.vala`](../../libocrpc/Client/HttpBin.vala) — `connect` keeps the hello daemon

**Where:** `connect`, replace the hello call that currently discards the reply.

#### Remove

```vala
			try {
				yield this.http.call(hello_request);
			} catch (GLib.Error e) {
				this.connect_error = e.message;
				GLib.critical("connect %s: %s", this.base_url, this.connect_error);
				return false;
			}
			this.connected = true;
			this.connect_error = "";
			return true;
```

#### Replace with

```vala
			Response hello;
			try {
				hello = yield this.http.call(hello_request);
			} catch (GLib.Error e) {
				this.connect_error = e.message;
				GLib.critical("connect %s: %s", this.base_url, this.connect_error);
				return false;
			}
			var daemon = new OLLMrpc.Daemon();
			if (hello.retval.holds(typeof(OLLMrpc.Daemon))) {
				daemon = (OLLMrpc.Daemon) hello.retval.get_object();
			}
			this.hello = daemon;
			this.connected = true;
			this.connect_error = "";
			return true;
```

#### 4. [`tests/rpc/values-test.vala`](../../tests/rpc/values-test.vala) — dummy hello returns a daemon

**Where:** `RpcDummy.Hello.hello`, the empty reply. Also register `OLLMrpc.Daemon` in `run_rpc_test` before listen, next to `RpcDummy.Hello.rpc_register()`.

#### Remove

```vala
			request.reply(new OLLMrpc.Response());
```

#### Replace with

```vala
			request.reply(new OLLMrpc.Response() {
				retval = OLLMrpc.val("o", new OLLMrpc.Daemon() {
					version = "1.2.3"
				})
			});
```

#### Add

```vala
			OLLMrpc.Daemon.rpc_register();
```

#### 5. [`tests/rpc/values-test.vala`](../../tests/rpc/values-test.vala) — after connect, read `rpc.hello`

**Where:** `run_rpc_test`, immediately after `this.check(command_line, connected, "client connect failed");`.

#### Add

```vala
			this.check(command_line, rpc.hello.version == "1.2.3",
				"hello version want 1.2.3 got %s".printf(rpc.hello.version));
```

### LLM

- ℹ️ Reported in this OLLMchat workspace. Argus is the consumer that currently keeps the daemon.
- ℹ️ Argus second hello is in `controller/Session.vala` `connect`. The comment there says the library hello does not hand the daemon back.
- ℹ️ Argus 2026-12-17 report: first draft put `greeted` on `OLLMrpc.Client.Session`, then rejected that so the library stayed unchanged.
- ℹ️ 2026-12-20: skip supporting the string hello retval. Store the daemon object.
- 🚫 Storing the raw `Response` would leave every consumer to unpack retval.
- ℹ️ 2026-12-20: string hello is no longer the current management reply. `ollmfilesd` always returns the object. A current Argus controller hello returns the object. Resume always returns the object.
- ℹ️ String hello is still live for Argus agents, for controllers older than `0.1.148`, and for the Argus firewall socket that `Session.connect` still opens.
- ℹ️ Argus agents do not use `Session.connect` for hello. Dropping the library string branch does not change `get_string` on the agent.
- 💩 Firewall `Session.connect` is the remaining string hello on this library path. Upgrade [`server/Net/FirewallServer.vala`](../../../argusrm/server/Net/FirewallServer.vala) to return a daemon before Argus pins a library without the string branch.
- 🚫 Do not keep the string branch in `finish_hello` after this decision.
- 🚫 Do not add a helper to unpack hello. Inline the daemon retval check on `HttpBin`.
- 🚫 Do not edit Argus in this report. After this lands, Argus can read `session.hello` and drop the second hello. That is a separate Argus change.
- 🚫 Do not reset `hello` on `disconnect` unless asked. Argus currently keeps the last `greeted` across a drop.
- ℹ️ Dummy hellos in other tests still reply empty. `finish_hello` stores a default daemon. Those tests do not need to change.
- ℹ️ `allow_resume` connect sends `RPC-Daemon.resume`. `finish_hello` still builds the daemon from that reply, including `session_uuid`.
- ✔️ 2026-12-20: applied. `Session.hello` holds the daemon. `finish_hello` no longer copies a string retval. `HttpBin.connect` stores the daemon. `test-rpc-values` checks `rpc.hello.version`.
- ✔️ `ninja -C build-agent libocrpc/libocrpc.so tests/test-rpc-values` succeeded. `meson test -C build-agent test-rpc-values test-rpc-proxies test-rpc-gi test-rpc-scm-response` passed. Full `--suite rpc` unit tests 1–21 passed, including `test-rpc-filesd-pair-flow`.
- ℹ️ Harness scripts `test-rpc`, `test-rpc-t1`, `test-rpc-t2`, and `test-rpc-stacked-review` timed out. `t1` stderr is `RPC-Daemon.hello args size 2 want 3`. Those scripts still send two hello args. That is outside this change.
- ℹ️ `ninja -C build` could not regenerate: `build/meson-private/cmake_girepository-2.0/CMakeCache.txt` is owned by root.
- ℹ️ docs/guide-to-writing-bug-reports.md
- ℹ️ docs/bug-fix-process.md
- ℹ️ libocrpc/Client/Session.vala
- ℹ️ libocrpc/Client/HttpBin.vala
- ℹ️ libocrpc/Daemon.vala
- ℹ️ ollmfilesd/Daemon.vala
- ℹ️ tests/rpc/values-test.vala
- ℹ️ /home/alan/gitlive/argusrm/controller/Session.vala
- ℹ️ /home/alan/gitlive/argusrm/server/Daemon.vala
- ℹ️ /home/alan/gitlive/argusrm/server/Net/FirewallServer.vala
- ℹ️ /home/alan/gitlive/argusrm/docs/rpc-upgrades.md
- ℹ️ /home/alan/gitlive/argusrm/server/Application.vala
- ℹ️ /home/alan/gitlive/gnome-shell-rpc/src/server/rpc/Daemon.vala
