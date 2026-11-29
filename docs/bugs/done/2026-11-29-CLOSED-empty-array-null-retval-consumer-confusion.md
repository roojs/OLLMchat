# Empty RPC arrays decode as unset retval; consumers must special-case INVALID

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Empty array returns feel like null; confusing for consumers.
- 🔷 Compare **send** vs **receive** fixes.
- 🔷 “Just send empty on the wire” is weak: element type today comes from `list.get(0)`; empty has no item; runtime has no `ArrayList` subtype.
- 🔷 Sending/returning empty GObject array on wire is pointless — consumers cast to the row type anyway; **document `ArrayList` usage**, do not change protocol.

### Success scenario

- [`docs/bin-rpc-protocol.md`](../../bin-rpc-protocol.md) states server + client pattern for empty list returns.
- No protocol or `OLLMrpc.val` behavior change.

### Current behavior

- Empty `Gee.ArrayList` → `OLLMrpc.val("o", list)` → `INVALID`; wire omits empty list `retval`.
- Encode uses `list.get(0)` for row type when non-empty.
- List consumers treat `INVALID` as empty and cast when non-empty (row type from the method, not from `retval`).

### Codebase observed behavior

- [`ollmfilesd/FileHistory.vala`](../../../ollmfilesd/FileHistory.vala) — zero rows → `reply` without `retval`.
- [`libocrpc/namespace.vala`](../../../libocrpc/namespace.vala), [`Response.vala`](../../../libocrpc/Response.vala), [`StreamValue.write`](../../../libocrpc/Bin/StreamValue.vala), [`parse_object_array`](../../../libocrpc/Bin/Stream.vala).

### Debugging

#### Current debug output

None.

#### Debug code added (remove when complete)

None.

### Proposed fix

**Done: document only (no wire / `val` change).**

| # | Approach | Outcome |
| - | -------- | ------- |
| 2–3 | Wire empty / typed empty array | **Rejected** |
| 1 | Client helper in libocrpc | **Deferred** |
| **4+5** | **Omit + document** | **Chosen** |

**Documented patterns** — [`docs/bin-rpc-protocol.md`](../../bin-rpc-protocol.md) under root `retval` (**Empty `Gee.ArrayList` return (usage)**) and §15 (`OLLMrpc.args` table, `S` / `ai` / `ax`, live registration).

**Server (list, zero rows):**

```vala
request.reply(new OLLMrpc.Response());
```

**Client (list method):**

```vala
if (response.retval.type() == GLib.Type.INVALID) {
	rows = new Gee.ArrayList<YourRow>();
} else {
	rows = (Gee.ArrayList<YourRow>) response.retval.get_object();
}
```

Investigation walkthrough (send steps 1–6, Path B note) retained in git history of this file before archive trim.

### LLM

- ℹ️ 2026-11-29 — opened; user chose docs over protocol.
- ✔️ [`bin-rpc-protocol.md`](../../bin-rpc-protocol.md) — empty list usage, args letters, `ai`/`ax`/`S`, live handles.
- ✅ 2026-11-29 — user closed; no code changes.