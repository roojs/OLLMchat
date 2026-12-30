# Write review paints extra blank lines after an end-of-file append

**Status:** ✔️

### User decisions required

None.

### User reported

- 🔷 The last write test ended with about 5 extra blank lines.
- 🔷 This looks like a bit like you are treating the symptom rather than the cause.
- 🔷 The plan is poorly written. Add offline — where, what file?
- 🔷 I don't understand why we are filling blank lines anyway.
- 🔷 Ok, let’s apply this.

### Success scenario

- An Agent Pi write that appends lines after the last line of `testingfile.txt` leaves disk with those new lines and no extra blank lines.
- The editor review paint of that write shows the new lines in green and no extra blank lines after the last kept line.
- A second review paint of the same pending write still shows no extra blank lines.
- A hunk whose last added line is blank still keeps that blank line.

### Current behavior

- What you said
  - Okay, we're doing some testing of the right tool, so you need to use that um to make modifications. Um, I need you to start off by adding ten lines to the end of this file you must use the write tool do you use bash to edit the file
  - are you sure you added lines
- Tool calls
  - `read` — `/home/alan/gitlive/gtktest1/testingfile.txt`
  - `bash` — `ls`, `tail`, `wc -l`, `cat -A`
  - `<<write>>` SEARCH last line `Wanderlust strikes without warning somewhere around three in the afternoon.` REPLACE that line plus nine new lines
  - `bash` — `wc -l /home/alan/gitlive/gtktest1/testingfile.txt && echo "---" && tail -15 /home/alan/gitlive/gtktest1/testingfile.txt`
- Verbatim write block

```
<<write file="/home/alan/gitlive/gtktest1/testingfile.txt">>
<<<<<<< SEARCH
Wanderlust strikes without warning somewhere around three in the afternoon.
=======
Wanderlust strikes without warning somewhere around three in the afternoon.
The morning dew clings to spiderwebs strung between the garden posts.
A paper crane rests on the desk, folded by hands that have grown restless.
Echoes of laughter bounce off the walls of an abandoned carnival tent.
The baker kneads dough with the patience of someone who knows time matters.
Shadows stretch long across the courtyard as the sun begins its descent.
An empty swing sways gently in the breeze behind the old schoolhouse.
Stars punctuate the velvet sky like pinpricks of pure possibility.
The river carries fallen leaves on its journey toward the unknown sea.
A single red door stands out against the grey stone of the alleyway.
>>>>>>> REPLACE
<</write>>
```

- Observable product outcome
  - Disk is 1832 bytes and 28 content lines, with no blank lines and no trailing newline.
  - `bash` reported `27` because `wc -l` counts newline characters.
  - The editor shows lines 20–28 in green.
  - The editor also shows five empty lines after the last green line.
  - Review is still pending, with Accept and Reject visible.

### Codebase observed behavior

- [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala) matches the write against `file.buffer.contents()`, then publishes with `apply_ranges`.
- [`liboccoder/GtkSourceFileBuffer.vala`](../../liboccoder/GtkSourceFileBuffer.vala) `apply_ranges` inserts the last-line replacement with no trailing newline when the insert is at the end of the buffer.
- [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) `flush` saves `contents()` while `pending_update` is true, then refreshes review.
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `apply_staged_edits` paints the staged hunks.
  - When `change_view.parts` is already filled, it rebuilds those live parts as unchanged slices, then calls `change_view.apply(proposal)`.
  - `apply` then uses `apply_parts` because `parts` is filled.

```1035:1063:liboccoder/SourceView.vala
				if (this.change_view.parts.size < 1) {
					this.change_view.apply(proposal);
					this.review_bar.update_diff(parts, this.review_bar.file_index);
					return;
				}
				var kept = this.change_view.proposal(file,
					new Gee.ArrayList<OLLMfiles.FileDiffPart>());
				var lines = kept.parts.get(0).hunk_add.split("\n");
				this.change_view.parts.clear();
				for (var i = 0; i < proposal.parts.size; i++) {
					…
					var live = new OLLMfiles.FileDiffPart() {
						unchanged = true,
						…
						hunk_add = add
					};
					…
					this.change_view.parts.add(live);
				}
				this.change_view.apply(proposal);
```

- [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) `apply_parts` deletes the current span, then inserts the next hunk.
  - The insert appends `\n` whenever `get_iter_at_line(at)` succeeds.
  - That newline is the separator for buffer text that follows the insert.
  - `at_end` is true only when that line index does not exist.

```420:434:liboccoder/ChangeView.vala
				Gtk.TextIter at_iter;
				var at_end = !this.buffer.get_iter_at_line(out at_iter, at);
				if (at_end) {
					this.buffer.get_end_iter(out at_iter);
				}
				if (text == "" && span > 0) {
					var blanks = span;
					if (at_end) {
						blanks = span - 1;
					}
					text = string.nfill(blanks, '\n');
				}
				if (text != "" && !at_end) {
					text = text + "\n";
				}
```

- [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) `proposal` stores each run as `string.joinv("\n", lines[...])`.
  - One blank line is the array `[""]`.
  - `joinv` of that array is `""`.
  - Two blank lines join to `"\n"`.
  - A one-line blank hunk therefore has empty `hunk_add` and `span` 1.
- The `nfill` branch rebuilds those missing newline characters from `span`.
  - Without it, `apply_parts` would insert nothing for a real one-line blank hunk.
- The 15:01 write hunk is nine content lines, so `hunk_add` is non-empty.
  - The first extra blank on that paint comes from the separator `\n` after those lines.

- An EOF take leaves the previous kept line's separator newline in the buffer.
  - GTK then has an empty last line, and `get_iter_at_line(at)` still succeeds.
  - The insert iter is the buffer end, so no text follows the insert.
  - `apply_parts` still appends `\n`, which becomes a blank line after the last content line.
- A later paint reads that blank line back as file text.
  - A one-line blank gap has `hunk_add` `""`.
  - `text == "" && span > 0` rebuilds newlines, then the same separator rule appends another `\n`.
  - Each later paint grows the trailing blank run.

### Debugging

#### Current debug output

- Daemon — `~/.cache/ollmchat/ollmfilesd.debug.log`, 2026-12-28 15:01:40

```
15:01:40.267228: disk write path=/home/alan/gitlive/gtktest1/testingfile.txt bytes=1832
15:01:40.467970: rebuild path=/home/alan/gitlive/gtktest1/testingfile.txt backup_chars=1190 project_chars=1832 project_lines=28
```

  - Disk after the write is the 28-line file with no extra blanks.

- Client — `~/.cache/ollmchat/ollmchat.debug.log`, same write

```
15:01:40.265470: id=77 method=File.rpc_write
15:01:40.375864: review bar visible=true files=0 parts=1 hunks=1
15:01:40.453730: review bar visible=true files=1 parts=1 hunks=1
15:01:40.453865: id=82 method=FileHistory.parts
15:01:46.203050: Tool 'bash' executed successfully, result length: 1080, preview: 27 /home/alan/gitlive/gtktest1/testingfile.txt
```

  - Review painted twice after the write.
  - `bash` `wc -l` counted 27 newline characters on the 28-line file.

- GTK probe of the same EOF take-and-put, 2026-12-28

```
after delete gtk 20 text end 'omewhere around three in the afternoon.\n'
after delete line19 ok True at_end would be False
 iter is_end True line 19
```

  - Deleting the last nine lines of the 28-line file leaves 20 GTK lines and a trailing newline.
  - The leftover empty last line still has a line iter, and that iter is the buffer end.

- GTK probe treating that end iter as `at_end`

```
after take 20 'round three in the afternoon.\n'
ok True at_end True is_end True
after put gtk 28 blanks [] endnl False
match after True
```

  - Inserting the nine added lines at that end iter, without an extra newline, restores the 28-line file.

- GTK probe of three review paints with the current `at_end` rule

```
paint1 … blanks [29] gtk 29
paint2 … blanks [29, 30, 31] gtk 31
paint3 … blanks [29, 30, 31, 32, 33] gtk 33
```

  - The first `apply_parts` paint adds one trailing blank line.
  - Each later paint grows that blank run.
  - Three paints produce the five empty lines now on the editor.

- GTK probe of the `nfill` branch, 2026-12-29

```
joinv([""]) -> ''
joinv(["", ""]) -> '\n'
insert one blank mid current nfill wrote '\n\n' text 'aaa\n\n\nbbb'
insert one blank EOF current nfill wrote '' text 'aaa'
later paint take last empty then nfill wrote '\n\n' lines 5 -> 7
```

  - A one-line blank hunk serializes as empty `hunk_add`.
  - After the first extra trailing blank exists, a later paint hits `nfill` and writes two newlines at the buffer end.

#### Debug code added (remove when complete)

- None.

### Proposed fix

### ✔️ Phase 1 — append the insert separator only when buffer text follows

- Root cause
  - The open file already had review parts, so `apply_staged_edits` painted through `apply_parts`.
  - `apply_parts` took the EOF add span and left the separator newline after the previous kept line.
  - The insert point was the buffer end.
  - The insert still appended `\n` because line index `at` still existed.
  - That appended newline is a blank line after the last content line.
  - Later paints read that blank line as file text and appended more separator newlines.
- Why this change
  - The appended `\n` separates the inserted hunk from text that follows it.
  - When the insert iter is the buffer end, no text follows, so that separator must not be written.
  - A hunk that itself ends with a blank line still carries that newline in `hunk_add`.
  - `nfill` stays because a one-line blank hunk has empty `hunk_add`.
  - That branch uses the same end test, so a later paint of a trailing blank line stops appending the extra separator.
- Where
  - [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) `apply_parts`.
  - [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala) `offline`.
- Depends on
  - None.

#### Remove — [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) `apply_parts`, the insert-point block after `span` is computed

```vala
				Gtk.TextIter at_iter;
				var at_end = !this.buffer.get_iter_at_line(out at_iter, at);
				if (at_end) {
					this.buffer.get_end_iter(out at_iter);
				}
				if (text == "" && span > 0) {
					var blanks = span;
					if (at_end) {
						blanks = span - 1;
					}
					text = string.nfill(blanks, '\n');
				}
				if (text != "" && !at_end) {
					text = text + "\n";
				}
```

#### Replace with — [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) `apply_parts`, same insert-point block

Place the insert at the buffer end when the line iter is already there. Append the separator newline only when buffer text follows that insert point.

```vala
				Gtk.TextIter at_iter;
				if (!this.buffer.get_iter_at_line(out at_iter, at) || at_iter.is_end()) {
					this.buffer.get_end_iter(out at_iter);
				}
				if (text == "" && span > 0) {
					var blanks = span;
					if (at_iter.is_end()) {
						blanks = span - 1;
					}
					text = string.nfill(blanks, '\n');
				}
				if (text != "" && !at_iter.is_end()) {
					text = text + "\n";
				}
```

#### Add — [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala) `offline`, immediately after the `offline-review: last-line write glued a red review line` check and before the closing `}` of `offline`

- File: [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala)
- Method: `offline`
- Insert after this existing check:

```vala
		this.check(command_line,
			file.buffer.contents() == "aaa\nWanderlust\nNEW LAST" &&
			file.buffer.get_text().contains("NEW LAST\nPages turn slowly"),
			"offline-review: last-line write glued a red review line");
```

- Purpose: paint an EOF append twice through filled unchanged live parts, on a file with no trailing newline, and keep the editor free of extra blank lines.

```vala
		file.buffer.replace_text("aaa\nWanderlust");
		var eof_append = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		eof_append.add(new OLLMfiles.FileDiffPart() {
			old_line_start = 3,
			old_line_end = 2,
			new_line_start = 3,
			new_line_end = 4,
			hunk_add = "dew\ndoor"
		});
		eof_append.get(0).update_sum();
		file.buffer.replace_text("aaa\nWanderlust\ndew\ndoor");
		var eof_view = new OLLMcoder.ChangeView((GtkSource.Buffer) file.buffer);
		var eof_next = eof_view.proposal(file, eof_append);
		var eof_kept = eof_view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
		var eof_lines = eof_kept.parts.get(0).hunk_add.split("\n");
		eof_view.parts.clear();
		for (var i = 0; i < eof_next.parts.size; i++) {
			var inc = eof_next.parts.get(i);
			var add = "";
			if (inc.new_line_end >= inc.new_line_start &&
				inc.new_line_start >= 1 &&
				inc.new_line_end <= eof_lines.length) {
				add = string.joinv("\n", eof_lines[inc.new_line_start - 1:inc.new_line_end]);
			}
			var live = new OLLMfiles.FileDiffPart() {
				unchanged = true,
				old_line_start = inc.old_line_start,
				old_line_end = inc.old_line_end,
				new_line_start = inc.new_line_start,
				new_line_end = inc.new_line_end,
				hunk_add = add
			};
			live.update_sum();
			eof_view.parts.add(live);
		}
		eof_view.apply(eof_next);
		eof_next = eof_view.proposal(file, eof_append);
		eof_view.apply(eof_next);
		command_line.print("offline eof append contents=%s text=%s lines=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			((GtkSource.Buffer) file.buffer).get_line_count());
		this.check(command_line,
			file.buffer.contents() == "aaa\nWanderlust\ndew\ndoor" &&
			file.buffer.get_text() == "aaa\nWanderlust\ndew\ndoor" &&
			((GtkSource.Buffer) file.buffer).get_line_count() == 4,
			"offline-review: EOF append paint added extra blank lines");
```

### LLM

- ℹ️ Session `~/.local/share/ollmchat/history/2026/12/28/14-59-30.json` — Agent Pi, OpenRouter `qwen/qwen4-35b-a3b`, project `/home/alan/gitlive/gtktest1`.
- ℹ️ Disk `/home/alan/gitlive/gtktest1/testingfile.txt` is 1832 bytes, 28 content lines, no blanks, no trailing newline.
- ℹ️ Backup `~/.cache/ollmchat/edited/2026-12-28-43391-testingfile.txt` is the 19-line pre-write file. History `43391` is still unreviewed.
- ℹ️ Screenshot of the live editor: `/tmp/ollmchat-write-blank.png`. Lines 20–28 are green. Five empty lines follow the last green line.
- ℹ️ The 14:58 write was rejected at 14:59:16. That `show_pending_diff` filled `change_view.parts`, so the 15:01 write took the filled-parts `apply_staged_edits` path.
- ℹ️ `apply_ranges` itself leaves a clean 28-line buffer. The extra blanks appear in review paint after `contents()` is snapshotted for `rpc_write`.
- ℹ️ [`docs/bugs/done/2026-12-06-FIXED-write-hunk-resets-editor-buffer.md`](done/2026-12-06-FIXED-write-hunk-resets-editor-buffer.md) made `apply_parts` always append `\n` when the insert is not at the end, so a hunk that already ends with newline keeps its blank last line.
- ℹ️ [`docs/bugs/2026-12-25-ISSUE-write-glues-red-review-line.md`](2026-12-25-ISSUE-write-glues-red-review-line.md) is a separate last-line `apply_ranges` glue bug and is still ✔️.
- 🚫 Do not strip trailing blank lines from `contents()` or disk as the fix. Disk has no extra blanks.
- 🚫 Do not skip `apply_parts` and always `set_text`. Filled-parts paint exists to keep the selection.
- 🚫 Previous proposal added `if (!at_end && at_iter.is_end()) at_end = true` after the old line-index test. User said that treats the symptom rather than the cause.
- ℹ️ The leftover separator newline after an EOF take is the insert point for the following hunk. Eating that newline and then inserting glues `Wanderlust` to the first added line.
- ℹ️ GTK probe: insert of the nine added lines at that end iter, without an extra newline, restores the 28-line file.
- ℹ️ `string.joinv("\n", [""])` is `""`. That is why `apply_parts` fills newlines when `hunk_add` is empty and `span` is greater than 0.
- ℹ️ The 15:01 first paint does not enter `nfill`. The nine added lines have non-empty `hunk_add`. The first extra blank is the separator `\n` after that insert.
- ℹ️ After that blank exists, `get_text().split("\n")` ends with `""`. The next paint treats that as a one-line blank gap and enters `nfill`.
- ✔️ Phase 1 applied in `ChangeView.apply_parts` and `offline-review`.
- ✔️ `./build/tests/test-review-flow offline-review` passed, including `offline eof append contents=aaa\nWanderlust\ndew\ndoor text=aaa\nWanderlust\ndew\ndoor lines=4`.
- ℹ️ `remote-review` still fails `Review write cleared an unrelated selection` on HEAD as well as after this apply. That selection check is not this blank-line bug.
- ⏳ Live verify: rebuilt OLLMchat, append lines to `testingfile.txt`, review paint should show no extra blank lines after the last green line.
