# Save existing-file `<<write>>` edits at the response boundary
**Status:** ⏳

### User decisions required

- ✔️ Phase 1 approved and applied. Where this report and spec 2 disagree, the proposal follows the spec.
- 💩 Approve **Proposed fix → Phase 2** and **Phase 3** before applying them.

### User reported

- 🔷 “We can apply them to the buffers and save them after the end of the LLM process. […] It needs to be able to save them as a set before the next turn of the LLM.”
- 🔷 “Nothing should ever read from the local file system. It should always go through the file daemon.”

### Success scenario

- One model response can stage edits to several existing files without opening their tabs.
- Later blocks for the same path see that response's earlier staged edits.
- The client saves each successful file's final text through the daemon once.
- Tool calls that may read the changed files and the next model request wait for the save results.
- Accept and Reject while a file is only staged stay on the client until that file's save succeeds, then those decisions are sent.
- The open file shows the staged add and remove blocks before the server has a history row for this response.
- SEARCH and the saved text use the file text, not red review-only lines.

### Current behavior

- Phase 1 is applied. A successful existing-file block updates the working copy and, when that file is open, the editor. It does not `rpc_write`.
- The model reply still goes out when the counted edits finish. That reply clears the working copy. The daemon does not get these edits until Phase 2. A manual save of the open file can still persist it.
- Closed files staged in the same response are not written. Clearing the working copy at the reply drops them.
- New-file streaming is outside this report's scope.

### Codebase observed behavior

- [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala) saves each successful closed block separately.
- [`liboctools/EditMode/Request.vala`](../../liboctools/EditMode/Request.vala) waits for counted edits before its summary, then schedules a separate model request on idle.
- [`libollmchat/Call/ChatBase.vala`](../../libollmchat/Call/ChatBase.vala) can run tool calls and continue without awaiting the stream listener.
- [`liboccoder/AgentPi/PendingMessage.vala`](../../liboccoder/AgentPi/PendingMessage.vala) can send queued messages after the current call returns.
- [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) inserts old, red lines into the editor buffer when painting pending review.
  - [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) filters those lines when saving from the editor.
- [`libocfiles/File.vala`](../../libocfiles/File.vala) sends the resulting text via `File.rpc_write`, without the source version the hunks matched.
  - [`ollmfilesd/File.vala`](../../ollmfilesd/File.vala) records review history and saves one path at a time.

### Debugging

#### Current debug output

None yet.

#### Debug code added

None.

### Proposed fix

- Spec 2 is the source for this section.
  - An earlier draft said to keep the staged text off the open editor.
  - Spec 2.3 applies each successful closed block to the open buffer immediately.
  - The save still waits until the response ends.
  - A failed block still does not touch the buffer. `apply_changes` already returns before `apply_ranges` when a hunk does not match.
- New-file streaming (**2.2**) stays as it is. `Stream` still `rpc_write`s a missing path as the chunks arrive and does not call `apply_action` for that closer.
- Each successful existing file is saved on its own. A failed path is reported and skipped. Other paths from the same response still save.

### ✔️ Phase 1 — Working copy, then the open buffer

- [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala)
  - One map, `staged`, path to the clean working text for this response.
  - One map, `baseline`, path to that text as it was when the path was first staged. This is the start of the working copy, used to paint the pending review. It is not a second edited copy.
- [`libocfiles/File.vala`](../../libocfiles/File.vala) — `pending_update`
  - True only while this response has staged the open file and the end save has not finished.
- [`libocfiles/FileBuffer.vala`](../../libocfiles/FileBuffer.vala) — `contents()`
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

On [`liboccoder/GtkSourceFileBuffer.vala`](../../liboccoder/GtkSourceFileBuffer.vala), the same line walk as `SourceView.save_file`, returning the kept text.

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

On [`libocfiles/DummyFileBuffer.vala`](../../libocfiles/DummyFileBuffer.vala):

```vala
		/**
		 * {@inheritDoc}
		 */
		public string contents()
		{
			return this.get_text();
		}
```

- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `save_file()` uses `contents()` for the bytes it writes, then keeps the existing `set_text` and `sync_to_file` calls.
- [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala)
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
- [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala) `apply_action()`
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

- [`libocfiles/ProjectManager.vala`](../../libocfiles/ProjectManager.vala) — signal `file_staged(File file)`, same shape as `file_writing`.
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) listens to `file_staged`.
  - The open file stays open. Do not `File.read`.
  - Append one local `FileDiffPart` per hunk in `edit.edits` (`id` 0, `hunk_remove` from `removed`, `hunk_add` from `replacement`) and paint with the existing review path.
  - Line numbers are that hunk's `start` / `end` in the clean buffer. `ChangeView.proposal` reads that buffer before red lines are painted, so the numbers are not shifted by red lines.
  - A failed block adds no part.

### Phase 2 — One save when the response ends

- The plan names `Stream.flush()`. `toolsReply` and the no-tool continuation both have to run it, once.
- [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) `flush()`
  - If a flush is already running, wait for it and return.
  - Wait until `applying` is 0.
  - For each `staged` path, `rpc_write` that string. Pass the string. Do not let `rpc_write` read `buffer.get_text()`, because the open buffer may contain red lines.
  - A failed path is recorded on that file's `FileChange` and the loop continues.
  - Then run phase 3 for each file with `pending_update`.
  - Clear `staged` and `baseline`.
  - When the response is done and it has no tool calls, call `send_response()`, then clear `changes`, restart the parser, and clear `turn_done`.
  - When it has tool calls, leave `changes` in place and return without `send_response()`. `toolsReply` reads that summary, then clears it.
- [`libollmchat/Call/ChatBase.vala`](../../libollmchat/Call/ChatBase.vala) `toolsReply()`
  - Before `execute_tools`, yield `flush()` on the `edit_mode` tool's `capture` when that tool is present.
  - Tool reads then see the saved files.
  - The write summary is added to the messages this method already sends. It does not also call `send_response`.
- [`liboctools/EditMode/Request.vala`](../../liboctools/EditMode/Request.vala) and the `applying == 0` tails in `Tool.apply_action`
  - Call `flush()` and do not call `send_response()` themselves.
  - `flush()` sends the summary when there are no tool calls.

#### Remove

```vala
				tool.capture.send_response();
				tool.capture.changes.clear();
				tool.capture.parser.start();
				tool.capture.turn_done = false;
				this.message_completed = false;
```

#### Replace with

```vala
				tool.capture.flush.begin();
```
- [`liboccoder/AgentPi/PendingMessage.vala`](../../liboccoder/AgentPi/PendingMessage.vala) already calls `toolsReply`, so it waits at the same place.

### Phase 3 — Accept and Reject stay local until the save

- [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) `send_part()` and `decide_file()`
  - When `current_file.pending_update` is true, set `accepted` on the local part and return.
  - Do not call `FileDiffPart.apply` or `FileHistory.decide`.
- `flush()`, after that path's `rpc_write` succeeds
  - Refresh the queue.
  - Load `FileHistory.parts` for the history row this save just created.
  - For each local part with `accepted != 0`, call `FileDiffPart.apply` on the server part at the same index.
  - If the local list and the server list differ in length, record an error for that path and do not send a decision.
  - Clear `pending_update` after the decisions are sent or that error is recorded.

### LLM

- ℹ️ Split from the completed [SEARCH/REPLACE matching fix](done/2026-12-05-FIXED-write-search-replace-matching.md).
- ℹ️ Spec 2: [`docs/specifications/file-02-agent-editing-flow.md`](../specifications/file-02-agent-editing-flow.md). Gap list: [agent editing does not match spec 2](2026-12-12-ISSUE-agent-editing-flow-spec-mismatches.md). This feature stays the **2.3** save owner. **2.4** follow and live read-back stay in that gap list.
- 🚫 Dropped "keep staging separate from the live editor". Spec 2.3 updates the open buffer on each successful block.
- ℹ️ `contents()`, `flush()`, and `file_staged` are named here so the implementation can add them.
- ✔️ Phase 1 applied. `apply_action` no longer calls `rpc_write`. The open buffer shows the staged text. The daemon does not have it until Phase 2. `flush()` in this phase only sends the model reply and clears `staged`, `baseline`, `pending_update`, and `staged_edits`.
- ℹ️ `from_source` marks a staged match even when the file text is empty. `source_text != ""` cannot tell an empty file from unset.
- ℹ️ `read_async()` throws. `apply_action` catches that, records the edit, and calls `flush()` when the turn is already done.
- ℹ️ `send_response()` clears the working copy on every path that actually replies, including `watch_actions`, so the next response does not match stale staged text. Phase 2 has to apply local Accept and Reject before that clear. The painted parts use `id` 0, so Accept and Reject still call the server and can fail until Phase 3.
- ℹ️ A whole-file block clears `staged_edits` before it paints. Earlier hunks from this response do not stay on a buffer that was just replaced.
- ℹ️ Hunks for the open file are kept on `File.staged_edits` because `file_staged` does not carry them. `ChangeView.parts` is cleared before `proposal` so a later block is not painted with `apply_parts` on a buffer just reset to clean text.
- ℹ️ `rpc_write` still replies `msg = "ok"` and does not return the new history id. Phase 3 loads the new row from the queue refresh after the save.
- 💩 Verify red review-only lines, unsaved editor text included in the same end save, and repeated blocks for one path.
- 💩 Verify a failed hunk leaves the open buffer and the working copy unchanged.
- 💩 Verify delayed and failed writes for several paths, with a tool call and a queued next model turn that must both wait for the results.
