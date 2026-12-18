# A reconnect discards the per-connection wire name tables, so every client pays to rebuild them

**Status:** ✅

## User decisions required

None.

## User reported

- 🔷 If we reconnect with a new hello then the RPC layer loses its cache data and it has to rebuild its dictionary, which is not particularly efficient.
- 🔷 This really sounds like a library issue rather than something we should be dealing with in the application, for the basic reconnects anyway.
- 🔷 The keepalive ping is highly unlikely to be viable. If it is, it would be an option on the connection and it would not be the default, possibly viable on Android clients only.
- 🔷 Deriving the tokens instead of learning them is not the approach.
- 🔷 If the tables are going to survive a reconnect, keep something like a session id. Checksumming was the earlier idea.
- 🔷 Look at what the HTTP client already does.
- 🔷 Certificates already validate the user, so a checksum of the name tables is not needed. The client passes the session id back.
- 🔷 Keeping the tables across a reconnect is not the normal behaviour. It needs a flag on the connection. The consumer sets that flag on the constructor of the component that needs to know. Probably only Android clients.
- 🔷 There should be a further phase for the reconnect itself. Limited support for the socket to reconnect before the library flags the session disconnected. That covers monitoring the socket and the queue of messages. Unsure whether that lives in the consumer or in the library.
- 🔷 Do not write the session UUID on the stream ahead of hello. Send a different hello as an alternative to hello.
- 🔷 socket_lost should be asynchronous.
- 🔷 Reconnect is not the default. A flag in the relevant place decides whether this is a reconnecting connection.

## Success scenario

- A client constructed with the resume flag set, reconnecting to a server also constructed with that flag, does not re-send property and method names it has already sent.
- The first reply after that reconnect is served without a name-rebuild burst on the wire.
- Reconnect cost for a flagged client does not grow with the number of distinct property names in the schema.
- A caller that leaves the flag off keeps today's behaviour: a new connection starts with empty name tables.
- When the server no longer has the session UUID, both ends rebuild together. There is no checksum of the tables.
- With `allow_reconnect` set, a socket drop does not fail the queued calls or clear `connected` until three redials have failed. `allow_resume` does not turn redial on.
- An explicit `disconnect()` still fails the queue immediately.

## Current behavior

- What you said
  - Argus is reconnecting to a management server on a phone.
  - Each reconnect means a new hello and a rebuild of the name dictionary.
  - The rebuild is attributed to the library, not the application.
- Observable outcome
  - Every reconnect allocates a fresh codec, so the name tables start empty.
  - The names are then re-introduced on the wire one at a time as they are first encountered.
  - For the Argus schema this is 128 distinct property names averaging 11.6 bytes, so roughly 2 KB of avoidable framing per reconnect, before any method names or type aliases.
  - No public API exists to carry the tables across a reconnect, and none to ask the peer to resume.

## Codebase observed behavior

- [`libocrpc/Bin/Stream.vala`](../../libocrpc/Bin/Stream.vala) holds the name tables on the `Stream` object, not on the client or the session. Everything here is per instance.

```vala
		internal string[] client_names = {};
		internal string[] server_names = {};
		internal Gee.HashMap<string, uint16> name_to_token =
			new Gee.HashMap<string, uint16>();
```

- [`libocrpc/Bin/Stream.vala`](../../libocrpc/Bin/Stream.vala) also keeps the per-stream slot map, so a resume would need to carry that too.

```vala
		internal Gee.HashMap<uint16, int> ref_slots { get; set;
			default = new Gee.HashMap<uint16, int>(); }
```

- [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) `wire_bin` constructs a new `Bin.Stream` every time it is called, and nothing preserves the previous one.

```vala
		protected void wire_bin(
			GLib.DataInputStream input,
			GLib.DataOutputStream output
		)
		{
			this.bin = new Bin.Stream(input, output) {
				live_handles = this.live_handles,
				client = this
			};
		}
```

- [`libocrpc/Client/TlsSession.vala`](../../libocrpc/Client/TlsSession.vala) calls `wire_bin` from `connect`, so the reset happens on the reconnect path itself, not only on the first connect.

```vala
			this.input = new GLib.DataInputStream(bin_in);
			this.output = new GLib.DataOutputStream(bin_out);
			this.wire_bin(this.input, this.output);
			this.connected = true;
```

- [`libocrpc/Client/SocketSessionBase.vala`](../../libocrpc/Client/SocketSessionBase.vala) does the same on the unix-socket path.
- [`libocrpc/Transport/Connection.vala`](../../libocrpc/Transport/Connection.vala) builds a fresh server-side `Bin.Stream` per accepted connection, with its own empty tables.

```vala
				var in_stream = new GLib.DataInputStream(bin_in);
				var out_stream = new GLib.DataOutputStream(bin_out);
				this.bin = new Bin.Stream(in_stream, out_stream, true) {
					connection = this,
					live_handles = this.live_handles
				};
```

- [`libocrpc/Bin/Stream.vala`](../../libocrpc/Bin/Stream.vala) `write_tag` is where the cost is paid. A first sight of a name writes a five byte introduction, the name, and then a two byte reference, instead of just the reference.

```vala
			var wire = this.is_server ? (uint16) (local * 2 + 1) : (uint16) (local * 2);
			this.out_stream.put_uint16(TOKEN_REG_KEY);
			this.out_stream.put_uint16(wire);

			var len = (uint8) uint.min(prop_name.length, 255);
			size_t written;
			this.out_stream.put_byte(len);
			this.out_stream.write_all(((uint8[]) prop_name)[0:len], out written);
```

- Token allocation is an offset into the local table length, so both peers must agree on table contents and order. This is what makes the two ends coupled.

```vala
			var local = (uint16) (this.is_server
				? this.server_names.length
				: this.client_names.length);
```

- [`docs/bin-rpc-protocol.md`](../bin-rpc-protocol.md) states the current contract explicitly: wire names are per connection, and each end allocates only its own parity.

```text
1. **Wire names (per connection)** — two tables on each `Stream`: **`client_names`** (even wire tokens `0,2,4,…`) and **`server_names`** (odd tokens `1,3,5,…`). Local index `i` → wire `2*i` or `2*i+1`.
```

- No keepalive or heartbeat exists in the library. Nothing here emits traffic on an otherwise idle channel.

```text
$ grep -rn "keepalive" libocrpc/
(no matches)
```

- [`libocrpc/Transport/HttpClient.vala`](../../libocrpc/Transport/HttpClient.vala) already keeps one client `Bin.Stream` for the life of the client. Each `/rpc` POST attaches I/O, then detaches it. The name tables stay on that object. `reset()` is the only thing that replaces it.

```vala
		public Bin.Stream bin {
			get; set; default = new Bin.Stream(null, null, false);
		}

		public void reset()
		{
			this.bin = new Bin.Stream(null, null, false);
			this.send_reset = true;
		}
```

- The same client sends the server's session id back on the next `/rpc` POST, plus the last echoed sequence. Sequence `-1` is the reset. A non-empty `path` (a typed route) sends neither header and builds a fresh `Bin.Stream` for that one call.

```vala
			if (path == "" && this.session_id != "") {
				req_headers.replace("X-rpc-session", this.session_id);
			}
			if (path == "" && this.send_reset) {
				req_headers.replace("X-rpc-sequence", "-1");
			}
			if (path == "" && !this.send_reset) {
				req_headers.replace("X-rpc-sequence",
					"%u".printf(this.sequence));
			}
```

- [`libocrpc/Transport/Session.vala`](../../libocrpc/Transport/Session.vala) is the server side of that. One `Bin.Stream` per UUID. `take("")` allocates the id. A known id returns the same stream. Unknown or idle (30 minutes) returns null. Socket `Connection` does not use this type.

```vala
		public Bin.Stream bin {
			get; set; default = new Bin.Stream(null, null, true);
		}
```

- [`libocrpc/Transport/HttpServer.vala`](../../libocrpc/Transport/HttpServer.vala) `on_rpc` is the check. Missing or expired id is HTTP 409. Sequence must match the stored counter, or be `-1`, which throws the server stream away and starts the counter again. Then [`libocrpc/Transport/HttpReply.vala`](../../libocrpc/Transport/HttpReply.vala) points the reply at `session.bin`.

```vala
			if (client_seq == -1) {
				session.bin = new Bin.Stream(null, null, true);
				session.sequence = 0;
			} else if (client_seq < 0
				|| client_seq > uint.MAX
				|| (uint) client_seq != session.sequence) {
				msg.set_status(409, null);
```

- There is no checksum of the name tables. [`docs/plans/done/RPC-8.2.3.2-DONE-http-bin-session.md`](../plans/done/RPC-8.2.3.2-DONE-http-bin-session.md) records that choice: sequence number, and an explicit ban on a rolling MD5 / `X-rpc-checksum`. The only checksum on this path is the SHA-256 of the TLS peer certificate, stored on the reply. `Session.take` does not look at it. The session id alone selects the tables.

- [`libocrpc/Client/HttpBin.vala`](../../libocrpc/Client/HttpBin.vala) does not call `wire_bin`. Its tables live on `Transport.HttpClient.bin`, not on `Client.Session.bin`. A new `HttpClient` starts empty. An existing one keeps the tables until `reset()` or until the process drops the object. A 409 does not clear the local tables; the caller has to.

## Debugging

### Current debug output

- Source: Argus controller on Android, reconnect loop, from the Argus-side report. The library logs the teardown, then the new connection opens with empty tables.

```text
10:55:43.161420: recv id=7 method=Agent.list conn=0x5c5da9e7e380
10:55:47.351102: Connection.vala:381: Unexpected early end-of-stream
10:55:47.351154: SslConnection.vala:175: closing connection 18
```

- Takeaway: the session ends, the next `connect` builds a new `Bin.Stream`, and every name is reintroduced. The application sees this as a slow, bursty first paint after reconnect.
- Schema size measured on the Argus side for the estimate above:

```text
$ grep -hoE "[a-z_0-9]+ \{ get; set;" shared/SQT/*.vala | sed 's/ {.*//' | sort -u | wc -l
128
$ … | awk '{t+=length($0)} END{print t/NR}'
11.5781
```

- Takeaway: 128 distinct property names, 11.6 bytes average. Each first sight costs 5 extra bytes over a cached reference, so about 2 KB per reconnect for properties alone.

### Debug code added (remove when complete)

None. No library code was changed for this report.

## Proposed fix

Opt-in session UUID on the socket connection. No checksum. No derived tokens. No keepalive. Callers that do not set the flag are unchanged.

The certificate check already decides the user. [`ollmfilesd/SslConnection.vala`](../../ollmfilesd/SslConnection.vala) `allow_request` looks up `cert_fingerprint` in `ClientCert` with `status = 1` and refuses anything else. That stays as it is. The session UUID only selects the retained name tables. It is not a second identity check, and the name tables are not hashed.

### Withdrawn

**Why:** a keepalive is not how a reconnect should keep its names. Deriving tokens from the property set is not the approach. A checksum of the tables is not required, because the peer certificate already validates the user.

**Where:** nothing in this section is to be applied.

**Depends on:** none.

### ✔️ Phase 1 — Flag, off unless the caller sets it

**Why:** retaining names across a reconnect is for the Android client that drops and redials. Desktop and every other caller keep a fresh `Bin.Stream` per connect.

**Where:** [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) and [`libocrpc/Transport/Connection.vala`](../../libocrpc/Transport/Connection.vala). Same pattern as `live_handles`: a property, default false, set in the object initializer by the code that constructs the object. The library does not turn it on because it noticed Android.

**Depends on:** none.

`TlsSession` and `SocketSession` inherit the client property. The Android app sets it when it constructs the session. The app that accepts the socket sets the server property when it constructs the connection (`SslListen` builds `SslConnection` and passes the flag through only if that app set it). Applied in `Client.Session` and `Transport.Connection`. Both ends of a resumed connection must set it. Phase 2 says what a one-sided flag does to the bytes.

#### Add — `allow_resume` on `OLLMrpc.Client.Session`, after `live_handles`

`libocrpc/Client/Session.vala`. Insert after the `live_handles` property and before the `proxies` docblock. The caller sets it when constructing the session.

```vala
		/**
		 * When true, this session keeps its wire-name tables
		 * across a reconnect and sends the session UUID back.
		 * The caller sets this when constructing the session.
		 */
		public bool allow_resume { get; set; default = false; }
```

#### Add — `allow_resume` on `OLLMrpc.Transport.Connection`, after `live_handles`

`libocrpc/Transport/Connection.vala`. Insert after the `live_handles` property and before `leases`. The caller sets it when constructing the connection.

```vala
		/**
		 * When true, this connection keeps its wire-name tables
		 * under a session UUID after the socket closes. The caller
		 * sets this when constructing the connection.
		 */
		public bool allow_resume { get; set; default = false; }
```

### ✔️ Phase 2 — Send `resume` instead of `hello`

`RPC-Daemon.hello` stays `iss`. Callers still pass that request. When `allow_resume` is set, `connect` sends `RPC-Daemon.resume` instead, with the same three arguments plus the session UUID (`isss`). An empty UUID means this client has not been given one yet.

That call is an ordinary bin `Request`, written on a fresh `Bin.Stream`, so the server can read the UUID without the parked name tables. The reply carries the UUID the server will use, on `Daemon.session_uuid`. If it matches the UUID the client offered, both sides then attach the parked `Bin.Stream` to the new socket. Later messages use those tables. `wire_bin` and `Connection.start` are not changed. A server with no `resume` method answers method-not-found. Nothing was written ahead of the bin message, so the stream stays aligned.

Each subsection is one edit. **Remove** is the current lines. **Replace with** is what those lines become. **Add** is lines that are not there today.

### 1. `libocrpc/Client/Session.vala` — `session_uuid` and `resume_bin`

**Why:** the client remembers the UUID from the last `resume` reply, and holds the previous `Bin.Stream` across the fresh hello exchange.

**Where:** class body, after `allow_resume`, before the `proxies` docblock.

**Depends on:** Phase 1.

#### Add — `session_uuid` and `resume_bin` after `allow_resume`

```vala
		/**
		 * Session UUID from the last RPC-Daemon.resume reply,
		 * or empty before the first flagged connect.
		 * Callers set {@link allow_resume}; the library
		 * fills this.
		 */
		private string session_uuid = "";

		/**
		 * Name tables from the previous socket, kept while
		 * connect exchanges RPC-Daemon.resume on a fresh
		 * stream.
		 */
		private Bin.Stream? resume_bin = null;
```

### 2. `libocrpc/Daemon.vala` — `session_uuid`

**Why:** the `resume` reply has to tell the client which UUID the server kept. Empty means this was a normal hello, and the property is not written.

**Where:** class body, after `version`.

**Depends on:** none.

#### Add — `session_uuid` after `version`

```vala
		/**
		 * Session UUID assigned by RPC-Daemon.resume.
		 * Empty on a normal hello reply.
		 */
		public string session_uuid { get; set; default = ""; }
```

### 3. `ollmfilesd/Daemon.vala` — skip an empty `session_uuid`

**Why:** a normal hello reply must not grow a property old clients do not have. The wire name is `session-uuid`.

**Where:** `bin_write_prop`, the `app` skip.

**Depends on:** §2.

#### Remove

```vala
			if (prop.name == "app") {
				return;
			}
```

#### Replace with

```vala
			if (prop.name == "app") {
				return;
			}
			if (prop.name == "session-uuid" && this.session_uuid == "") {
				return;
			}
```

### 4. `ollmfilesd/Daemon.vala` — register `resume`

**Why:** `hello` stays `iss`. `resume` is the alternative, `isss` (protocol, client, version, session UUID).

**Where:** `rpc_register`, the `add_class` list, after the `hello` pair.

**Depends on:** none.

#### Add — `resume` pair after `"hello", "iss",`

```vala
				"resume", "isss",
```

### 5. `ollmfilesd/Daemon.vala` — `resume`

**Why:** same version check as `hello`, then the session UUID. The reply is written on the fresh stream that just decoded this call. Only after that reply does a matching UUID take over `connection.bin`.

**Where:** new method, immediately after `hello`, before `shutdown`.

**Depends on:** §4 and §6. §7 is what fills the maps.

#### Add — `resume` after `hello`

```vala
		/**
		 * Alternative to {@link hello} when the client set
		 * {@link OLLMrpc.Transport.Connection.allow_resume}.
		 *
		 * An empty session_uuid allocates a new UUID. A UUID
		 * this server still has reuses that name table after
		 * this reply is written.
		 *
		 * @param request the inbound call
		 * @param protocol client protocol number
		 * @param client client name
		 * @param version client version
		 * @param session_uuid UUID from the previous resume,
		 *   or empty
		 */
		public void resume(
			OLLMrpc.Request request,
			int protocol,
			string client,
			string version,
			string session_uuid
		) {
			if (protocol > 0) {
				this.protocol = protocol;
			}
			var theirs = version == "" ? "0.0.0" : version;
			GLib.debug("resume %s %d %s", client, protocol, theirs);
			this.version = OLLMchat.VERSION;
			if (this.compare(theirs, 2) < 0) {
				request.reply(new OLLMrpc.Response() {
					error = new OLLMrpc.Error.INVALID_PARAMS(
						"The server is " + this.version +
						". This client is " + theirs + ".")
				});
				return;
			}
			var notice = "ok";
			if (this.compare(theirs, 2) > 0) {
				notice = "This client is " + theirs +
					". The server is " + this.version + ".";
				GLib.warning("%s", notice);
			}
			var parked = (OLLMrpc.Bin.Stream) null;
			if (request.connection.allow_resume &&
				session_uuid != "" &&
				OLLMrpc.Transport.Connection.resume_bins != null &&
				OLLMrpc.Transport.Connection.resume_bins.has_key(
					session_uuid)) {
				int now = (int) (GLib.get_monotonic_time() / 1000000);
				var seen = OLLMrpc.Transport.Connection.resume_seen.get(session_uuid);
				if (now - seen <= 1800) {
					parked = OLLMrpc.Transport.Connection.resume_bins.get(session_uuid);
				}
				OLLMrpc.Transport.Connection.resume_bins.unset(session_uuid);
				OLLMrpc.Transport.Connection.resume_seen.unset(session_uuid);
			}
			if (parked == null) {
				session_uuid = GLib.Uuid.string_random();
			}
			if (request.connection.allow_resume) {
				request.connection.session_uuid = session_uuid;
			}
			this.session_uuid = session_uuid;
			request.reply(new OLLMrpc.Response() {
				msg = notice,
				retval = OLLMrpc.val("o", this)
			});
			this.session_uuid = "";
			if (parked == null) {
				return;
			}
			parked.in_stream = request.connection.bin.in_stream;
			parked.out_stream = request.connection.bin.out_stream;
			parked.connection = request.connection;
			parked.live_handles = request.connection.live_handles;
			request.connection.bin = parked;
		}
```

### 6. `libocrpc/Transport/Connection.vala` — resume store

**Why:** `stop` has to keep the name tables after the socket closes. `resume` in ollmfilesd reads the maps, so they are public.

**Where:** class body, after `allow_resume`, before `leases`.

**Depends on:** Phase 1.

#### Add — `session_uuid` and the two maps after `allow_resume`

```vala
		/**
		 * Session UUID from {@link OLLMfilesd.Daemon.resume},
		 * or empty when {@link allow_resume} is off.
		 */
		public string session_uuid { get; set; default = ""; }

		public static Gee.HashMap<string, Bin.Stream> resume_bins;
		public static Gee.HashMap<string, int> resume_seen;
```

### 7. `libocrpc/Transport/Connection.vala` — `stop` parks the stream

**Why:** `this.bin = null` drops the name tables. With `allow_resume`, detach the socket and keep the `Bin.Stream` under `session_uuid`. Leases still die in this `stop`. `start` is unchanged.

**Where:** `stop`, the line `this.bin = null` immediately after `this.channel_open = false`.

**Depends on:** §6.

#### Remove

```vala
			this.bin = null;
```

#### Replace with

```vala
			if (this.allow_resume && this.session_uuid != "" &&
				this.bin != null) {
				this.bin.in_stream = null;
				this.bin.out_stream = null;
				if (Connection.resume_bins == null) {
					Connection.resume_bins =
						new Gee.HashMap<string, Bin.Stream>();
					Connection.resume_seen = new Gee.HashMap<string, int>();
				}
				Connection.resume_bins.set(this.session_uuid, this.bin);
				Connection.resume_seen.set(this.session_uuid, (int) (GLib.get_monotonic_time() / 1000000));
			}
			this.bin = null;
```

### 8. `libocrpc/Client/SocketSessionBase.vala` — hold the old stream

**Why:** `wire_bin` allocates a fresh stream for `resume`. The previous stream has to survive that. Leave an existing `resume_bin` alone: a failed attempt already stashed the tables, and `disconnect` has since set `bin` to null.

**Where:** `connect`, immediately before `this.wire_bin(this.input, this.output)`.

**Depends on:** §1.

#### Add — stash `bin` before `wire_bin`

```vala
			if (this.allow_resume && this.resume_bin == null) {
				this.resume_bin = this.bin;
			}
```

### 9. `libocrpc/Client/TlsSession.vala` — hold the old stream

**Why:** this file has its own `connect`. Same stash as §8. A failed `resume` leaves `resume_bin` set, so the next attempt does not replace it with the null `bin` from `disconnect`.

**Where:** `connect`, immediately before `this.wire_bin(this.input, this.output)`.

**Depends on:** §1.

#### Add — stash `bin` before `wire_bin`

```vala
			if (this.allow_resume && this.resume_bin == null) {
				this.resume_bin = this.bin;
			}
```

### 10. `libocrpc/Client/SocketSessionBase.vala` — send `resume` instead of `hello`

**Why:** the caller still built `RPC-Daemon.hello`. The library sends the alternative when the flag is set, and refreshes the UUID argument if this request was already rewritten by an earlier redial.

**Where:** `connect`, immediately before `var entry = new PendingWrite(hello_request)`.

**Depends on:** §1.

#### Add — rewrite the hello request before it is queued

```vala
			if (this.allow_resume) {
				hello_request.method = "RPC-Daemon.resume";
				if (hello_request.args.size >= 4) {
					hello_request.args.set(3,
						OLLMrpc.val("s", this.session_uuid));
				}
				if (hello_request.args.size < 4) {
					hello_request.args.add(
						OLLMrpc.val("s", this.session_uuid));
				}
			}
```

### 11. `libocrpc/Client/TlsSession.vala` — send `resume` instead of `hello`

**Why:** same as §10. This file queues the hello itself.

**Where:** `connect`, immediately before `var entry = new PendingWrite(hello_request)`.

**Depends on:** §1.

#### Add — rewrite the hello request before it is queued

```vala
			if (this.allow_resume) {
				hello_request.method = "RPC-Daemon.resume";
				if (hello_request.args.size >= 4) {
					hello_request.args.set(3,
						OLLMrpc.val("s", this.session_uuid));
				}
				if (hello_request.args.size < 4) {
					hello_request.args.add(
						OLLMrpc.val("s", this.session_uuid));
				}
			}
```

### 12. `libocrpc/Client/Session.vala` — `finish_hello` keeps the parked stream

**Why:** the reply has been decoded on the fresh stream. A matching UUID means the parked stream should own the new socket from here on.

**Where:** `finish_hello`, after the `daemon.version = hello.retval.get_string()` assignment, before `daemon.compare`.

**Depends on:** §1 and §2.

#### Add — adopt `resume_bin` when the UUID matches

```vala
			if (this.allow_resume) {
				var offered = this.session_uuid;
				this.session_uuid = daemon.session_uuid;
				if (offered != "" && offered == daemon.session_uuid &&
					this.resume_bin != null) {
					this.resume_bin.in_stream = this.bin.in_stream;
					this.resume_bin.out_stream = this.bin.out_stream;
					this.resume_bin.live_handles = this.live_handles;
					this.resume_bin.client = this;
					this.bin = this.resume_bin;
				}
				this.resume_bin = null;
			}
```

### 13. `docs/bin-rpc-protocol.md` — `resume` beside hello

**Why:** the alternative call has to be in the protocol note. Hello is unchanged.

**Where:** section 1, after wire-name item 3 (method name values).

**Depends on:** none.

#### Add — item 4 after item 3

```text
4. **Resume hello (opt-in)** — `RPC-Daemon.hello` stays `iss`. A client constructed with `allow_resume` sends `RPC-Daemon.resume` (`isss`: protocol, client, version, session UUID) instead. That request and its reply are ordinary bin messages on a fresh name table. The reply's `Daemon.session_uuid` is the UUID to offer next time. When it matches the UUID the client sent, both ends attach the parked name tables to the new socket for later messages. Unknown or expired (1800 seconds) starts empty tables.
```


### ✔️ Phase 3 — Redial before the queue is failed

This is library work. The socket watch and the call queue already live here. `on_read` and the TLS parse errors call `disconnect()`, which sets `connected` false and completes every queued call with "Client: disconnected". The consumer only sees the drop after that. Those paths call `socket_lost.begin()`. `socket_lost` is async. With `allow_reconnect` left at its default, it disconnects and does not redial. With the flag set, it leaves the IO callback, then redials up to three times. `connected` stays true and the queue waits in `held`. An explicit `disconnect()` does not redial.

`allow_reconnect` is on `OLLMrpc.Client.Session` only, after `allow_resume`. The server does not redial. `allow_resume` still only means keep the name tables. The caller sets the flag. The library does not infer Android.

Depends on Phase 2. The redial calls `connect`, which sends `RPC-Daemon.resume` when `allow_resume` is also set.

### 14. `libocrpc/Client/Session.vala` — `allow_reconnect` and redial fields

**Why:** redial is not the default, and it is not the same switch as `allow_resume`. The queue has to sit somewhere that `disconnect` does not complete, and the redial has to resend the hello the caller already passed.

**Where:** `allow_reconnect` on `OLLMrpc.Client.Session`, after `allow_resume`. The other fields after `session_uuid`. Protected so `SocketSessionBase` and `TlsSession` can use them.

**Depends on:** §1.

#### Add — `allow_reconnect` after `allow_resume`

```vala
		/**
		 * When true, a dropped socket redials before the
		 * session is flagged disconnected. The caller sets
		 * this when constructing the session. Default is off.
		 */
		public bool allow_reconnect { get; set; default = false; }
```

#### Add — redial fields after `session_uuid`

```vala
		/**
		 * Calls parked while {@link socket_lost} redials.
		 * Not failed until the redial limit is used up.
		 */
		protected Gee.ArrayList<PendingWrite> held {
			get; set; default = new Gee.ArrayList<PendingWrite>();
		}

		/**
		 * Hello from the last {@link connect}. The redial
		 * sends this again.
		 */
		protected Request redial_hello;

		protected int redial_tries = 0;
		protected bool redialing = false;
```

### 15. `libocrpc/Client/SocketSessionBase.vala` — `socket_lost`

**Why:** one place closes the dead socket without failing `pending` or clearing `bin` or `connected`. It is async so the IO callback returns before the socket is closed and `connect` runs.

**Where:** new method, immediately after `disconnect`. Callers use `socket_lost.begin()`.

**Depends on:** §14.

#### Add — `socket_lost` after `disconnect`

Close the socket the way `disconnect` does. Do not clear `bin`, `connected`, or abort `pending`. Move `pending` onto `held`, then `yield` `connect`. A failed hello does not call `disconnect` while `redialing` is set (§23).

```vala
		/**
		 * Socket dropped. When {@link allow_reconnect} is
		 * set, redial up to three times off the IO callback.
		 * Otherwise disconnect.
		 */
		protected virtual async void socket_lost()
		{
			if (this.closing || this.redialing) {
				return;
			}
			if (!this.allow_reconnect) {
				this.disconnect();
				return;
			}
			this.redialing = true;
			GLib.Idle.add(this.socket_lost.callback);
			yield;
			if (this.closing) {
				return;
			}
			this.held.add_all(this.pending);
			this.pending.clear();
			while (this.redial_tries < 3) {
				this.redial_tries++;
				if (this.read_watch_id != 0) {
					GLib.Source.remove(this.read_watch_id);
					this.read_watch_id = 0;
				}
				this.read_channel = null;
				this.input = null;
				this.output = null;
				if (this.socket != null) {
					try {
						this.socket.close();
					} catch (GLib.Error e) {
					}
					this.socket = null;
				}
				this.sending = false;
				var ok = yield this.connect(this.redial_hello);
				if (this.closing) {
					return;
				}
				if (ok) {
					this.redial_tries = 0;
					this.redialing = false;
					foreach (var entry in this.held) {
						entry.sent = false;
					}
					this.pending.add_all(this.held);
					this.held.clear();
					this.send_head.begin();
					return;
				}
				this.pending.clear();
			}
			this.pending.add_all(this.held);
			this.held.clear();
			this.redialing = false;
			this.disconnect();
		}
```

### 16. `libocrpc/Client/TlsSession.vala` — `socket_lost` drops TLS state

**Why:** the base method closes the TCP socket. This class also has the idle source and the reply stream.

**Where:** new override, immediately after `disconnect`.

**Depends on:** §15.

#### Add — `socket_lost` override after `disconnect`

```vala
		protected override async void socket_lost()
		{
			if (this.tls_idle_id != 0) {
				GLib.Source.remove(this.tls_idle_id);
				this.tls_idle_id = 0;
			}
			if (this.tls_reply_in != null) {
				this.tls_reply_in.wait_until = 0;
				this.tls_reply_in = null;
			}
			this.tls_connection = null;
			yield base.socket_lost();
		}
```

### 17. `libocrpc/Client/SocketSessionBase.vala` — `connect` allows a redial

**Why:** `connect` returns immediately when `connected` is true. A redial is already connected and must pass. Remember the hello for the next drop.

**Where:** the `if (this.connected)` at the top of `connect`.

**Depends on:** §14.

##### Part 1 — do not return during a redial

#### Remove

```vala
			if (this.connected) {
				this.connect_error = "";
				return true;
			}
```

#### Replace with

```vala
			if (this.connected && !this.redialing) {
				this.connect_error = "";
				return true;
			}
```

##### Part 2 — keep the hello

#### Add — `redial_hello` before `hello_request.id = this.next_id++`

```vala
			this.redial_hello = hello_request;
```

### 18. `libocrpc/Client/TlsSession.vala` — `connect` allows a redial

**Why:** this file has its own `connect` with the same early return.

**Where:** the `if (this.connected)` at the top of `connect`.

**Depends on:** §14.

##### Part 1 — do not return during a redial

#### Remove

```vala
			if (this.connected) {
				this.connect_error = "";
				return true;
			}
```

#### Replace with

```vala
			if (this.connected && !this.redialing) {
				this.connect_error = "";
				return true;
			}
```

##### Part 2 — keep the hello

#### Add — `redial_hello` before `hello_request.id = this.next_id++`

```vala
			this.redial_hello = hello_request;
```

### 19. `libocrpc/Client/SocketSessionBase.vala` — `on_read` calls `socket_lost`

**Why:** HUP or ERR is the monitor. It must not fail the queue yet.

**Where:** `on_read`, the HUP/ERR branch.

**Depends on:** §15.

#### Remove

```vala
			if ((condition & GLib.IOCondition.HUP) != 0 || (condition & GLib.IOCondition.ERR) != 0) {
				GLib.warning("socket closed socket_path=%s pending=%u hup=%s err=%s",
					this.socket_path, this.pending.size,
					((condition & GLib.IOCondition.HUP) != 0).to_string(),
					((condition & GLib.IOCondition.ERR) != 0).to_string());
				this.disconnect();
				return false;
			}
```

#### Replace with

```vala
			if ((condition & GLib.IOCondition.HUP) != 0 || (condition & GLib.IOCondition.ERR) != 0) {
				GLib.warning("socket closed socket_path=%s pending=%u hup=%s err=%s",
					this.socket_path, this.pending.size,
					((condition & GLib.IOCondition.HUP) != 0).to_string(),
					((condition & GLib.IOCondition.ERR) != 0).to_string());
				this.socket_lost.begin();
				return false;
			}
```

### 20. `libocrpc/Client/SocketSessionBase.vala` — `poll_drain_readable` calls `socket_lost`

**Why:** a read error on the live socket is the same drop.

**Where:** both `catch` blocks in `poll_drain_readable`.

**Depends on:** §15.

#### Remove

```vala
			} catch (GLib.IOError e) {
				if (e.code == GLib.IOError.WOULD_BLOCK) {
					return true;
				}
				GLib.warning("%s", e.message);
				this.disconnect();
				return true;
			} catch (GLib.Error e) {
				GLib.warning("%s", e.message);
				this.disconnect();
				return true;
			}
```

#### Replace with

```vala
			} catch (GLib.IOError e) {
				if (e.code == GLib.IOError.WOULD_BLOCK) {
					return true;
				}
				GLib.warning("%s", e.message);
				this.socket_lost.begin();
				return true;
			} catch (GLib.Error e) {
				GLib.warning("%s", e.message);
				this.socket_lost.begin();
				return true;
			}
```

### 21. `libocrpc/Client/TlsSession.vala` — parse errors call `socket_lost`

**Why:** the TLS read path does not use `on_read`. The public `disconnect()` method is not changed.

**Where:** three catches, in the order below.

**Depends on:** §16.

##### Part 1 — `connect`, the `Timeout.add(50)` callback

#### Remove

```vala
					} catch (GLib.Error e) {
						if (e.code == GLib.IOError.WOULD_BLOCK
							|| e.code == GLib.IOError.TIMED_OUT) {
							return true;
						}
						GLib.warning("%s", e.message);
						this.tls_idle_id = 0;
						this.disconnect();
						return false;
					}
```

#### Replace with

```vala
					} catch (GLib.Error e) {
						if (e.code == GLib.IOError.WOULD_BLOCK
							|| e.code == GLib.IOError.TIMED_OUT) {
							return true;
						}
						GLib.warning("%s", e.message);
						this.tls_idle_id = 0;
						this.socket_lost.begin();
						return false;
					}
```

##### Part 2 — `send_head`, the `IOError` catch in the blocking read

#### Remove

```vala
					} catch (GLib.IOError e) {
						this.tls_reply_in.wait_until = 0;
						GLib.warning("%s", e.message);
						this.disconnect();
						break;
					}
```

#### Replace with

```vala
					} catch (GLib.IOError e) {
						this.tls_reply_in.wait_until = 0;
						GLib.warning("%s", e.message);
						this.socket_lost.begin();
						break;
					}
```

##### Part 3 — `send_head`, the `Error` catch in that same read

#### Remove

```vala
					} catch (GLib.Error e) {
						this.tls_reply_in.wait_until = 0;
						GLib.warning("%s", e.message);
						this.disconnect();
						break;
					}
```

#### Replace with

```vala
					} catch (GLib.Error e) {
						this.tls_reply_in.wait_until = 0;
						GLib.warning("%s", e.message);
						this.socket_lost.begin();
						break;
					}
```

##### Part 4 — `send_head`, the `Timeout.add(50)` callback after `blocking = false`

Same catch as Part 1. This is the second copy, the one after the blocking read.

#### Remove

```vala
					} catch (GLib.Error e) {
						if (e.code == GLib.IOError.WOULD_BLOCK
							|| e.code == GLib.IOError.TIMED_OUT) {
							return true;
						}
						GLib.warning("%s", e.message);
						this.tls_idle_id = 0;
						this.disconnect();
						return false;
					}
```

#### Replace with

```vala
					} catch (GLib.Error e) {
						if (e.code == GLib.IOError.WOULD_BLOCK
							|| e.code == GLib.IOError.TIMED_OUT) {
							return true;
						}
						GLib.warning("%s", e.message);
						this.tls_idle_id = 0;
						this.socket_lost.begin();
						return false;
					}
```

`complete_pending` on call timeout is unchanged.

### 22. `libocrpc/Client/Session.vala` — `issue_call` parks new calls

**Why:** `connected` stays true during a redial, so new calls must wait on `held` instead of being written to the dead socket.

**Where:** `issue_call`, where the `PendingWrite` is queued.

**Depends on:** §14.

#### Remove

```vala
			var entry = new PendingWrite(request);
			this.pending.add(entry);
			this.send_head.begin();
```

#### Replace with

```vala
			var entry = new PendingWrite(request);
			if (this.redialing) {
				this.held.add(entry);
			}
			if (!this.redialing) {
				this.pending.add(entry);
				this.send_head.begin();
			}
```

Calls already marked `sent` are set back to false when the hello succeeds (§15) and written again on the new socket. The caller is still blocked in `wait_response`. Live-handle leases die with the server `stop` and are not resumed.

### 23. `libocrpc/Client/Session.vala` — `finish_hello` does not disconnect a redial

**Why:** `socket_lost` yields `connect`. A failed hello today calls `disconnect()`, which would fail the queue on the first miss. While `redialing` is set, return false and leave the close to `socket_lost`.

**Where:** `finish_hello`, the three `this.disconnect()` calls. Each one is unique by the `GLib.critical` or `GLib.warning` line above it.

**Depends on:** §15.

##### Part 1 — `wait_response` threw

#### Remove

```vala
				GLib.critical(
					"connect hello %s id=%d: %s",
					hello_request.method,
					hello_request.id,
					this.connect_error
				);
				this.disconnect();
				return false;
```

#### Replace with

```vala
				GLib.critical(
					"connect hello %s id=%d: %s",
					hello_request.method,
					hello_request.id,
					this.connect_error
				);
				if (this.redialing) {
					return false;
				}
				this.disconnect();
				return false;
```

##### Part 2 — hello error reply

#### Remove

```vala
				GLib.critical(
					"hello failed id=%d: %s",
					hello_request.id,
					this.connect_error
				);
				this.disconnect();
				return false;
```

#### Replace with

```vala
				GLib.critical(
					"hello failed id=%d: %s",
					hello_request.id,
					this.connect_error
				);
				if (this.redialing) {
					return false;
				}
				this.disconnect();
				return false;
```

##### Part 3 — server version is older

#### Remove

```vala
				GLib.critical("hello version id=%d: %s", hello_request.id, this.connect_error);
				this.disconnect();
				return false;
```

#### Replace with

```vala
				GLib.critical("hello version id=%d: %s", hello_request.id, this.connect_error);
				if (this.redialing) {
					return false;
				}
				this.disconnect();
				return false;
```

### Not proposed

- A checksum of the name tables.
- Binding the session UUID to the certificate. The certificate check already runs on the request.
- Keeping only `name_to_token`. The token is the index into the peer's array.
- Leaving `in_stream` / `out_stream` pointed at a dead socket.
- Turning `allow_resume` or `allow_reconnect` on inside the library.
- Redialling when `allow_reconnect` is off.
- Changing HTTP. Its property stays `session_id`.
- A keepalive, or wire tokens derived from the property set.
- A raw length-and-bytes preface before the first bin object.
- Changing `RPC-Daemon.hello`. Unflagged clients keep sending that, signature `iss`.
- A consumer-side reconnect loop.
- Resuming server leases or client proxies across the redial.
- Redialling after an explicit `disconnect()`.

## LLM

- ℹ️ Reported from the Argus side while investigating an Android controller that drops its management connection. The Argus report is `docs/bugs/2026-12-13-ISSUE-android-controller-drops-connection-on-task.md` in the argusrm tree; the drop itself is a battery-freeze issue there, not a library fault.
- ℹ️ The library question was raised by the user as a separate concern: reconnecting is correct in this design, but it is expensive, and the expense is the library's to solve.
- ℹ️ Measured on the canonical tree at `/home/alan/gitlive/OLLMchat/libocrpc`. `git log -1` is `481b4a09`.
- ℹ️ The vendored copy Argus builds against is byte-identical for `Bin/Stream.vala` apart from a comment that says `Client` where the canonical tree says `Client.Session`, so an upstream fix reaches Argus through the normal pin with no separate port.
- ℹ️ Byte estimate: a first sight costs 2 (`TOKEN_REG_KEY`) + 2 (wire id) + 1 (length) + `len` + 2 (the reference), which is 5 more than a cached 2 byte reference. 128 names × 16.58 bytes ≈ 2122 bytes. Method names and type aliases add to that and were not counted.
- 🚫 Keepalive as the fix. User: highly unlikely to be viable; if ever, an option on the connection, not the default, possibly Android only. The reconnect itself is expected (Argus drop is a battery freeze, not an idle-timeout the library should paper over).
- 🚫 Deriving wire tokens from the schema. User rejected it.
- 🚫 Checksum of the name tables. User: the certificate already validates the user (`SslConnection.allow_request` looks up `cert_fingerprint` with `status = 1`). Resume is the session UUID only.
- ✔️ Phase 1 applied. `allow_resume` default false on `OLLMrpc.Client.Session` after `live_handles`, and on `OLLMrpc.Transport.Connection` after `live_handles`. Caller sets it. Library does not infer Android.
- ✔️ Phase 2 applied. `RPC-Daemon.resume` (`isss`) is sent instead of `RPC-Daemon.hello` when `allow_resume` is set. Hello stays `iss`.
- 🚫 Raw UUID bytes before the first bin object. User: send a different hello as an alternative to hello.
- ✔️ Phase 3 applied. `socket_lost` is `async`. Callers use `socket_lost.begin()`. The reconnect path does `Idle.add` then `yield` before closing the socket, then `yield connect`. Redial runs only when `allow_reconnect` is set on `OLLMrpc.Client.Session` (after `allow_resume`, default false). `allow_resume` does not redial. Explicit `disconnect()` does not redial.
- 🚫 Sequence counter on the socket resume. HTTP has one because each POST is separate. User asked only for the session UUID on this path. The field is `session_uuid`. HTTP's existing property stays `session_id`.
- ℹ️ HTTP already persists JIT tables. `HttpClient.bin` lives across POSTs. Server `Transport.Session.bin` is keyed by `X-rpc-session` (UUID from `GLib.Uuid.string_random()`). `X-rpc-sequence` must match or be `-1` (replace `session.bin`, counter restarts). Idle expiry 1800s, else 409. Plan `docs/plans/done/RPC-8.2.3.2-DONE-http-bin-session.md` explicitly banned rolling MD5 / `X-rpc-checksum`.
- ℹ️ The SHA-256 on `HttpServer.on_rpc` is the peer certificate DER, stored on `HttpReply.cert_fingerprint`. It does not select or authorize the session.
- ℹ️ `Transport.Session` class docblock is corrupted: "idle expiry" is split and a block of unrelated gnome-shell notes is pasted into the comment (around the `i**Stock prove` text). Not part of this bug.
- ✔️ Phases 1–3 applied.
- ✅ User confirmed done 2026-12-18; archived under **`docs/bugs/done/`**.
- ℹ️ Paths for the next pass, plain: `libocrpc/Transport/HttpClient.vala`, `libocrpc/Transport/Session.vala`, `libocrpc/Transport/HttpServer.vala`, `libocrpc/Client/Session.vala`, `libocrpc/Client/TlsSession.vala`, `libocrpc/Transport/Connection.vala`.
