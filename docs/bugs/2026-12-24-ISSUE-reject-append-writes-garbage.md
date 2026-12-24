# Rejecting an append writes garbage instead of the backup

**Status:** ⏳

### User decisions required

- 💩 Approve **Proposed fix** so reject rebuilds the daemon line cache without freeing the strings it just stored.

### User reported

- 🔷 When I open the file and press reject on the last ten lines, it removes the last ten lines and replaces them with three empty lines which were never there on the original.

### Success scenario

- Open `testing_file.txt` while the ten-line append is pending.
- Reject that hunk.
- Disk and the editor match the 25-line backup.
- The restored file has no extra empty lines.
- Reopening the file still shows that backup text.

### Current behavior

- What you said
  - Open the file and reject the last ten lines.
- Observable outcome
  - The last ten lines were removed.
  - Three empty lines appeared that were not in the original file.
  - Disk after that reject is 174 bytes of non-text data, still split as 25 lines.

### Codebase observed behavior

- [`ollmfilesd/FileDiffPart.vala`](../../ollmfilesd/FileDiffPart.vala)
  - Reject of this append writes `hunk_remove` over `new_line_start` for `span` lines.
  - This run logged `start=26` `span=10` `insert_chars=0`.
- [`ollmfilesd/DummyFileBuffer.vala`](../../ollmfilesd/DummyFileBuffer.vala)
  - `apply_edit` copies slices into a `GLib.Array`, then stores `(owned) array.data` as `this.lines`.
  - After that store, the slice arrays are freed, including the strings now held by `this.lines`.
  - `apply_edits` then joins `this.lines` and writes the result.

```478:485:ollmfilesd/DummyFileBuffer.vala
			// Build new lines array efficiently using GLib.Array
			var array = new GLib.Array<string>(false, true, sizeof(string));
			array.append_vals(lines_before, lines_before.length);
			array.append_vals(replacement_lines, replacement_lines.length);
			array.append_vals(lines_after, lines_after.length);
			
			// Take ownership to avoid array copying
			this.lines = (owned) array.data;
```

- [`libocfiles/DummyFileBuffer.vala`](../../libocfiles/DummyFileBuffer.vala)
  - The client copy rebuilds `this.lines` with `Gee.ArrayList.to_array()`.

```377:381:libocfiles/DummyFileBuffer.vala
			var edited = new Gee.ArrayList<string>();
			edited.add_all_array(lines_before);
			edited.add_all_array(replacement_lines);
			edited.add_all_array(lines_after);
			this.lines = edited.to_array();
```

- [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala)
  - After `FileDiffPart.apply`, `paint_span` deletes the painted hunk from the open editor buffer.

### Debugging

#### Current debug output

- **Client** — `~/.cache/ollmchat/ollmchat.debug.log`, 2026-12-24 09:02.

```
09:02:28.014: file read path=/home/alan/gitlive/gtktest1/testing_file.txt loaded=true chars=2170
09:02:28.073: pending reload path=/home/alan/gitlive/gtktest1/testing_file.txt chars=2170 lines=35 parts=1 new_start=26 new_end=35
09:02:28.074: pending paint path=/home/alan/gitlive/gtktest1/testing_file.txt parts=1 pending_update=false view_parts=0 proposal=2 prop0_unchanged=true prop0_start=1 lines=35 add_len=651 new_start=26 new_end=35 line1_add=0 hunk_add=1
09:02:33.920: id=10 method=FileDiffPart.apply
09:02:34.001: review bar visible=true files=0 parts=1 hunks=1
09:03:13.400: file read path=/home/alan/gitlive/gtktest1/testing_file.txt loaded=true chars=0
```

- **Daemon** — `~/.cache/ollmchat/ollmfilesd.debug.log`, same run.

```
09:02:28.043: rebuild path=/home/alan/gitlive/gtktest1/testing_file.txt backup_chars=1518 project_chars=2170 project_lines=35
09:02:33.921: part write path=/home/alan/gitlive/gtktest1/testing_file.txt action=-1 start=26 span=10 insert_chars=0 new_start=26 new_end=35 old_start=26 old_end=25
09:02:33.921: disk write path=/home/alan/gitlive/gtktest1/testing_file.txt bytes=174
```

- **Disk after that reject**
  - Backup `2026-12-24-43331-testing_file.txt` is 1518 bytes and 25 lines.
  - Disk is 174 bytes, 25 lines, each line 6 non-text bytes.
  - History `43331` is `reviewed=1`. Part `181` is `accepted=-1`.

#### Debug code added (remove when complete)

- [`ollmfilesd/FileDiffPart.vala`](../../ollmfilesd/FileDiffPart.vala) `commit`: `part write path=… action=… start=… span=… insert_chars=…`
- [`ollmfilesd/FileBuffer.vala`](../../ollmfilesd/FileBuffer.vala) `write_real`: `disk write path=… bytes=…`
- [`ollmfilesd/FileHistory.vala`](../../ollmfilesd/FileHistory.vala) `rebuild_parts`: `rebuild path=… backup_chars=… project_chars=… project_lines=…`

### Proposed fix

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

### LLM

- ℹ️ Highlight after append is [`docs/bugs/2026-12-22-ISSUE-review-source-view-missing-green.md`](2026-12-22-ISSUE-review-source-view-missing-green.md).
- ℹ️ Gray-band Unapprove is [`docs/bugs/2026-12-23-ISSUE-reject-gray-band-unapprove.md`](2026-12-23-ISSUE-reject-gray-band-unapprove.md).
- ✔️ Open paint this run was 35 lines, `line1_add=0`, `hunk_add=1`.
- ✔️ Daemon reject range was `start=26` `span=10` `insert_chars=0`. Backup was 1518 bytes.
- ✔️ Disk write after that reject was 174 bytes.
- ✔️ Generated `apply_edit` steals `array.data`, then `_vala_array_free`s `lines_before`, `replacement_lines`, and `lines_after`.
- ⏳ Proposed fix waits on approval.
- ℹ️ `testing_file.txt` is outside this workspace. Backup `43331` still has the 25-line original.
