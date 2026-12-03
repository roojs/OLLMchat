# Android `Client` remote TLS: use enroll-style read loop, not socket watch

**Status:** ✅

### User decisions required

None.

### User reported (via Argus consumer)

- 🔷 Argus Android controller: after PIN enroll, management **817** unstable — hello retries, **Assets** / machine detail **could not list**, session dies with `expected object type byte, got 0x…` (not `OBJECT` / `0x50`).
- 🔷 Server traces show **`ssl reply flush ok`** for the same RPCs; standalone device probe (no Gtk) passes.

### Success scenario

- Long-lived **`OLLMrpc.Client`** on Android TCP TLS: each outbound request followed by a **`TlsClient.call`-style** parse loop until that request’s **`Response`** is dispatched (notifications interleaved on the same stream).
- No **`GLib.IOChannel`** socket-fd read watch on that path.
- Enroll (`TlsClient`) and management (`Client`) share **`Transport.ReplyInputStream`** + blocking socket semantics for remote TLS.

### Root cause

- **`Transport.TlsClient`** (enroll on **819**): blocking socket, **`ReplyInputStream`**, synchronous **`while` `parse()`** after each write — **works**.
- **`Client`** (management on **817**): same bin protocol, but **`on_read`** on the **socket fd** calls **`parse()` on readiness** while reads go through the **TLS** `DataInputStream` — **wrong message boundaries** on Android (mid-payload bytes read as new root; then **`disconnect()`**).
- Not wire corruption, not server overload, not dual-socket required.

### Evidence

- Argus probe v8 (throwaway libocrpc only): user reports management stable after same change.
- Prior probe iterations (pollable watch, ms deferrals, peek-before-parse) documented in Argus [`2026-11-30-ISSUE-android-assets-disconnect-and-load-errors.md`](https://github.com/roojs/argusrm/blob/master/docs/bugs/2026-11-30-ISSUE-android-assets-disconnect-and-load-errors.md).

### Proposed fix — `OLLMrpc.Client.TlsSession` (see `libocrpc/Client/` scaffold)

Implement enroll-style read loop on {@link TlsSession} first; legacy
{@link OLLMrpc.Client} stays until `ProjectManager.replace_rpc` migrates.

#### ✅ Phase 1 — Fields and teardown

#### Add

After `read_watch_id`:

```vala
#if ANDROID
		/**
		 * Remote TLS management reads match {@link Transport.TlsClient}: no
		 * socket-fd watch; {@link send_head} drains replies after each send.
		 */
		private Transport.ReplyInputStream? tls_reply_in = null;
#endif
```

In **`disconnect()`**, before clearing `pending`:

```vala
#if ANDROID
			if (this.tls_reply_in != null) {
				this.tls_reply_in.wait_until = 0;
				this.tls_reply_in = null;
			}
#endif
```

#### ✅ Phase 2 — `connect` TLS input and skip fd watch

#### Replace with

After TLS handshake (inside TCP TLS block):

```vala
					bin_out = tls_link.get_output_stream();
#if ANDROID
					this.socket.socket.blocking = true;
					this.tls_reply_in = new Transport.ReplyInputStream(
						tls_link.get_input_stream(),
						this.socket.socket.fd);
					bin_in = this.tls_reply_in;
#else
					bin_in = tls_link.get_input_stream();
#endif
```

Wrap the existing fd **`read_watch`** attach:

```vala
			this.connected = true;
#if ANDROID
			var android_tls_read_loop = this.tls_reply_in != null;
#else
			var android_tls_read_loop = false;
#endif
			if (!android_tls_read_loop) {
				// existing IOChannel watch + on_read
			}
```

#### ✅ Phase 3 — Read after send (mirror `TlsClient.call`)

#### Add

```vala
#if ANDROID
		private bool android_pending_call_active(int wait_id) { ... }

		private void android_tls_read_for_request(int wait_id) {
			// Arm tls_reply_in.wait_until to call timeout (or 10s default).
			// while pending entry wait_id has done_response == null:
			//   bin.parse(); dispatch_message (Response + Notification).
			// On protocol/IO error: disconnect (same as today).
		}
#endif
```

#### Replace with

In **`send_head`**, after `this.sending = false` on socket/TCP path:

```vala
#if ANDROID
			if (this.tls_reply_in != null && head.sent) {
				this.android_tls_read_for_request(head.request.id);
			}
#endif
```

#### ✅ Phase 4 — Idle drain between requests

- Shipped as `tls_idle_id` (`GLib.Timeout.add(50)`) on [`TlsSession`](../../libocrpc/Client/TlsSession.vala) while no request is inside the post-send parse loop.
- The `poll_drain_readable` early-return sketch was not the landed path.

### LLM

- ✅ **2026-12-03** — User closed. Shipped on [`libocrpc/Client/TlsSession.vala`](../../libocrpc/Client/TlsSession.vala): `tls_reply_in`, blocking post-send `parse()` loop, 50 ms idle drain between requests. Remote TLS does not attach a socket-fd `on_read` watch.
- ℹ️ Idle push between requests is the `tls_idle_id` timeout on that class, not a `poll_drain_readable` early return.
- ℹ️ Cross-repo consumer: Argus Android Pixie pin must pick up **`libocrpc`** after merge.
- ℹ️ Remove Argus temporary server **`SslConnection` / `SystemInfo`** debug when consumer closes its bug.
- 🚫 Do not reintroduce socket-fd **`on_read`** for Android remote TLS alongside this loop.