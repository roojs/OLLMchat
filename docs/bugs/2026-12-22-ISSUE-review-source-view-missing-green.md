# Review source view stays unhighlighted after an append write

**Status:** ✔️

### User decisions required

- 💩 Install the new `ollmfilesd`, restart the daemon, then rerun the append on `testingfile.txt`.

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

### Success scenario

- After the same gtktest1 append, the review bar shows the pending hunk.
- The source view paints the added lines green.
- Unchanged lines stay unhighlighted.
- The green source-view highlight stays after the automatic reload, and after a click or focus return, until the hunk is accepted or rejected.
- Rejecting that append restores the backup.

### Current behavior

- What you said
  - Add ten lines to the end of this file. Use the write tool.
- Tool calls (09:15 session)
  - `bash` — `cat testingfile.txt` and `wc -l` (19 lines, no trailing newline)
  - `read` — `testingfile.txt`
  - `<<write>>` SEARCH/REPLACE appending nine lines after line twenty
  - `bash` — `wc -l testingfile.txt` (28)
- Observable outcome
  - Disk is 1830 bytes and 29 lines, and ends at line twenty-nine.
  - The added lines highlight first.
  - The editor then reloads with no click.
  - After that reload, the approval paint is line 21 only.
  - History `43373` is still pending.

### Codebase observed behavior

- [`libocfiles/File.vala`](../../libocfiles/File.vala)
  - `read` calls `buffer.replace_text` and drops tags.
- [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala)
  - `flush` writes the buffer, loads `FileHistory.parts`, then sets `pending_update` false and clears `staged_parts`.
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala)
  - `apply_staged_edits` paints the staged hunk.
  - `show_pending_diff` uses staged parts while `pending_update` is true.
  - After `pending_update` is false, it clears `change_view.parts`, calls `File.read`, then `proposal` and `apply`.
- [`ollmfilesd/File.vala`](../../ollmfilesd/File.vala)
  - `rpc_write` calls `realize`, which writes disk through `write_real`.
  - `write_real` does not update `DummyFileBuffer.lines`.
  - Revert already reloads the buffer with `read_async` after the disk copy.

```838:843:ollmfilesd/File.vala
		public async void realize(uint8[] content, uint unix_mode) throws Error
		{
			if (this.buffer == null) {
				this.manager.buffer_provider.create_buffer(this);
			}
			yield this.buffer.write_real(content);
```

- [`ollmfilesd/DummyFileBuffer.vala`](../../ollmfilesd/DummyFileBuffer.vala)
  - `get_text` returns `this.lines` when that cache is already filled.
  - `read_async` reloads `this.lines` from disk.
- [`ollmfilesd/FileHistory.vala`](../../ollmfilesd/FileHistory.vala)
  - `rebuild_parts` diffs the backup against `file.buffer.get_text()`.
  - `parts` returns the remembered list when the disk stamp still matches.

### Debugging

#### Current debug output

- **Client** — `~/.cache/ollmchat/ollmchat.debug.log`, 2026-12-24 09:15.

```
09:15:08.323: staged paint path=/home/alan/gitlive/gtktest1/testingfile.txt parts=1 proposal=2 lines=30 new_start=21 new_end=29 line1_add=0 hunk_add=1
09:15:08.375: pending paint path=/home/alan/gitlive/gtktest1/testingfile.txt parts=1 pending_update=true view_parts=2 proposal=3 prop0_unchanged=true prop0_start=1 lines=32 add_len=578 new_start=21 new_end=29 line1_add=0 hunk_add=1
09:15:08.399: pending paint path=/home/alan/gitlive/gtktest1/testingfile.txt parts=1 pending_update=true view_parts=3 proposal=3 prop0_unchanged=true prop0_start=1 lines=34 add_len=578 new_start=21 new_end=29 line1_add=0 hunk_add=1
09:15:20.809: pending reload path=/home/alan/gitlive/gtktest1/testingfile.txt chars=1830 lines=29 parts=1 new_start=21 new_end=21
09:15:20.809: pending paint path=/home/alan/gitlive/gtktest1/testingfile.txt parts=1 pending_update=false view_parts=0 proposal=3 prop0_unchanged=true prop0_start=1 lines=29 add_len=0 new_start=21 new_end=21 line1_add=0 hunk_add=1
```

- **Daemon** — `~/.cache/ollmchat/ollmfilesd.debug.log`, same run.

```
09:15:08.325: disk write path=/home/alan/gitlive/gtktest1/testingfile.txt bytes=1830
09:15:08.407: rebuild path=/home/alan/gitlive/gtktest1/testingfile.txt backup_chars=1251 project_chars=1252 project_lines=21
09:15:20.748: recv id=230 method=FileHistory.parts
```

- **Disk after that run**
  - Backup `2026-12-24-43373-testingfile.txt` is 1251 bytes and 20 lines.
  - Disk is 1830 bytes and 29 lines.
  - History `43373` is `reviewed=0`. Part `183` is `accepted=0`.

#### Debug code added (remove when complete)

- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `apply_staged_edits`: `staged paint … line1_add=… hunk_add=…`
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `show_pending_diff`: `pending reload …` after `File.read`
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `show_pending_diff`: `pending paint … view_parts=… proposal=… line1_add=… hunk_add=…`
- [`ollmfilesd/FileHistory.vala`](../../ollmfilesd/FileHistory.vala) `rebuild_parts`: `rebuild path=… backup_chars=… project_chars=… project_lines=…`
- [`ollmfilesd/FileDiffPart.vala`](../../ollmfilesd/FileDiffPart.vala) `commit`: `part write path=… action=… start=… span=… insert_chars=… new_start=… new_end=… old_start=… old_end=…`
- [`ollmfilesd/FileBuffer.vala`](../../ollmfilesd/FileBuffer.vala) `write_real`: `disk write path=… bytes=…`

### Proposed fix

### ✔️ Phase 1 — paint after `File.read` inside `show_pending_diff`

- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `show_pending_diff` reloads the file, then paints parts.

### ✔️ Phase 2 — keep pending highlight across a focus reload

- [`ollmapp/Window.vala`](../../ollmapp/Window.vala) focus and banner Refresh call `show_pending_diff` when the open file is pending review.

### ✔️ Phase 3 — reload the daemon buffer after `rpc_write`

- Root cause
  - The 09:15 staged paint used hunk `21–29`.
  - `rpc_write` stored 1830 bytes on disk and left the daemon line cache at 1252 chars and 21 lines.
  - `rebuild_parts` diffed backup 1251 against that stale cache.
  - The later `FileHistory.parts` call reused that stamp and returned hunk `21–21` with `add_len=0`.
  - `show_pending_diff` then loaded the 29-line file and painted that one-line hunk.
- Why this change
  - Revert already reloads the daemon buffer with `read_async` after the file on disk changes.
- Where
  - [`ollmfilesd/File.vala`](../../ollmfilesd/File.vala) `realize`.

#### Remove

```vala
			yield this.buffer.write_real(content);
```

#### Replace with

```vala
			yield this.buffer.write_real(content);
			yield this.buffer.read_async();
```

### LLM

- ℹ️ Session create `2026-12-24-09-12-09`. Append prompt at 09:14. Current file during create was `Settings.vala`.
- ✔️ 09:13 create streamed `testingfile.txt` to 1252 bytes and 21 lines. Accept then left 1251 bytes and 20 lines on disk.
- ✔️ 09:15 staged paint was hunk `21–29` `hunk_add=1`. Disk write was 1830 bytes.
- ✔️ Rebuild used `backup_chars=1251` `project_chars=1252` `project_lines=21`.
- ✔️ 09:15:20 `FileHistory.parts` did not rebuild. Reload painted `new_start=21` `new_end=21` `add_len=0`.
- ✔️ 08:50 rebuild was `project_chars=2170` after a daemon start with an empty line cache.
- ℹ️ Gray-band Unapprove is [`docs/bugs/2026-12-23-ISSUE-reject-gray-band-unapprove.md`](2026-12-23-ISSUE-reject-gray-band-unapprove.md).
- ℹ️ Reject writing garbage after that append is [`docs/bugs/2026-12-24-ISSUE-reject-append-writes-garbage.md`](2026-12-24-ISSUE-reject-append-writes-garbage.md).
- ⏳ Streaming follow-ups, after this highlight bug:
  - New-file write while `Settings.vala` was open did not open `testingfile.txt`.
  - [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `file_writing` returns when `current_file` is already set.
  - Spec **2.2** opens the new file after the first write.
  - Accept of that new file left a trailing newline: disk 1252 / 21 lines, then 1251 / 20 lines after the later read.
- ✔️ Phase 3 applied. `realize` now calls `read_async` after `write_real`. `ninja -C build` succeeded.
- ⏳ User install and append retest still open.
- ℹ️ `testingfile.txt` is outside this workspace.
