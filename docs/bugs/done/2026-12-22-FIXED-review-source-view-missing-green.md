# Review source view stays unhighlighted after an append write

**Status:** ✅

### User decisions required

- None.

### User reported

- 🔷 Last session appended content to the file, but the green area did not get highlighted on the source view.
- 🔷 The review bar did get a green marker area, but the source view did not.
- 🔷 Opening the last edited file, which still had a pending approval, showed the review bar. The source view did not paint the pending change.
- 🔷 File open succeeded. The write changed the file. LLM activity added lines. The source view did not highlight them. The review bar showed the green area.
- 🔷 It worked that time.
- 🔷 Hold on, it disappeared shortly after.
- 🔷 The edit painted green on the source view after the LLM finished. After a click, the source-view green disappeared and the review bar stayed green.
- 🔷 The debug build is running. Behaviour has not changed.
- 🔷 The lower added section highlights first. Shortly after, with no click, the editor reloads. Then only line 1 is green. The review bar stays green, and mouseover still names the right lines.
- 🔷 The test has completed. There was a stray line break left in the file. The approval block was the first line. Same behaviour, no change from this report.
- 🔷 The LLM wrote a new file correctly. The UI did not flip to that file. An unaltered file was already open.
- 🔷 If an unaltered file is open, a new file starts writing, and the approval queue is empty, the UI should open that new file and show it being written.
- 🔷 After accepting that new file, an extra line break appeared at the bottom.
- 🔷 We now highlight the changed area, but we are also highlighting the first row still which has not changed.
- 🔷 We can close that issue now.

### Success scenario

- After the same gtktest1 append, the review bar shows the pending hunk.
- The source view paints the added lines green.
- Unchanged lines stay unhighlighted.
- The green source-view highlight stays after the automatic reload, and after a click or focus return, until the hunk is accepted or rejected.
- Rejecting that append restores the backup.

### Current behavior

- What you said
  - Add ten lines to the end of this file. Use the write tool.
  - We now highlight the changed area, but we are also highlighting the first row still which has not changed.
- Tool calls (22:13 session)
  - `read` — `/home/alan/gitlive/gtktest1/testingfile.txt`
  - `bash` — `true`
  - `<<write>>` SEARCH/REPLACE appending ten lines after line twenty
- Observable outcome
  - Disk is 1893 bytes and 30 lines.
  - Lines 21–30 are green.
  - Line 1 is also green. Lines 2–20 are not.
  - The review bar green band is on the appended hunk.
  - History `43375` is still pending.

### Codebase observed behavior

- [`libocfiles/File.vala`](../../../libocfiles/File.vala)
  - `read` calls `buffer.replace_text` and drops tags.
- [`liboccoder/GtkSourceFileBuffer.vala`](../../../liboccoder/GtkSourceFileBuffer.vala)
  - `replace_text` assigns `this.text` and leaves source marks in the buffer.

```110:116:liboccoder/GtkSourceFileBuffer.vala
		public void replace_text(string contents)
		{
			this.text = contents;
			this.is_loaded = true;
			this.detection_done = false;
			this.detect_indentation();
		}
```

- [`liboccoder/ChangeView.vala`](../../../liboccoder/ChangeView.vala)
  - Empty `parts` writes the proposal with `set_text`, then paints hunk tags and `diff-add` source marks.
  - That `set_text` does not remove source marks first.
- [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala)
  - `show_pending_diff` reloads with `File.read`, then `proposal` and `apply`.
  - Paint debug checks `diff-add` tags on line 1. It does not count source marks.
  - `handle_file_deleted` already removes source marks before `set_text`.
- [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala)
  - `flush` writes the buffer, loads `FileHistory.parts`, then sets `pending_update` false and clears `staged_parts`.
- [`ollmfilesd/File.vala`](../../../ollmfilesd/File.vala)
  - `realize` writes disk through `write_real`, then reloads the daemon buffer with `read_async`.

### Debugging

#### Current debug output

- **Client** — `~/.cache/ollmchat/ollmchat.debug.log`, 2026-12-24 22:40–22:53, after the Phase 4 install.

```
22:40:45.349: pending paint path=/home/alan/gitlive/gtktest1/testingfile.txt parts=1 pending_update=false view_parts=0 proposal=2 prop0_unchanged=true prop0_start=1 lines=30 add_len=641 new_start=21 new_end=30 line1_add=0 hunk_add=1 line1_mark=0
22:51:01.054: staged paint path=/home/alan/gitlive/gtktest1/testingfile.txt parts=1 proposal=2 lines=30 new_start=21 new_end=29 line1_add=0 hunk_add=1 line1_mark=0
22:53:16.552: pending paint path=/home/alan/gitlive/gtktest1/testingfile.txt parts=1 pending_update=false view_parts=0 proposal=2 prop0_unchanged=true prop0_start=1 lines=29 add_len=505 new_start=21 new_end=29 line1_add=0 hunk_add=1 line1_mark=0
```

- **Earlier failing paint** — same client log, 22:15, before Phase 4.

```
22:15:41.334: pending paint path=/home/alan/gitlive/gtktest1/testingfile.txt parts=1 pending_update=false view_parts=0 proposal=2 prop0_unchanged=true prop0_start=1 lines=30 add_len=641 new_start=21 new_end=30 line1_add=0 hunk_add=1
```

#### Debug code added (remove when complete)

- SourceView paint debug was removed after close.
- Daemon `rebuild`, `part write`, `disk write`, `realize reload`, and `cache reload` lines stay while [`docs/bugs/2026-12-24-ISSUE-reject-restore-and-unapprove.md`](../2026-12-24-ISSUE-reject-restore-and-unapprove.md) is still open.

### Proposed fix

### ✅ Phase 1 — paint after `File.read` inside `show_pending_diff`

- [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `show_pending_diff` reloads the file, then paints parts.

### ✅ Phase 2 — keep pending highlight across a focus reload

- [`ollmapp/Window.vala`](../../../ollmapp/Window.vala) focus and banner Refresh call `show_pending_diff` when the open file is pending review.

### ✅ Phase 3 — reload the daemon buffer after `rpc_write`

- Root cause
  - The 09:15 staged paint used hunk `21–29`.
  - `rpc_write` stored 1830 bytes on disk and left the daemon line cache at 1252 chars and 21 lines.
  - `rebuild_parts` diffed backup 1251 against that stale cache.
  - The later `FileHistory.parts` call reused that stamp and returned hunk `21–21` with `add_len=0`.
  - `show_pending_diff` then loaded the 29-line file and painted that one-line hunk.
- Why this change
  - Revert already reloads the daemon buffer with `read_async` after the file on disk changes.
- Where
  - [`ollmfilesd/File.vala`](../../../ollmfilesd/File.vala) `realize`.

#### Remove

```vala
			yield this.buffer.write_real(content);
```

#### Replace with

```vala
			yield this.buffer.write_real(content);
			yield this.buffer.read_async();
```

### ✅ Phase 4 — drop leftover `diff-add` marks on a full buffer replace

- Root cause
  - Staged paint puts `diff-add` source marks on the appended lines.
  - `File.read` assigns `this.text`. GtkSource moves those marks to line 1 and drops the tags.
  - Empty `ChangeView.apply` calls `set_text` again, then paints the real hunk.
  - Line 1 stays green from the leftover marks. The hunk is green from the new paint.
  - Paint debug only checks the tag, so `line1_add=0` while line 1 is still green.
- Why this change
  - [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `handle_file_deleted` already removes source marks before `set_text`.
- Where
  - [`liboccoder/GtkSourceFileBuffer.vala`](../../../liboccoder/GtkSourceFileBuffer.vala) `replace_text`.
  - [`liboccoder/ChangeView.vala`](../../../liboccoder/ChangeView.vala) `apply`.

#### Remove — `replace_text`

```vala
			this.text = contents;
```

#### Replace with — `replace_text`

```vala
			Gtk.TextIter start;
			Gtk.TextIter end;
			this.get_bounds(out start, out end);
			this.remove_source_marks(start, end, null);
			this.text = contents;
```

#### Remove — `apply`

```vala
			this.buffer.set_text(string.joinv("\n", blobs), -1);
```

#### Replace with — `apply`

```vala
			Gtk.TextIter mark_start;
			Gtk.TextIter mark_end;
			this.buffer.get_bounds(out mark_start, out mark_end);
			this.buffer.remove_source_marks(mark_start, mark_end, null);
			this.buffer.set_text(string.joinv("\n", blobs), -1);
```

### LLM

- ℹ️ Session create `2026-12-24-09-12-09`. Append prompt at 09:14. Current file during create was `Settings.vala`.
- ✔️ 09:13 create streamed `testingfile.txt` to 1252 bytes and 21 lines. Accept then left 1251 bytes and 20 lines on disk.
- ✔️ 09:15 staged paint was hunk `21–29` `hunk_add=1`. Disk write was 1830 bytes.
- ✔️ Rebuild used `backup_chars=1251` `project_chars=1252` `project_lines=21`.
- ✔️ 09:15:20 `FileHistory.parts` did not rebuild. Reload painted `new_start=21` `new_end=21` `add_len=0`.
- ✔️ 08:50 rebuild was `project_chars=2170` after a daemon start with an empty line cache.
- ℹ️ Reject restore and gray-band Unapprove are [`docs/bugs/2026-12-24-ISSUE-reject-restore-and-unapprove.md`](../2026-12-24-ISSUE-reject-restore-and-unapprove.md).
- ⏳ Streaming follow-ups, after this highlight bug:
  - New-file write while `Settings.vala` was open did not open `testingfile.txt`.
  - [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `file_writing` returns when `current_file` is already set.
  - Spec **2.2** opens the new file after the first write.
  - Accept of that new file left a trailing newline: disk 1252 / 21 lines, then 1251 / 20 lines after the later read.
- ✔️ Phase 3 applied. `realize` now calls `read_async` after `write_real`. `ninja -C build` succeeded.
- ✔️ 18:00 install of `/usr/bin/ollmfilesd` matched the 09:55 build.
- ✔️ 18:21:03 daemon PID 155451 aborted during `File.rpc_write` of the append. `munmap_chunk(): invalid pointer` in `DummyFileBuffer.read_async` while freeing `this.lines`.
- ✔️ Client logged `File.rpc_write id=41: Client: disconnected`. systemd restarted the daemon. Current PID 163941.
- ✔️ Disk write had already landed: `testingfile.txt` is 1845 bytes and 30 lines.
- ✔️ The 18:21 abort was the reject `apply_edit` dangling cache. Isolated reject-then-write survived after that rebuild.
- ✔️ Live 22:12:10 open still had the 18:21 pending append at 1845 bytes.
- ✔️ Live 22:12:14 `FileDiffPart.apply` restored 1251 bytes before the append chat started.
- ✔️ Live 22:13 append `File.rpc_write` replied. Daemon PID 236322 stayed running.
- ✔️ Live 22:13 staged paint was hunk `21–30` `hunk_add=1`.
- ✔️ Live 22:15:41 pending reload was `chars=1893` `lines=30` `parts=1` `new_start=21` `new_end=30`.
- ✔️ Live 22:15 paint logged `line1_add=0` `hunk_add=1`. The open window still shows line 1 green.
- ✔️ GtkSource `set_text` keeps source marks and moves them to line 0. Tags do not survive.
- ℹ️ Session `2026-12-24-22-12-46`. Client PID 236331 is `/usr/bin/ollmchat --debug` from 22:12.
- ℹ️ The 18:21 daemon abort is [`docs/bugs/done/2026-12-24-FIXED-ollmfilesd-rpc-write-crash.md`](2026-12-24-FIXED-ollmfilesd-rpc-write-crash.md).
- ℹ️ `testingfile.txt` is outside this workspace.
- ℹ️ Vala sections for Phase 4: `temporary-variables`, `this-prefix`, `reducing-nesting`, `switch-case`, `defensive-code-null-checks`, `method-names-new-methods`, `line-length-breaking`, `brace-placement`, `agent-compliance-gate`, `debug-warning-statements`, `glib-namespace-prefix`, `avoiding-nullable-types`, `docblocks`.
- ✔️ Phase 4 applied. `replace_text` and empty `ChangeView.apply` remove source marks before replacing buffer text. `ninja -C build` succeeded.
- ℹ️ `test-review-gtktest1-review-baseline` stopped on editor line count 37 vs 35 before the line-1 mark check. That fixture still uses the live gtktest1 history.
- ✔️ 22:40 install of `/usr/bin/ollmchat` matched the 22:40 build. Client PID 260682.
- ✔️ 22:40:45 open paint logged `line1_mark=0` `hunk_add=1` hunk `21–30`.
- ✔️ 22:53:16 reload paint logged `line1_mark=0` `hunk_add=1` hunk `21–29`.
- ✅ User closed this report.
