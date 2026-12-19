# Save existing-file edits once when the model response ends
**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 “We can apply them to the buffers and save them after the end of the LLM process. […] It needs to be able to save them as a set before the next turn of the LLM.”
- 🔷 “Nothing should ever read from the local file system. It should always go through the file daemon.”

### Success scenario

- The client saves each successful existing file's final text through the daemon once, when the model response ends.
- That save is one history row per path.
- A failed path is reported and skipped. Other paths from the same response still save.
- Tool calls that may read the changed files, and the next model request, wait for those save results.
- Files that were staged without being opened are saved too.
- Unsaved editor text is included in that same save.
- Accept and Reject while a file is only staged stay on the client until that file's save succeeds, then those decisions are sent.

### Current behavior

- A successful existing-file block still updates the working copy and, when that file is open, the editor.
- When the model response ends, each staged path is saved once through the daemon.
- The open file's save is `contents()`. Other staged paths save the staged string.
- The save starts from the edit stream when the response ends.
- `toolsReply` does not add a write summary. The reply is [who sends the write summary](done/2026-12-12-FIXED-write-summary-reply.md).
- Accept and Reject while `pending_update` is set stay on the client. After that path's save, decisions already marked are sent.

### Codebase observed behavior

- [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) `flush()` sends the model reply and does not `rpc_write`. `send_response()` clears `staged`, `baseline`, `pending_update`, and `staged_edits` before that reply.
- [`liboctools/EditMode/Request.vala`](../../liboctools/EditMode/Request.vala) calls `send_response()` when the response is done and `applying` is 0.
- [`libollmchat/Call/ChatBase.vala`](../../libollmchat/Call/ChatBase.vala) `toolsReply()` calls `execute_tools` as soon as the response is done and has tool calls. It does not call `flush()`.
- [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) `send_part()` calls `FileDiffPart.apply` and `decide_file()` calls `FileHistory.decide`.
- [`libocfiles/File.vala`](../../libocfiles/File.vala) `rpc_write()` with an empty content argument sends `buffer.get_text()`. The open buffer can contain red review lines.
- [`ollmfilesd/File.vala`](../../ollmfilesd/File.vala) records one history row per `rpc_write` and replies `msg = "ok"` without the new history id.

### Debugging

#### Current debug output

None yet.

#### Debug code added

None.

### Proposed fix

- The working copy and the open-buffer paint are already applied in [stage existing-file edits](done/2026-12-06-FIXED-write-save-at-response-boundary.md). This report starts from that code.
- Spec 2.3 is the source. Each successful existing file is saved on its own when the response ends.
- `libollmchat` cannot call `EditMode.Stream`. The reply that used `toolsReply` to yield the save was reverted. See [who sends the write summary](done/2026-12-12-FIXED-write-summary-reply.md).
- An open staged file saves `contents()`, so later editor typing is included and red review lines are not. Every other staged path saves the staged string.
- `rpc_write("")` currently substitutes `buffer.get_text()`. The save passes `fill_empty: false` so an empty file stays empty.
- `send_response()` currently clears the working copy. That clear moves into `flush()`, after the save and the local decisions.

### ✔️ Phase 1 — One save when the response ends

### `libocfiles/File.vala` — `rpc_write`: write an empty file when asked

**Why:** An empty staged string is a real file. The default still fills from the buffer for existing callers.

**Where:** `rpc_write` signature, its docblock, and the empty-content branch.

**Depends on:** none.

#### Remove

```vala
		 * ''base_type'': ''f'' file (default), ''d'' directory,
		 * ''fa'' symlink. Directories and symlinks use empty ''content'';
		 * symlinks set ''target''. Optional ''unix_mode'' applies rwx after
		 * the op.
		 *
		 * @return false when path is empty
		 * @throws GLib.Error if the RPC fails
		 */
		public async bool rpc_write(
			string content = "",
			string base_type = "f",
			string target = "",
			uint unix_mode = 0
		) throws GLib.Error
		{
			if (this.path.length == 0) {
				return false;
			}
			var write_content = content;
			if (write_content == "" && this.buffer != null && base_type == "f") {
				write_content = this.buffer.get_text();
			}
```

#### Replace with

```vala
		 * ''base_type'': ''f'' file (default), ''d'' directory,
		 * ''fa'' symlink. Directories and symlinks use empty ''content'';
		 * symlinks set ''target''. Optional ''unix_mode'' applies rwx after
		 * the op. ''fill_empty'' true copies the buffer when ''content''
		 * is empty. Pass false to write an empty file.
		 *
		 * @param fill_empty use the buffer when content is empty
		 * @return false when path is empty
		 * @throws GLib.Error if the RPC fails
		 */
		public async bool rpc_write(
			string content = "",
			string base_type = "f",
			string target = "",
			uint unix_mode = 0,
			bool fill_empty = true
		) throws GLib.Error
		{
			if (this.path.length == 0) {
				return false;
			}
			var write_content = content;
			if (fill_empty && write_content == "" && this.buffer != null && base_type == "f") {
				write_content = this.buffer.get_text();
			}
```

### `libocfiles/File.vala` — `staged_parts`: local hunks Accept can mark

**Why:** `flush()` is in `liboctools` and cannot see the review bar. The bar mutates these same objects.

**Where:** `File`, immediately after `staged_edits`.

**Depends on:** none.

#### Add

After the `staged_edits` property, before `rpc_register`. Holds the parts painted for this response.

```vala
		/**
		 * Local diff parts for the staged open file.
		 * Accept and Reject set {@link OLLMfiles.FileDiffPart.accepted}
		 * here until {@link OLLMtools.EditMode.Stream.flush} sends them.
		 */
		public Gee.ArrayList<FileDiffPart> staged_parts {
			get; set; default = new Gee.ArrayList<FileDiffPart>();
		}
```

### `liboccoder/SourceView.vala` — `file_staged`: keep that part list

**Why:** A later block rebuilds the parts. Accepted marks on the earlier parts have to survive.

**Where:** `file_staged` handler, after the hunk `foreach`, before `change_view.parts.clear()`.

**Depends on:** `staged_parts`.

#### Add

After `parts.add(part)` loop. Copies `accepted` by index, then stores the list the bar will mutate.

```vala
					for (var i = 0; i < parts.size; i++) {
						if (i >= file.staged_parts.size) {
							break;
						}
						parts.get(i).accepted = file.staged_parts.get(i).accepted;
					}
					file.staged_parts = parts;
```

### `libollmchat/Tool/BaseTool.vala` — `finish_writes()`

**Reverted.** Removed with the `toolsReply` summary. The fences below are what left the tree. The reply is [who sends the write summary](done/2026-12-12-FIXED-write-summary-reply.md).

**Why:** `toolsReply` has to wait for the save. It cannot name `EditMode.Stream`.

**Where:** `BaseTool`, after `system_message`.

**Depends on:** none.

#### Add

New virtual. Default returns an empty string.

```vala
		/**
		 * Finish work this tool still holds before other tools run.
		 *
		 * The default does nothing. Edit mode saves staged files
		 * and returns the write summary.
		 *
		 * @return text for this tool round, or an empty string
		 * @throws GLib.Error if the tool's finish step fails
		 */
		public virtual async string finish_writes() throws GLib.Error
		{
			return "";
		}
```

### `liboctools/EditMode/Tool.vala` — override `finish_writes()`, and stop the load-error tail sending early

**Reverted** the `finish_writes` override and `have_capture`. The load-error tail still calls `flush()`. The reply is [who sends the write summary](done/2026-12-12-FIXED-write-summary-reply.md).

**Why:** The override is what `toolsReply` yields. The load-error tail still calls `send_response()`, which would reply before the save.

**Where:** `capture` property, and the `fetch_file` catch that calls `send_response()`.

**Depends on:** `BaseTool.finish_writes`, `Stream.flush`.

#### Add

On the `capture` property, set when `Request.with_manager` builds the stream. `finish_writes` uses it so an edit tool that never started does not touch a null stream.

```vala
		public bool have_capture = false;

		/**
		 * {@inheritDoc}
		 */
		public override async string finish_writes() throws GLib.Error
		{
			if (!this.have_capture) {
				return "";
			}
			return yield this.capture.flush();
		}
```

#### Remove

```vala
			tool.capture = new Stream.with_tool(tool, this);
```

This line is in [`liboctools/EditMode/Request.vala`](../../liboctools/EditMode/Request.vala) `Request.with_manager`.

#### Replace with

```vala
			tool.capture = new Stream.with_tool(tool, this);
			tool.have_capture = true;
```

#### Remove

```vala
				if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
					capture.send_response();
					capture.changes.clear();
					capture.parser.start();
					capture.turn_done = false;
				}
```

#### Replace with

```vala
				if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
					capture.flush.begin();
				}
```

### `liboctools/EditMode/Stream.vala` — `flush()` saves, then replies only when there is no tool call

**Why:** One save per staged path at the end of the response. A turn that also has tool calls does not start a second model turn from `send_response()`. Who sends the summary is the reply bug.

**Where:** Replace `flush()`. Remove the working-copy clear from `send_response()`. Two older reply sites yield `flush()` instead of calling `send_response()` directly.

**Depends on:** `rpc_write` `fill_empty`, `staged_parts`.

#### Add

After the `baseline` property. `flushing` makes a second caller wait. `saved_summary` is the text `flush()` returns.

```vala
		private bool flushing = false;

		/**
		 * Write summary from the flush that just finished.
		 * Empty when nothing was staged.
		 */
		public string saved_summary = "";
```

#### Remove

```vala
		/**
		 * Send the model reply for the staged edits.
		 *
		 * Phase 2 writes the files here before the reply. This
		 * phase only sends the summary and drops the working copy.
		 */
		public async void flush()
		{
			if (!this.request.message_completed || this.request.chat_response == null) {
				return;
			}
			if (this.processing_change || this.pending_changes.size > 0) {
				return;
			}
			this.send_response();
			this.changes.clear();
			this.parser.start();
			this.turn_done = false;
			this.request.message_completed = false;
		}
```

#### Replace with

```vala
		/**
		 * Save each staged file, then continue the model reply.
		 *
		 * An open file saves {@link OLLMfiles.FileBuffer.contents}
		 * so unsaved editor text is included and red review lines
		 * are not. Any other path saves the staged string. A failed
		 * path is recorded and the loop continues. Local Accept and
		 * Reject for that open file are sent after its save.
		 * When the same turn has tool calls, this saves and
		 * returns the summary without sending another model turn.
		 *
		 * @return the write summary
		 */
		public async string flush()
		{
			if (this.flushing) {
				while (this.flushing) {
					GLib.Idle.add(this.flush.callback);
					yield;
				}
				return this.saved_summary;
			}
			this.flushing = true;
			while (this.applying > 0) {
				GLib.Idle.add(this.flush.callback);
				yield;
			}
			var paths = new Gee.ArrayList<string>();
			foreach (var stage_path in this.staged.keys) {
				paths.add(stage_path);
			}
			foreach (var stage_path in paths) {
				var staged_file = this.apply_tool.project_manager.file_cache.get(stage_path)
					as OLLMfiles.File;
				if (staged_file == null) {
					continue;
				}
				var save_text = this.staged.get(stage_path);
				if (staged_file.pending_update && staged_file.buffer != null) {
					save_text = staged_file.buffer.contents();
				}
				try {
					yield staged_file.rpc_write(save_text, "f", "", 0, false);
				} catch (GLib.Error e) {
					foreach (var change in this.changes) {
						if (change.file == null || change.file.path != stage_path) {
							continue;
						}
						if (change.result != "applied") {
							continue;
						}
						change.result = "Error writing " + stage_path + ": " + e.message;
					}
					continue;
				}
				if (!staged_file.pending_update) {
					continue;
				}
				yield staged_file.manager.review_files.refresh();
				if (!staged_file.manager.review_files.file_map.has_key(stage_path)) {
					foreach (var change in this.changes) {
						if (change.file == null || change.file.path != stage_path) {
							continue;
						}
						if (change.result != "applied") {
							continue;
						}
						change.result = "No history row for " + stage_path + " after writing it.";
					}
					staged_file.pending_update = false;
					continue;
				}
				var history_id =
					staged_file.manager.review_files.file_map.get(stage_path).approve_id;
				OLLMrpc.Response parts_response;
				try {
					parts_response = yield staged_file.manager.rpc.call(new OLLMrpc.Request() {
						method = "FileHistory.parts",
						args = OLLMrpc.args("x", history_id)
					});
				} catch (GLib.Error e) {
					foreach (var change in this.changes) {
						if (change.file == null || change.file.path != stage_path) {
							continue;
						}
						if (change.result != "applied") {
							continue;
						}
						change.result = "Error loading parts for " + stage_path + ": " + e.message;
					}
					staged_file.pending_update = false;
					continue;
				}
				if (parts_response.error != null ||
					parts_response.retval.type() == GLib.Type.INVALID) {
					foreach (var change in this.changes) {
						if (change.file == null || change.file.path != stage_path) {
							continue;
						}
						if (change.result != "applied") {
							continue;
						}
						change.result = "Error loading parts for " + stage_path + ".";
					}
					staged_file.pending_update = false;
					continue;
				}
				var server_parts =
					(Gee.ArrayList<OLLMfiles.FileDiffPart>) parts_response.retval.get_object();
				if (server_parts.size != staged_file.staged_parts.size) {
					foreach (var change in this.changes) {
						if (change.file == null || change.file.path != stage_path) {
							continue;
						}
						if (change.result != "applied") {
							continue;
						}
						change.result = "Staged parts for " + stage_path +
							" do not match the saved history row.";
					}
					staged_file.pending_update = false;
					continue;
				}
				for (var i = 0; i < staged_file.staged_parts.size; i++) {
					var local = staged_file.staged_parts.get(i);
					if (local.accepted == 0) {
						continue;
					}
					var server = server_parts.get(i);
					try {
						yield staged_file.manager.rpc.call(new OLLMrpc.Request() {
							method = "FileDiffPart.apply",
							args = OLLMrpc.args("xi", server.id, local.accepted)
						});
					} catch (GLib.Error e) {
						foreach (var change in this.changes) {
							if (change.file == null || change.file.path != stage_path) {
								continue;
							}
							if (change.result != "applied") {
								continue;
							}
							change.result = "Error sending a decision for " + stage_path +
								": " + e.message;
						}
					}
				}
				staged_file.pending_update = false;
			}
			foreach (var stage_path in paths) {
				var staged_file = this.apply_tool.project_manager.file_cache.get(stage_path)
					as OLLMfiles.File;
				if (staged_file == null) {
					continue;
				}
				staged_file.pending_update = false;
				staged_file.staged_edits.clear();
				staged_file.staged_parts.clear();
			}
			this.staged.clear();
			this.baseline.clear();
			var applied_count = 0;
			var failed_count = 0;
			string[] summary_lines = {};
			foreach (var change in this.changes) {
				if (change.result != "applied") {
					failed_count++;
					summary_lines += "  • " + change.get_description() + " was not applied: " +
						(change.result != "" ? change.result : "unknown error");
					continue;
				}
				applied_count++;
				summary_lines += "  • " + change.get_description() + " applied";
			}
			var summary = "All changes were applied.\n\n";
			if (failed_count > 0 && applied_count > 0) {
				summary = "Some changes were applied.\n\n" +
					string.joinv("\n", summary_lines) + "\n";
			}
			if (failed_count > 0 && applied_count == 0) {
				summary = "No changes were applied.\n\n" +
					string.joinv("\n", summary_lines) + "\n";
			}
			this.saved_summary = summary;
			var has_tools = this.request.chat_response != null &&
				this.request.chat_response.message.tool_calls.size > 0;
			if (!has_tools && this.request.message_completed &&
				this.request.chat_response != null) {
				this.send_response();
			}
			this.changes.clear();
			this.parser.start();
			this.turn_done = false;
			this.request.message_completed = false;
			this.flushing = false;
			return this.saved_summary;
		}
```

#### Remove

```vala
			foreach (var stage_path in this.staged.keys) {
				var staged_file =
					this.apply_tool.project_manager.file_cache.get(stage_path) as OLLMfiles.File;
				if (staged_file == null) {
					continue;
				}
				staged_file.pending_update = false;
				staged_file.staged_edits.clear();
			}
			this.staged.clear();
			this.baseline.clear();
			if (this.watch_actions) {
```

Inside `send_response()`, after the summary is built.

#### Replace with

```vala
			if (this.watch_actions) {
```

The working-copy clear now lives at the end of `flush()`, after the save.

#### Remove

```vala
							"Error syncing changes: " + e.message));
					}
					this.send_response();
```

Inside `process_next_change()`, after the sync `catch`.

#### Replace with

```vala
							"Error syncing changes: " + e.message));
					}
					yield this.flush();
```

#### Remove

```vala
				this.send_response();
```

Inside `finalize_and_handle_response()`, the call under `pending_changes.size == 0`.

#### Replace with

```vala
				yield this.flush();
```

### `liboctools/EditMode/Request.vala` — done handler waits on `flush()`

**Why:** The always-on done path still replies as soon as `applying` hits 0. That reply has to be the flush, so the save happens first.

**Where:** `Request.with_manager` stream handler, the `applying == 0` tail.

**Depends on:** `flush()`.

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

### `libollmchat/Call/ChatBase.vala` — `toolsReply()` waits, then adds the summary

**Reverted.** `toolsReply` no longer collects a write summary or adds it to the next send. The fences below are what left the tree. The reply is [who sends the write summary](done/2026-12-12-FIXED-write-summary-reply.md).

**Why:** Tool calls and the next model request have to see the saved files. The write summary rides on the messages this method already sends.

**Where:** `toolsReply`, after the empty-tool-call return, and again where each branch builds `messages_to_send`.

**Depends on:** `finish_writes()`.

#### Add

After the `tool_calls.size == 0` return, before `if (this.agent != null)`. Collects each tool's finish text.

```vala
			var write_summary = "";
			if (this.tools != null) {
				foreach (var tool in this.tools.values) {
					var piece = yield tool.finish_writes();
					if (piece == "") {
						continue;
					}
					if (write_summary != "") {
						write_summary += "\n";
					}
					write_summary += piece;
				}
			}
```

#### Add

In the agent branch, after the `tool_reply_messages` loop and before `message_added`. Same list the method already sends.

```vala
				if (write_summary != "") {
					var write_msg = new Message("user", write_summary);
					this.agent.add_message(write_msg);
					messages_to_send.add(write_msg);
				}
```

#### Add

In the no-agent branch, after the `tool_call_requested` loop and before `send_append`.

```vala
			if (write_summary != "") {
				messages_to_send_na.add(new Message("user", write_summary));
			}
```

- [`liboccoder/AgentPi/PendingMessage.vala`](../../liboccoder/AgentPi/PendingMessage.vala) already calls `toolsReply`, so it waits at the same place.

### ✔️ Phase 2 — Accept and Reject stay local until the save

The send after a successful `rpc_write` is the `pending_update` loop inside `flush()` above. This phase is the click path that must not call the daemon while the file is still only staged.

### `liboccoder/Diff/ReviewBar.vala` — `send_part()`

**Why:** A hunk click on a staged file records `accepted` on the part `flush()` already holds.

**Where:** `send_part`, after `part_index` and `before` are taken, before `part_sending = true`.

**Depends on:** `staged_parts` is the list `update_diff` keeps.

#### Remove

```vala
			var file = this.source_view.current_file;
			this.part_sending = true;
```

#### Replace with

```vala
			var file = this.source_view.current_file;
			if (file != null && file.pending_update) {
				before.accepted = action;
				switch (action) {
					case 1:
						this.hunks.get(part_index).decision = HunkDecision.ACCEPTED;
						break;
					case -1:
						this.hunks.get(part_index).decision = HunkDecision.REJECTED;
						break;
					default:
						this.hunks.get(part_index).decision = HunkDecision.PENDING;
						break;
				}
				if (action != 0) {
					this.next();
				}
				this.map_area.queue_draw();
				return;
			}
			this.part_sending = true;
```

### `liboccoder/Diff/ReviewBar.vala` — `decide_file()`

**Why:** Accept-all and Reject-all on a staged file stay on the same local parts.

**Where:** Start of `decide_file`, before the `FileHistory.decide` call.

**Depends on:** `send_part` local path.

#### Remove

```vala
		private async void decide_file(int64 history_id, int action)
		{
			OLLMrpc.Response response;
```

#### Replace with

```vala
		private async void decide_file(int64 history_id, int action)
		{
			var file = this.source_view.current_file;
			if (file != null && file.pending_update) {
				foreach (var part in this.parts) {
					part.accepted = action;
				}
				this.map_area.queue_draw();
				return;
			}
			OLLMrpc.Response response;
```

### LLM

- ℹ️ Split out of [stage existing-file edits](done/2026-12-06-FIXED-write-save-at-response-boundary.md) so that applied report is not also the open proposal.
- ℹ️ Spec 2: [`docs/specifications/file-02-agent-editing-flow.md`](../specifications/file-02-agent-editing-flow.md). Umbrella: [agent editing spec 2](2026-12-19-CLOSED-agent-editing-flow-spec-mismatches.md). This report was the **2.3** save; remaining **2.4** gaps are [live write readback](../2026-12-19-ISSUE-live-write-invalidate-readback.md) and [stacked rounds](../2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).
- ℹ️ `rpc_write` replies `msg = "ok"` and does not return the new history id. `flush()` loads the new row from `review_files` after `refresh()`.
- ✔️ Applied. `libocfiles`, `libollmchat`, `liboctools`, and `liboccoder` built.
- ℹ️ `decide_file` declares `file` once at the start. The old second declaration was dropped so the method compiles. The null check below the RPC stays.
- ℹ️ `decide_file`'s local branch does not update each hunk's painted decision. `send_part` does. A file-level click only stores `accepted` for the later send.
- 💩 Verify red review-only lines, unsaved editor text included in the same end save, and repeated blocks for one path.
- 💩 Verify a failed hunk leaves the open buffer and the working copy unchanged.
- ℹ️ 2026-12-12: Reverted the `toolsReply` write summary, `BaseTool.finish_writes`, and `have_capture`. The save from `flush()` stays. The reply is [who sends the write summary](done/2026-12-12-FIXED-write-summary-reply.md).
- 💩 Verify delayed and failed writes for several paths. A tool call and the next model turn waiting on that save moved to the reply bug.
- ✅ Archived 2026-12-18. User closed with other **✔️** reports; device verify deferred to a later global sweep.
