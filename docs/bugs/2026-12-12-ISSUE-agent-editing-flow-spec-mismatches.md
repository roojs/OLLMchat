# Agent file editing does not match spec 2

**Status:** ⏳

### User decisions required

- 💩 Approve **Proposed fix → 2.4** before applying that code. **2.3** save is applied in [save existing files at response end](done/2026-12-12-FIXED-save-existing-files-at-response-end.md). The model reply for that save is applied in [who sends the write summary](done/2026-12-12-FIXED-write-summary-reply.md).

### User reported

- 🔷 Spec 1 changes are finished. Close that bug.
- 🔷 Write a bug report for the spec 2 differentials.

### Success scenario

- A new file still streams to disk and into the open editor as each chunk arrives (**2.2**).
- `SEARCH` still ignores indentation, and more than one match still leaves the file unchanged and tells the model to add surrounding lines (**2.3**).
- Existing-file `<<write>>` blocks update one working copy per path and are saved once, when the chat response ends (**2.3**).
- That save is one history row per path, and it finishes before tool calls and the next model turn (**2.3**). Applied in [who sends the write summary](done/2026-12-12-FIXED-write-summary-reply.md).
- The open file shows each successful block while the response continues, including add and remove blocks, without a server history row yet (**2.3**).
- Accept and Reject on that staged file stay local until the end save succeeds, then those decisions are sent and the pending-update flag clears (**2.3**).
- Unsaved editor text is included in that same end save (**2.3**).
- `SEARCH` and the saved text use the file text, not red review-only lines (**2.3**).
- A change notification refreshes the queue and does not replace a live write buffer with a daemon read of that same text (**2.4**).
- Outside a live write, a new pending path is followed unless the open file is in review or just reviewed, in which case the editor stays and shows a toast (**2.4**, [**4.1**](../specifications/file-04-finishing-and-leaving-review.md#41-finish-the-visible-review)).
- An already open changed file refreshes in place (**2.4**).
- A refresh that is not that notification does not open a different file (**2.4**).
- Finishing the visible hunks does not reveal an older pending round for the same file (**2.4**).

### Current behavior

- Existing-file saves (**2.3**)
  - The working copy and the open-buffer paint are applied in [stage existing-file edits](done/2026-12-06-FIXED-write-save-at-response-boundary.md).
  - The model reply clears that working copy and does not save it.
  - A file that was staged without being opened loses that text at the reply.
  - Accept and Reject on the visible review are sent to the daemon immediately. Painted parts have no history id.
  - Tool calls wait for the save. Applied in [who sends the write summary](done/2026-12-12-FIXED-write-summary-reply.md).
- Queue follow (**2.4**)
  - An active-project change notification can replace the open buffer with a daemon read of the file just written.
  - That notification opens a newly pending file even while the open file is already in the queue.
  - When the open file leaves the queue and other files remain, refresh opens the first remaining file.
  - Finishing the visible hunks can still reveal an older pending round for the same file.

### Codebase observed behavior

- **2.2** already matches the spec. [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) streams a missing path through `rpc_write`, emits `file_writing` once, and does not call `apply_action` when the closer arrives for that stream.
- **2.3** matching already ignores indentation and rejects a non-unique `SEARCH`. [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala) `apply_changes()` trims leading spaces and tabs on every compared line, counts every match, and returns before `apply_ranges` when the count is not 1.

```vala
				if (count != 1) {
					this.result = count == 0 ? "SEARCH matched 0 times." :
						"SEARCH matched " + count.to_string() + " ranges in " + this.file.path +
						". Add surrounding lines to SEARCH to make it unique.";
```

- **2.3** loads project text through the daemon. [`libocfiles/FileBuffer.vala`](../../libocfiles/FileBuffer.vala) `read_async()` returns the buffer when it is modified, otherwise `File.read()`.
- **2.3** staging is applied. [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala) `apply_action()` stores the result on `Stream.staged` and does not call `rpc_write()`.
- **2.3** the reply drops that working copy. [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) `send_response()` clears `staged` and `pending_update`.
- **2.3** red review lines
  - [`libocfiles/FileBuffer.vala`](../../libocfiles/FileBuffer.vala) `contents()` leaves `diff-remove` lines out of matching.
  - [`libocfiles/File.vala`](../../libocfiles/File.vala) `rpc_write()` with an empty content argument still sends `buffer.get_text()`.
  - [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `save_file()` writes `contents()`.
- **2.3** Accept and Reject call the daemon from [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) `send_part()` (`FileDiffPart.apply`) and `decide_file()` (`FileHistory.decide`).
- **2.3** the model reply for a save is applied in [who sends the write summary](done/2026-12-12-FIXED-write-summary-reply.md)
  - [`liboctools/EditMode/Request.vala`](../../liboctools/EditMode/Request.vala) `with_manager` calls `hold_reply()` on the done chunk when there is something to save.
  - [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) `flush()` calls `want_reply()` for the always-on stream.
  - [`libollmchat/Agent/Base.vala`](../../libollmchat/Agent/Base.vala) `execute_tools()` waits for that hold. `finish_message()` sends when the turn has no tool calls.
- **2.4** [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) invalidate handler reads the open file back after a write
  - `File.rpc_write()` has already set `is_modified` false.
  - The modified guard does not skip that read.

```vala
					file.check_changed.begin((obj, res) => {
						if (file.check_changed.end(res) == OLLMfiles.FileUpdateStatus.NO_CHANGE
							|| this.current_file != file
							|| (this.source_view.buffer as GtkSource.Buffer).get_modified()) {
							return;
						}
						file.read.begin((read_obj, read_res) => {
							file.read.end(read_res);
```

- **2.4** [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `review_files.refreshed`
  - Opens `arrived_path` when `follow_new_change` saw a new queue path.
  - Opens `queue.get(0)` when the open file was in the previous queue and the queue is not empty.
- **2.4** the second pending round is the open stacked-review bug, not a separate code path found in this pass.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

### 2.3 — Stage existing files until the response ends

- The working copy and the open-buffer paint are applied in [stage existing-file edits](done/2026-12-06-FIXED-write-save-at-response-boundary.md).
- The remaining save and local Accept/Reject proposal is [save existing files at response end](done/2026-12-12-FIXED-save-existing-files-at-response-end.md).
- That proposal covers the spec 2 items still open here
  - One daemon save and one history row when the response ends
  - Saves finished before tool reads and the next model turn
  - Accept and Reject held until the save succeeds
  - Unsaved editor text included in that save

### 2.4 — Stay on the file under review

- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) — `review_files.refreshed`
  - A newly pending path is still opened when the open file is not under review.
  - When the open file was already in the queue, or the bar is still showing a finished review, show a toast and leave that file open.
  - When the open file leaves the queue, do not open the first remaining queue file.

#### Remove

```vala
					if (arrived_path != "" &&
						(this.current_file == null || this.current_file.path != arrived_path)) {
						this.open_pending_path(arrived_path);
						return;
					}
```

#### Replace with

```vala
					var stay = false;
					if (this.current_file != null &&
						previous.has_key(this.current_file.path)) {
						stay = true;
					}
					if (!stay && this.current_file != null &&
						this.review_bar.parts.size > 0) {
						stay = true;
						foreach (var part in this.review_bar.parts) {
							if (part.accepted == 0) {
								stay = false;
								break;
							}
						}
					}
					if (arrived_path != "" &&
						(this.current_file == null || this.current_file.path != arrived_path)) {
						if (stay) {
							this.manager.rpc.notification(new OLLMrpc.Notification() {
								method = "Toast.show",
								message = "A new change has arrived"
							});
						} else {
							this.open_pending_path(arrived_path);
							return;
						}
					}
```

#### Remove

```vala
						if (this.review_bar.queue.size >= 1) {
							this.open_pending_path(this.review_bar.queue.get(0).path);
							return;
						}
```

### 2.4 — Do not read a live write back into the editor

- **Why**
  - [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) keeps `phase` at `HOLD` or `LIVE` for a new file through the closer.
  - Each `rpc_write` clears `is_modified` before `event.project.invalidate_cache` runs.
  - The invalidate handler then calls `File.read()`, which `replace_text`s the buffer the stream is filling.
- **Investigate**
  - `Stream.phase` is private. `SourceView` cannot see it.
  - The skip has to be true for that path while the new-file stream is still in `HOLD` or `LIVE`, and false after the stream is finished.
  - The Gtk modified flag is already false by the time the notification arrives, so it cannot be the skip.
  - Queue refresh on that notification stays. Only the `file.read()` for the live path is dropped.
  - An already open file that is not in that live write still refreshes its review in place.

### 2.4 — One pending round per file

- Owned by [`docs/bugs/2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md`](2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).
- No second proposal here.

### LLM

- ℹ️ Spec: [`docs/specifications/file-02-agent-editing-flow.md`](../specifications/file-02-agent-editing-flow.md).
- ℹ️ **2.1** is a reference note that the chat preview is separate from the file write. Not treated as a defect in this pass.
- ✔️ **2.2** matches. Closed coverage: [`docs/bugs/done/2026-12-05-FIXED-write-stream-waits-until-close.md`](done/2026-12-05-FIXED-write-stream-waits-until-close.md).
- ✔️ Indent-insensitive unique `SEARCH` matches. Closed coverage: [`docs/bugs/done/2026-12-05-FIXED-write-search-replace-matching.md`](done/2026-12-05-FIXED-write-search-replace-matching.md).
- ✔️ Range publish for a successful block is applied in [`docs/bugs/2026-12-06-ISSUE-write-hunk-resets-editor-buffer.md`](2026-12-06-ISSUE-write-hunk-resets-editor-buffer.md) phase 1. That does not defer the save.
- ✔️ **2.3** working copy and open-buffer paint: [stage existing-file edits](done/2026-12-06-FIXED-write-save-at-response-boundary.md).
- ℹ️ **2.3** save and local Accept/Reject: [save existing files at response end](done/2026-12-12-FIXED-save-existing-files-at-response-end.md).
- ℹ️ **2.4** stacked history owner: [`docs/bugs/2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md`](2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).
- ℹ️ Spec 1 closed this turn: [`docs/bugs/done/2026-12-10-CLOSED-startup-project-load-spec-mismatches.md`](done/2026-12-10-CLOSED-startup-project-load-spec-mismatches.md).
- ℹ️ Toast wording in **2.4** is "A new change has arrived", from spec 4.1's "a new incoming change has arrived". `Toast.show` is the same notification [`libocfiles/ReviewFiles.vala`](../../libocfiles/ReviewFiles.vala) already emits.
- ℹ️ `open_pending_path()` skips a late fetch when the current path is already in `file_map`. A cache hit still calls `open_file` immediately. The **2.4** stay check is in `refreshed`, before that call.
