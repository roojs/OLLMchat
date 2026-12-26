# Client disconnect drops the resume name tables

**Status:** ✔️

### User decisions required

- 💩 Confirm reconnect after give-up `disconnect` restores the name tables on the next `RPC-Daemon.resume`.
- 💩 Commit the 1.4.29 bump and run `./scripts/release.sh` in a normal terminal.

### User reported

- 🔷 Leave this fix in.
- 🔷 Create a bug in OLLMchat.
- 🔷 Bump a release.
- 🔷 Ok, let’s apply this.

### Success scenario

- After `allow_resume` is true, `disconnect` keeps the previous name tables.
- The next `connect` can offer the old `session_uuid` and restore those tables after `RPC-Daemon.resume`.
- The next call on that resumed socket does not fail with `name-ref token` alias mismatch.
- A client that already stashed `resume_bin` before `disconnect` keeps that stash.

### Current behavior

- What you said
  - Leave the Argus controller stash in place.
  - Create a bug in OLLMchat for the library hole.
  - Bump a release.
  - Apply the proposed fix.
- Tool calls
  - Read `libocrpc/Client/TlsSession.vala` `connect` and `disconnect`.
  - Read `libocrpc/Client/SocketSessionBase.vala` `connect` and `disconnect`.
  - Read `libocrpc/Client/Session.vala` `finish_hello`.
  - Read `libocrpc/Transport/Connection.vala` `close`.
- Observable outcome
  - Before this apply, `connect` stashed `this.bin` into `resume_bin` only when `resume_bin` was still null, then `wire_bin` allocated a fresh stream.
  - Before this apply, `disconnect` set `this.bin = null` and did not copy that stream into `resume_bin`.
  - After give-up `disconnect`, the next `connect` had `bin` already null, so `resume_bin` stayed null.
  - The client still offered the old `session_uuid`. The server restored the parked tables. The client kept the fresh tables.
  - The next introduced name could land on a reused token. The server logged `name-ref token 10 alias mismatch` and closed.

### Codebase observed behavior

- [`libocrpc/Client/TlsSession.vala`](../../libocrpc/Client/TlsSession.vala) `connect` stashes the live stream only when `resume_bin` is null.

```vala
			if (this.allow_resume && this.resume_bin == null) {
				this.resume_bin = this.bin;
			}
			this.wire_bin(this.input, this.output);
```

- Same file `disconnect` now stashes `bin` before clearing it.

```vala
			if (this.allow_resume && this.resume_bin == null) {
				this.resume_bin = this.bin;
			}
			this.bin = null;
```

- [`libocrpc/Client/SocketSessionBase.vala`](../../libocrpc/Client/SocketSessionBase.vala) `connect` uses the same stash as TLS `connect`.
- Same file `disconnect` uses the same stash as TLS `disconnect`.
- [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) `resume_bin` is protected. `finish_hello` restores it only when the offered UUID matches and `resume_bin` is not null.

```vala
				if (offered != "" && offered == daemon.session_uuid && this.resume_bin != null) {
					this.resume_bin.in_stream = this.bin.in_stream;
					this.resume_bin.out_stream = this.bin.out_stream;
					this.resume_bin.live_handles = this.live_handles;
					this.resume_bin.client = this;
					this.bin = this.resume_bin;
				}
				this.resume_bin = null;
```

- [`libocrpc/Transport/Connection.vala`](../../libocrpc/Transport/Connection.vala) `close` parks the server `bin` in `resume_bins` under `session_uuid`.
- [`libocrpc/Bin/Stream.vala`](../../libocrpc/Bin/Stream.vala) `read_name_ref` throws `name-ref token %u alias mismatch` when a reused token names a different string than the table already holds.

```vala
				if (local < table.length && table[local] != name) {
					throw new StreamError.PROTOCOL(
						"name-ref token %u alias mismatch",
						assigned_id
					);
				}
```

### Debugging

#### Current debug output

- Argus Android controller `cache/argusrm/controller.log`, 2026-12-26, airplane give-up then **Reconnect**, library `ocrpc` 1.4.28, no client stash.
  - ```
22:57:16.895095: G_LOG_LEVEL_DEBUG : TlsSession.vala:201: disconnect socket_path=tcp://10.0.3.1:817 pending=0
22:58:41.917988: G_LOG_LEVEL_DEBUG : TlsSession.vala:255: id=17 method=RPC-Daemon.resume
22:58:41.961236: G_LOG_LEVEL_DEBUG : Session.vala:305: connect ok hello id=17
22:58:41.964948: G_LOG_LEVEL_DEBUG : TlsSession.vala:255: id=18 method=Offering.is_bulk_open
22:58:42.067709: G_LOG_LEVEL_WARNING : TlsSession.vala:338: Unexpected early end-of-stream
22:58:42.189893: G_LOG_LEVEL_DEBUG : TlsSession.vala:201: disconnect socket_path=tcp://10.0.3.1:817 pending=0
```
  - Resume hello succeeded. The next call saw the socket already closed.
- Argus server `/var/log/argusrm/server.log`, same run.
  - ```
06:58:43.139444: G_LOG_LEVEL_DEBUG : Daemon.vala:135: resume argus-controller 1 0.1.159
06:58:43.174155: G_LOG_LEVEL_WARNING : Connection.vala:407: name-ref token 10 alias mismatch
06:58:43.174233: G_LOG_LEVEL_DEBUG : SslConnection.vala:176: closing connection 29
```
  - The server restored parked tables. The client used a fresh table. The server closed on the mismatch.

#### Debug code added (remove when complete)

None.

### Proposed fix

#### Why

- `connect` keeps the old tables only when `this.bin` is still alive, or when `resume_bin` was already stashed.
- `disconnect` threw `bin` away. The next `connect` then had nothing to stash.
- The client still offered the old UUID. The server restored parked tables. The tables no longer matched.
- `allow_reconnect` redial calls `connect` before `disconnect`, so that path could still stash a live `bin`. Give-up and any caller that `disconnect`s first lost the tables.
- Leave an existing `resume_bin` alone. A failed `connect` already stashed the tables.
- No new method.

#### ✔️ Phase 1 — stash `bin` in library `disconnect`

##### 1. `libocrpc/Client/TlsSession.vala` — `disconnect`

**Why:** TLS `disconnect` is the path Android and other TLS clients take. It cleared `bin` with no stash.

**Where:** immediately before `this.bin = null`.

#### Add — stash the live stream before clearing it

```vala
			if (this.allow_resume && this.resume_bin == null) {
				this.resume_bin = this.bin;
			}
			this.bin = null;
```

##### 2. `libocrpc/Client/SocketSessionBase.vala` — `disconnect`

**Why:** the cleartext socket path had the same hole.

**Where:** immediately before `this.bin = null`.

#### Add — stash the live stream before clearing it

```vala
			if (this.allow_resume && this.resume_bin == null) {
				this.resume_bin = this.bin;
			}
			this.bin = null;
```

##### 3. `CHANGELOG.md`

- Under **Fixed** for the next release: client `disconnect` keeps the resume name tables so the next `RPC-Daemon.resume` can restore them.

### LLM

- ℹ️ Argus currently stashes `this.bin` in controller `Session.disconnect` before `base.disconnect()`. That is a temporary client workaround. Other `allow_resume` clients still call library `disconnect`.
- ℹ️ Token 10 is client local index 5. After resume on a fresh client table, the handshake has already learned a few names, then the next introduced name lands on that slot.
- 🚫 Do not clear `session_uuid` on the client as the only repair. That would rebuild tables every drop and leave `disconnect` still throwing the stream away.
- ✔️ Phase 1 is in the tree. `TlsSession.disconnect` and `SocketSessionBase.disconnect` stash `bin` when `allow_resume` is true and `resume_bin` is still null.
- ✔️ `ninja -C build-default` completed after `meson setup --reconfigure build-default`. Canonical `build/` reconfigure failed: `build/meson-private/cmake_girepository-2.0/CMakeCache.txt` is owned by root.
- ✔️ `meson.build` is `1.4.29`. `CHANGELOG.md` dates `1.4.28` as 2026-12-23 (`v1.4.28` already tagged) and opens `## [1.4.29] - Unreleased` with the disconnect fix plus the two post-`v1.4.28` review/daemon fixes already on `main`.
- ⏳ Device verify: give-up disconnect, then reconnect, then the next introduced name. Server log must not show `name-ref token` alias mismatch.
- ⏳ Release tag: agents must not run `scripts/release.sh`. The tree also has unrelated uncommitted review files; `release.sh` requires a clean tree.
- Paths: `libocrpc/Client/TlsSession.vala`, `libocrpc/Client/SocketSessionBase.vala`, `libocrpc/Client/Session.vala`, `libocrpc/Transport/Connection.vala`, `libocrpc/Bin/Stream.vala`.
