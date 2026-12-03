# TlsClient.call starts a second parse after WOULD_BLOCK mid-message

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Once we know the poll is starting another parse, block that secondary path if the reply is already being read.
- 🔷 If this is the ocrpc client, propose the fix there as a bug report.
- 🔷 The earlier proposal looked like it would significantly change library behavior; prefer a smaller, nuanced fix.
- 🔷 Avoid adding a new class on [`TlsClient`](../../libocrpc/Transport/TlsClient.vala).
- 🔷 The write-up buried major changes in prose and omitted full change blocks.
- 🔷 Option B (`Bin.Stream` reply-wait) is rejected — too large a change.
- 🔷 Proposal hunks must follow **`docs/coding-standards.md`** (`brace-placement`, `line-length-breaking`).

### Success scenario

- A `TlsClient.call` whose `parse()` has already read bytes does not call `parse()` again after `WOULD_BLOCK`.
- The blocked read polls the same socket and continues inside the same `parse()` stack frame.
- Android enroll of one `Response` no longer throws `expected object type byte, got 0x72` from a second `parse()` on that stream.
- `TlsClient.watch` still treats `WOULD_BLOCK` on a non-blocking socket as “no data yet” and returns on the next 50 ms timeout tick, with no long poll loops while idle.

### Current behavior

- What you said
  - The poll must not start another parse when this reply is already being read.
  - Fix proposals should show verbatim hunks, not summaries.
- Observable outcome
  - Phone enroll throws `expected object type byte, got 0x72`.
  - That byte is `r` in `retval`, inside the one reply.
  - The first `parse()` on that stream had already accepted root type `50`.

### Codebase observed behavior

- [`libocrpc/Transport/TlsClient.vala`](../../libocrpc/Transport/TlsClient.vala) `call` catches `WOULD_BLOCK`, polls the raw fd for 200 ms, then loops.
- The loop calls `parse()` again.
- [`libocrpc/Bin/Stream.vala`](../../libocrpc/Bin/Stream.vala) `parse()` has already consumed the header when a later read throws.
- The next `parse()` treats the next body byte as a new root type.

```vala
				} catch (GLib.IOError e) {
					if (e.code != GLib.IOError.WOULD_BLOCK ||
						GLib.get_monotonic_time() >= reply_wait) {
						this.mutex.unlock();
						if (!this.watching) {
							throw e;
						}
						GLib.Idle.add(() => {
							this.watch();
							return false;
						});
						throw e;
					}
					var reply_poll = GLib.PollFD();
					reply_poll.fd = this.fd;
					reply_poll.events = GLib.IOCondition.IN;
					GLib.poll(new GLib.PollFD[] { reply_poll }, 200);
				} catch (GLib.Error e) {
```

- [`libocrpc/Transport/TlsClient.vala`](../../libocrpc/Transport/TlsClient.vala) `watch` uses a non-blocking socket and keeps the source when `IOError` is `WOULD_BLOCK` or `TIMED_OUT`; it does not start a second `parse()` on a partial message.

### Debugging

#### Current debug output

- Phone `controller.log` 05:44:46, stream `0xb400007236af5650`, debug ocrpc build
  - Takeaway: every entry is `TlsClient.call` on one stream. The second `parse()` starts after root type `50` and reads `0x72`.

```text
05:44:46.917745: TlsClient.vala:220: ocrpc caller TlsClient.call
05:44:47.117976: TlsClient.vala:220: ocrpc caller TlsClient.call
05:44:47.146471: TlsClient.vala:220: ocrpc caller TlsClient.call
05:44:47.146624: Stream.vala:236: ocrpc parse first 0xFF stream 0xb400007236af5650
05:44:47.146674: Stream.vala:622: ocrpc read_reg_gtype enter
05:44:47.146789: Stream.vala:624: ocrpc read_reg_gtype byte 0xFE
05:44:47.146903: Stream.vala:240: ocrpc parse after reg 0x50
05:44:47.255518: TlsClient.vala:220: ocrpc caller TlsClient.call
05:44:47.255762: Stream.vala:236: ocrpc parse first 0x72 stream 0xb400007236af5650
05:44:47.256567: Register.vala:568: expected object type byte, got 0x72
```

#### Debug code added (remove when complete)

- None in this tree.
- The phone lines came from a throwaway ocrpc build. Caller warnings sit in front of each `parse()`.

### Proposed fix

#### Change surface

- **File:** [`libocrpc/Transport/TlsClient.vala`](../../libocrpc/Transport/TlsClient.vala) only.
- **New file:** [`ReplyInputStream.vala`](../../libocrpc/Transport/ReplyInputStream.vala) (`internal` `FilterInputStream`).
- **`Bin.Stream`:** unchanged.
- Mid-message `WOULD_BLOCK` must retry at **`InputStream.read`**, not restart `parse()`.

#### Ruled out

- **`Bin.Stream` reply-wait (former Option B)** — user rejected; too many decode sites and public API.
- Outer `call` loop only — still calls `parse()` twice after partial read.

### ✅ Phase 1 — `libocrpc/Transport/ReplyInputStream.vala` — new file

**Why:** Poll and retry on the TLS byte stream without editing [`Bin.Stream`](../../libocrpc/Bin/Stream.vala).

**Where:** new file in [`Transport/`](../../libocrpc/Transport/); listed in [`libocrpc/meson.build`](../../libocrpc/meson.build) before `TlsClient.vala`.

**Depends on:** none.

#### Add

New file [`ReplyInputStream.vala`](../../libocrpc/Transport/ReplyInputStream.vala) — `internal class ReplyInputStream` (see tree).

### ✅ Phase 2 — `libocrpc/Transport/TlsClient.vala` — field and `open`

**Why:** `DataInputStream` must read through the wrapper; `wait_until == 0` keeps `watch` pass-through.

**Where:** field next to `private int fd`; `open` after `tls.handshake()`.

**Depends on:** Phase 1.

#### Add

Field after `private int fd = -1;`:

```vala
		private ReplyInputStream? reply_in = null;
```

#### Remove

```vala
			this.bin.in_stream = new GLib.DataInputStream(tls.get_input_stream());
			this.bin.in_stream.set_byte_order(GLib.DataStreamByteOrder.BIG_ENDIAN);
```

#### Replace with

```vala
			this.reply_in = new ReplyInputStream(
				tls.get_input_stream(),
				conn.socket.fd
			);
			this.bin.in_stream = new GLib.DataInputStream(this.reply_in);
			this.bin.in_stream.set_byte_order(GLib.DataStreamByteOrder.BIG_ENDIAN);
```

### ✅ Phase 3 — `libocrpc/Transport/TlsClient.vala` — `call`

**Why:** Arm deadline for in-flight reads; drop outer poll loop that re-enters `parse()`; disarm before `watch` can run.

**Where:** `call`, from `var reply_wait` through the end of the `while (true)` loop.

**Depends on:** Phase 2.

#### Remove

```vala
			var reply_wait = GLib.get_monotonic_time() + 10 * 1000000;
			while (true) {
				try {
					var parsed = this.bin.parse();
					var notif = parsed as Notification;
					if (notif != null) {
						this.notification(notif);
						continue;
					}
					if (!(parsed is Response)) {
						continue;
					}
					this.mutex.unlock();
					if (!this.watching) {
						return (Response) parsed;
					}
					GLib.Idle.add(() => {
						this.watch();
						return false;
					});
					return (Response) parsed;
				} catch (GLib.IOError e) {
					if (e.code != GLib.IOError.WOULD_BLOCK ||
						GLib.get_monotonic_time() >= reply_wait) {
						this.mutex.unlock();
						if (!this.watching) {
							throw e;
						}
						GLib.Idle.add(() => {
							this.watch();
							return false;
						});
						throw e;
					}
					var reply_poll = GLib.PollFD();
					reply_poll.fd = this.fd;
					reply_poll.events = GLib.IOCondition.IN;
					GLib.poll(new GLib.PollFD[] { reply_poll }, 200);
				} catch (GLib.Error e) {
					this.mutex.unlock();
					if (!this.watching) {
						throw e;
					}
					GLib.Idle.add(() => {
						this.watch();
						return false;
					});
					throw e;
				}
			}
```

#### Replace with

```vala
			this.reply_in.wait_until = GLib.get_monotonic_time() + 10 * 1000000;
			while (true) {
				try {
					var parsed = this.bin.parse();
					var notif = parsed as Notification;
					if (notif != null) {
						this.notification(notif);
						continue;
					}
					if (!(parsed is Response)) {
						continue;
					}
					this.reply_in.wait_until = 0;
					this.mutex.unlock();
					if (!this.watching) {
						return (Response) parsed;
					}
					GLib.Idle.add(() => {
						this.watch();
						return false;
					});
					return (Response) parsed;
				} catch (GLib.IOError e) {
					this.reply_in.wait_until = 0;
					this.mutex.unlock();
					if (!this.watching) {
						throw e;
					}
					GLib.Idle.add(() => {
						this.watch();
						return false;
					});
					throw e;
				} catch (GLib.Error e) {
					this.reply_in.wait_until = 0;
					this.mutex.unlock();
					if (!this.watching) {
						throw e;
					}
					GLib.Idle.add(() => {
						this.watch();
						return false;
					});
					throw e;
				}
			}
```

### LLM

- ℹ️ Argus enroll: `/home/alan/gitlive/argusrm/docs/bugs/2026-11-28-ISSUE-android-enroll-root-parse.md`.
- 🚫 **Bin.Stream reply-wait (Option B)** removed from report per user.
- ✔️ Applied 2026-11-30. `ReplyInputStream` in its own file; user renamed from `ReplyWaitInputStream`.
- ✅ **2026-12-03** — User closed. Mid-message `WOULD_BLOCK` retries inside [`ReplyInputStream`](../../libocrpc/Transport/ReplyInputStream.vala); [`TlsClient.call`](../../libocrpc/Transport/TlsClient.vala) does not start a second `parse()`.
- ℹ️ Throwaway debug `/tmp/ocrpc-pixie-debug` — not the fix.