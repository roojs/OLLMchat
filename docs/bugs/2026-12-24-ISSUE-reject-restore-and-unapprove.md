# Reject of a pending append writes garbage and the gray band cannot Unapprove

**Status:** ⏳

### User decisions required

- 💩 Approve **Proposed fix → Phase 2** so a gray rejected band on the still-open file can be selected and Unapprove shown.

### User reported

- 🔷 When I open the file and press reject on the last ten lines, it removes the last ten lines and replaces them with three empty lines which were never there on the original.
- 🔷 Not sure what is going on with the reject restore. I don't think I did that deliberately.
- 🔷 After rejecting, a grey area appears on the bar.
- 🔷 Clicking that grey area cannot revert or undo.
- 🔷 That undo path was the design, and the current bar is not following it.

### Success scenario

- Open the file while the ten-line append is pending.
- Reject that hunk.
- Disk and the editor match the backup.
- The restored file has no extra empty lines.
- Reopening the file still shows that backup text.
- The file stays open and the map keeps the gray band.
- Clicking that gray band selects it and shows **Unapprove**.
- **Unapprove** restores the proposed text and returns the hunk to pending.
- The same click works when the rejected file has left the pending queue.

### Current behavior

- Garbage write
  - What you said
    - Open the file and reject the last ten lines.
  - Observable outcome
    - The last ten lines were removed.
    - Three empty lines appeared that were not in the original file.
    - Disk after that reject is 174 bytes of non-text data, still split as 25 lines.
- Gray band
  - What you said
    - After rejecting, a grey area is on the bar. Clicking it cannot revert or undo. That was the design.
  - Observable outcome
    - On the 22:19 run, reject restored the 40-line file.
    - The review bar stayed visible with one hunk after the file left the queue.
    - About fourteen seconds later the bar hid.
    - On the 22:26 run, reject again left `files=0 parts=1 hunks=1`.
    - About thirteen seconds later the bar hid.
    - Disk after that later hide is 25 lines.

### Codebase observed behavior

- [`ollmfilesd/FileDiffPart.vala`](../../ollmfilesd/FileDiffPart.vala)
  - Reject of this append writes `hunk_remove` over `new_line_start` for `span` lines.
  - The 09:02 run logged `start=26` `span=10` `insert_chars=0`.
- [`ollmfilesd/DummyFileBuffer.vala`](../../ollmfilesd/DummyFileBuffer.vala)
  - `apply_edit` now rebuilds `this.lines` with `Gee.ArrayList.to_array()`.
  - The 09:02 reject used the previous store of `(owned) array.data`, which freed the strings that cache still held.

```481:487:ollmfilesd/DummyFileBuffer.vala
			var edited = new Gee.ArrayList<string>();
			edited.add_all_array(lines_before);
			edited.add_all_array(replacement_lines);
			edited.add_all_array(lines_after);
			this.lines = edited.to_array();
			GLib.debug("apply_edit path=%s lines=%d", this.file.path, this.lines.length);
```

- [`libocfiles/DummyFileBuffer.vala`](../../libocfiles/DummyFileBuffer.vala)
  - The client copy already rebuilt `this.lines` the same way.
- [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala)
  - After `FileDiffPart.apply`, `paint_span` deletes the painted hunk from the open editor buffer.
  - `update_diff` always hides **Unapprove**.
  - After the last reject, `active` becomes `0` because no pending hunk remains.
  - `on_map_clicked` returns immediately when the clicked band is already `active`, except for a deleted rejected file.
  - The same method treats an empty queue as the wrong file and returns without showing **Unapprove**.
  - That empty-queue exception currently covers only `delete_id > 0`.

```1573:1584:liboccoder/Diff/ReviewBar.vala
			var rejected_file = this.source_view.current_file != null &&
				this.source_view.current_file.delete_id > 0 && this.queue.size == 0;
			if (this.active == i && !rejected_file) {
				return;
			}
			this.active = i;
			if (this.source_view.current_file == null ||
				(!rejected_file && (this.file_index >= this.queue.size ||
					this.source_view.current_file.path != this.queue.get(this.file_index).path))) {
				this.file_index_changed(this.file_index);
				this.map_area.queue_draw();
				return;
			}
```

- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala)
  - `file_index_changed` returns when `index` is outside the queue, so the click does not open another file and does not show **Unapprove**.
- [`docs/specifications/file-03-approval-and-rejection.md`](../specifications/file-03-approval-and-rejection.md)
  - **3.1** decided rejected hunks are gray on the map.
  - **3.6** select the gray band and use **Unapprove**.
- [`docs/specifications/file-04-finishing-and-leaving-review.md`](../specifications/file-04-finishing-and-leaving-review.md)
  - **4.1** an all-rejected file stays open with decided markers until the user leaves.

### Debugging

#### Current debug output

- **Garbage write, client** — `~/.cache/ollmchat/ollmchat.debug.log`, 2026-12-24 09:02.

```
09:02:28.014: file read path=/home/alan/gitlive/gtktest1/testing_file.txt loaded=true chars=2170
09:02:28.073: pending reload path=/home/alan/gitlive/gtktest1/testing_file.txt chars=2170 lines=35 parts=1 new_start=26 new_end=35
09:02:28.074: pending paint path=/home/alan/gitlive/gtktest1/testing_file.txt parts=1 pending_update=false view_parts=0 proposal=2 prop0_unchanged=true prop0_start=1 lines=35 add_len=651 new_start=26 new_end=35 line1_add=0 hunk_add=1
09:02:33.920: id=10 method=FileDiffPart.apply
09:02:34.001: review bar visible=true files=0 parts=1 hunks=1
09:03:13.400: file read path=/home/alan/gitlive/gtktest1/testing_file.txt loaded=true chars=0
```

- **Garbage write, daemon** — `~/.cache/ollmchat/ollmfilesd.debug.log`, same run.

```
09:02:28.043: rebuild path=/home/alan/gitlive/gtktest1/testing_file.txt backup_chars=1518 project_chars=2170 project_lines=35
09:02:33.921: part write path=/home/alan/gitlive/gtktest1/testing_file.txt action=-1 start=26 span=10 insert_chars=0 new_start=26 new_end=35 old_start=26 old_end=25
09:02:33.921: disk write path=/home/alan/gitlive/gtktest1/testing_file.txt bytes=174
```

- **Disk after that reject**
  - Backup `2026-12-24-43331-testing_file.txt` is 1518 bytes and 25 lines.
  - Disk is 174 bytes, 25 lines, each line 6 non-text bytes.
  - History `43331` is `reviewed=1`. Part `181` is `accepted=-1`.
- **Gray band, client** — `~/.cache/ollmchat/ollmchat.debug.log`, 2026-12-23 22:19.

```
22:19:21.136: id=9 method=File.read
22:19:21.139: review bar visible=true files=1 parts=1 hunks=1
22:19:24.747: id=10 method=FileDiffPart.apply
22:19:24.914: review bar visible=true files=0 parts=1 hunks=1
22:19:38.810: id=13 method=File.read
22:19:38.813: review bar visible=false files=0 parts=0 hunks=0
```

- **Gray band, daemon** — same run.

```
22:19:21.039: rebuild path=/home/alan/gitlive/gtktest1/testing_file.txt backup_chars=2464 project_chars=2969 patches=1 parts=1 add_len=504 new_start=41 new_end=49 sum=649afebd077d5e5d29a6f54c104438ddf6dbefc79894b9acaaeee78b68b5989b
22:19:24.748: recv id=10 method=FileDiffPart.apply
22:19:38.811: recv id=13 method=File.read
```

- **DB after 22:19**
  - `file_history` 43329 `reviewed=1`.
  - `file_diff_part` 177 `accepted=-1`.
  - Disk is 2464 bytes.
- **Gray band, client** — 2026-12-23 22:26.

```
22:26:54.816: id=10 method=FileDiffPart.apply
22:26:55.029: review bar visible=true files=0 parts=1 hunks=1
22:27:07.873: id=13 method=File.read
22:27:07.876: review bar visible=false files=0 parts=0 hunks=0
```

- **DB after 22:26**
  - `file_history` 43330 `reviewed=1`.
  - `file_diff_part` 179 `accepted=-1`.
  - Disk is 1518 bytes.

#### Debug code added (remove when complete)

- [`ollmfilesd/FileDiffPart.vala`](../../ollmfilesd/FileDiffPart.vala) `commit`: `part write path=… action=… start=… span=… insert_chars=…`
- [`ollmfilesd/FileBuffer.vala`](../../ollmfilesd/FileBuffer.vala) `write_real`: `disk write path=… bytes=…`
- [`ollmfilesd/FileHistory.vala`](../../ollmfilesd/FileHistory.vala) `rebuild_parts`: `rebuild path=… backup_chars=… project_chars=… project_lines=…`
- [`ollmfilesd/DummyFileBuffer.vala`](../../ollmfilesd/DummyFileBuffer.vala) `apply_edit`: `apply_edit path=… lines=…`
- None for the gray-band click.

### Proposed fix

### ✔️ Phase 1 — copy the rebuilt line cache on reject

- Root cause
  - Reject asked the daemon to drop lines 26–35 and insert nothing.
  - `apply_edit` stored the slice string pointers in `this.lines`, then freed those same strings with the slice arrays.
  - `apply_edits` joined the freed cache and wrote 174 bytes.
- Why this change
  - [`libocfiles/DummyFileBuffer.vala`](../../libocfiles/DummyFileBuffer.vala) already rebuilds the cache with `Gee.ArrayList.to_array()`, which copies the strings.
- Where
  - [`ollmfilesd/DummyFileBuffer.vala`](../../ollmfilesd/DummyFileBuffer.vala) `apply_edit`.

#### Remove

```vala
			// Build new lines array efficiently using GLib.Array
			var array = new GLib.Array<string>(false, true, sizeof(string));
			array.append_vals(lines_before, lines_before.length);
			array.append_vals(replacement_lines, replacement_lines.length);
			array.append_vals(lines_after, lines_after.length);
			
			// Take ownership to avoid array copying
			this.lines = (owned) array.data;
```

#### Replace with

```vala
			var edited = new Gee.ArrayList<string>();
			edited.add_all_array(lines_before);
			edited.add_all_array(replacement_lines);
			edited.add_all_array(lines_after);
			this.lines = edited.to_array();
```

### Phase 2 — select the retained gray band

- Root cause
  - After the last reject, the gray band stays on the map and `active` is already that band.
  - A click on that band hits the `active == i` return, so **Unapprove** stays hidden.
  - A click that gets past that check then fails the queue-membership test, because the file has left the queue.
  - The deleted-file exception from the earlier Unapprove fix does not cover a rejected edit of an existing file.
- Why this change
  - Spec **3.6** and **4.1** keep the gray band selectable while the file stays open.
  - The deleted-file path already selects a retained band after the queue entry is gone.
- Where
  - [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) `on_map_clicked`.

#### Remove

```vala
			var rejected_file = this.source_view.current_file != null &&
				this.source_view.current_file.delete_id > 0 && this.queue.size == 0;
			if (this.active == i && !rejected_file) {
				return;
			}
			this.active = i;
			if (this.source_view.current_file == null ||
				(!rejected_file && (this.file_index >= this.queue.size ||
					this.source_view.current_file.path != this.queue.get(this.file_index).path))) {
				this.file_index_changed(this.file_index);
				this.map_area.queue_draw();
				return;
			}
```

#### Replace with

```vala
			var retained_review = this.source_view.current_file != null && this.hunks.size > 0 &&
				(this.queue.size == 0 || this.file_index >= this.queue.size ||
					this.source_view.current_file.path != this.queue.get(this.file_index).path);
			if (this.active == i && this.hunks.get(i).decision == HunkDecision.PENDING) {
				return;
			}
			this.active = i;
			if (this.source_view.current_file == null ||
				(!retained_review && (this.file_index >= this.queue.size ||
					this.source_view.current_file.path != this.queue.get(this.file_index).path))) {
				this.file_index_changed(this.file_index);
				this.map_area.queue_draw();
				return;
			}
```

### LLM

- ℹ️ Merged the garbage-write report and the gray-band Unapprove report into this file. Those two files are removed.
- ℹ️ Highlight after append is [`docs/bugs/done/2026-12-22-FIXED-review-source-view-missing-green.md`](done/2026-12-22-FIXED-review-source-view-missing-green.md).
- ℹ️ The same `apply_edit` rebuild is applied for the 18:21 daemon crash in [`docs/bugs/done/2026-12-24-FIXED-ollmfilesd-rpc-write-crash.md`](done/2026-12-24-FIXED-ollmfilesd-rpc-write-crash.md).
- ℹ️ The deleted-file exception is from [Unapprove rejected new file](done/2026-10-03-FIXED-unapprove-rejected-new-file.md).
- ℹ️ Spec **3.6** is the undo path the user named. Spec **4.1** keeps the gray markers after the last reject.
- ✔️ Open paint on the garbage run was 35 lines, `line1_add=0`, `hunk_add=1`.
- ✔️ Daemon reject range was `start=26` `span=10` `insert_chars=0`. Backup was 1518 bytes.
- ✔️ Disk write after that reject was 174 bytes.
- ✔️ Generated `apply_edit` steals `array.data`, then `_vala_array_free`s `lines_before`, `replacement_lines`, and `lines_after`.
- ✔️ Isolated reject of a 10-line append restored 1251 bytes.
- ✔️ Live 22:12:10 open still had the 18:21 pending append at 1845 bytes and hunk `21–30`.
- ✔️ Live 22:12:14 client sent `FileDiffPart.apply`. Daemon `action=-1` wrote 1251 bytes.
- ✔️ History `43374` part `185` `decided_at` is 22:12:14. Backup `43375` is 1251 bytes.
- ✔️ Chat append prompt started at 22:12:46.
- ℹ️ Client log does not record which review control sent that apply.
- ℹ️ That 22:12 apply is leftover 18:21 pending review, not a planned reject-restore retest.
- ℹ️ `testing_file.txt` is outside this workspace. Backup `43331` still has the 25-line original.
- ℹ️ 22:19 restore rebuild was correct: `project_chars=2969` `new_start=41` `new_end=49`.
- ✔️ 22:19:24 reject left `files=0 parts=1 hunks=1`. The gray band was still on the bar.
- ✔️ No second `FileDiffPart.apply` appears after that reject, so Unapprove never reached the daemon.
- 💩 22:19:38 `File.read` and `parts=0` may be a later reopen or `show_pending_diff` after the file left `review_files`. The click failure does not need that line.
- ✔️ 22:26:55 repeated the retained gray bar: `files=0 parts=1 hunks=1`.
- ✔️ 22:27:07 `File.read` then `parts=0` hid that bar again.
- ℹ️ The 25-line disk after 22:27:07 is recorded in [`docs/bugs/done/2026-12-22-FIXED-review-source-view-missing-green.md`](done/2026-12-22-FIXED-review-source-view-missing-green.md).
- 🚫 Do not hide the finished gray band to match the failed click.
- ⏳ Phase 2 waits on approval.
