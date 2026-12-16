# Finishing and leaving a review does not match spec 4

**Status:** ⏳

### User decisions required

- 💩 Approve **Phase 1** before it is applied.

### User reported

- 🔷 Close the spec 3 matching work.
- 🔷 Open a spec 4 issue.
- 🔷 Summarize the work into components and how big each change is.
- 🔷 The split waits until that summary is in.
- 🔷 Phase 4.1 and 4.2 first, 4.3 second, and 4.4 third.
- 🔷 Write the proposed code for the first phase.
- 🔷 While the review bar is already showing, a new file updates the file count. No toast.
- 🔷 Toast only when the review bar was hidden and then appears.

### Success scenario

- Accepting the last visible hunk stays on that file (**4.1**).
- The finished file shows its blue accepted squares and no “Changes accepted” button (**4.1**).
- An all-rejected file stays open with its decided markers until the user leaves (**4.1**).
- A new edit while a file is open updates the queue. It does not switch files (**4.1**).
- While the review bar is already visible, the file count updates and there is no toast (**4.1**).
- A new edit that shows a hidden review bar toasts once (**4.1**).
- Closing or switching away clears the selected hunk (**4.2**).
- The completion marker is gone after leaving, and it is not shown on the next file or at startup (**4.2**).
- Leaving with an undecided hunk does not accept or reject it (**4.2**).
- The first failed or lost decision retries once and toasts that it is retrying (**4.3**).
- The second failure shows a connection-lost dialog with Retry and Close application (**4.3**).
- The editor is locked while a decision is in flight (**4.4**).
- Extra Accept and Reject clicks, and incoming edits, wait until that decision finishes (**4.4**).
- A late reply for a file that is no longer open updates the queue only (**4.4**).

### Current behavior

- What you said
  - Spec 3 matching is closed.
  - Spec 4 needs the same component summary before any split.
- After the last hunk
  - The open file can leave the queue while other files are still pending.
  - The editor then opens the first queued path.
- Finished look
  - With nothing left in the queue, the file button says “Changes accepted” or “Changes rejected”.
- New edit while a file is open
  - A write to a different file opens that file.
  - A new queue row opens that path.
  - There is no toast that a new change arrived.
- Leave
  - Opening a file that is not in the queue can keep the finished review bar.
- Failed decision
  - A failed hunk, file, undo, or bulk call logs a warning and stops.
  - Bulk also toasts the path.
  - Nothing retries, and nothing offers Close application.
- In flight
  - A second hunk click during a send is dropped.
  - The editor stays editable.
  - A new write is not held until the decision returns.

### Codebase observed behavior

- **4.1** auto-advance. [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `refreshed`: when the open path has left the queue and `queue.size >= 1`, it calls `open_pending_path` on `queue.get(0)`.

```vala
					if (this.review_bar.queue.size >= 1) {
						this.open_pending_path(this.review_bar.queue.get(0).path);
						return;
					}
```

- **4.1** hunk navigation stays on the file. [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) `next()` only moves `active` and calls `navigate_to_line`.
- **4.1** finished label. `sync_pending()` with an empty queue and every hunk decided sets `file_nav_btn.label` to “Changes rejected” or “Changes accepted”.
- **4.1** decided colors. The map already uses `oc-diff-accepted` and `oc-diff-rejected`.
- **4.1** switch on write. `file_writing` calls `open_file` when the written file is not `current_file`.
- **4.1** switch on a new row. `refreshed` sets `follow_new_change` from `event.project.invalidate_cache`, then `open_pending_path(arrived_path)` when that path is not the open file.
- **4.2** marker sticks. `show_pending_diff()` returns without `update_diff` when the path is not in `file_map`. `sync_pending()` can already have painted the finished label from the previous parts.
- **4.2** close. `close_file()` calls `update_diff` with an empty part list. It does not set `active` to -1.
- **4.2** undecided leave. `close_file()` and `open_file()` do not call `FileHistory.decide` or `FileDiffPart.apply`.
- **4.2** startup. Nothing restores a completion label. `pending_files` starts empty.
- **4.3** one try. `send_part()`, `decide_file()`, and `undo_file()` warn and return. `bulk()` warns, toasts `rows.get(i).path`, and continues.
- **4.3** existing dialog. [`ollmapp/Agent/Manager.vala`](../../ollmapp/Agent/Manager.vala) `on_unavailable()` is Retry / Close for a missed desktop probe. It disables the file connection. It is not the decision dialog.
- **4.4** hunk lock. `part_sending` makes a second `send_part()` return. It does not change `editable`.
- **4.4** file decision. `decide_file()` has no in-flight flag.
- **4.4** late paint. `show_pending_diff()` returns when `current_file != file` before `ChangeView.apply`. `paint_span()` and the `decide_file()` buffer edit still run on the `File` captured when the call started.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

- Phase 1 is **4.1** and **4.2**. Phase 2 is **4.3**. Phase 3 is **4.4**.
- Apply in that order. Phase 2 and Phase 3 have no fences yet.
- `next()` already stays inside the open file.
- Leaving with an undecided hunk already does not decide it.
- Startup already does not load a completion label.
- `close_file()` already calls `update_diff` with an empty part list. Clearing `active` there covers close.

### Phase 1 — Stay on the file and clear it on leave (4.1, 4.2)

- A file that is already open is not replaced when another file is written or joins the queue.
- A new queue row while a file is open updates the queue and leaves that file open.
- The file control is the indicator while the review bar is already visible. “A new change arrived” is toasted only when that bar was hidden and this refresh shows it.
- Accepting or rejecting the last hunk stays on that file, including when other files are queued.
- The map keeps the blue and red squares. The file button is not set to “Changes accepted” or “Changes rejected”.
- Other queued files stay on the existing “changes need reviewing” button, so the next file is a manual choice.
- Closing, or opening a path that is not queued, clears the selected hunk and hides that finished bar.

### 1. `liboccoder/SourceView.vala` — `file_writing`: do not switch while a file is open

**Why:** A write to another path currently calls `open_file`. **4.1** stays on the open file.

**Where:** `SourceView` constructor, `file_writing` handler.

**Depends on:** none.

#### Remove

```vala
				this.manager.file_writing.connect((file) => {
					if (this.current_file == file) {
						return;
					}
					this.open_file.begin(file);
				});
```

#### Replace with

```vala
				this.manager.file_writing.connect((file) => {
					if (this.current_file != null) {
						return;
					}
					this.open_file.begin(file);
				});
```

### 2. `liboccoder/SourceView.vala` — `refreshed`: open a new row only when nothing is open

**Why:** A new queue row while a file is open must update the queue, not call `open_pending_path`. The file control already changes while the bar is visible. Toast only when this refresh is what shows the bar. No open file still follows that row.

**Where:** `review_files.refreshed` handler, from `pending_files = now` through the `arrived_path` branch. `bar_was_visible` is the bar’s `visible` flag before `sync_pending`, because that call is what shows the bar.

**Depends on:** none.

#### Remove

```vala
					this.pending_files = now;
					this.review_bar.sync_pending(rows, this.current_file);
					if (arrived_path != "" &&
						(this.current_file == null || this.current_file.path != arrived_path)) {
						this.open_pending_path(arrived_path);
						return;
					}
```

#### Replace with

```vala
					this.pending_files = now;
					var bar_was_visible = this.review_bar.visible;
					this.review_bar.sync_pending(rows, this.current_file);
					if (arrived_path != "" && this.current_file == null) {
						this.open_pending_path(arrived_path);
						return;
					}
					if (arrived_path != "" && !bar_was_visible && this.review_bar.visible) {
						this.manager.notification(new OLLMrpc.Notification() {
							method = "Toast.show",
							message = "A new change arrived"
						});
					}
```

### 3. `liboccoder/SourceView.vala` — `refreshed`: do not open the next queued file

**Why:** When the open path leaves the queue, **4.1** stays there. The decided-hunk paint below already redraws that file.

**Where:** `review_files.refreshed` handler, start of the `previous.has_key` branch.

**Depends on:** none.

#### Remove

```vala
					if (this.current_file != null && previous.has_key(this.current_file.path)) {
						if (this.review_bar.queue.size >= 1) {
							this.open_pending_path(this.review_bar.queue.get(0).path);
							return;
						}
						var chunk_closed = this.review_bar.parts.size > 0;
```

#### Replace with

```vala
					if (this.current_file != null && previous.has_key(this.current_file.path)) {
						var chunk_closed = this.review_bar.parts.size > 0;
```

### 4. `liboccoder/Diff/ReviewBar.vala` — `sync_pending`: no completion label

**Why:** An empty queue with every hunk decided keeps the map. **4.1** does not show a “Changes accepted” or “Changes rejected” button.

**Where:** `sync_pending`, `keep_bar` branch.

**Depends on:** none.

#### Remove

```vala
				if (keep_bar) {
					this.visible = true;
					this.file_nav.visible = true;
					this.file_nav_btn.label = current_file.delete_id > 0
						? "Changes rejected" : "Changes accepted";
					this.file_nav_btn.remove_css_class("oc-review-cta");
					this.map_host.visible = true;
					this.map_area.visible = true;
					this.accept_btn.visible = false;
					this.reject_btn.visible = false;
					this.pending_label.visible = false;
					return;
				}
```

#### Replace with

```vala
				if (keep_bar) {
					this.visible = true;
					this.file_nav.visible = false;
					this.map_host.visible = true;
					this.map_area.visible = true;
					this.accept_btn.visible = false;
					this.reject_btn.visible = false;
					this.pending_label.visible = false;
					return;
				}
```

### 5. `liboccoder/Diff/ReviewBar.vala` — `update_diff`: squares, selection, file button

**Why:** Staying on a finished file still paints its squares. Leaving passes an empty part list, which must clear the selected hunk. The file button stays “changes need reviewing” when the open path is not the queue row, and stays hidden when the queue is empty.

**Where:** `update_diff`. Three parts, in order.

**Depends on:** none. `### 6` calls the empty-list path.

##### Part 1 — empty parts clear the selected hunk

#### Remove

```vala
			if (parts.size < 1) {
				this.parts = parts;
				this.hunks.clear();
```

#### Replace with

```vala
			if (parts.size < 1) {
				this.parts = parts;
				this.hunks.clear();
				this.active = -1;
```

##### Part 2 — file label only when this file is the queue row

#### Remove

```vala
			if (this.file_nav.visible) {
				this.file_nav_btn.label = "File %d of %d".printf(
					this.file_index + 1, this.file_count);
			}
```

#### Replace with

```vala
			if (this.file_nav.visible &&
				this.source_view.current_file != null &&
				this.file_index < this.queue.size &&
				this.source_view.current_file.path == this.queue.get(this.file_index).path) {
				this.file_nav_btn.label = "File %d of %d".printf(
					this.file_index + 1, this.file_count);
			}
```

##### Part 3 — show the map; hide the file button when the queue is empty

#### Remove

```vala
			this.pending_label.visible = false;
			this.map_area.visible = true;
```

#### Replace with

```vala
			this.pending_label.visible = false;
			this.map_area.visible = true;
			this.map_host.visible = true;
```

#### Remove

```vala
			this.file_nav.visible = this.live_queue
				? this.file_count > 0 || (editor_is_bar && this.source_view.current_file.delete_id > 0)
				: this.file_count > 1;
```

#### Replace with

```vala
			this.file_nav.visible = this.live_queue
				? this.file_count > 0
				: this.file_count > 1;
```

### 6. `liboccoder/SourceView.vala` — `show_pending_diff`: a path that is not queued clears the bar

**Why:** Opening a file that is not in the queue returns before `update_diff`, so the previous finished bar and selected hunk stay. **4.2** clears both. A deleted file that is not queued still keeps the editor hidden.

**Where:** `show_pending_diff`, the `file_map.has_key` failure branch, before the deleted-banner returns.

**Depends on:** `### 5` Part 1.

#### Remove

```vala
				if (!this.manager.review_files.file_map.has_key(file.path)) {
					if (!this.deleted_banner.visible) {
```

#### Replace with

```vala
				if (!this.manager.review_files.file_map.has_key(file.path)) {
					this.review_bar.update_diff(
						new Gee.ArrayList<OLLMfiles.FileDiffPart>(), -1);
					if (!this.deleted_banner.visible) {
```

### Phase 2 — Retry a failed decision (4.3)

- [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) `send_part()`, `decide_file()`, `undo_file()`, and `bulk()`.
- One shared retry. The first failure toasts that the decision is being retried and calls again.
- The second failure opens a connection-lost dialog with Retry and Close application.
- The desktop-probe dialog in [`ollmapp/Agent/Manager.vala`](../../ollmapp/Agent/Manager.vala) is a different action.
- Fences are written when Phase 1 is applied.

### Phase 3 — Hold the editor while a decision is in flight (4.4)

- [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) and [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `file_writing` and `refreshed`.
- Lock the editor for the in-flight call.
- Queue another Accept or Reject, and queue an incoming edit, until that call finishes.
- A late `show_pending_diff()` already returns when the file is no longer current.
- `paint_span()` and the `decide_file()` buffer edit still run on the `File` the call started on.
- Fences are written when Phase 2 is applied.

### LLM

- ℹ️ Spec 4: [`docs/specifications/file-04-finishing-and-leaving-review.md`](../specifications/file-04-finishing-and-leaving-review.md).
- ℹ️ Spec 3 is closed in [full-file undo](done/2026-12-13-FIXED-approval-full-file-undo.md), [review refresh and bulk decide](done/2026-12-12-FIXED-approval-review-refresh-and-bulk.md), and [file approval and rejection](done/2026-12-12-FIXED-approval-rejection-spec-mismatches.md).
- ℹ️ An older stacked round of the same file stays on [stacked hunk approval](2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md). “Do not expose another set of old hunks” for that case is that ticket.
- ℹ️ Spec 2 queue follow (**2.4**) stays on [agent editing does not match spec 2](2026-12-12-ISSUE-agent-editing-flow-spec-mismatches.md).
- ℹ️ Retry of `FileHistory.decide` or `FileDiffPart.apply` can repeat a decision the daemon already stored when the first reply was lost after the write.
- ℹ️ `show_pending_diff()` already bails when `current_file` changed. The open editor is not repainted by that late call. The hold component is the lock, the queued clicks, and the queued write.
- ℹ️ Split: Phase 1 is **4.1** and **4.2**, Phase 2 is **4.3**, Phase 3 is **4.4**.
- ⏳ Phase 1 fences are under **Proposed fix**. Product code is not changed yet.
- ℹ️ `next()`, undecided leave, and startup stay as they are. `close_file()` is covered by `update_diff` clearing `active`.
- ℹ️ Toast rule: the file control (left, right, “File N of M”) is the indicator while `review_bar.visible` is already true, including the finished-squares bar. The toast runs only when a new queue path is what changes that flag from false to true. `SourceView` constructs the bar with `visible = false`.
