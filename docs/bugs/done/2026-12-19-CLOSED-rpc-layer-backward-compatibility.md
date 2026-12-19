# (Unconfirmed) Suspected RPC BC regression — default `retries` is still 0

**Status:** ✅

## User decisions required

None.

## User reported

- 🔷 The change to the RPC layer has caused backward compatibility problems.
- 🔷 Need a bug report and analysis of whether to revert or fix another way.
- 🔷 Need a general overview of what was actually done.
- 🔷 Concern that retry may have been injected into the wrong layer.
- 🔷 This is **not** a `0.0.0` / pre-version Android daemon problem — rule that out.
- 🔷 **`Session` `static construct` / `rpc_register`** is not relevant to this BC issue — rule that out.
- 🔷 **Hello version** was working and tested — not the cause; the regression **only appeared yesterday** (2026-12-18).
- 🔷 Suspect the **looping** added in that window — spec **4.3** [`Session.call()`](../../../libocrpc/Client/Session.vala) retry + `lost` wait, not hello handshake.
- 🔷 Must **not** use `message.contains("disconnected")` to decide retry — use a typed error / code (e.g. existing [`RpcErrorCode.NOT_CONNECTED`](../../../libocrpc/RpcErrorCode.vala)) end-to-end.
- 🔷 Title reflects **unconfirmed** cause: **`retries` default did not change** (`0`); only explicit `retries = 1` enables the loop.
- 🔷 Close this report. The suspected backward-compatibility break has not reproduced here.

## Success scenario

- Files-daemon RPC behaves like pre-2026-12-18 for matched client/daemon builds unless the user explicitly opts into retry.
- A real socket drop still surfaces a clear error (and spec **4.3** UX if we keep retry) without spurious **Retrying…** toasts, minute-long waits, or duplicate RPC from unrelated errors.
- Retry policy lives at one intentional layer; fix does not re-open hello version or `rpc_register` paths.

## Current behavior

- What you said
  - BC broke **yesterday** after RPC session work; hello version is fine; likely the new **call retry / lost loop**.
- Timeline
  - **`6c6ca6aa`** (2026-12-18): **phase 2 of disconnect done** — adds `LostReply`, `retries`, `retrying` / `lost`, overrides [`Session.call()`](../../../libocrpc/Client/Session.vala) with `while (true)`; sets **`retries = 1`** on files-daemon RPC in [`ollmapp/Window.vala`](../../../ollmapp/Window.vala), Android window, [`libocfiles/ProjectManager.vala`](../../../libocfiles/ProjectManager.vala).
  - **`80076900`** same day: formatting + TlsSession timeout tweak; **not** the primary suspect per user (registration ruled out).
- Observable outcome
  - **Unconfirmed** — no repro yet. Default session **`retries`** is still **0** (no `call()` loop unless a caller sets `retries >= 1`).
  - User closed the report on 2026-12-19 after failing to reproduce the suspected break.

## Codebase observed behavior

### Primary suspect — `Session.call()` loop (`6c6ca6aa`)

- **`retries` default:** [`public uint retries { get; construct set; }`](../../../libocrpc/Client/Session.vala) has **no** `default =` — Vala zero-initializes **`uint` to `0`**. When **`retries < 1`**, `call()` is only `yield issue_call(request)` (no loop). Only files-daemon construction sets **`retries = 1`** ([`Window`](../../../ollmapp/Window.vala), Android window, [`ProjectManager.replace_rpc`](../../../libocfiles/ProjectManager.vala)).
- When **`retries >= 1`**, every `call()` runs an outer **`while (true)`**:
  - **`issue_call()`** on success → return.
  - On catch: retry if **`RpcErrorCode.NOT_CONNECTED`** **or** **`e.message.contains("disconnected")`** — the substring was a workaround because [`abort_pending_on_disconnect`](../../../libocrpc/Client/Session.vala) completes pending calls with wire **`INTERNAL_ERROR`** and text **`Client: disconnected`**, which [`issue_call`](../../../libocrpc/Client/Session.vala) rethrows as **`INTERNAL_ERROR`**, not **`NOT_CONNECTED`**.
  - While **`attempt <= retries`**: emit **`retrying()`** (app → **Retrying…** toast) and **re-issue the same** `Request` (new id via `issue_call`).
  - Else: emit **`lost()`** once per wait cycle (app → connection-lost dialog), then poll **`lost_reply`** once per second for up to **60 seconds**.
  - If user picks **Retry** in dialog → **`lost_reply = RETRY`** → **`attempt = 0`** → outer loop **continues** (another automatic resend round + possible dialog again).
- When **`retries == 0`** (default, HF **`HttpBin`**, tests): `call()` is still **`yield issue_call()`** — unchanged path.

```146:207:libocrpc/Client/Session.vala
		public virtual async Response call(Request request) throws GLib.Error
		{
			if (this.retries < 1) {
				return yield this.issue_call(request);
			}
			// ...
			while (true) {
				try {
					var response = yield this.issue_call(request);
					// ...
				} catch (GLib.Error e) {
					if (e.code != (int) OLLMrpc.RpcErrorCode.NOT_CONNECTED &&
						!e.message.contains("disconnected")) {
						throw e;
					}
					// retrying() / lost() / 60s poll / lost_reply RETRY → continue
				}
			}
		}
```

### Why this can look like a BC / “loop” regression

- **Before `6c6ca6aa`:** files-daemon failures returned immediately; no automatic resend, no **`lost`** dialog from the session layer.
- **Substring matcher (design bug):** `contains("disconnected")` was only there to catch **`Client: disconnected`** from disconnect abort; it also matches unrelated daemon/decode messages. **Fix:** emit and propagate **`RpcErrorCode.NOT_CONNECTED`** (or a dedicated transport-lost wire code) from disconnect abort / `issue_call` throw path; **`call()`** retries on **code only**. 🚫 No English word checks.
- **`issue_call()`** reuses the **same** `Request` object but assigns a **new** `id` each attempt → duplicate side effects on the daemon if the first call actually ran ([`2026-12-15-FIXED-finishing-leaving-review.md`](2026-12-15-FIXED-finishing-leaving-review.md)).
- **Not enabled:** `allow_reconnect` / `allow_resume` (Dec 13) remain **false** in-tree — socket redial is **not** what shipped yesterday; the visible change is **`retries` + `call()` loop** + window wiring.

### Ruled out for this report

- Hello **`iss`** / `Daemon.compare` — user: was working, tested; not yesterday’s regression.
- **`0.0.0` version** path — ruled out.
- **`Session` static-construct `rpc_register`** — ruled out.

### Layer map (for retry placement)

| Mechanism | Landed | Enabled in-tree | Role |
| --------- | ------ | --------------- | ---- |
| **`retries` + `call()` `while`** | `6c6ca6aa` | **Yes** (filesd `retries = 1`) | Automatic resend + **`lost`** wait |
| `allow_reconnect` + `socket_lost` | Dec 13 | **No** | Socket redial (3×) |
| `allow_resume` | Dec 13 | **No** | `RPC-Daemon.resume` |
| Window `on_lost_connection` | `6c6ca6aa` | **Yes** | Sets `lost_reply` after session **`lost`** |

## Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

## Proposed fix

### Phase 1 — Reproduce the looping regression

- **Why:** Confirm the failure is **`retries`** path, not hello.
- **Steps**
  - Run with **`--debug`**; grep client log for **`retrying` toast**, **`call timed out`**, **`disconnect abort`**, **`lost`** / dialog, repeated **`issue_call`** for the **same method**.
  - Note whether the caught error is **`NOT_CONNECTED`** vs other code with **`disconnected`** in the message.
  - Compare against checkout **before `6c6ca6aa`** (same scenario): failure should be immediate with no retry loop.

### Phase 2 — Fix or revert the loop (after Phase 1)

- **Revert (fastest BC restore):** Restore `call()` to `yield issue_call(request)` only; remove or zero **`retries = 1`** on files-daemon sessions; keep **`lost`** UI unused until a narrower design returns (regresses spec **4.3** centralization).
- **Typed matcher (preferred):** In **`abort_pending_on_disconnect`**, set `Response.error` to [`Error.NOT_CONNECTED`](../../../libocrpc/Error.vala) (empty message per existing convention), so **`issue_call`** throws **`RpcErrorCode.NOT_CONNECTED`**. In **`call()`**, retry only when **`e.matches(RpcErrorCode.NOT_CONNECTED)`** / `e.code == (int) RpcErrorCode.NOT_CONNECTED`. Add a new **`RpcErrorCode`** only if disconnect abort must stay distinguishable from “never connected” for logging.
- **Move layer:** `retries = 0` on session; one-shot retry only in review decision call sites in **`liboccoder`** / **`libocfiles`** (more code, smaller blast radius).
- **🚫** Do not change hello version or `rpc_register` for this report.

## LLM

- ℹ️ Parent design: [`docs/bugs/done/2026-12-15-FIXED-finishing-leaving-review.md`](2026-12-15-FIXED-finishing-leaving-review.md) Phase 2 — user explicitly asked retry in **`Session.call()`**, not app subclasses.
- ℹ️ Reconnect / resume: [`docs/bugs/done/2026-12-13-FIXED-reconnect-discards-wire-name-tables.md`](2026-12-13-FIXED-reconnect-discards-wire-name-tables.md) — landed earlier; **not** enabled when user saw yesterday’s regression.
- 💩 User hypothesis aligns with **`6c6ca6aa`** only commit that turned on looping for normal filesd traffic.
- 🚫 Hello version, `0.0.0`, `rpc_register` — out of scope unless user reopens.
- ✅ 2026-12-19: user closed the report. Suspected BC regression did not reproduce on this machine. No product change.
