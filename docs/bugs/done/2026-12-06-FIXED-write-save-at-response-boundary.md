# Stage existing-file edits in a working copy and the open buffer
**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 “We can apply them to the buffers and save them after the end of the LLM process. […] It needs to be able to save them as a set before the next turn of the LLM.”
- 🔷 “Nothing should ever read from the local file system. It should always go through the file daemon.”

### Success scenario

- One model response can stage edits to several existing files without opening their tabs.
- Later blocks for the same path see that response's earlier staged edits.
- The open file shows the staged add and remove blocks before the server has a history row for this response.
- SEARCH uses the file text, not red review-only lines.
- A failed hunk leaves the open buffer and the working copy unchanged.

### Current behavior

- A successful existing-file block updates the working copy and, when that file is open, the editor.
- That block does not `rpc_write`.
- The model reply still goes out when the counted edits finish, and that reply clears the working copy.
- A manual save of the open file can still persist it.
- New-file streaming is outside this report.

### Codebase observed behavior

- [`liboctools/EditMode/Tool.vala`](../../../liboctools/EditMode/Tool.vala) `apply_action()` matches `contents()`, stores the result on `Stream.staged`, and updates the open buffer. It does not call `rpc_write`.
- [`libocfiles/FileBuffer.vala`](../../../libocfiles/FileBuffer.vala) `contents()` is the match and save text. A GTK buffer skips `diff-remove` lines.
- [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) paints `file_staged` with local diff parts and uses `contents()` in `save_file()`.
- [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `flush()` sends the model reply. `send_response()` then clears `staged`, `baseline`, `pending_update`, and `staged_edits`.

### Debugging

#### Current debug output

None yet.

#### Debug code added

None.

### Proposed fix

- Spec 2.3 is the source for this section.
  - An earlier draft said to keep the staged text off the open editor.
  - Spec 2.3 applies each successful closed block to the open buffer immediately.
  - A failed block still does not touch the buffer. `apply_changes` already returns before `apply_ranges` when a hunk does not match.
- New-file streaming (**2.2**) stays as it is. `Stream` still `rpc_write`s a missing path as the chunks arrive and does not call `apply_action` for that closer.
- The daemon save, and Accept and Reject staying local until that save, are [a separate report](../2026-12-12-FEATURE-save-existing-files-at-response-end.md).

### ✔️ Phase 1 — Working copy, then the open buffer

- [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala)
  - One map, `staged`, path to the clean working text for this response.
  - One map, `baseline`, path to that text as it was when the path was first staged. This is the start of the working copy, used to paint the pending review. It is not a second edited copy.
- [`libocfiles/File.vala`](../../../libocfiles/File.vala) — `pending_update`
  - True while this response has staged the open file. Cleared when the model reply is sent. The end save is the other report.
- [`libocfiles/FileBuffer.vala`](../../../libocfiles/FileBuffer.vala) — `contents()`
  - The file text used for matching and saving.
  - Red review lines are left out.
  - Unsaved editor text is included.
  - The docblock says this, because the name does not.

#### Add

```vala
		/**
		 * File text for matching and saving.
		 *
		 * Red review lines are left out. Those lines are old text
		 * painted into the editor. They are not part of the file.
		 * {@link get_text} still returns the buffer with them included.
		 *
		 * Unsaved editor edits stay in. A GTK buffer skips every line
		 * tagged ''diff-remove''. A headless buffer returns
		 * {@link get_text}.
		 *
		 * @return file text with the red review lines removed
		 */
		public abstract string contents();
```

#### Add

On [`liboccoder/GtkSourceFileBuffer.vala`](../../../liboccoder/GtkSourceFileBuffer.vala), the same line walk as `SourceView.save_file`, returning the kept text.

```vala
		/**
		 * {@inheritDoc}
		 */
		public string contents()
		{
			var remove_tag = this.tag_table.lookup("diff-remove");
			var kept = new GLib.StringBuilder();
			Gtk.TextIter cursor;
			this.get_start_iter(out cursor);
			while (!cursor.is_end()) {
				var line_end = cursor;
				if (!line_end.ends_line()) {
					line_end.forward_to_line_end();
				}
				if (remove_tag != null && cursor.has_tag(remove_tag)) {
					if (!cursor.forward_line()) {
						break;
					}
					continue;
				}
				if (kept.len > 0) {
					kept.append_c('\n');
				}
				kept.append(((Gtk.TextBuffer) this).get_text(cursor, line_end, false));
				if (!cursor.forward_line()) {
					break;
				}
			}
			return kept.str;
		}
```

#### Add

On [`libocfiles/DummyFileBuffer.vala`](../../../libocfiles/DummyFileBuffer.vala):

```vala
		/**
		 * {@inheritDoc}
		 */
		public string contents()
		{
			return this.get_text();
		}
```

- [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `save_file()` uses `contents()` for the bytes it writes, then keeps the existing `set_text` and `sync_to_file` calls.
- [`libocfiles/FileChange.vala`](../../../libocfiles/FileChange.vala)
  - `source_text` is the clean text to match. When it is set, `apply_changes` writes the resulting text back into it and does not publish to the buffer.
  - `edits` keeps one `FileChange` per successful hunk, including `removed` (the matched lines).
  - A whole-file block (`parts.size == 0`) sets `source_text` to `replacement` and does not call `replace_text`.

#### Add

```vala
		public string source_text = "";

		public bool from_source = false;

		public string removed = "";

		public Gee.ArrayList<FileChange> edits {
			get; set; default = new Gee.ArrayList<FileChange>();
		}
```

#### Remove

```vala
			if (this.parts.size == 0) {
				this.file.buffer.replace_text(this.replacement);
				this.result = "applied";
				this.completed = true;
				return;
			}
```

#### Replace with

```vala
			if (this.parts.size == 0) {
				if (this.from_source) {
					this.source_text = this.replacement;
					this.result = "applied";
					this.completed = true;
					return;
				}
				this.file.buffer.replace_text(this.replacement);
				this.result = "applied";
				this.completed = true;
				return;
			}
```

#### Remove

```vala
			var contents = this.file.buffer.get_text();
```

#### Replace with

```vala
			var contents = this.from_source ? this.source_text : this.file.buffer.get_text();
```

#### Remove

```vala
			this.file.buffer.apply_ranges(edits, contents);
			this.result = "applied";
			this.completed = true;
```

#### Replace with

```vala
			if (this.from_source) {
				this.source_text = contents;
				this.edits = edits;
				this.result = "applied";
				this.completed = true;
				return;
			}
			this.file.buffer.apply_ranges(edits, contents);
			this.result = "applied";
			this.completed = true;
```

- When a hunk is recorded, set `removed` from the matched lines before the replacement is spliced in. Those are the red lines for that block.
- [`liboctools/EditMode/Tool.vala`](../../../liboctools/EditMode/Tool.vala) `apply_action()`
  - This method runs for an existing path. The new-file stream does not call it.
  - Seed `staged` and `baseline` from `contents()` on first touch. Load through `read_async()` when the buffer is not loaded.
  - Match against `staged`, then store the result back into `staged`.
  - Do not call `rpc_write` or `review_files.refresh` here.
  - When the path is the open file, mark `pending_update`, make the buffer the pre-block clean text if red lines are present, `apply_ranges` this block, then emit `file_staged`.

#### Remove

```vala
			yield edit.apply_changes();
			capture.changes.add(edit);
			if (edit.result != "applied") {
				capture.applying -= 1;
				if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
					capture.send_response();
					capture.changes.clear();
					capture.parser.start();
					capture.turn_done = false;
				}
				return;
			}
			file.is_need_approval = true;
			file.last_change_type = file.id > 0 ? "modified" : "added";
			try {
				yield file.rpc_write();
				if (file.last_change_type == "added" && file.id <= 0) {
					yield file.to_real();
				}
			} catch (GLib.Error e) {
				edit.result = "Error writing " + path + ": " + e.message;
				capture.applying -= 1;
				if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
					capture.send_response();
					capture.changes.clear();
					capture.parser.start();
					capture.turn_done = false;
				}
				return;
			}
			yield this.project_manager.review_files.refresh();
			this.change_done(path, edit);
```

#### Replace with

```vala
			var before = "";
			if (capture.staged.has_key(file.path)) {
				before = capture.staged.get(file.path);
			}
			if (!capture.staged.has_key(file.path)) {
				if (file.buffer == null || !file.buffer.is_loaded) {
					this.project_manager.buffer_provider.create_buffer(file);
					try {
						yield file.buffer.read_async();
					} catch (GLib.Error e) {
						edit.result = "Error loading " + path + ": " + e.message;
						capture.changes.add(edit);
						capture.applying -= 1;
						if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
							capture.flush.begin();
						}
						return;
					}
				}
				before = file.buffer.contents();
			}
			edit.from_source = true;
			edit.source_text = before;
			yield edit.apply_changes();
			capture.changes.add(edit);
			if (edit.result != "applied") {
				capture.applying -= 1;
				if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
					capture.flush.begin();
				}
				return;
			}
			if (!capture.baseline.has_key(file.path)) {
				capture.baseline.set(file.path, before);
			}
			capture.staged.set(file.path, edit.source_text);
			if (this.project_manager.active_file == file) {
				file.pending_update = true;
				if (file.buffer.get_text() != before) {
					file.buffer.replace_text(before);
				}
				if (edit.edits.size == 0) {
					file.staged_edits.clear();
					file.buffer.replace_text(edit.source_text);
				}
				if (edit.edits.size > 0) {
					file.buffer.apply_ranges(edit.edits, edit.source_text);
				}
				foreach (var hunk in edit.edits) {
					file.staged_edits.add(hunk);
				}
				this.project_manager.file_staged(file);
			}
			this.change_done(path, edit);
			capture.applying -= 1;
			if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
				capture.flush.begin();
			}
```

- [`libocfiles/ProjectManager.vala`](../../../libocfiles/ProjectManager.vala) — signal `file_staged(File file)`, same shape as `file_writing`.
- [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) listens to `file_staged`.
  - The open file stays open. Do not `File.read`.
  - Append one local `FileDiffPart` per hunk in `edit.edits` (`id` 0, `hunk_remove` from `removed`, `hunk_add` from `replacement`) and paint with the existing review path.
  - Line numbers are that hunk's `start` / `end` in the clean buffer. `ChangeView.proposal` reads that buffer before red lines are painted, so the numbers are not shifted by red lines.
  - A failed block adds no part.

### LLM

- ℹ️ Split from the completed [SEARCH/REPLACE matching fix](2026-12-05-FIXED-write-search-replace-matching.md).
- ℹ️ Spec 2: [`docs/specifications/file-02-agent-editing-flow.md`](../../specifications/file-02-agent-editing-flow.md). Gap list: [agent editing does not match spec 2](../2026-12-12-ISSUE-agent-editing-flow-spec-mismatches.md).
- ℹ️ The daemon save and local Accept/Reject are [save existing files at response end](../2026-12-12-FEATURE-save-existing-files-at-response-end.md). This report stops at the working copy and the open buffer.
- 🚫 Dropped "keep staging separate from the live editor". Spec 2.3 updates the open buffer on each successful block.
- ✅ Archived 2026-12-12. The active folder keeps the open save report. `apply_action` does not call `rpc_write`. The open buffer shows the staged text. `flush()` sends the model reply and clears `staged`, `baseline`, `pending_update`, and `staged_edits`. It does not save.
- ℹ️ `from_source` marks a staged match even when the file text is empty. `source_text != ""` cannot tell an empty file from unset.
- ℹ️ `read_async()` throws. `apply_action` catches that, records the edit, and calls `flush()` when the turn is already done.
- ℹ️ `send_response()` clears the working copy on every path that actually replies, including `watch_actions`, so the next response does not match stale staged text.
- ℹ️ A whole-file block clears `staged_edits` before it paints. Earlier hunks from this response do not stay on a buffer that was just replaced.
- ℹ️ Hunks for the open file are kept on `File.staged_edits` because `file_staged` does not carry them. `ChangeView.parts` is cleared before `proposal` so a later block is not painted with `apply_parts` on a buffer just reset to clean text.
- ℹ️ Painted parts use `id` 0. Accept and Reject still call the server.
