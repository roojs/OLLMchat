# Review refresh and bulk decide do not match spec 3

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Phase 1 and Phase 2 of the approval ticket are applied and that ticket is closed. Open a new ticket for the other phases.
- 🔷 Put the proposed Phase 3 and Phase 4 code into this bug report.
- 🔷 Phase 3 and Phase 4 are good to go. Once they are done, split the bug, close it, and put the last two phases in a new bug.

### Success scenario

- Refreshing the same review keeps the active hunk and the scroll position (**3.1**).
- Accept All and Reject All need a long press, close the change bar, and toast any path that failed (**3.10**).
- Full-file undo is [closed](2026-12-13-FIXED-approval-full-file-undo.md).

### Current behavior

- What you said
  - The first approval ticket covered decided-hunk skipping and hunk-span paint.
  - The rest of spec 3 stays open.
- Refresh
  - Opening a review that is already painted reads the file again.
  - The active hunk and the scroll position are not put back.
- Accept All and Reject All
  - Both are ordinary menu clicks.
  - Each pending row is decided on its own.
  - A failed path is not toasted.

### Codebase observed behavior

- **3.1** refresh. [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `show_pending_diff()` clears the painted diff and, when a diff was already active, calls `file.read()` before `ChangeView.proposal`. It does not put back the active hunk or the scroll position. `File.scroll_position` is saved from the scroller.

```vala
				if (repaint && !this.deleted_banner.visible) {
					try {
						yield file.read();
```

- **3.10** bulk. `accept-all-files` and `reject-all-files` run on `clicked` of the menu button. The handler starts `decide_file` for every queue row. It does not wait, toast a failure, or stop queue updates until the set finishes.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

- These were phases 3–6 of [file approval and rejection](2026-12-12-FIXED-approval-rejection-spec-mismatches.md). Phases 3 and 4 are applied here. Phases 5 and 6 are [closed](2026-12-13-FIXED-approval-full-file-undo.md).
- 🚫 Do not propose a full-buffer `file.read()` as the way to clear highlights.
- Apply the parts under a phase in order.

### Phase 3 — Keep the place in the file (**3.1**) ✔️

- [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `show_pending_diff()` and [`liboccoder/Diff/ReviewBar.vala`](../../../liboccoder/Diff/ReviewBar.vala) `update_diff()`.
- A refresh of the same history row saves the scroller line, keeps the active hunk when that part id is still in the new list, and puts the scroller line back.
- When that part id is gone, the bar still jumps to the next pending hunk.
- The cache-invalidation path skips its own `file.read()` when a review is already painted, so `show_pending_diff()` can save the scroller line before its existing read.
- No dependency on the other phases.

**`liboccoder/Diff/ReviewBar.vala` — `place_kept`**

**Why:** `show_pending_diff()` has to know whether `update_diff()` kept the hunk before it restores the scroll.

**Where:** `ReviewBar`, next to `active`.

**Depends on:** none.

#### Add

Next to `private int active`. True after a same-review paint that still contains the active part id.

```vala
		/**
		 * True when {@link update_diff} kept the active hunk.
		 *
		 * Set when that hunk's part id is still in the new list.
		 * The editor restores the scroll only in that case.
		 */
		public bool place_kept { get; private set; default = false; }
```

**`liboccoder/Diff/ReviewBar.vala` — `update_diff()`**

**Why:** The bar keeps `active` by index for the same history id, then skips the jump. A refresh still reloads the buffer, so the viewport goes to the top and the old hunk is not selected by part id.

**Where:** Start of `update_diff()`, the `same_file` / `keep` lines, the active reset, and the `navigate_to_line` test. Apply these four parts in order.

**Depends on:** `place_kept` above.

#### Add

First line of `update_diff()`, before the empty-parts return. Clears a previous paint.

```vala
			this.place_kept = false;
```

#### Remove

```vala
			var same_file = this.parts.size > 0 && parts.size > 0
				&& this.parts.get(0).file_history_id == parts.get(0).file_history_id;
			var keep = this.active;
			this.parts = parts;
```

#### Replace with

Remember the active part id before `parts` is replaced.

```vala
			var same_file = this.parts.size > 0 && parts.size > 0
				&& this.parts.get(0).file_history_id == parts.get(0).file_history_id;
			int64 keep_id = 0;
			if (this.active >= 0 && this.active < this.parts.size) {
				keep_id = this.parts.get(this.active).id;
			}
			this.parts = parts;
```

#### Remove

```vala
			if (!same_file || keep < 0 || keep >= this.hunks.size) {
				this.active = this.hunks.pending_after(-1);
				this.active = this.active < 0 && this.hunks.size > 0 ? 0 : this.active;
			}
```

#### Replace with

Select the same part id when this is still that review. Otherwise the next pending hunk.

```vala
			if (same_file && keep_id != 0) {
				for (var i = 0; i < this.parts.size; i++) {
					if (this.parts.get(i).id != keep_id) {
						continue;
					}
					this.active = i;
					this.place_kept = true;
					break;
				}
			}
			if (!this.place_kept) {
				this.active = this.hunks.pending_after(-1);
				if (this.active < 0 && this.hunks.size > 0) {
					this.active = 0;
				}
			}
```

#### Remove

```vala
			if (editor_is_bar && (!same_file || keep != this.active) && this.active >= 0) {
				this.source_view.navigate_to_line(this.buffer_line(this.active), true);
			}
```

#### Replace with

A kept hunk stays where the scroller was. A new hunk still jumps.

```vala
			if (editor_is_bar && !this.place_kept && this.active >= 0) {
				this.source_view.navigate_to_line(this.buffer_line(this.active), true);
			}
```

**`liboccoder/SourceView.vala` — `show_pending_diff()`**

**Why:** The reload runs after the hunks are fetched. The scroller line has to be stored before that read, then put back only when the hunk was kept.

**Where:** After the second `current_file != file` return, and after `update_diff()`.

**Depends on:** `place_kept`.

#### Remove

```vala
				if (this.current_file != file) {
					return;
				}
				if (this.diff_active) {
					this.clear_diff();
				}
```

#### Replace with

```vala
				if (this.current_file != file) {
					return;
				}
				var refresh_place = false;
				if (this.review_bar.parts.size > 0 &&
					this.manager.review_files.file_map.has_key(file.path)) {
					refresh_place = this.review_bar.parts.get(0).file_history_id ==
						this.manager.review_files.file_map.get(file.path).approve_id;
				}
				if (refresh_place) {
					this.save_scroll_position();
				}
				if (this.diff_active) {
					this.clear_diff();
				}
```

#### Remove

```vala
				this.review_bar.update_diff(parts, this.review_bar.file_index);
				if (!this.deleted_banner.visible) {
					return;
				}
```

#### Replace with

```vala
				this.review_bar.update_diff(parts, this.review_bar.file_index);
				if (refresh_place && this.review_bar.place_kept) {
					this.restore_scroll_position(file);
				}
				if (!this.deleted_banner.visible) {
					return;
				}
```

**`liboccoder/SourceView.vala` — cache invalidation**

**Why:** That handler reads the file, then `show_pending_diff()` reads it again. The second save would store the top of the reloaded buffer.

**Where:** Inside `check_changed`’s callback, where `file.read()` starts. When a review is already painted, call `show_pending_diff()` and return. That method saves the scroller line, then uses its existing read.

**Depends on:** the `show_pending_diff()` edit above.

#### Remove

```vala
						file.read.begin((read_obj, read_res) => {
							file.read.end(read_res);
							if (this.current_file != file) {
								return;
							}
							this.show_pending_diff.begin(file);
						});
```

#### Replace with

```vala
						if (this.change_view.parts.size > 0 && !this.deleted_banner.visible) {
							this.show_pending_diff.begin(file);
							return;
						}
						file.read.begin((read_obj, read_res) => {
							file.read.end(read_res);
							if (this.current_file != file) {
								return;
							}
							this.show_pending_diff.begin(file);
						});
```

### Phase 4 — Long-press Accept All and Reject All (**3.10**) ✔️

- [`liboccoder/Diff/ReviewBar.vala`](../../../liboccoder/Diff/ReviewBar.vala) menu rows and a new `bulk()` method. [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) ignores queue updates while that method runs.
- A click toasts “Hold to accept all files” or “Hold to reject all files” and does not decide.
- A long press snapshots the queue, runs `FileHistory.decide` one row after another, and toasts each path that fails.
- Incoming queue updates wait until the set finishes. One `review_files.refresh()` then applies them, including arrivals.
- The bar closes only when every captured path succeeds. Failed paths stay in the queue, so the bar stays for those rows.
- No dependency on the other phases.

**`liboccoder/Diff/ReviewBar.vala` — `bulk_hold`**

**Why:** The editor has to drop queue paints until `bulk()` finishes.

**Where:** `ReviewBar`, next to `place_kept` if Phase 3 is applied, otherwise next to `active`.

**Depends on:** none.

#### Add

```vala
		/**
		 * True while Accept All or Reject All is running.
		 *
		 * Queue paints wait until this is false.
		 */
		public bool bulk_hold { get; private set; default = false; }
```

**`liboccoder/Diff/ReviewBar.vala` — `bulk()`**

**Why:** The menu actions start every `decide_file` at once, ignore failures, and never close the bar.

**Where:** New method after `decide_file()`.

**Depends on:** `bulk_hold`.

#### Add

After `decide_file()`. `action` is 1 or -1. The snapshot is the queue at the hold.

```vala
		/**
		 * Decide each file queued when the hold began.
		 *
		 * One ''FileHistory.decide'' at a time. A failed path is
		 * toasted and left queued. The bar closes when every path
		 * succeeds. Queue paints wait until the set finishes.
		 *
		 * @param action 1 accept, -1 reject
		 */
		private async void bulk(int action)
		{
			if (this.bulk_hold || this.queue.size < 1) {
				return;
			}
			var rows = new Gee.ArrayList<OLLMfiles.FileWithHistory>();
			rows.add_all(this.queue);
			this.bulk_hold = true;
			((Gtk.Popover) this.bulk_menu_popover).popdown();
			var failed = false;
			for (var i = 0; i < rows.size; i++) {
				OLLMrpc.Response response;
				try {
					response = yield this.source_view.manager.rpc.call(new OLLMrpc.Request() {
						method = "FileHistory.decide",
						args = OLLMrpc.args("xi", rows.get(i).approve_id, action)
					});
				} catch (GLib.Error e) {
					failed = true;
					GLib.warning("Failed to decide file: %s", e.message);
					this.source_view.manager.notification(new OLLMrpc.Notification() {
						method = "Toast.show",
						message = rows.get(i).path
					});
					continue;
				}
				if (response.error == null) {
					continue;
				}
				failed = true;
				GLib.warning("Failed to decide file: %s", response.error.message);
				this.source_view.manager.notification(new OLLMrpc.Notification() {
					method = "Toast.show",
					message = rows.get(i).path
				});
			}
			this.bulk_hold = false;
			if (!failed) {
				this.parts.clear();
				this.hunks.clear();
				this.visible = false;
				this.accept_btn.visible = false;
				this.reject_btn.visible = false;
			}
			yield this.source_view.manager.review_files.refresh();
		}
```

**`liboccoder/Diff/ReviewBar.vala` — bulk menu rows**

**Why:** A normal click must not accept or reject every file.

**Where:** The two all-files menu items, their actions, and the popover just after `from_model`. Apply in order.

**Depends on:** `bulk()`.

#### Remove

```vala
			var accept_all_files = new GLib.MenuItem("Accept changes to all files", 
				"bulk.accept-all-files");
			accept_all_files.set_icon(new GLib.ThemedIcon("emblem-ok-symbolic"));
			all_section.append_item(accept_all_files);
			var reject_all_files = new GLib.MenuItem("Reject changes to all files",
				 "bulk.reject-all-files");
			reject_all_files.set_icon(new GLib.ThemedIcon("dialog-cancel-symbolic"));
			all_section.append_item(reject_all_files);
```

#### Replace with

Custom rows. The buttons below are the visible items.

```vala
			var accept_all_files = new GLib.MenuItem("Accept changes to all files", null);
			accept_all_files.set_attribute("custom", "s", "accept-all-hold");
			all_section.append_item(accept_all_files);
			var reject_all_files = new GLib.MenuItem("Reject changes to all files", null);
			reject_all_files.set_attribute("custom", "s", "reject-all-hold");
			all_section.append_item(reject_all_files);
```

#### Remove

```vala
			var accept_all_files_action = new GLib.SimpleAction("accept-all-files", null);
			accept_all_files_action.activate.connect(() => {
				((Gtk.Popover) this.bulk_menu_popover).popdown();
				for (var fi = 0; fi < this.queue.size; fi++) {
					this.decide_file.begin(this.queue.get(fi).approve_id, 1);
				}
			});
			var reject_all_files_action = new GLib.SimpleAction("reject-all-files", null);
			reject_all_files_action.activate.connect(() => {
				((Gtk.Popover) this.bulk_menu_popover).popdown();
				for (var fi = 0; fi < this.queue.size; fi++) {
					this.decide_file.begin(this.queue.get(fi).approve_id, -1);
				}
			});

			bulk_actions.add_action(accept_all_files_action);
			bulk_actions.add_action(reject_all_files_action);
```

#### Add

Immediately after `this.bulk_menu_popover = new Gtk.PopoverMenu.from_model(bulk_menu);`. A click only toasts. A long press runs `bulk()`.

```vala
			var accept_all_btn = new Gtk.Button() {
				label = "Accept changes to all files",
				icon_name = "emblem-ok-symbolic",
				has_frame = false,
				halign = Gtk.Align.FILL,
			};
			accept_all_btn.clicked.connect(() => {
				if (this.bulk_hold) {
					return;
				}
				this.source_view.manager.notification(new OLLMrpc.Notification() {
					method = "Toast.show",
					message = "Hold to accept all files"
				});
			});
			var accept_all_hold = new Gtk.GestureLongPress();
			accept_all_hold.pressed.connect(() => {
				this.bulk.begin(1);
			});
			accept_all_btn.add_controller(accept_all_hold);
			this.bulk_menu_popover.add_child(accept_all_btn, "accept-all-hold");
			var reject_all_btn = new Gtk.Button() {
				label = "Reject changes to all files",
				icon_name = "dialog-cancel-symbolic",
				has_frame = false,
				halign = Gtk.Align.FILL,
			};
			reject_all_btn.clicked.connect(() => {
				if (this.bulk_hold) {
					return;
				}
				this.source_view.manager.notification(new OLLMrpc.Notification() {
					method = "Toast.show",
					message = "Hold to reject all files"
				});
			});
			var reject_all_hold = new Gtk.GestureLongPress();
			reject_all_hold.pressed.connect(() => {
				this.bulk.begin(-1);
			});
			reject_all_btn.add_controller(reject_all_hold);
			this.bulk_menu_popover.add_child(reject_all_btn, "reject-all-hold");
```

**`liboccoder/SourceView.vala` — hold the queue**

**Why:** `refreshed` and cache invalidation would paint new rows while `bulk()` is still deciding the old set.

**Where:** The first lines of the `review_files.refreshed` handler, and the cache-invalidation handler after its method test.

**Depends on:** `bulk_hold`.

#### Remove

```vala
				this.manager.review_files.refreshed.connect(() => {
					var rows = new Gee.ArrayList<OLLMfiles.FileWithHistory>();
```

#### Replace with

```vala
				this.manager.review_files.refreshed.connect(() => {
					if (this.review_bar.bulk_hold) {
						return;
					}
					var rows = new Gee.ArrayList<OLLMfiles.FileWithHistory>();
```

#### Remove

```vala
					if (notif.method != "event.project.invalidate_cache"
						|| this.manager.active_project == null
						|| notif.message != this.manager.active_project.path) {
						return;
					}
					this.follow_new_change = true;
```

#### Replace with

```vala
					if (notif.method != "event.project.invalidate_cache"
						|| this.manager.active_project == null
						|| notif.message != this.manager.active_project.path) {
						return;
					}
					if (this.review_bar.bulk_hold) {
						return;
					}
					this.follow_new_change = true;
```

### LLM

- ℹ️ Spec 3: [`docs/specifications/file-03-approval-and-rejection.md`](../../specifications/file-03-approval-and-rejection.md).
- ℹ️ Phases 1 and 2 are user-closed in [file approval and rejection](2026-12-12-FIXED-approval-rejection-spec-mismatches.md).
- ℹ️ Phases 5 and 6 are [closed](2026-12-13-FIXED-approval-full-file-undo.md).
- ℹ️ Spec 2 **2.4** queue follow closed in [finishing and leaving review](2026-12-15-FIXED-finishing-leaving-review.md). Umbrella: [agent editing spec 2](2026-12-19-CLOSED-agent-editing-flow-spec-mismatches.md). Not part of this report.
- ℹ️ The older stacked round stays on [stacked hunk approval](../2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).
- ✔️ Phase 3 and Phase 4 compiled in `liboccoder`. `place_kept` restores the hunk and scroll. `bulk()` decides the snapshotted queue one row at a time.
- ✔️ Accept All and Reject All use `OLLMcoder.HoldButton`. A short click still toasts the hold hint. `confirmed` runs `bulk()`.
- ℹ️ A short click toasts a hold hint. The phone editor already does that for its long press. The hint does not decide.
- ℹ️ The bar closes only when every captured path succeeds. A failed path is toasted and left queued, which is the partial-failure case in spec 3.10.
- ℹ️ The queue hold is a few lines in `SourceView` because that is where `refreshed` and cache invalidation paint. The decide loop stays in `ReviewBar`.
