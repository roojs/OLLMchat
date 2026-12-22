# Review diff paint: critical aborts editor (gtktest1 write tool)

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Session `2026-12-21-10-21-39`: model used read + SEARCH/REPLACE `<<write>>` correctly; app died during review **before** the diff could finish drawing (empty right pane is expected if it aborted mid-paint).
- 🔷 App aborted: `gtk_text_buffer_emit_insert: assertion 'g_utf8_validate (text, len, NULL)' failed` in `ChangeView.apply` during `show_pending_diff`.
- 🔷 Invalid UTF-8 as root cause sounds suspicious when the test file is plain ASCII; want review before `make_valid()` band-aids.

### Success scenario

- After the same gtktest1 flow, review opens without aborting so the pending diff can paint.
- Root cause is identified: which string is invalid UTF-8 and where it was built.
- The crash is not masked at GTK `set_text`.

### Current behavior

- What you said
  - Model used read + SEARCH/REPLACE `<<write>>` correctly.
  - App died during review before the diff could finish drawing.
- Tooling
  - Read full file.
  - `<<write>>` with one SEARCH/REPLACE hunk appending lines twenty–twenty-nine.
- Observable outcome
  - File ends at 29 lines.
  - On-disk bytes are valid UTF-8.
  - Dec 21 and Dec 22 client-only rebuilds aborted in `ChangeView.apply`.
  - Dec 22 10:36 matched rebuild applied the write, opened the review bar, and did not abort.

### Codebase observed behavior

- Paint path
  - [`SourceView.show_pending_diff`](../../../liboccoder/SourceView.vala) loads `FileHistory.parts`.
  - Then [`ChangeView.proposal`](../../../liboccoder/ChangeView.vala) and [`ChangeView.apply`](../../../liboccoder/ChangeView.vala) `set_text(joinv(blobs))`.
- Daemon diff
  - [`FileHistory.rebuild_parts`](../../../ollmfilesd/FileHistory.vala) sets `hunk_remove = joinv(patch.old_lines())`.
  - Merge may keep DB `old` rows. Hunk text is not in the DB.
- Phase 1
  - Daemon/client [`File.read`](../../../ollmfilesd/File.vala) uses if/else on RPC body strings.
  - See [`known-vala-issues`](../../../docs/coding-standards.md): do not call allocating functions in `?:` arms.

### Debugging

#### Current debug output

- **GDB** — 2026-12-22, frame `ChangeView.apply`, `blobs_length1=3`, `g_utf8_validate(blobs[1])=0`.

- **Client** — `~/.cache/ollmchat/ollmchat.debug.log`, 2026-12-22 ~10:34, app `--debug`, old filesd (no matching daemon rebuild).

```
SocketSessionBase.vala:334: id=8 method=FileHistory.parts
Session.vala:443: replied id=8
hunk_remove trace where=client-rpc path=…/testing_file.txt part_count=1 pi0=0 rem0_valid=1 rem0_len=1109 pi1=-1 …
gtk_text_buffer_emit_insert: assertion 'g_utf8_validate (text, len, NULL)' failed
```

#### Debug code added (remove when complete)

None. Phase 2 trace removed 2026-12-22.

### Proposed fix

### ✔️ Phase 1 — Ternary lifetime on `File.read` RPC strings

Applied. See git history.

### Verify

- Rebuild **ollmchat** and **ollmfilesd**.
- Restart filesd.
- gtktest1 write + open review: no SIGABRT.
- Dec 22 10:36 matched run: write applied, review opened, no abort.

### LLM

- ℹ️ Session `~/.local/share/ollmchat/history/2026/12/21/10-21-39.json`, gtktest1, `testing_file.txt`, qwen4.
- ℹ️ GDB detail: `blobs[1]` garbage embeds backup path `…/edited/2026-12-21-43326-testing_file.txt`.
  - blobs[0] and blobs[2] ASCII OK.
- ✔️ Phase 2 `hunk_remove trace` instrumentation added then removed.
  - Investigation was blocked by client-only rebuild.
  - Client RPC showed `rem0_valid=1` while crash persisted.
- ✔️ User closed this report after the matched rebuild run no longer aborted.
- ℹ️ Missing source-view green highlight is a separate parked report: [review source view missing green](../../2026-12-22-ISSUE-review-source-view-missing-green.md).
