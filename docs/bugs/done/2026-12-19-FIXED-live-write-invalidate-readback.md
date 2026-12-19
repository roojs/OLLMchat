# Live new-file write: invalidate must not read the stream back into the editor

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 (From [agent editing spec 2 closure](2026-12-19-CLOSED-agent-editing-flow-spec-mismatches.md)) During a live `<<write>>` stream, `event.project.invalidate_cache` must refresh the queue without replacing the open buffer with a daemon read of the same path.

### Success scenario

- While a new file is still streaming (**spec 2.2** / `Stream` phase `HOLD` or `LIVE`), a project invalidate notification may refresh the review queue.
- That notification does **not** call `File.read()` on the path being streamed into the open editor.
- After the stream finishes (`Phase.OFF`), the same invalidate path may still reload or show pending diff for that file when appropriate.

### Current behavior

- Observable outcome
  - Each chunk’s `rpc_write` clears the Gtk buffer modified flag before the daemon broadcasts `event.project.invalidate_cache`.
  - [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) on that notification runs `check_changed` and, when the buffer is not locally modified and there are no diff parts yet, calls `file.read()`, which can replace text while [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) is still appending chunks.

### Codebase observed behavior

- [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) — private `Phase` (`HOLD`, `LIVE`) for the new-file stream; `push_stream()` writes through `rpc_write` and emits `file_writing` once.
- [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) — `notification` handler for `event.project.invalidate_cache` (~170–206): `get_modified()` guard does not cover the live-write case because `rpc_write` already cleared it.

```vala
					file.check_changed.begin((obj, res) => {
						if (file.check_changed.end(res) == OLLMfiles.FileUpdateStatus.NO_CHANGE
							|| this.current_file != file
							|| (this.source_view.buffer as GtkSource.Buffer).get_modified()) {
							return;
						}
						…
						file.read.begin((read_obj, read_res) => {
```

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

### ✔️ Phase 1 — Skip daemon read while the new-file stream is live

- **Why**
  - Each chunk’s `rpc_write` clears the Gtk buffer modified flag, so `get_modified()` is a false negative during the stream.
  - `Stream.phase` (`HOLD` / `LIVE`) is private to `liboctools`; `liboccoder` must not depend on `EditMode.Stream`.
  - `pending_update` on [`libocfiles/File.vala`](../../../libocfiles/File.vala) is the same shape: client-only edit state on the `File` the editor already holds.
- **Approach**
  - Add `writing_live` on `OLLMfiles.File`. `Stream` sets it when a missing path arms (`HOLD`) and clears it when the write block is closed and `push_stream` has caught up (or immediately if already idle).
  - [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) invalidate handler keeps `review_files.refresh.begin()`; before `file.read()`, return when `file.writing_live`.
  - `show_pending_diff` and other branches stay unchanged so a later invalidate after clear can still load parts or read.
- **Clear rules** (all on the armed `new_file`)
  - Set `writing_live = true` when `exists` reports missing and phase becomes `HOLD`.
  - Clear when `exists` aborts back to `OFF` (path already on disk).
  - Clear at end of `push_stream` when `held == snap` and `state == CLOSED` (final chunk written after the closer).
  - Clear on `push_stream` write error after resetting `state` (do not leave the flag stuck).
  - On `!is_start` close, after `State.CLOSED`, if the branch did not call `push_stream.begin()` (not `HOLD` with trailing `held`), clear `new_file.writing_live`.
  - Note: `phase` can stay `LIVE` until the next `<<write>>` opener; **do not** wait for `Phase.OFF` to clear the flag.

#### Add

On `OLLMfiles.File`, next to `pending_update`:

```vala
		/**
		 * Always-on ''<<write>>'' is streaming a new file into
		 * this path. Local only. While true, the editor must not
		 * ''read()'' over the live buffer on invalidate.
		 */
		public bool writing_live = false;
```

#### Add

In [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala), when the missing file arms streaming (`this.phase = Phase.HOLD`):

```vala
				file.writing_live = true;
				this.phase = Phase.HOLD;
```

#### Add

Same file, in the `exists` callback when the path is not missing (`this.phase = Phase.OFF`):

```vala
					file.writing_live = false;
					this.phase = Phase.OFF;
```

#### Add

End of `push_stream`, after the `held != snap` recurse and state reset (before the method returns):

```vala
			if (file.writing_live && this.held == snap && this.state == State.CLOSED) {
				file.writing_live = false;
			}
```

#### Add

In `push_stream` `catch` after resetting `state` on write failure:

```vala
				file.writing_live = false;
```

#### Add

In `on_action` close branch (`!is_start`, `phase != OFF`), replace the `push_stream` tail so an idle close clears the flag:

```vala
					this.state = State.CLOSED;
					if (this.phase == Phase.HOLD && this.held.length > 0) {
						this.push_stream.begin();
					} else if (this.new_file != null) {
						this.new_file.writing_live = false;
					}
					return;
```

#### Replace with

In [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala), inside the `check_changed` callback, guard the daemon reload path only:

```vala
						if (this.change_view.parts.size > 0 && !this.deleted_banner.visible) {
							this.show_pending_diff.begin(file);
							return;
						}
						if (file.writing_live) {
							return;
						}
						file.read.begin((read_obj, read_res) => {
```

(Remove the old `file.read.begin` block that sat between the `show_pending_diff` branch and the same read call — insert the `writing_live` guard between them.)

- **Verify**
  - Repro: stream a new file; confirm invalidate refreshes the queue without buffer jumps while chunks arrive.
  - After `</write>`, a later invalidate may `read()` / pending diff as today.
  - Existing-file edit + invalidate still reloads when the buffer is not modified.

### LLM

- ✔️ Phase 1 applied: `File.writing_live`, `Stream` set/clear, `SourceView` skips `read()` while true.
- ℹ️ Spec: [`docs/specifications/file-02-agent-editing-flow.md`](../../specifications/file-02-agent-editing-flow.md#24-the-daemon-records-the-change-and-the-client-refreshes-the-review-queue).
- ℹ️ Umbrella closure: [`docs/bugs/done/2026-12-19-CLOSED-agent-editing-flow-spec-mismatches.md`](2026-12-19-CLOSED-agent-editing-flow-spec-mismatches.md).
- ℹ️ Streaming base: [`docs/bugs/done/2026-12-05-CLOSED-stream-new-file-into-editor.md`](2026-12-05-CLOSED-stream-new-file-into-editor.md).
- ✅ 2026-12-19: user asked to archive ticked reports out of `docs/bugs/`.
