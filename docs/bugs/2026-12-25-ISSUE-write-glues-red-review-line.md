# Write glues a red review line onto the new last line

**Status:** ✔️

### User decisions required

- None.

### User reported

- 🔷 After a modification, the source view showed one red line and many green lines.
- 🔷 The replace code on the chat did not indicate a deleted line.
- 🔷 Is it a bug? It looks like it.

### Success scenario

- A write that replaces the last kept line while a red review line is still painted at the end of the editor leaves that red line on its own line.
- Disk after that write matches the staged source text.
- The red review line is not saved into the file.
- `contents()` after the write still leaves the red line out.

### Current behavior

- What you said
  - Add ten lines to the end of this file. Use the write tool.
  - After the modification, one red line and many green lines were on the source view.
  - The replace block on the chat did not show a deleted line.
- Tool calls
  - `read` — `/home/alan/gitlive/gtktest1/testingfile.txt`
  - `bash` — `head -n -1 testingfile.txt`, later `sed` restore of line 19
  - `<<write>>` SEARCH `Wanderlust strikes without warning somewhere around three in the afternoon.` REPLACE that line plus nine new lines
  - `bash` — `wc -l testingfile.txt && tail -11 testingfile.txt`
- Verbatim write block

```
<<write file="/home/alan/gitlive/gtktest1/testingfile.txt">>
<<<<<<< SEARCH
Wanderlust strikes without warning somewhere around three in the afternoon.
=======
Wanderlust strikes without warning somewhere around three in the afternoon.
The river carved a patient path through stone that once resisted it.
A paper boat set sail on a puddle after the spring rain.
Someone left an umbrella by the door, waiting out the storm.
Beneath the floorboards, an old letter still waits to be read.
The vending machine hums a low song only the night shift hears.
A stray cat rules the bookshop shelves like a tiny monarch.
Mist rolled in from the hills and swallowed the village whole.
Two chess players argued over a move neither would concede.
The last page of the diary ended mid-sentence, years ago.
>>>>>>> REPLACE
<</write>>
```

- Observable outcome
  - Disk is 1805 bytes and 28 lines.
  - The last line is `The last page of the diary ended mid-sentence, years ago.Pages turn slowly as the evening light fades into the study.`
  - The editor paints line 20 red and lines 21–29 green.
  - The chat reported `All changes were applied.`

### Codebase observed behavior

- [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala)
  - The write matches against `file.buffer.contents()`, then publishes with `apply_ranges`.

```192:196:liboctools/EditMode/Tool.vala
				before = file.buffer.contents();
			}
			edit.from_source = true;
			edit.source_text = before;
			yield edit.apply_changes();
```

- [`liboccoder/GtkSourceFileBuffer.vala`](../../liboccoder/GtkSourceFileBuffer.vala)
  - `contents()` skips `diff-remove` lines and joins the kept lines with newline.
  - A file that ends with newline still comes back from `contents()` without that newline.
  - `apply_ranges` skips red lines while counting, deletes the kept range, then inserts the replacement.
  - A non-empty replacement with no trailing newline gets that newline back when buffer text still follows the insert.

```161:166:liboccoder/GtkSourceFileBuffer.vala
				this.delete(ref start, ref end);
				var inserted = edit.replacement;
				if (inserted != "" && !inserted.has_suffix("\n") && !start.is_end()) {
					inserted += "\n";
				}
				this.insert(ref start, inserted, -1);
```

- [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala)
  - A match on the last line of `contents()` with no trailing newline sets `terminated` false.
  - The replacement then has no trailing newline.

```539:563:libocfiles/FileChange.vala
				var terminated = after < line_count || ends_with_lf;
				…
				this.replacement = string.joinv(newline, replacement_lines) +
					(terminated && replacement_lines.length > 0 ? newline : "");
```

- [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala)
  - `flush` saves `contents()` while `pending_update` is true.

### Debugging

#### Current debug output

- **Daemon** — `~/.cache/ollmchat/ollmfilesd.debug.log`, 2026-12-25 00:00–00:01.

```
00:00:47.564439: disk write path=/home/alan/gitlive/gtktest1/testingfile.txt bytes=1191
00:00:52.731923: rebuild path=/home/alan/gitlive/gtktest1/testingfile.txt backup_chars=1251 project_chars=1191 project_lines=20
00:01:00.769932: disk write path=/home/alan/gitlive/gtktest1/testingfile.txt bytes=1805
00:01:00.854404: rebuild path=/home/alan/gitlive/gtktest1/testingfile.txt backup_chars=1251 project_chars=1805 project_lines=28
```

- **Client** — `~/.cache/ollmchat/ollmchat.debug.log`, same write.

```
00:01:00.768315: id=312 method=File.rpc_write
00:01:00.850722: review bar visible=true files=1 parts=1 hunks=1
```

#### Debug code added (remove when complete)

- None.

### Proposed fix

### ✔️ Phase 1 — keep a remaining red line on its own line

- Root cause
  - Review had painted the deleted original last line in red under the last kept line.
  - `contents()` returned that last kept line with no trailing newline.
  - `FileChange` built a last-line replacement with no trailing newline.
  - `apply_ranges` deleted the last kept line and its newline, then inserted that replacement in front of the red line.
  - `contents()` could no longer skip the glued text, and `flush` saved it.
- Why this change
  - `apply_ranges` already skips `diff-remove` lines while it finds the kept range.
  - After that delete, any remaining buffer text is a later kept line or a red review line, so a non-empty replacement that does not end with newline needs that newline restored.
- Where
  - [`liboccoder/GtkSourceFileBuffer.vala`](../../liboccoder/GtkSourceFileBuffer.vala) `apply_ranges`.
  - [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala) `offline`.

#### Remove

```vala
				this.delete(ref start, ref end);
				this.insert(ref start, edit.replacement, -1);
```

#### Replace with

```vala
				this.delete(ref start, ref end);
				var inserted = edit.replacement;
				if (inserted != "" && !inserted.has_suffix("\n") && !start.is_end()) {
					inserted += "\n";
				}
				this.insert(ref start, inserted, -1);
```

#### Add — `offline` after the whole-file trailing-newline check

Tag the last line `diff-remove`, replace the last kept line with a replacement that has no trailing newline, and keep that red line on the next line.

```vala
		file.buffer.replace_text("aaa\nWanderlust\nPages turn slowly");
		var eof_buffer = (GtkSource.Buffer) file.buffer;
		Gtk.TextIter eof_start;
		eof_buffer.get_iter_at_line(out eof_start, 2);
		var eof_end = eof_start;
		eof_end.forward_to_line_end();
		eof_buffer.apply_tag(eof_buffer.tag_table.lookup("diff-remove"), eof_start, eof_end);
		var eof_edits = new Gee.ArrayList<OLLMfiles.FileChange>();
		eof_edits.add(new OLLMfiles.FileChange(file) {
			start = 2,
			end = 3,
			replacement = "Wanderlust\nNEW LAST"
		});
		file.buffer.apply_ranges(eof_edits, "aaa\nWanderlust\nNEW LAST");
		command_line.print("offline eof contents=%s text=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape());
		this.check(command_line,
			file.buffer.contents() == "aaa\nWanderlust\nNEW LAST" &&
			file.buffer.get_text().contains("NEW LAST\nPages turn slowly"),
			"offline-review: last-line write glued a red review line");
```

### LLM

- ℹ️ Session `2026-12-24-23-55-27`. Pending baseline history `43377` is 1251 bytes and still ends with `Pages turn slowly as the evening light fades into the study.`
- ℹ️ Disk immediately before the write was backup `43389`, 1191 bytes, last line Wanderlust.
- ℹ️ GTK probe of the same `apply_ranges` path: buffer `aaa\nWanderlust\nPages turn slowly` with line 3 tagged `diff-remove`, replace kept line 2 with `Wanderlust\nNEW LAST`, result `aaa\nWanderlust\nNEW LASTPages turn slowly`.
- ℹ️ GTK `contents()` of `aaa\nbbb\n` is `aaa\nbbb`. That trailing-newline drop is existing getter behaviour, recorded in [`docs/bugs/done/2026-12-06-FIXED-write-hunk-resets-editor-buffer.md`](done/2026-12-06-FIXED-write-hunk-resets-editor-buffer.md).
- ℹ️ The chat write block did not delete a line. The red line is the original last line still missing from the pending baseline after the earlier bash edits.
- 🚫 Do not save red review lines, and do not make `contents()` return them.
- 🚫 Do not change `FileChange` last-line termination to hide this glue.
- ✔️ Phase 1 is applied in `apply_ranges`.
- ✔️ `test-review-flow offline-review` passed, including `offline eof contents=aaa\nWanderlust\nNEW LAST text=aaa\nWanderlust\nNEW LAST\nPages turn slowly`.
- ⏳ Live verify still needs a rebuilt OLLMchat. The running install still has the old library, and `/home/alan/gitlive/gtktest1/testingfile.txt` still has the glued last line from the original write.
