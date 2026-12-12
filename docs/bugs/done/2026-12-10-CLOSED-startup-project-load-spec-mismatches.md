# Startup and project load behavior does not match spec 1

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Create a bug report detailing where current startup and project load behavior does not match specification 1 (`docs/specifications/file-01-startup-and-project-load.md`).
- 🔷 Include concrete **Remove** / **Replace with** / **Add** proposals under **Proposed fix**.

### Success scenario

- Switching projects closes the previous project's open file and clears its selection and completion markers (**1.1**).
- `Folder.fetch_pending_approvals` reconciles all pending rows for the active project before replying, classifying missing or unreadable files as deleted, selecting the first readable non-empty pending backup for the same file ID, and dropping entries with no restorable backup (**1.3.2–1.3.4**).
- When a file operation discovers a deleted file with stale pending history, the daemon replies to the operation first and then notifies the client that the project's review queue is out of date (**1.3.5**).
- Queue request failures show a toast instead of a header banner, while keeping the previous list intact and showing no queue loading message while requests are in flight (**1.3.6**).
- Opening a project falls back in order: last open file (when reopenable), oldest reviewable file, or automatic project file navigation with the top-level folder selected and its contents shown (**1.4**).
- When the review queue is empty, the diff bar is hidden with no "no changes need reviewing" button (**1.4**).
- When the open file has no changes to review but another file does, the review bar stays at the bottom left rather than stretching across the full width of the editor (**1.4**).

### Current behavior

- Project switch (**1.1**)
  - Selecting a different project updates the file navigation project without closing the previous project's open file or clearing its review state.
- Queue deletion reconciliation and backup lookup (**1.3.2–1.3.4**)
  - Missing files whose newest pending row is `modified` or `added` stay in the queue as modifications or additions instead of being reconciled as deletions.
  - Deleted rows with a non-empty `backup_path` are not verified for readability or non-empty content.
  - Unreadable earlier backups abort the pending-queue query instead of being skipped.
  - When an earlier pending backup is found for an empty deletion row, the queue keeps the earlier row's `change_type` (such as `modified`) instead of presenting one deletion review backed by that snapshot.
- File operation staleness notification (**1.3.5**)
  - A file read that hits a deleted file replies with an error without notifying the client that the project's review queue is out of date.
- Queue error presentation (**1.3.6**)
  - A failed queue refresh shows a header banner instead of a toast.
- Project open selection and review bar layout (**1.4**)
  - If there are pending reviews at startup, the last open file is skipped instead of reopened.
  - If there is no last open file, or the last open file cannot be reopened, the editor does not open the file with the oldest reviewable change.
  - If there is no reviewable file to open at startup, file navigation does not open automatically with the top-level folder selected and its contents shown.
  - When a file is open and the queue is empty, the diff bar stays visible with a "no changes need reviewing" button.
  - When the open file has no pending changes but another file does, the review bar stretches across the full width of the editor instead of staying at the bottom left.

### Codebase observed behavior

- **1.1:** [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) defines `close_file()`, but nothing calls it; [`liboccoder/CoderView.vala`](../../../liboccoder/CoderView.vala) `projects.chosen` only updates `this.files.project` and activates the file overlay.
- **1.3.2–1.3.4:** [`ollmfilesd/FileWithHistory.vala`](../../../ollmfilesd/FileWithHistory.vala) `pending()` only checks rows that already have `change_type = 'deleted' AND backup_path = '' AND reviewed = 0`, does not check disk state for other pending rows, and lets `query_info` throw on unreadable backups.
- **1.3.5:** [`ollmfilesd/File.vala`](../../../ollmfilesd/File.vala) `read()` replies with `INTERNAL_ERROR` on `load_contents` failure and returns without checking pending history or emitting `event.project.invalidate_cache`.
- **1.3.6:** [`libocfiles/ReviewFiles.vala`](../../../libocfiles/ReviewFiles.vala) `refresh()` emits `Banner.show` on RPC failure; [`ollmapp/Window.vala`](../../../ollmapp/Window.vala) and [`ollmapp/android/OllmchatWindow.vala`](../../../ollmapp/android/OllmchatWindow.vala) have no `Adw.ToastOverlay` or `Toast.show` handler.
- **1.4:** [`liboccoder/AgentPi/Factory.vala`](../../../liboccoder/AgentPi/Factory.vala), [`liboccoder/AgentFactory.vala`](../../../liboccoder/AgentFactory.vala), and [`liboccoder/Skill/Factory.vala`](../../../liboccoder/Skill/Factory.vala) gate `open_file(active_file)` on `review_files.get_n_items() < 1` and have no fallback to the oldest reviewable file or automatic file navigation; [`liboccoder/File/Overlay.vala`](../../../liboccoder/File/Overlay.vala) does not auto-select the top-level folder on desktop; [`liboccoder/Diff/ReviewBar.vala`](../../../liboccoder/Diff/ReviewBar.vala) `sync_pending()` shows `"no changes need reviewing"` on an empty queue and expands `file_nav` / `file_nav_btn` when `!on_list`.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

### ✅ Phase 1 — Close previous open file on project switch (1.1)

- [`liboccoder/CoderView.vala`](../../../liboccoder/CoderView.vala) — `projects.chosen`

#### Remove

```vala
			this.projects.chosen.connect((folder) => {
				var same = this.files.project.is_project &&
					this.files.project.path == folder.path;
				if (!same) {
					this.files.project = folder;
				}
				if (this.files is File.Overlay) {
					((File.Overlay) this.files).activate(
						File.Overlay.OpenReason.PROJECT);
				}
			});
```

#### Replace with

```vala
			this.projects.chosen.connect((folder) => {
				var same = this.files.project.is_project &&
					this.files.project.path == folder.path;
				if (!same) {
					this.editor.close_file();
					this.files.project = folder;
				}
				if (this.files is File.Overlay) {
					((File.Overlay) this.files).activate(
						File.Overlay.OpenReason.PROJECT);
				}
			});
```

### ✅ Phase 2 — Reconcile missing pending files and unreadable backups (1.3.2–1.3.4)

- [`ollmfilesd/FileWithHistory.vala`](../../../ollmfilesd/FileWithHistory.vala) — `pending()`
  - Reconcile all pending (`reviewed = 0`) rows in `root_scope` before running the queue SQL.
  - For any pending file whose disk state is missing or cannot be determined, walk that `filebase_id`'s rows newest-first (stopping at the first `reviewed != 0` row) to find the first readable, non-empty backup.
  - Keep one `deleted` pending row pointing at that backup if found; otherwise mark the pending rows `reviewed = 1` (leaving `status = 0`) and clear `filebase.is_need_approval`.

#### Remove

```vala
			var empties = new Gee.ArrayList<FileHistory>();
			FileHistory.query(manager.db).select(
				"WHERE change_type = 'deleted' AND backup_path = '' AND reviewed = 0" +
					root_scope,
				empties);
			foreach (var empty in empties) {
				var prior = new Gee.ArrayList<FileHistory>();
				FileHistory.query(manager.db).select(
					"WHERE filebase_id = %lld AND id < %lld ORDER BY id DESC".printf(
						empty.filebase_id, empty.id),
					prior);
				var pending_data = false;
				foreach (var old in prior) {
					if (old.reviewed != 0) {
						break;
					}
					if (old.backup_path == "" ||
						!GLib.FileUtils.test(old.backup_path, GLib.FileTest.EXISTS)) {
						continue;
					}
					var old_info = GLib.File.new_for_path(old.backup_path).query_info(
						GLib.FileAttribute.STANDARD_SIZE, GLib.FileQueryInfoFlags.NONE, null);
					if (old_info.get_size() < 1) {
						continue;
					}
					pending_data = true;
					break;
				}
				var max_ids = FileHistory.query(manager.db).fetchAllInt64(
					FileHistory.query(manager.db).selectPrepare(
						"SELECT MAX(id) FROM file_history"));
				empty.reviewed = 1;
				empty.since_id = (max_ids.size > 0 ? max_ids.get(0) : (int64) 0) + 1;
				FileHistory.query(manager.db).updateById(empty);
				if (pending_data) {
					continue;
				}
				var bases = new Gee.ArrayList<FileBase>();
				FileBase.query(manager.db, manager).select(
					"WHERE id = %lld".printf(empty.filebase_id),
					bases);
				if (bases.size < 1) {
					continue;
				}
				bases.get(0).is_need_approval = false;
				bases.get(0).last_change_type = "";
				bases.get(0).saveToDB(manager.db, null, false);
			}
```

#### Replace with

```vala
			var pending_rows = new Gee.ArrayList<FileHistory>();
			FileHistory.query(manager.db).select(
				"WHERE reviewed = 0" + root_scope + " ORDER BY id DESC",
				pending_rows);
			var checked_ids = new Gee.HashSet<int64?>();
			foreach (var head in pending_rows) {
				if (checked_ids.contains(head.filebase_id)) {
					continue;
				}
				checked_ids.add(head.filebase_id);
				var missing = head.change_type == "deleted";
				if (!missing) {
					try {
						var disk_info = GLib.File.new_for_path(head.path).query_info(
							GLib.FileAttribute.STANDARD_TYPE,
							GLib.FileQueryInfoFlags.NONE, null);
						missing = disk_info.get_file_type() != GLib.FileType.REGULAR;
					} catch (GLib.Error e) {
						missing = true;
					}
				}
				if (!missing) {
					continue;
				}
				var chain = new Gee.ArrayList<FileHistory>();
				FileHistory.query(manager.db).select(
					"WHERE filebase_id = %lld ORDER BY id DESC".printf(head.filebase_id),
					chain);
				var usable_backup = "";
				foreach (var row in chain) {
					if (row.reviewed != 0) {
						break;
					}
					if (row.backup_path == "" ||
						!GLib.FileUtils.test(row.backup_path, GLib.FileTest.EXISTS)) {
						continue;
					}
					try {
						var info = GLib.File.new_for_path(row.backup_path).query_info(
							GLib.FileAttribute.STANDARD_SIZE,
							GLib.FileQueryInfoFlags.NONE, null);
						if (info.get_size() < 1) {
							continue;
						}
						var stream = GLib.File.new_for_path(row.backup_path).read(null);
						stream.close(null);
					} catch (GLib.Error e) {
						continue;
					}
					usable_backup = row.backup_path;
					break;
				}
				var max_ids = FileHistory.query(manager.db).fetchAllInt64(
					FileHistory.query(manager.db).selectPrepare(
						"SELECT MAX(id) FROM file_history"));
				var poke = (max_ids.size > 0 ? max_ids.get(0) : (int64) 0) + 1;
				if (usable_backup != "") {
					var changed = head.change_type != "deleted" ||
						head.backup_path != usable_backup;
					head.change_type = "deleted";
					head.backup_path = usable_backup;
					if (changed) {
						head.since_id = poke;
						FileHistory.query(manager.db).updateById(head);
					}
					foreach (var row in chain) {
						if (row.id == head.id || row.reviewed != 0) {
							continue;
						}
						if (row.change_type == "deleted" && row.backup_path == "") {
							row.reviewed = 1;
							row.since_id = poke;
							FileHistory.query(manager.db).updateById(row);
						}
					}
					var bases = new Gee.ArrayList<FileBase>();
					FileBase.query(manager.db, manager).select(
						"WHERE id = %lld".printf(head.filebase_id), bases);
					if (bases.size > 0 && bases.get(0).last_change_type != "deleted") {
						bases.get(0).is_need_approval = true;
						bases.get(0).last_change_type = "deleted";
						bases.get(0).saveToDB(manager.db, null, false);
					}
					continue;
				}
				foreach (var row in chain) {
					if (row.reviewed != 0) {
						break;
					}
					row.reviewed = 1;
					row.since_id = poke;
					FileHistory.query(manager.db).updateById(row);
				}
				var bases = new Gee.ArrayList<FileBase>();
				FileBase.query(manager.db, manager).select(
					"WHERE id = %lld".printf(head.filebase_id), bases);
				if (bases.size < 1) {
					continue;
				}
				bases.get(0).is_need_approval = false;
				bases.get(0).last_change_type = "";
				bases.get(0).saveToDB(manager.db, null, false);
			}
```

### ✅ Phase 3 — Notify when a file operation finds stale pending history (1.3.5)

- [`ollmfilesd/File.vala`](../../../ollmfilesd/File.vala) — `read()`
  - Reply to `File.read` first, then check if the active project has pending history for the missing path and emit `event.project.invalidate_cache`.

#### Remove

```vala
			} catch (GLib.Error e) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INTERNAL_ERROR(e.message)
				});
				return;
			}
```

#### Replace with

```vala
			} catch (GLib.Error e) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INTERNAL_ERROR(e.message)
				});
				if (GLib.FileUtils.test(path, GLib.FileTest.EXISTS) ||
					this.manager.active_project == null ||
					this.manager.db == null) {
					return;
				}
				var stale = new Gee.ArrayList<FileHistory>();
				FileHistory.query(this.manager.db).select(
					"WHERE path = '" + path.replace("'", "''") +
						"' AND reviewed = 0 LIMIT 1",
					stale);
				if (stale.size == 0) {
					return;
				}
				this.manager.notification(new OLLMrpc.Notification() {
					method = "event.project.invalidate_cache",
					object_type = "Project",
					message = this.manager.active_project.path
				});
				return;
			}
```

### ✅ Phase 4 — Toast queue errors instead of header banners (1.3.6)

- [`libocfiles/ReviewFiles.vala`](../../../libocfiles/ReviewFiles.vala) — `refresh()`

#### Remove

```vala
					this.manager.rpc.notification (new OLLMrpc.Notification () {
						method = "Banner.show",
						message = "Could not refresh pending files: " + e.message
					});
```

#### Replace with

```vala
					this.manager.rpc.notification (new OLLMrpc.Notification () {
						method = "Toast.show",
						message = "Could not refresh the review queue: " + e.message
					});
```

- [`ollmapp/Window.vala`](../../../ollmapp/Window.vala) — add `toast_overlay` field, wrap `toolbar_view`, and handle `Toast.show`

#### Remove

```vala
		private Adw.Banner tool_error_banner;
```

#### Replace with

```vala
		private Adw.ToastOverlay toast_overlay;
		private Adw.Banner tool_error_banner;
```

#### Remove

```vala
					case "Alert.show":
						var alert = new Adw.AlertDialog("Alert", notif.message);
						alert.add_response("ok", "OK");
						alert.choose.begin(this, null);
						return;
```

#### Replace with

```vala
					case "Toast.show":
						this.toast_overlay.add_toast(new Adw.Toast(notif.message));
						return;

					case "Alert.show":
						var alert = new Adw.AlertDialog("Alert", notif.message);
						alert.add_response("ok", "OK");
						alert.choose.begin(this, null);
						return;
```

#### Remove

```vala
			this.set_content(toolbar_view);
```

#### Replace with

```vala
			this.toast_overlay = new Adw.ToastOverlay() {
				child = toolbar_view
			};
			this.set_content(this.toast_overlay);
```

- [`ollmapp/android/OllmchatWindow.vala`](../../../ollmapp/android/OllmchatWindow.vala) — add `toast_overlay` field, wrap `toolbar_view`, and handle `Toast.show`

#### Remove

```vala
		private Adw.Banner tool_error_banner;
```

#### Replace with

```vala
		private Adw.ToastOverlay toast_overlay;
		private Adw.Banner tool_error_banner;
```

#### Remove

```vala
					case "Alert.show":
						var alert = new Adw.AlertDialog("Alert", notif.message);
						alert.add_response("ok", "OK");
						alert.choose.begin(this, null);
						return;
```

#### Replace with

```vala
					case "Toast.show":
						this.toast_overlay.add_toast(new Adw.Toast(notif.message));
						return;

					case "Alert.show":
						var alert = new Adw.AlertDialog("Alert", notif.message);
						alert.add_response("ok", "OK");
						alert.choose.begin(this, null);
						return;
```

#### Remove

```vala
			this.content = toolbar_view;
```

#### Replace with

```vala
			this.toast_overlay = new Adw.ToastOverlay() {
				child = toolbar_view
			};
			this.content = this.toast_overlay;
```

### ✅ Phase 5 — Project open fallback order, auto file navigation, and `ReviewBar` layout (1.4)

- [`liboccoder/Diff/ReviewBar.vala`](../../../liboccoder/Diff/ReviewBar.vala) — `sync_pending()`
  - Hide the bar when the queue is empty and there is no completed review to keep on screen.
  - Keep `file_nav` and `file_nav_btn` non-expanding at the bottom left when `!on_list`.

#### Remove

```vala
			this.visible = this.file_count > 0 || current_file != null;
			GLib.debug("review queue files=%d visible=%s",
				this.file_count, this.visible.to_string());
			this.file_nav.visible = this.file_count > 0 || current_file != null;
			this.file_prev.visible = this.file_count > 1 && on_list;
			this.file_next.visible = this.file_count > 1 && on_list;
			this.file_nav.hexpand = !on_list;
			this.file_nav_btn.hexpand = !on_list;
			this.map_host.visible = on_list;
			this.bulk_btn.visible = on_list;
			if (this.file_count < 1) {
				var keep_bar = current_file != null && this.parts.size > 0;
				if (keep_bar) {
					foreach (var part in this.parts) {
						if (part.accepted == 0) {
							keep_bar = false;
							break;
						}
					}
				}
				if (keep_bar) {
					this.file_nav_btn.label = current_file.delete_id > 0
						? "Changes rejected" : "Changes accepted";
					this.file_nav_btn.remove_css_class("oc-review-cta");
					this.file_nav.visible = true;
					this.map_host.visible = true;
					this.map_area.visible = true;
					this.accept_btn.visible = false;
					this.reject_btn.visible = false;
					this.pending_label.visible = false;
					return;
				}
				this.file_nav_btn.label = "no changes need reviewing";
				this.file_nav_btn.remove_css_class("oc-review-cta");
				this.accept_btn.visible = false;
				this.reject_btn.visible = false;
				this.pending_label.visible = false;
				this.map_area.visible = false;
				return;
			}
```

#### Replace with

```vala
			this.file_prev.visible = this.file_count > 1 && on_list;
			this.file_next.visible = this.file_count > 1 && on_list;
			this.file_nav.hexpand = false;
			this.file_nav_btn.hexpand = false;
			this.file_nav.halign = Gtk.Align.START;
			this.map_host.visible = on_list;
			this.bulk_btn.visible = on_list;
			if (this.file_count < 1) {
				var keep_bar = current_file != null && this.parts.size > 0;
				if (keep_bar) {
					foreach (var part in this.parts) {
						if (part.accepted == 0) {
							keep_bar = false;
							break;
						}
					}
				}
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
				this.visible = false;
				this.file_nav.visible = false;
				this.accept_btn.visible = false;
				this.reject_btn.visible = false;
				this.pending_label.visible = false;
				this.map_area.visible = false;
				return;
			}
			this.visible = true;
			this.file_nav.visible = true;
			GLib.debug("review queue files=%d visible=%s",
				this.file_count, this.visible.to_string());
```

- [`liboccoder/File/Overlay.vala`](../../../liboccoder/File/Overlay.vala) — `activate()`
  - On desktop, select the top-level project folder once loaded when no folder is selected so its contents show without a click.

#### Remove

```vala
			if (this.form != Form.TABLET) {
				this.face_stack.visible_child_name = "entry";
				if (reason == OpenReason.BUTTON ||
					!this.folder_tree.folders.loaded.contains(this.project.path)) {
					this.folder_tree.folders.load.begin(this.project);
				}
				this.entry.text = "";
```

#### Replace with

```vala
			if (this.form != Form.TABLET) {
				this.face_stack.visible_child_name = "entry";
				if (reason == OpenReason.BUTTON ||
					!this.folder_tree.folders.loaded.contains(this.project.path)) {
					this.folder_tree.folders.load.begin(this.project, (obj, res) => {
						this.folder_tree.folders.load.end(res);
						if (this.folder_tree.tree_selection.selected == Gtk.INVALID_LIST_POSITION &&
							this.folder_tree.tree_selection.n_items > 0) {
							this.folder_tree.tree_selection.selected = 0;
						}
					});
				}
				if (this.folder_tree.folders.loaded.contains(this.project.path) &&
					this.folder_tree.tree_selection.selected == Gtk.INVALID_LIST_POSITION &&
					this.folder_tree.tree_selection.n_items > 0) {
					this.folder_tree.tree_selection.selected = 0;
				}
				this.entry.text = "";
```

- [`liboccoder/AgentPi/Factory.vala`](../../../liboccoder/AgentPi/Factory.vala), [`liboccoder/AgentFactory.vala`](../../../liboccoder/AgentFactory.vala), and [`liboccoder/Skill/Factory.vala`](../../../liboccoder/Skill/Factory.vala) — identical startup open-file block after `restore_active_state`

#### Remove

```vala
					if (this.project_manager.review_files.get_n_items() < 1 &&
						this.project_manager.active_file != null) {
						yield this.widget.editor.open_file(this.project_manager.active_file);
					}
```

#### Replace with

```vala
					if (this.project_manager.active_file != null) {
						yield this.widget.editor.open_file(this.project_manager.active_file);
					}
					if (this.project_manager.active_file == null &&
						this.project_manager.active_project != null &&
						this.project_manager.review_files.get_n_items() > 0) {
						OLLMfiles.FileWithHistory? oldest = null;
						foreach (var row in this.project_manager.review_files.file_map.values) {
							if (oldest == null || row.approve_id < oldest.approve_id) {
								oldest = row;
							}
						}
						if (oldest != null) {
							var pending_file = yield this.project_manager.active_project.fetch_file(
								oldest.path);
							if (pending_file != null) {
								yield this.widget.editor.open_file(pending_file);
							}
						}
					}
					if (this.widget.editor.current_file == null &&
						this.project_manager.active_project != null &&
						this.widget.files is OLLMcoder.File.Overlay) {
						((OLLMcoder.File.Overlay) this.widget.files).activate(
							OLLMcoder.File.Overlay.OpenReason.PROJECT);
					}
```

### LLM

- ℹ️ Spec source: [`docs/specifications/file-01-startup-and-project-load.md`](../../specifications/file-01-startup-and-project-load.md).
- ℹ️ Related open/applied bug for **1.2**: [`docs/bugs/2026-12-05-ISSUE-startup-project-rescan-skipped.md`](../2026-12-05-ISSUE-startup-project-rescan-skipped.md) (`Status: ✔️`, applied in `ollmfilesd/ProjectManager.vala`, awaiting rebuild/restart verify).
- ℹ️ Related closed bugs: [`docs/bugs/done/2026-12-05-CLOSED-deleted-file-approval-without-content.md`](2026-12-05-CLOSED-deleted-file-approval-without-content.md), [`docs/bugs/done/2026-12-05-CLOSED-deleted-file-shown-empty.md`](2026-12-05-CLOSED-deleted-file-shown-empty.md), [`docs/bugs/done/2026-11-16-FIXED-diff-preview-open-and-map.md`](2026-11-16-FIXED-diff-preview-open-and-map.md).
- ℹ️ Note on Phase 5 (`AgentFactory.vala` and `Skill/Factory.vala`): indentation in those two files is one tab shallower than `AgentPi/Factory.vala`; adjust leading tabs when applying.
- ✅ User confirmed the spec 1 changes done on 2026-12-12. Moved from `docs/bugs/2026-12-10-ISSUE-startup-project-load-spec-mismatches.md`.
