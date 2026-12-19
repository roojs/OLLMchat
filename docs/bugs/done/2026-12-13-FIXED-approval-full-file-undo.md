# Undo of a full-file accept or reject does not match spec 3

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Phase 3 and Phase 4 are good to go. Once they are done, split the bug, close it, and put the last two phases in a new bug.
- 🔷 Add the proposed code fixes for phase 5 and phase 6 to this bug report.
- 🔷 The checkpoints are `File` objects. Create a new `File` for each one. Do not add a class.
- 🔷 `review_open` and `review_agent` are nullable. Create them only when a checkpoint is stored.
- 🔷 Close the spec 3 matching work.

### Success scenario

- Undo of a full-file accept or reject rolls the open file back to the latest review checkpoint (**3.8**, **3.9**).

### Current behavior

- What you said
  - Refresh and bulk decide are closed.
  - Full-file undo stays open.
- Full-file undo
  - The menu item is Reset.
  - It sends `FileHistory.decide` with action 0 while the file is still in the queue.
  - Nothing records a checkpoint when the review opens, or when the agent later edits that file.

### Codebase observed behavior

- **3.8** and **3.9** no checkpoints. [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) Reset calls `decide_file(approve_id, 0)`. Nothing records a review state when the file is opened, or when the agent later edits it.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

- These were phases 5 and 6 of [review refresh and bulk decide](done/2026-12-12-FIXED-approval-review-refresh-and-bulk.md). The numbers stay.
- Phase 5 and Phase 6 have fences.
- The checkpoints are two `File` objects from `File.new_fake`. The plan names `File.keep_review` and `ReviewBar.undo_file`.

### ✔️ Phase 5 — Record the two checkpoints (**3.8**, **3.9**)

- [`libocfiles/File.vala`](../../libocfiles/File.vala) holds the two snapshots on the open file.
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `open_file()` stores the first when that open file is in the review queue.
- [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) `flush()` stores the second after it saves that same open file and sends the staged decisions.
- A later open of a queued file replaces the first snapshot and clears the second.
- A refresh of the same review does not take another snapshot.
- This phase does not add the undo action.
- Each checkpoint is a `File` from `File.new_fake`, created inside `keep_review()`.
  - Null means that slot is unused.
  - The proposed text is a `DummyFileBuffer`.
  - The hunk decisions are `staged_parts`.
  - The history id is `file_history_id` on those parts.
- A review with no hunks has no history id on the snapshot.
- The snapshot is not put in `file_cache`.

**`libocfiles/File.vala` — snapshot files**

**Why:** Opening a review and a later agent write are the two checkpoints. `File` already holds text and hunks. The wire format must not gain these two properties.

**Where:** Properties after `staged_parts`. `keep_review()` immediately before `rpc_register()`. Then `bin_write_prop`, then `bin_read_prop`.

**Depends on:** none.

#### Add — snapshot properties, after `staged_parts`

Nullable on purpose. Most files never get a checkpoint. `keep_review()` creates the `File`.

```vala
		/**
		 * Checkpoint taken when this file was opened for review.
		 *
		 * Null until {@link keep_review} stores one.
		 */
		public File? review_open { get; set; default = null; }

		/**
		 * Checkpoint taken when the agent last wrote this file.
		 *
		 * Null until {@link keep_review} stores one.
		 */
		public File? review_agent { get; set; default = null; }
```

#### Add — `keep_review()`, before `rpc_register()`

Creates one snapshot. `agent` false also drops the agent snapshot.

```vala
		/**
		 * Store the open-file snapshot or the agent snapshot.
		 *
		 * ''agent'' false replaces the snapshot taken when the
		 * file was opened for review, and clears the agent
		 * snapshot. ''agent'' true replaces only the snapshot
		 * taken after the agent wrote this open file.
		 *
		 * @param text proposed file text, without red lines
		 * @param parts hunks, including each accepted flag
		 * @param history_id file_history.id for this review
		 * @param agent true for the post-agent snapshot
		 */
		public void keep_review(
			string text,
			Gee.ArrayList<FileDiffPart> parts,
			int64 history_id,
			bool agent
		) {
			var snap = new File.new_fake(this.manager, this.path);
			snap.buffer = new DummyFileBuffer(snap);
			snap.buffer.replace_text(text);
			foreach (var part in parts) {
				var copy = new FileDiffPart();
				copy.id = part.id;
				copy.file_history_id = part.file_history_id;
				if (copy.file_history_id == 0) {
					copy.file_history_id = history_id;
				}
				copy.part_index = part.part_index;
				copy.accepted = part.accepted;
				snap.staged_parts.add(copy);
			}
			if (agent) {
				this.review_agent = snap;
				return;
			}
			this.review_open = snap;
			this.review_agent = null;
		}
```

#### Remove

`bin_write_prop` only.

```vala
				case "display-size":
				case "display-modified":
					return;
```

#### Replace with

```vala
				case "display-size":
				case "display-modified":
				case "review-open":
				case "review-agent":
					return;
```

#### Remove

`bin_read_prop` only. The skip still consumes the value.

```vala
				case "display-size":
				case "display-modified":
					OLLMrpc.Bin.StreamValue.read(ctx, type_byte);
```

#### Replace with

```vala
				case "display-size":
				case "display-modified":
				case "review-open":
				case "review-agent":
					OLLMrpc.Bin.StreamValue.read(ctx, type_byte);
```

**`liboccoder/SourceView.vala` — `open_file()`**

**Why:** Checkpoint 1 is the review shown for this open, not a later refresh.

**Where:** After the deleted-file and normal `show_pending_diff` branches, before `GLib.Idle.add`.

**Depends on:** `File.keep_review()`.

#### Add — after the `delete_id == 0` branch, before `GLib.Idle.add`

Stores the queue row's proposed text and hunk decisions. Skips a file that is not in the review queue.

```vala
				if (this.current_file == file &&
					this.manager.review_files.file_map.has_key(file.path)) {
					file.keep_review(
						file.buffer.contents(),
						this.review_bar.parts,
						this.manager.review_files.file_map.get(file.path).approve_id,
						false);
				}
```

**`liboctools/EditMode/Stream.vala` — `flush()`**

**Why:** Checkpoint 2 is the saved text and the decisions just sent, not the mid-turn staged paint.

**Where:** The staged-decision loop for an open file, immediately before `pending_update = false` on that success path.

**Depends on:** `File.keep_review()`.

#### Remove

```vala
					var server = server_parts.get(i);
					try {
						yield staged_file.manager.rpc.call(new OLLMrpc.Request() {
							method = "FileDiffPart.apply",
							args = OLLMrpc.args("xi", server.id, local.accepted)
						});
```

#### Replace with

The local decision is copied onto the server part before the call, so the snapshot matches what was sent.

```vala
					var server = server_parts.get(i);
					server.accepted = local.accepted;
					try {
						yield staged_file.manager.rpc.call(new OLLMrpc.Request() {
							method = "FileDiffPart.apply",
							args = OLLMrpc.args("xi", server.id, local.accepted)
						});
```

#### Remove

The success path only. The line above is the staged-decision error text.

```vala
							change.result = "Error sending a decision for " + stage_path +
								": " + e.message;
						}
					}
				}
				staged_file.pending_update = false;
```

#### Replace with

```vala
							change.result = "Error sending a decision for " + stage_path +
								": " + e.message;
						}
					}
				}
				staged_file.keep_review(save_text, server_parts, history_id, true);
				staged_file.pending_update = false;
```

### ✔️ Phase 6 — Undo the full-file decision (**3.8**, **3.9**)

- Depends on Phase 5.
- [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) replaces Reset with Undo full-file accept and Undo full-file reject.
- Both call `undo_file()`. That uses the agent snapshot when it is set, otherwise the open snapshot.
- The open file's hunks are all rejected, and the editor text is not the checkpoint text.
  - Write that text with `File.rpc_write`.
  - Refresh the queue and paint the new pending review.
  - This is the **3.9** save. It records a new change.
- Any other open review, including a full-file accept.
  - `FileHistory.decide` with action 0 on the checkpoint history.
  - That resets every hunk and writes `hunk_add` back for one that was rejected.
  - Non-zero decisions from the checkpoint are sent again with `FileDiffPart.apply`.
  - Refresh and paint that pending review.
- [`ollmfilesd/FileDiffPart.vala`](../../ollmfilesd/FileDiffPart.vala) `commit()` on action 0 pokes `since_id` and sets `is_need_approval`, so the file re-enters the queue after it had left.

**`ollmfilesd/FileDiffPart.vala` — `commit()`**

**Why:** Reset currently leaves `is_need_approval` false after a full-file accept, and it does not poke `since_id` while any hunk is still open. The client marker would miss the row.

**Where:** The `reviewed` update and the `if (open)` return in `commit()`.

**Depends on:** none.

#### Remove

```vala
			histories.get(0).reviewed = open ? 0 : 1;
			var poke = (int64) 0;
			if (!open || restore_added) {
				var max_ids = FileHistory.query(db).fetchAllInt64(
					FileHistory.query(db).selectPrepare("SELECT MAX(id) FROM file_history"));
				poke = (max_ids.size > 0 ? max_ids.get(0) : (int64) 0) + 1;
				histories.get(0).since_id = poke;
			}
			FileHistory.query(db).updateById(histories.get(0));
			if (open) {
				db.backupDB();
				return 0;
			}
```

#### Replace with

Action 0 always pokes `since_id`. When that leaves the row open, the file needs approval again.

```vala
			histories.get(0).reviewed = open ? 0 : 1;
			var poke = (int64) 0;
			if (!open || restore_added || action == 0) {
				var max_ids = FileHistory.query(db).fetchAllInt64(
					FileHistory.query(db).selectPrepare("SELECT MAX(id) FROM file_history"));
				poke = (max_ids.size > 0 ? max_ids.get(0) : (int64) 0) + 1;
				histories.get(0).since_id = poke;
			}
			FileHistory.query(db).updateById(histories.get(0));
			if (action == 0 && open) {
				var reopen = history.rpc_manager.get_file_from_active_project(
					histories.get(0).path);
				if (reopen == null) {
					var found = new Gee.ArrayList<FileBase>();
					FileBase.query(db, history.rpc_manager).select(
						"WHERE path = '" + histories.get(0).path.replace("'", "''") +
							"' AND base_type = 'f'",
						found);
					if (found.size > 0) {
						reopen = new File(history.rpc_manager);
						reopen.copy_from(found.get(0), {
							"manager", "buffer", "parent"
						});
					}
				}
				if (reopen != null) {
					reopen.is_need_approval = true;
					reopen.saveToDB(db, null, true);
				}
			}
			if (open) {
				db.backupDB();
				return 0;
			}
```

**`liboccoder/Diff/ReviewBar.vala` — bulk menu**

**Why:** Reset calls `decide_file(approve_id, 0)` only while the file is still queued. Full-file undo has to run after the file has left the queue.

**Where:** The Reset menu item, its action, and the menu button's `clicked` handler. Apply in order.

**Depends on:** `undo_file()`.

#### Remove

```vala
			var reset_file = new GLib.MenuItem("Reset", "bulk.reset-file");
			reset_file.set_icon(new GLib.ThemedIcon("edit-undo-symbolic"));
			file_section.append_item(reset_file);
```

#### Replace with

```vala
			var undo_accept = new GLib.MenuItem("Undo full-file accept", "bulk.undo-accept");
			undo_accept.set_icon(new GLib.ThemedIcon("edit-undo-symbolic"));
			file_section.append_item(undo_accept);
			var undo_reject = new GLib.MenuItem("Undo full-file reject", "bulk.undo-reject");
			undo_reject.set_icon(new GLib.ThemedIcon("edit-undo-symbolic"));
			file_section.append_item(undo_reject);
```

#### Remove

```vala
			var reset_file_action = new GLib.SimpleAction("reset-file", null);
			reset_file_action.activate.connect(() => {
				if (this.file_index >= this.queue.size) {
					return;
				}
				((Gtk.Popover) this.bulk_menu_popover).popdown();
				this.decide_file.begin(this.queue.get(this.file_index).approve_id, 0);
			});
			bulk_actions.add_action(accept_file_action);
			bulk_actions.add_action(reject_file_action);
			bulk_actions.add_action(reset_file_action);
```

#### Replace with

Neither action checks the queue. The file may already have left it.

```vala
			var undo_accept_action = new GLib.SimpleAction("undo-accept", null);
			undo_accept_action.activate.connect(() => {
				this.undo_file.begin();
			});
			var undo_reject_action = new GLib.SimpleAction("undo-reject", null);
			undo_reject_action.activate.connect(() => {
				this.undo_file.begin();
			});
			bulk_actions.add_action(accept_file_action);
			bulk_actions.add_action(reject_file_action);
			bulk_actions.add_action(undo_accept_action);
			bulk_actions.add_action(undo_reject_action);
```

#### Remove

```vala
				if (this.bulk_menu_popover.visible) {
					((Gtk.Popover) this.bulk_menu_popover).popdown();
					return;
				}
				this.bulk_menu_popover.popup();
```

#### Replace with

The two undo actions stay disabled until this open file has a snapshot.

```vala
				if (this.bulk_menu_popover.visible) {
					((Gtk.Popover) this.bulk_menu_popover).popdown();
					return;
				}
				var undo_on = false;
				if (this.source_view.current_file != null) {
					undo_on = this.source_view.current_file.review_open != null ||
						this.source_view.current_file.review_agent != null;
				}
				((GLib.SimpleAction) bulk_actions.lookup_action(
					"undo-accept")).set_enabled(undo_on);
				((GLib.SimpleAction) bulk_actions.lookup_action(
					"undo-reject")).set_enabled(undo_on);
				this.bulk_menu_popover.popup();
```

**`liboccoder/Diff/ReviewBar.vala` — `undo_file()`**

**Why:** Accept and reject undo share the later checkpoint. A rejected file is written back. Any other review is reopened on that same history.

**Where:** New method after `decide_file()`, before `bulk()`.

**Depends on:** Phase 5 snapshots, and the `commit()` poke above.

#### Add — `undo_file()`, after `decide_file()` and before `bulk()`

Uses the agent snapshot when it is set. Writes the checkpoint text only when every open hunk is rejected and the editor text differs. Otherwise resets that history and sends the checkpoint's non-zero decisions again.

```vala
		/**
		 * Roll the open file back to its latest review snapshot.
		 *
		 * The agent snapshot wins when it is set. A file whose
		 * hunks are all rejected is saved from that text and
		 * shown as a new pending review. Any other file is
		 * reset on the snapshot history, then the snapshot's
		 * non-zero decisions are sent again.
		 */
		private async void undo_file()
		{
			if (this.source_view.current_file == null) {
				return;
			}
			var snap = this.source_view.current_file.review_open;
			if (this.source_view.current_file.review_agent != null) {
				snap = this.source_view.current_file.review_agent;
			}
			if (snap == null) {
				return;
			}
			((Gtk.Popover) this.bulk_menu_popover).popdown();
			var rejected_file = this.parts.size > 0;
			for (var i = 0; i < this.parts.size; i++) {
				if (this.parts.get(i).accepted == -1) {
					continue;
				}
				rejected_file = false;
				break;
			}
			if (rejected_file &&
				this.source_view.current_file.buffer.contents() != snap.buffer.contents()) {
				try {
					yield this.source_view.current_file.rpc_write(
						snap.buffer.contents(), "f", "", 0, false);
				} catch (GLib.Error e) {
					GLib.warning("Failed to restore review text: %s", e.message);
					return;
				}
				yield this.source_view.manager.review_files.refresh();
				yield this.source_view.show_pending_diff(this.source_view.current_file);
				return;
			}
			if (snap.staged_parts.size < 1) {
				return;
			}
			var history_id = snap.staged_parts.get(0).file_history_id;
			if (history_id == 0) {
				return;
			}
			OLLMrpc.Response response;
			try {
				response = yield this.source_view.manager.rpc.call(new OLLMrpc.Request() {
					method = "FileHistory.decide",
					args = OLLMrpc.args("xi", history_id, 0)
				});
			} catch (GLib.Error e) {
				GLib.warning("Failed to restore review: %s", e.message);
				return;
			}
			if (response.error != null) {
				GLib.warning("Failed to restore review: %s", response.error.message);
				return;
			}
			for (var i = 0; i < snap.staged_parts.size; i++) {
				var decided = snap.staged_parts.get(i);
				if (decided.accepted == 0) {
					continue;
				}
				try {
					yield this.source_view.manager.rpc.call(new OLLMrpc.Request() {
						method = "FileDiffPart.apply",
						args = OLLMrpc.args("xi", decided.id, decided.accepted)
					});
				} catch (GLib.Error e) {
					GLib.warning("Failed to restore a hunk decision: %s", e.message);
				}
			}
			yield this.source_view.manager.review_files.refresh();
			yield this.source_view.show_pending_diff(this.source_view.current_file);
		}
```

### LLM

- ℹ️ Spec 3: [`docs/specifications/file-03-approval-and-rejection.md`](../specifications/file-03-approval-and-rejection.md).
- ℹ️ Phases 3 and 4 are user-closed in [review refresh and bulk decide](done/2026-12-12-FIXED-approval-review-refresh-and-bulk.md).
- ℹ️ Phases 1 and 2 are user-closed in [file approval and rejection](done/2026-12-12-FIXED-approval-rejection-spec-mismatches.md).
- ℹ️ Spec 2 **2.4** queue follow closed in [finishing and leaving review](2026-12-15-FIXED-finishing-leaving-review.md). Umbrella: [agent editing spec 2](2026-12-19-CLOSED-agent-editing-flow-spec-mismatches.md). Not part of this report.
- ℹ️ The older stacked round stays on [stacked hunk approval](2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).
- ℹ️ Phase sizes from the code as it stood before phases 3 and 4: Phase 5 ~150, Phase 6 ~180.
- ℹ️ Accept undo does not write the file again. A second write of the same text would diff against itself. `FileHistory.decide` action 0 reopens that history. Reject undo writes the checkpoint text, which is the **3.9** save.
- ℹ️ `commit_decided` still returns immediately when action is 0 and the live hunk list is empty. Undo of a zero-hunk accept does not reopen that row.
- ℹ️ `file_writing` starts `open_file` without waiting. If that open finishes after `flush`, checkpoint 1 replaces the post-agent snapshot and checkpoint 2 is cleared. An already-open review does not take that path.
- ℹ️ The checkpoints are nullable `File` objects. `keep_review()` creates one with `File.new_fake` only when a checkpoint is stored. Text is a `DummyFileBuffer`. Decisions are `staged_parts`. The history id is `file_history_id` on those parts. A review with no hunks has no history id stored.
- ✔️ Phase 5 and Phase 6 are applied. `keep_review()` stores the open snapshot and the agent snapshot. Undo full-file accept and Undo full-file reject call `undo_file()`.
- ✅ User closed the spec 3 matching work. This file moved to `docs/bugs/done/`. Device undo was not re-run in that turn.
