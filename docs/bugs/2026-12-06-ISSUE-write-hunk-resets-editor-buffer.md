# SEARCH/REPLACE resets the whole editor buffer
**Status:** ⏳

### User decisions required

None.

### User reported

- 🔷 “It looks suspiciously like we are taking the whole contents and then updating all of the contents, rather than finding the contents of the buffer and replacing that specific bit in the buffer.”
- 🔷 “That is not how you would do it. It would be a massive UI problem.”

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

### Current behavior

- **Focused reproduction before the range update**
  - Select text outside two edited ranges and put a named mark at that selection.
  - Replace the entire GtkSource buffer with the edited text.
  - The selection disappears and the mark moves to offset zero, even though its text has not changed.

### Codebase observed behavior

- **The matcher already finds the exact range** — [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala) splices each match into a working copy. A later hunk can match text from an earlier one.
  - Before phase 1, a successful batch published by calling `this.file.buffer.replace_text(contents)` rather than updating the matched ranges.
- **An existing type already carries the range** — [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala) has `start`, `end`, and `replacement`. The coordinates are 1-based lines with an exclusive end.
  - [`libocfiles/FileChangePart.vala`](../../libocfiles/FileChangePart.vala) holds a parsed row before it has a location. [`libocfiles/FileDiffPart.vala`](../../libocfiles/FileDiffPart.vala) represents a review hunk with old and new ranges and approval state.
- **Publishing resets the editor** — [`liboccoder/GtkSourceFileBuffer.vala`](../../liboccoder/GtkSourceFileBuffer.vala) implements `replace_text` by assigning `this.text = contents`.
- **Review can reset it again** — [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) can call `File.read` on project invalidation and on a pending-diff repaint.
  - [`libocfiles/File.vala`](../../libocfiles/File.vala) publishes a `File.read` reply with `replace_text`.
  - [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) inserts removed lines into the editor buffer. Its initial paint uses `set_text`; its `apply_parts` path edits ranges.
  - [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) attaches `file.buffer` to the editor on open. The write handler must not assume that this buffer contains only source text while pending review is painted into it.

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

#### Debug code added

None. The probe used GtkSource directly without changing product code.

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

#### Phase 2 — Keep the range update intact through save and review refresh

- **Use the source text, not the painted review.**
  - Coordinate with the [existing-file staging report](done/2026-12-06-FIXED-write-save-at-response-boundary.md). Give the writer a plain source buffer even when the editor displays red removal lines.
  - If an inline review is showing, update the displayed spans through `ChangeView` against the new source and review parts. Do not apply plain-source offsets to a buffer that includes red lines.
- **Distinguish a local save from an external edit.**
  - Refresh review data after a local save. Do not read the same text back into the live editor or force `ChangeView` onto its full-reset path.
  - Do not suppress external edits. The notification is project-wide, so its project path alone cannot identify a local save or prove that the file contents are unchanged.
  - Keep the Write tool responsible for saving its edit. GTK user-action grouping does not suppress `notify::modified`, which `SourceView` uses to schedule an editor save.
- **Verify the full route before calling it fixed.**
  - Test a selection between two edits in the real `SourceView`, through the write reply and review refresh.
  - Repeat with an active review and a removed line that would otherwise introduce a false `SEARCH` match.
  - Keep the existing late-hunk failure, CRLF, and unterminated EOF coverage.
  - Phase 1 covers publishing into the source buffer. The review and save integration still needs a concrete proposal before the full UI fix can be applied.

### LLM

- ℹ️ Related: [approval/review flow §2.3–2.4](../specifications/file-02-agent-editing-flow.md#23-existing-files-and-edits-outside-the-stream) and [incremental review repaint constraints](2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).
- ℹ️ The previous [matching fix](done/2026-12-05-FIXED-write-search-replace-matching.md) moved validation to a working copy to prevent partial edits. This report keeps that guarantee and addresses the way successful edits reach the editor.
- ✔️ Phase 1 applied as approved. No changes were made to the review repaint, save timing, or notification flow.
- ℹ️ The new GTK regression reproduced the selection loss before the fix. It covers the Write tool and a GtkSource file buffer, not the open `SourceView` review repaint.
- ℹ️ The range change passed all seven targeted review and write-stream tests, including the new selection and mark assertions. Valadoc built.
- ℹ️ A follow-up GtkSource probe verified ordered line ranges with CRLF, UTF-8, bare CR, Unicode paragraph separators, and an unterminated final line.
