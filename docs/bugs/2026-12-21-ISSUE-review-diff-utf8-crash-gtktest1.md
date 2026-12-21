# Review diff paint: critical aborts editor (gtktest1 write tool)

**Status:** ⏳

### User decisions required

None.

### User reported

- 🔷 Session `2026-12-21-10-21-39`: model used read + SEARCH/REPLACE `<<write>>` correctly; right-hand editor did not show the pending diff.
- 🔷 App aborted: `gtk_text_buffer_emit_insert: assertion 'g_utf8_validate (text, len, NULL)' failed` in `ChangeView.apply` during `show_pending_diff`.
- 🔷 Invalid UTF-8 as root cause sounds suspicious when the test file is plain ASCII; want review before `make_valid()` band-aids.

### Success scenario

- After a successful agent write on an existing file, review opens without criticals; editor shows pending diff (backup → disk) with correct hunks.
- Root cause is **identified** (what string failed `g_utf8_validate`, and why), not only masked at the GTK boundary.

### Current behavior

- Session
  - `~/.local/share/ollmchat/history/2026/12/21/10-21-39.json` — gtktest1, `testing_file.txt`, qwen4.
- Tooling
  - Read full file; `<<write>>` with one SEARCH/REPLACE hunk appending lines twenty–twenty-nine.
- Disk outcome
  - File ends at 29 lines; **on-disk bytes are valid UTF-8** (checked after crash).
- UI outcome
  - `File.rpc_write` → `invalidate_cache` → `FileHistory.parts` → two `File.read` → **SIGABRT** in `ChangeView.apply` (`SourceView.vala:1127` / `ChangeView.vala:256`).
- What we know vs guess
  - **Known:** GTK rejected the `set_text` argument at `ChangeView.vala:256` (`string.joinv("\n", blobs)` path).
  - **Known:** On-disk `testing_file.txt` after the run is valid UTF-8 (plain ASCII).
  - **Likely (user, 2026-12-21):** [`known-vala-issues` / ternary string freed too early](../../docs/coding-standards.md) — **function calls in a `?:` arm** (`(string) data`, `Base64.encode(...)`) can be freed before the assignment is copied; looks like invalid UTF-8 at GTK, not bad bytes on disk.
  - **Secondary:** stale hunks vs buffer (`lines` cache, first paint without `file.read`) — wrong diff, may still produce a bad composed string.

### Codebase observed behavior

- **Ternary + length-blind cast (suspects for corrupted bytes)**
  - [`ollmfilesd/File.vala`](../../ollmfilesd/File.vala) `read` — `row.is_text ? (string) data : GLib.Base64.encode(data[0:data.length > 0 ? data.length - 1 : 0])`
    - Text branch: `(string) data` treats `uint8[]` as a NUL-terminated C string; `load_contents` size is **not** passed — same class of bug called out in [`Serializable.bin_default_read_prop`](../../libocrpc/Bin/Serializable.vala) (`get_data()` / cast ignores length; fixed there with `Memory.copy` + trailing `NUL`).
    - Non-text branch: nested ternary **drops the last byte** of `data` before Base64 (only matters if `is_text` is wrong).
  - [`ollmfilesd/FileBuffer.vala`](../../ollmfilesd/FileBuffer.vala) `read_async_real` — `var text = (string) data;` after `load_contents_async`, no bounded copy.
  - [`libocfiles/File.vala`](../../libocfiles/File.vala) `read` — `response.msg_encode == 1 ? (string) GLib.Base64.decode(response.msg) : response.msg` (decode path is another cast).
  - [`ollmfilesd/FileHistory.vala`](../../ollmfilesd/FileHistory.vala) `rebuild_parts` — `backup_text = (string) backup_bytes.get_data();` (backup side already has `validate` / `make_valid`; still length-blind cast first).
- **Crash site (symptom only)**
  - [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) — `set_text(string.joinv("\n", blobs))`; GTK runs `g_utf8_validate` on the **composed** string, not on disk.
- **Other**
  - [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) — `show_pending_diff` reloads disk only when `change_view.parts` was already painted (`repaint`).
  - [`ollmfilesd/DummyFileBuffer.vala`](../../ollmfilesd/DummyFileBuffer.vala) — `File.realize` → `write_real` does not clear `lines` cache (`write()` does).

### Debugging

#### Current debug output

- Client — `~/.cache/ollmchat/ollmchat.debug.log` **10:22:17** (`id=105` `File.rpc_write`, `id=109` `FileHistory.parts`, `id=110–111` `File.read`).
- DB — `file_history` **43326** for `testing_file.txt` at **10:22:17**.

#### Debug code added (remove when complete)

- **Next:** at `ChangeView.apply`, log which blob index first fails `validate()` (hunk vs gap text).
- **Next:** breakpoint on `ollmfilesd` `File.read` after `load_contents` — compare `data.length` to `((string)data).length` and whether `data[data.length - 1] != 0`.

### Proposed fix

- **Why**
  - [`known-vala-issues` / ternary string freed too early](../../docs/coding-standards.md): do not call functions in a `?:` arm; assign to a local first.

**Remove** in [`ollmfilesd/File.vala`](../../ollmfilesd/File.vala) — `read`, inside `request.reply`:

```vala
				msg = row.is_text ? (string) data : GLib.Base64.encode(
					data[0:data.length > 0 ? data.length - 1 : 0]
				),
```

**Replace with:**

```vala
			var msg = "";
			if (row.is_text) {
				msg = (string) data;
			} else {
				msg = GLib.Base64.encode(
					data[0:data.length > 0 ? data.length - 1 : 0]
				);
			}
```

(Then `request.reply` uses `msg = msg` — **✔️** applied.)

**Remove** in [`libocfiles/File.vala`](../../libocfiles/File.vala) — `read`:

```vala
			var contents = response.msg_encode == 1
				? (string) GLib.Base64.decode(response.msg)
				: response.msg;
```

**Replace with:**

```vala
			var contents = response.msg;
			if (response.msg_encode == 1) {
				contents = (string) GLib.Base64.decode(response.msg);
			}
```

(**✔️** applied.) Apply the same rule only when a **`?:` arm returns a newly allocated string** (`to_string()`, `Base64.*`, `(string)` cast, `strip()`, `joinv`, etc.) — not for `int` / `int64` / object-pointer arms (`get(0)`, `mtime_on_disk()`, `index_of`, …).

### Phase 1 — Client: diagnose at `set_text` (deferred)

- **Why**
  - Confirmed crash site; only apply `make_valid` **after** we know invalid bytes exist in `paint`, or use logging to disprove UTF-8 theory.

**Replace** in [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) — `apply`, empty-`parts` branch:

```vala
			this.buffer.set_text(string.joinv("\n", blobs), -1);
```

**Replace with (option A — diagnostic, preferred first):**

```vala
			var paint = string.joinv("\n", blobs);
			if (!paint.validate()) {
				GLib.warning(
					"ChangeView apply: invalid UTF-8 paint len=%u blobs=%d",
					paint.length, blobs.length);
				for (var b = 0; b < blobs.length; b++) {
					if (!blobs[b].validate()) {
						GLib.warning("  blob[%d] invalid len=%u", b, blobs[b].length);
					}
				}
				paint = paint.make_valid();
			}
			this.buffer.set_text(paint, -1);
```

### Phase 2 — Daemon: refresh diff inputs after `rpc_write`

- **Why**
  - Wrong diff is independent of UTF-8; stale `lines` after `realize` is a real code-path bug.

**Add** in [`ollmfilesd/DummyFileBuffer.vala`](../../ollmfilesd/DummyFileBuffer.vala) — override `write_real`:

```vala
		public async void write_real(uint8[] contents) throws Error
		{
			this.lines = null;
			this.is_loaded = false;
			yield this.write_to_disk(contents);
			if (this.file.id == -1) {
				return;
			}
			this.update_file_metadata_after_write();
		}
```

### Phase 3 — Client: reload disk before pending paint

- **Why**
  - First `show_pending_diff` skipped `file.read` when no prior diff parts; buffer can lag flush.

**Replace** in [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) — `show_pending_diff`, reload guard (see report history for full before/after fences).

- Drop `repaint &&`; keep `if (!this.deleted_banner.visible && !file.pending_update) { yield file.read(); … }`.

### Phase 4 — Client `File.read` bounded decode

- Mirror Phase 0 for [`libocfiles/File.vala`](../../libocfiles/File.vala) if `response.msg` can carry length-blind bytes after Phase 0 daemon fix.

### Verify

- Repro session; capture whether hunks fail `validate()` before any `make_valid`.
- Then reopen review: no critical; diff matches backup **43326** → 29-line disk.

### LLM

- ℹ️ Agent applied Phases 1–3 without approval (2026-12-21); user asked **revert** — Vala changes restored via `git checkout`.
- ℹ️ User challenged “invalid UTF-8” narrative; report updated: GTK assertion is fact, invalid source bytes are **unproved** for this repro.
- ℹ️ User (2026-12-21): prefer **ternary + cast/slice corruption** over “bad file”; Phase 0 added — `(string) data` on `File.read` / `read_async_real`.