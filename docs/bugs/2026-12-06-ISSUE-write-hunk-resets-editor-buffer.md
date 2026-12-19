# SEARCH/REPLACE resets the whole editor buffer
**Status:** ⏳

### User decisions required

None.

### User reported

- 🔷 “It looks suspiciously like we are taking the whole contents and then updating all of the contents, rather than finding the contents of the buffer and replacing that specific bit in the buffer.”
- 🔷 “That is not how you would do it. It would be a massive UI problem.”
- 🔷 “Contents was supposed to be what plain was. Why are we doubling up the methods”
- 🔷 “We don't need two methods doing the same thing and I rejected the word plain because it didn't mean anything”
- 🔷 “Um, are you altering the general behaviour in terms of outside of the specification here”
- 🔷 “So you're basically destroying the application to try and fix a bug, are you”
- 🔷 “You must make changes within the scope of the specification which was written after a lot of hard work trying to get it to behave correctly. Now if you're changing the behaviour, you're breaking it”
- 🔷 “Okay, that looks a little less uh damaging”

### Success scenario

- **A successful partial edit changes only the matched ranges.**
  - The open editor keeps the same buffer.
  - A selection, caret, or source mark outside those ranges stays attached to the same text, even when its offset shifts.
  - The normal save and review refresh do not reset that buffer afterward.
- **A failed block has no partial effect.**
  - If a later hunk does not match uniquely, neither the buffer nor the file receives earlier hunks from that block.
- **An open review stays a review.**
  - Red removal lines are display text. They are never searched or sent to the server as file contents.
  - Refreshing the review updates its changed spans without discarding unrelated editor state.
  - A `contents()` read leaves those red lines in the editor.

### Current behavior

- **Focused reproduction before the range update**
  - Select text outside two edited ranges and put a named mark at that selection.
  - Replace the entire GtkSource buffer with the edited text.
  - The selection disappears and the mark moves to offset zero, even though its text has not changed.
- **2026-12-19 session `17-55-59`**
  - Open file `gtktest1/testing_file.txt`. Later SEARCH/REPLACE writes went through review paint and `File.read`.
  - The last block was a delete of about twenty lines. The tool reported that all changes were applied.
  - The editor did not show that delete. The file on disk is 25 wrong lines.

### Codebase observed behavior

- **The matcher already finds the exact range** — [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala) splices each match into a working copy. A later hunk can match text from an earlier one.
  - Phase 1 publishes a successful batch with `apply_ranges` rather than `replace_text`.
- **An existing type already carries the range** — [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala) has `start`, `end`, and `replacement`. The coordinates are 1-based lines with an exclusive end.
  - [`libocfiles/FileChangePart.vala`](../../libocfiles/FileChangePart.vala) holds a parsed row before it has a location. [`libocfiles/FileDiffPart.vala`](../../libocfiles/FileDiffPart.vala) represents a review hunk with old and new ranges and approval state.
- **Open-file staging still resets the painted buffer** — [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala) `apply_action()` matches against `file.buffer.contents()`.
  - When `get_text()` differs from that source text, it calls `replace_text(before)`. That drops the review paint and resets selection and marks.
  - [`liboccoder/GtkSourceFileBuffer.vala`](../../liboccoder/GtkSourceFileBuffer.vala) `apply_ranges()` then counts every LF line in the live buffer. Red review lines shift those counts.
- **`contents()` is a getter** — [`libocfiles/FileBuffer.vala`](../../libocfiles/FileBuffer.vala) documents source text with red review lines left out.
  - GTK `contents()` skips `diff-remove` lines while building the string. It leaves those lines in the buffer.
  - [`get_text`](../../liboccoder/GtkSourceFileBuffer.vala) still returns the painted buffer.
  - Callers include matching, [`Stream.flush`](../../liboctools/EditMode/Stream.vala), [`save_file`](../../liboccoder/SourceView.vala), and [`ReviewBar`](../../liboccoder/Diff/ReviewBar.vala) restore compare.
- **Review paint still takes the `set_text` path after a staged write** — [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `apply_staged_edits()` clears `change_view.parts`, then `proposal()` and `apply()`.
  - [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) `apply()` uses `set_text` when `parts` is empty. `apply_parts` edits spans when `parts` is filled.
  - `proposal()` splits `file.buffer.get_text()`, so painted red lines shift the unchanged-run line numbers.
- **Pending-diff refresh reloads the daemon copy** — `show_pending_diff()` clears parts. When the review was already painted, it calls `file.read()`.
  - [`libocfiles/File.vala`](../../libocfiles/File.vala) `read()` always `replace_text`s the reply.
  - Spec **2.3** keeps the staged edit in the open buffer until the response-end save. Spec **2.4** forbids replacing that live buffer with a disk read-back during a live write.
- **Save still uses the getter** — `save_file()` writes `contents()`, then `set_text` of that kept text, then `sync_to_file()`.
  - `Stream.flush()` saves `contents()` when `pending_update` is true.
  - Spec **2.3** says not to save the red review-only lines.

### Debugging

#### Current debug output

- **GtkSource buffer probe, 2026-12-06** — changed two ranges around an untouched selection after a UTF-8 character.

  ```text
  Before:             "π\nold\nselected\nend\n"
  After:              "π\nnewer\nselected\nlast\n"
  Whole-buffer reset: selection=None,       mark=0, can_undo=False
  Range edits:        selection='selected', mark=8, can_undo=True
  One Undo restored both range edits.
  ```

- **Rejected mutating Phase 2 apply, 2026-12-19** — `meson test -C build --test-args=--debug` on the write-stream cases.

  ```text
  unapprove restored=first\nsecond\n text=first\nsecond\nfirst\nsecond\n
  existing writes=0 ... result=Error loading .../sample.txt: no body .../sample.txt
  open-file writes=1 bodies=    before\n    staged\n    after\noldish contents=    before\n    staged\n    after\noldish text=    before\n    staged\n    after\noldish\n
  remote-headless writes=1 bodies=<expected> text=<pre-edit source> active=no
  ```

  - That apply made GTK `contents()` delete red lines and clear review tags. Any `contents()` read unpainted the editor.
  - GTK `contents()` also dropped the trailing newline, so a same-text `File.read` compare always replaced the buffer.
  - Those product edits are reverted. The tree is back to the getter `contents()` and the Phase 1 range apply.

- **Approved Phase 2 apply, `remote-review --debug`, 2026-12-19**

  ```text
  writes=1 turn_done=false applying=0 pending=false active=/tmp/ollm-write-stream-UT3W03/sample.txt same=false bodies=\317\200\nseparate\nparagraph\n    before\n    updated  \n\n        nested\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\tlast\n\t  child shown=\317\200\nseparate\nparagraph\n    before\n    old\n        inside\n    after\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside contents=\317\200\nseparate\nparagraph\n    before\n    old\n        inside\n    after\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside text=\317\200\rseparate\342\200\251paragraph\n    before\r\n    old\r\n        inside\r\n    after\r\n\r\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside expected=\317\200\rseparate\342\200\251paragraph\n    before\r\n    updated  \r\n\r\n        nested\r\n\r\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\tlast\n\t  child
  remote-review: wrong contextual replacement
  ```

  - `same=false`: `open_file` activated a new `File` with the same path. `apply_action()` updates the buffer only when `active_file == file`.
  - The tool buffer kept the pre-edit CR source. `flush()` still saved the staged LF text, so `bodies` already had the edit.
  - GTK `contents()` walks GTK lines, so CR and U+2029 become LF. The shared `expected` still has those original separators.

- **`remote-review` after opening the cached `File`, 2026-12-19**

  ```text
  writes=0 turn_done=false applying=0 pending=false active=/tmp/ollm-write-stream-SJ5N03/sample.txt same=true result=none bodies=\317\200\rseparate\342\200\251paragraph\n    before\r\n    old\r\n        inside\r\n    after\r\n\r\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside shown=\317\200\nseparate\n    before\n    old\n    old\n        inside\n    after\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside contents=\317\200\nseparate\n    before\n    old\n    old\n        inside\n    after\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside text=\317\200\rseparate\342\200\251paragraph\n    before\r\n    old\n    old\n        inside\r\n    after\r\n\r\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside expected=\317\200\nseparate\nparagraph\n    before\n    updated  \n\n        nested\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\tlast\n\t  child
  remote-review: wrong contextual replacement
  ```

  - `same=true`. `flush()` ran and cleared `changes`, so `result=none`.
  - Review paint used hunk line 3. GTK counts CR and U+2029 as line breaks, so line 3 is `paragraph`. `contents()` skipped that line and kept both `    old` lines.
  - SEARCH then ran against that painted source. The daemon body stayed the pre-edit CR text.

- **`remote-review` after LF source and hunk line 5, 2026-12-19**

  ```text
  ranges=4 contents=<expected LF staged source> text=<same> staged=<same>
  staged contents=...    before\n    new\n\n        nested\n    updated  \n\n        nested\n...
  staged text=...    before\n    old\n        inside\n    before\n    new\n\n        nested\n    new\n    updated  \n\n        nested\n    after\n...
  save pending=true text=<same corrupted contents>
  writes=1 ... bodies=<corrupted contents> shown=<later paint> expected=<LF staged source>
  remote-review: wrong contextual replacement
  ```

  - `apply_ranges()` left `contents()`, `get_text()`, and the staged source equal to the expected edit.
  - `apply_staged_edits()` then ran `apply_parts` with the previous review parts. Those parts still described the old painted hunk. The live buffer was already the new plain source, so the span update mixed old and new lines.
  - `flush()` saved that corrupted `contents()`.

- **`remote-review` after rebuilding live parts, 2026-12-19**

  ```text
  live part 0 old=1-16 new=1-16 unchanged=true add=<final staged source>
  staged part 0 old=4-6 new=4-7 remove=    before\n    old\n        inside add=    before\n    new\n\n        nested
  staged part 1 old=5-5 new=5-5 remove=    new add=    updated  
  staged part 2 old=8-8 new=8-7 remove=    after add=
  staged part 3 old=15-16 new=15-16 remove=\told\n\t\tinside add=\tlast\n\t  child
  staged text=...    before\n    old\n        inside\n    before\n    new\n...
  ```

  - Live parts now match the post-`apply_ranges` buffer.
  - Each staged hunk still uses the line numbers from the working copy immediately before that hunk. Hunk 1 starts at line 5, inside hunk 0's new lines 4-7. `proposal()` cannot place those overlapping intermediate ranges on the final buffer.

#### Debug code added

- Temporary `GLib.debug` in [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala) at the remote contextual check and the existing-file close check. Also after `apply_ranges()` in [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala), after staged paint in [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala), and before the staged save in [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala). Run with `--debug`. Remove after the cases pass.

### Proposed fix

#### ✔️ Phase 1 — Publish exact range edits to the plain source buffer

- **Keep the matcher and its failure behavior.**
  - Find all hunks against the working text in order and prepare the final indentation and line endings there.
  - Keep a separate `FileChange` for each resolved hunk using its existing `start`, `end`, and `replacement` fields. No new change class is needed.
  - Do not rerun the `SEARCH` match in the editor or call the legacy `apply_edit`, which re-normalizes indentation.
  - If any hunk fails, discard the prepared edits without touching the live buffer.
- **Apply the prepared edits together.**
  - Each range refers to the source as it stands immediately before that edit. This handles a later hunk that matches text inserted by an earlier hunk.
  - On GTK, use one user action with localized delete and insert calls. Keep the existing buffer and let GTK move marks with the text.
  - On a headless client, install the validated result once. There is no selection or mark state there.
  - Keep the existing `replace_text` path for explicit whole-file writes. No change to matching rules, the write RPC, or new-file streaming.

##### `libocfiles/FileBuffer.vala` — publish a batch of resolved changes

#### Add

Inside `FileBuffer`, immediately after `replace_text`, add the method both client buffer implementations use.

```vala
		/**
		 * Apply validated ranges to a buffer containing plain source text.
		 *
		 * Each range uses 1-based, end-exclusive LF line numbers in
		 * the source after the preceding edits.
		 *
		 * @param edits replacements in application order
		 * @param contents validated final text for the headless buffer
		 */
		public abstract void apply_ranges(Gee.List<FileChange> edits, string contents);
```

##### `libocfiles/FileChange.vala` — prepare and publish in `apply_changes`

#### Add

After `var contents = this.file.buffer.get_text();`, allocate the batch for the current block.

```vala
			var edits = new Gee.ArrayList<FileChange>();
```

#### Add

Immediately before the `contents = contents.substring(...)` assignment, capture the line range and the exact replacement in a separate `FileChange`.

```vala
				if (contents.substring(match_offset, end_offset - match_offset) != this.replacement) {
					edits.add(new FileChange(this.file) {
						start = this.start,
						end = this.end,
						replacement = this.replacement
					});
				}
```

#### Remove

At the end of `apply_changes`, after the unmatched `SEARCH` check:

```vala
			this.file.buffer.replace_text(contents);
```

#### Replace with

Publish only the validated edits. Leave the earlier whole-file branch alone.

```vala
			this.file.buffer.apply_ranges(edits, contents);
```

##### `liboccoder/GtkSourceFileBuffer.vala` — apply the batch in place

#### Add

After `replace_text`, add the range-based implementation. Find offsets by counting literal LF delimiters, as the matcher does. GTK's own line numbering also counts bare CR and Unicode paragraph separators. `delete` revalidates the start iterator for the following insert.

```vala
		/**
		 * Apply the exact range edits as one GTK user action.
		 *
		 * @param edits replacements in application order
		 * @param contents validated final text used by headless buffers
		 */
		public void apply_ranges(Gee.List<OLLMfiles.FileChange> edits, string contents)
		{
			if (edits.size == 0) {
				return;
			}
			this.begin_user_action();
			foreach (var edit in edits) {
				var end = Gtk.TextIter();
				this.get_start_iter(out end);
				var start = end;
				var lf = Gtk.TextIter();
				var after_lf = Gtk.TextIter();
				for (var line = 1; line < edit.end; line++) {
					if (line == edit.start) {
						start = end;
					}
					if (!end.forward_search("\n", Gtk.TextSearchFlags.TEXT_ONLY, out lf, out after_lf, null)) {
						this.get_end_iter(out end);
						break;
					}
					end = after_lf;
				}
				this.delete(ref start, ref end);
				this.insert(ref start, edit.replacement, -1);
			}
			this.end_user_action();
		}
```

##### `libocfiles/DummyFileBuffer.vala` — use the validated final text

#### Add

After `replace_text`, add the headless implementation of the same interface.

```vala
		/**
		 * Publish the validated result to the headless buffer.
		 *
		 * @param edits replacements already applied to the working copy
		 * @param contents validated final text
		 */
		public void apply_ranges(Gee.List<FileChange> edits, string contents)
		{
			this.replace_text(contents);
		}
```

#### Phase 2 — Apply source ranges while the review stays painted

- **Stay inside the file-approval and editing specs.**
  - Spec **2.3**: match and save without red review-only lines; if the path is the open file, apply each successful closed block to that buffer and show staged add and remove blocks.
  - Spec **2.4**: a live-write notification must not replace the live buffer with a disk read-back.
  - Spec **3.1**: refreshing the same review preserves the hunk and scroll.
  - Spec **3.2**: update the changed span without rereading and replacing the entire buffer just to remove highlights.
- **Keep `contents()` as the source-text getter.**
  - GTK `contents()` keeps skipping `diff-remove` lines while building the string.
  - A `contents()` call leaves the painted review, selection, and marks in the buffer.
  - [`ReviewBar`](../../liboccoder/Diff/ReviewBar.vala) restore compare, [`File.read`](../../libocfiles/File.vala), [`save_file`](../../liboccoder/SourceView.vala), and [`Stream.flush`](../../liboctools/EditMode/Stream.vala) keep their current getter reads.
- **Apply the Phase 1 ranges on source line numbers.**
  - Stop `apply_action()` from `replace_text(before)` when the painted buffer differs from `contents()`.
  - GTK `apply_ranges()` skips `diff-remove` lines while counting LF source lines, then deletes and inserts on those source spans.
  - Headless `apply_ranges()` stays the validated `replace_text`.
- **Repaint staged hunks on the same buffer.**
  - Unpainted `ChangeView.proposal()` still splits `get_text()`, so ordinary review paint keeps the current trailing-newline lines.
  - When the buffer still holds `diff-remove` lines, `proposal()` splits the kept source lines, including a trailing empty line when that source ends with a newline.
  - After `apply_ranges()`, the live buffer is the new source. Filled `change_view.parts` still describe the previous paint, so `apply_staged_edits()` rebuilds those parts from the live buffer, then `apply()` takes `apply_parts`.
  - Staged hunks are folded onto the final buffer. A later hunk that lands inside an earlier hunk merges into that hunk. `hunk_add` is then read from the live `contents()` lines.
  - While `pending_update` is true, `show_pending_diff()` does not clear parts and does not `File.read` the live buffer.
- **Verify the open review path.**
  - Open the file in `SourceView`, paint a pending hunk, keep a selection outside that hunk, then run SEARCH/REPLACE.
  - After the write, `contents()` is the staged source, the unrelated selection stays on its text, and a `contents()` read still leaves red review lines in `get_text()`.
  - Keep the existing late-hunk failure, CRLF, and unterminated EOF coverage.

##### `libocfiles/FileBuffer.vala` — `apply_ranges` counts source lines

#### Remove

The current `apply_ranges` docblock that assumes a plain source buffer:

```vala
		/**
		 * Apply validated ranges to a buffer containing plain source text.
		 *
		 * Each range uses 1-based, end-exclusive LF line numbers in
		 * the source after the preceding edits.
		 *
		 * @param edits replacements in application order
		 * @param contents validated final text for the headless buffer
		 */
		public abstract void apply_ranges(Gee.List<FileChange> edits, string contents);
```

#### Replace with

Ranges stay source LF lines. A GTK buffer may still hold painted review lines.

```vala
		/**
		 * Apply validated ranges to the file buffer.
		 *
		 * Each range uses 1-based, end-exclusive LF line numbers in
		 * the source after the preceding edits. A GTK buffer skips
		 * ''diff-remove'' lines while counting those source lines.
		 *
		 * @param edits replacements in application order
		 * @param contents validated final text for the headless buffer
		 */
		public abstract void apply_ranges(Gee.List<FileChange> edits, string contents);
```

##### `liboccoder/GtkSourceFileBuffer.vala` — `apply_ranges` skips red review lines

#### Remove

The Phase 1 GTK body that counts every LF line in the live buffer:

```vala
		public void apply_ranges(Gee.List<OLLMfiles.FileChange> edits, string contents)
		{
			if (edits.size == 0) {
				return;
			}
			this.begin_user_action();
			foreach (var edit in edits) {
				var end = Gtk.TextIter();
				this.get_start_iter(out end);
				var start = end;
				var lf = Gtk.TextIter();
				var after_lf = Gtk.TextIter();
				for (var line = 1; line < edit.end; line++) {
					if (line == edit.start) {
						start = end;
					}
					if (!end.forward_search("\n", Gtk.TextSearchFlags.TEXT_ONLY, out lf, out after_lf, null)) {
						this.get_end_iter(out end);
						break;
					}
					end = after_lf;
				}
				this.delete(ref start, ref end);
				this.insert(ref start, edit.replacement, -1);
			}
			this.end_user_action();
		}
```

#### Replace with

Count only source lines. Leave red review lines in the buffer. Keep the same LF search and user action.

```vala
		public void apply_ranges(Gee.List<OLLMfiles.FileChange> edits, string contents)
		{
			if (edits.size == 0) {
				return;
			}
			var remove_tag = this.tag_table.lookup("diff-remove");
			this.begin_user_action();
			foreach (var edit in edits) {
				var end = Gtk.TextIter();
				this.get_start_iter(out end);
				var start = end;
				var lf = Gtk.TextIter();
				var after_lf = Gtk.TextIter();
				var line = 1;
				while (line < edit.end) {
					if (remove_tag != null && end.has_tag(remove_tag)) {
						if (!end.forward_search("\n", Gtk.TextSearchFlags.TEXT_ONLY, out lf, out after_lf, null)) {
							this.get_end_iter(out end);
							break;
						}
						end = after_lf;
						continue;
					}
					if (line == edit.start) {
						start = end;
					}
					if (!end.forward_search("\n", Gtk.TextSearchFlags.TEXT_ONLY, out lf, out after_lf, null)) {
						this.get_end_iter(out end);
						break;
					}
					end = after_lf;
					line++;
				}
				this.delete(ref start, ref end);
				this.insert(ref start, edit.replacement, -1);
			}
			this.end_user_action();
		}
```

##### `liboctools/EditMode/Tool.vala` — `apply_action()` keeps the painted buffer

#### Remove

The open-file reset that replaces the buffer when review paint makes `get_text()` differ from `contents()`:

```vala
				file.pending_update = true;
				if (file.buffer.get_text() != before) {
					file.buffer.replace_text(before);
				}
				if (edit.edits.size == 0) {
```

#### Replace with

Mark the pending update, then keep the existing empty-edit and `apply_ranges` branches.

```vala
				file.pending_update = true;
				if (edit.edits.size == 0) {
```

##### `liboccoder/ChangeView.vala` — `proposal()` keeps unpainted `get_text()` lines

#### Remove

The proposal split that always uses the live buffer text:

```vala
			var next = new ChangeView(null);
			var lines = file.buffer.get_text().split("\n");
```

#### Replace with

Unpainted review keeps `get_text()`. A painted buffer builds the same source lines SEARCH matches, and keeps a trailing empty line when that source ends with a newline. GTK `contents()` drops that trailing newline, so this path does not call it.

```vala
			var next = new ChangeView(null);
			var file_text = file.buffer.get_text();
			var gtk = (GtkSource.Buffer) file.buffer;
			var remove_tag = gtk.tag_table.lookup("diff-remove");
			if (remove_tag != null) {
				var painted = false;
				Gtk.TextIter scan;
				gtk.get_start_iter(out scan);
				while (!scan.is_end()) {
					if (scan.has_tag(remove_tag)) {
						painted = true;
						break;
					}
					if (!scan.forward_line()) {
						break;
					}
				}
				if (painted) {
					var kept = new GLib.StringBuilder();
					Gtk.TextIter cursor;
					gtk.get_start_iter(out cursor);
					while (!cursor.is_end()) {
						var line_end = cursor;
						if (!line_end.ends_line()) {
							line_end.forward_to_line_end();
						}
						if (cursor.has_tag(remove_tag)) {
							if (!cursor.forward_line()) {
								break;
							}
							continue;
						}
						if (kept.len > 0) {
							kept.append_c('\n');
						}
						kept.append(gtk.get_text(cursor, line_end, false));
						if (!cursor.forward_line()) {
							break;
						}
					}
					file_text = kept.str;
				}
			}
			var lines = file_text.split("\n");
```

##### `liboccoder/SourceView.vala` — `apply_staged_edits()` rebuilds parts from the live buffer

#### Remove

The staged paint that clears parts and takes the `set_text` path:

```vala
				file.staged_parts = parts;
				this.change_view.parts.clear();
				this.change_view.empty = true;
				var proposal = this.change_view.proposal(file, parts);
				this.change_view.apply(proposal);
```

#### Replace with

Fold overlapping staged hunks onto the final buffer, rebuild filled parts from that live buffer after `apply_ranges()`, then let `apply()` update the changed spans. An empty part list still takes the first-paint `set_text` path.

```vala
				var folded = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
				foreach (var inc in parts) {
					var at = inc.new_line_start;
					var old_n = inc.old_line_end < inc.old_line_start ? 0 :
						(inc.old_line_end - inc.old_line_start + 1);
					var new_n = inc.new_line_end < inc.new_line_start ? 0 :
						(inc.new_line_end - inc.new_line_start + 1);
					var merged = inc;
					var hit = false;
					for (var i = folded.size - 1; i >= 0; i--) {
						var cur = folded.get(i);
						var cur_n = cur.new_line_end < cur.new_line_start ? 0 :
							(cur.new_line_end - cur.new_line_start + 1);
						if (cur.new_line_start >= at + old_n || at >= cur.new_line_start + cur_n) {
							if (cur.new_line_start >= at + old_n) {
								var delta = new_n - old_n;
								cur.new_line_start += delta;
								cur.new_line_end += delta;
								cur.old_line_start += delta;
								cur.old_line_end += delta;
							}
							continue;
						}
						hit = true;
						var union_start = int.min(cur.new_line_start, at);
						var union_end = int.max(cur.new_line_start + cur_n, at + old_n);
						var merged_new_n = union_end - union_start - old_n + new_n;
						merged = cur;
						merged.new_line_start = union_start;
						merged.new_line_end = merged_new_n < 1 ? (union_start - 1) :
							(union_start + merged_new_n - 1);
						if (!(at >= cur.new_line_start && at + old_n <= cur.new_line_start + cur_n)) {
							if (at < cur.new_line_start && inc.hunk_remove != "") {
								merged.hunk_remove = inc.hunk_remove +
									(cur.hunk_remove == "" ? "" : "\n" + cur.hunk_remove);
							}
							if (at + old_n > cur.new_line_start + cur_n && inc.hunk_remove != "") {
								merged.hunk_remove = merged.hunk_remove == "" ? inc.hunk_remove :
									merged.hunk_remove + "\n" + inc.hunk_remove;
							}
						}
						folded.remove_at(i);
					}
					if (hit) {
						merged.update_sum();
					}
					folded.add(merged);
				}
				folded.sort((a, b) => {
					return a.new_line_start - b.new_line_start;
				});
				parts = folded;
				var live_lines = file.buffer.contents().split("\n");
				for (var i = 0; i < parts.size; i++) {
					if (parts.get(i).new_line_end < parts.get(i).new_line_start) {
						parts.get(i).hunk_add = "";
						parts.get(i).update_sum();
						continue;
					}
					if (parts.get(i).new_line_start < 1 ||
						parts.get(i).new_line_end > live_lines.length) {
						continue;
					}
					parts.get(i).hunk_add = string.joinv("\n",
						live_lines[parts.get(i).new_line_start - 1:parts.get(i).new_line_end]);
					parts.get(i).update_sum();
				}
				file.staged_parts = parts;
				if (this.change_view.parts.size > 0) {
					var current = this.change_view.proposal(file,
						new Gee.ArrayList<OLLMfiles.FileDiffPart>());
					this.change_view.parts.clear();
					this.change_view.parts.add_all(current.parts);
				}
				var proposal = this.change_view.proposal(file, parts);
				this.change_view.apply(proposal);
```

##### `liboccoder/SourceView.vala` — `show_pending_diff()` keeps the live staged buffer

#### Remove

The refresh that always clears parts and reloads a painted file from the daemon:

```vala
				var repaint = this.change_view.parts.size > 0;
				this.change_view.parts.clear();
				this.change_view.empty = true;
				if (repaint && !this.deleted_banner.visible) {
					try {
						yield file.read();
					} catch (GLib.Error e) {
						GLib.warning(
							"Failed to reload file for diff repaint %s: %s",
							file.path, e.message);
						return;
					}
					if (this.current_file != file) {
						return;
					}
				}
```

#### Replace with

Ordinary refresh keeps the current clear-and-read path. A pending staged update keeps the live buffer and filled parts.

```vala
				var repaint = this.change_view.parts.size > 0;
				if (!file.pending_update) {
					this.change_view.parts.clear();
					this.change_view.empty = true;
				}
				if (repaint && !this.deleted_banner.visible && !file.pending_update) {
					try {
						yield file.read();
					} catch (GLib.Error e) {
						GLib.warning(
							"Failed to reload file for diff repaint %s: %s",
							file.path, e.message);
						return;
					}
					if (this.current_file != file) {
						return;
					}
				}
```

##### `tests/meson.build` — register the open-review write case

#### Remove

The current write-stream case list:

```meson
foreach path_case : ['fresh', 'deleted', 'existing', 'remote', 'remote-headless']
```

#### Replace with

Add the SourceView review case beside the existing remote cases.

```meson
foreach path_case : ['fresh', 'deleted', 'existing', 'remote', 'remote-headless', 'remote-review']
```

##### `tests/review-flow-test.vala` — open review, then SEARCH/REPLACE

#### Add

After the failed later hunk leaves `source` in the buffer, and before the successful contextual write, put LF source in the cached file, open that same `File` in `SourceView`, and paint the `    old` hunk. GTK line numbers count CR and U+2029, so this case uses LF text. The existing `remote` case keeps the CRLF coverage. The earlier `replace_text(source)` would wipe a paint done at the first daemon load.

Where: immediately after the failed-hunk check that ends with `"a failed later hunk published changes"`.

```vala
				if (path_case == "remote-review") {
					var review_source = source.replace("\r\n", "\n").replace("\r", "\n").replace("\u2029", "\n");
					this.bodies.set(path, review_source);
					file.buffer.replace_text(review_source);
					var hunk = this.hunk(1, "    old", "    old");
					hunk.old_line_start = 5;
					hunk.old_line_end = 5;
					hunk.new_line_start = 5;
					hunk.new_line_end = 5;
					this.pending.add(new OLLMfiles.FileWithHistory() {
						id = 1,
						path = path,
						last_change_type = "modified",
						approve_id = 1,
						reject_id = 1
					});
					this.parts.add(hunk);
					yield this.editor.open_file(file);
					yield this.settle();
					var buffer = (GtkSource.Buffer) file.buffer;
					var start = Gtk.TextIter();
					buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
						file.buffer.get_text().index_of("oldish")));
					var end = start;
					end.forward_chars("oldish".length);
					buffer.select_range(start, end);
					buffer.create_mark("untouched", start, true);
					tool.capture.turn_done = true;
				}
```

#### Remove

The shared remote success check that requires the painted buffer text to equal the source:

```vala
				this.check(command_line, this.writes == 1 && this.bodies.get(path) == expected &&
					file.buffer.get_text() == expected, path_case + ": wrong contextual replacement");
```

#### Replace with

`remote` and `remote-headless` still compare `get_text()` to the CR `expected`. `remote-review` compares `contents()` and the saved body to that same text after GTK line separators become LF.

```vala
				var shown = file.buffer.get_text();
				if (path_case == "remote-review") {
					shown = file.buffer.contents();
					expected = expected.replace("\r\n", "\n").replace("\r", "\n").replace("\u2029", "\n");
				}
				this.check(command_line, this.writes == 1 && this.bodies.get(path) == expected &&
					shown == expected, path_case + ": wrong contextual replacement");
```

#### Add

After the existing remote selection and mark checks, assert the review case kept the unrelated selection and that a `contents()` read left the painted buffer unchanged.

Where: immediately after the `if (path_case == "remote")` mark check that ends with `"Hunks moved an unrelated mark off its text"`.

```vala
				if (path_case == "remote-review") {
					var painted = file.buffer.get_text();
					this.check(command_line, file.buffer.contents() == expected,
						"Review write left the wrong source text");
					this.check(command_line, file.buffer.get_text() == painted,
						"contents() changed the painted review buffer");
					var buffer = (GtkSource.Buffer) file.buffer;
					var start = Gtk.TextIter();
					var end = Gtk.TextIter();
					this.check(command_line, buffer.get_selection_bounds(out start, out end) &&
						buffer.get_text(start, end, true) == "oldish",
						"Review write cleared an unrelated selection");
				}
```

### LLM

- ℹ️ Related: [approval/review flow §2.3–2.4](../specifications/file-02-agent-editing-flow.md#23-existing-files-and-edits-outside-the-stream), [§3.1–3.2](../specifications/file-03-approval-and-rejection.md#31-open-a-file-for-review), and [incremental review repaint constraints](2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).
- ℹ️ The previous [matching fix](done/2026-12-05-FIXED-write-search-replace-matching.md) moved validation to a working copy to prevent partial edits. This report keeps that guarantee and addresses the way successful edits reach the editor.
- ✔️ Phase 1 applied as approved. No changes were made to the review repaint, save timing, or notification flow.
- ℹ️ The new GTK regression reproduced the selection loss before the fix. It covers the Write tool and a GtkSource file buffer, not the open `SourceView` review repaint.
- ℹ️ The range change passed all seven targeted review and write-stream tests, including the new selection and mark assertions. Valadoc built.
- ℹ️ A follow-up GtkSource probe verified ordered line ranges with CRLF, UTF-8, bare CR, Unicode paragraph separators, and an unterminated final line.
- ℹ️ 2026-12-19 session `17-55-59` on `gtktest1/testing_file.txt`: a SEARCH/REPLACE delete reported applied, then saved the wrong lines while the review bar stayed on one hunk.
- 🚫 Do not add `plain()`. `contents()` is already the source text.
- 🚫 Do not make GTK `contents()` delete `diff-remove` lines or clear review tags. That getter is used by matching, save, `ReviewBar` restore compare, and `Stream.flush`. Mutating it unpaints the editor on an ordinary read.
- 🚫 Do not change [`File.read`](../../libocfiles/File.vala) to skip `replace_text`, and do not change [`GtkSourceFileBuffer.sync_to_file`](../../liboccoder/GtkSourceFileBuffer.vala) or [`save_file`](../../liboccoder/SourceView.vala) as part of this phase. Those paths are outside the remaining SEARCH/REPLACE range bug.
- 🚫 Do not weaken the headless write-stream check, stub `File.read` from local disk, or add `turn_done` to the existing `remote` case as a silent test rewrite.
- ℹ️ The rejected mutating Phase 2 apply is reverted. Product files for this bug match HEAD except the unrelated Tool prompt sentence, which stays.
- ℹ️ GTK `apply_ranges` still counts literal LF delimiters. Skipping `diff-remove` uses the same tag `contents()` already skips.
- ℹ️ `proposal()` currently splits `get_text()`. Unpainted review keeps that split. A painted buffer must split the kept source lines, or red lines shift the unchanged-run line numbers.
- 🚫 Do not switch ordinary `proposal()` to GTK `contents()`. That getter drops a trailing newline, and unpainted review currently splits `get_text()`.
- ℹ️ The first Phase 2 draft set `turn_done` for every remote case and opened `remote-review` before `replace_text(source)`. That would rewrite the existing remote tests and wipe the review paint.
- ℹ️ Empty `change_view.parts` still takes the first-paint `set_text` path in `ChangeView.apply()`. Filled parts take `apply_parts`. After `apply_ranges()`, those filled parts must be rebuilt from the live buffer, or `apply_parts` edits against the previous paint.
- ℹ️ Ordinary `show_pending_diff()` refresh still clears parts and `File.read`s a painted file. Only `pending_update` keeps the live staged buffer.
- ℹ️ The new `remote-review` case opens `SourceView` after the CRLF source is in the buffer, paints the `    old` hunk, and sets `turn_done` only for that case. Existing `remote` and `remote-headless` cases stay as they are.
- ℹ️ Apply of the approved Phase 2 fence failed to compile: `proposal()` already declares `var text` for an accepted hunk later in the same method. The source-text local is `file_text`.
- ℹ️ The first `remote-review` fence opened `new OLLMfiles.File` with the same path. That is a different instance from the tool's cached `file`, so `apply_action()` skipped the open-buffer update. The case now opens that cached `file`.
- ℹ️ GTK `contents()` and the staged save use LF line separators. `remote-review` compares against `expected` after CR, CRLF, and U+2029 become LF. `remote` still compares `get_text()` to the original CR `expected`.
- ℹ️ Review paint tags GTK lines. A CR/U+2029 prefix makes hunk line 3 land on `paragraph`, so `contents()` is no longer the SEARCH source. `remote-review` loads LF source and paints `    old` at line 5. `remote` keeps the CRLF buffer.
- ℹ️ `test-review-flow` still expects auto-advance from `pending-a` to `pending-b`. Spec **4.1** stays on the reviewed file. HEAD `SourceView` already keeps that stay path. This phase does not change follow.
- ℹ️ `existing`, `remote`, and `remote-headless` still never set `turn_done`, so `flush()` does not save. HEAD tests have the same gap. Do not add `turn_done` to those cases here.
- ⏳ Phase 2 product fences are in the tree. The `remote-review` test fence is being corrected, then the write-stream cases are rerun.
