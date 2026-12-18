# Unapprove does not reliably restore a rejected new file

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 The new file showed up all green after Bash created it.
- 🔷 Reject should show that the file was deleted and leave the grey bar available.
- 🔷 After selecting the grey bar and pressing Unapprove, the top went red and the bottom went white.

### Success scenario

- Reject removes the file from disk and shows “This file was deleted” with a selectable rejected review band.
- Unapprove restores the exact file and puts the same hunk back into pending review.
- The restored file is green against an empty baseline, with no red or unchanged content from an older file at the same path.

### Current behavior

- Reject → Unapprove of a newly created `sample.txt`.
  - Reject deleted the file, but the client tried to read it for a repaint.
  - After Unapprove, the display did not return to the original all-green state.
  - Before the fix, an isolated daemon reproduction reported `file not found` on reset.

### Codebase observed behavior

- [`ollmfilesd/FileDiffPart.vala`](../../ollmfilesd/FileDiffPart.vala) creates a revert backup before deleting a new file, but tries to reset it as an ordinary edit on a live file. The lookup excludes files removed by cleanup.
- [`ollmfilesd/FileDiffPart.vala`](../../ollmfilesd/FileDiffPart.vala) searches for earlier undecided writes by path, so older file identities can prevent the current file from being marked deleted.
- [`ollmfilesd/FileHistory.vala`](../../ollmfilesd/FileHistory.vala) bypasses the cached hunk on a missing file and can choose a backup from a different file identity.
- [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) does not receive the deletion id, and repaints a reset before refreshing the pending queue.

### Debugging

#### Current debug output

- Desktop client, Reject:
  ```text
  15:41:59.715362: G_LOG_LEVEL_WARNING : SourceView.vala:971: Failed to reload file for diff repaint /home/alan/gitlive/gtktest1/sample.txt: Error opening file /home/alan/gitlive/gtktest1/sample.txt: No such file or directory
  ```

#### Debug code added (remove when complete)

None.

### Proposed fix

#### ✔️ `ollmfilesd/FileDiffPart.vala` — restore using the rejection backup

- Restore the file from the exact backup made at rejection and reindex its original row. Do not copy over a separately recreated file.
- Close or re-open review against the same file identity. Pass the deletion id in `Response.msg`, leaving the existing hunk `retval` intact.

#### Replace with — `apply`, consume and return `commit`'s deletion id

```vala
				var delete_id = (int64) 0;
				try {
					delete_id = item.commit.end(res);
```

#### Add — `apply`, after `id = request.id` in the successful reply

```vala
					msg = delete_id > 0 ? delete_id.to_string() : "",
```

#### Replace with — `commit`, return the deletion id for a new-file rejection

```vala
		public async int64 commit(FileHistory history, SQ.Database db, int action) throws GLib.Error
```

#### Add — `commit`, detect a rejected new-file reset after declaring `added_delete_id`

```vala
			var restore_added = histories.get(0).change_type == "added" &&
				this.accepted == -1 && action != -1;
```

#### Add — `commit`, restore from the recorded backup before the existing `file == null` check

```vala
				if (restore_added) {
					var project = history.rpc_manager.active_project;
					if (project == null) {
						throw new GLib.IOError.NOT_FOUND("No active project for the rejected file");
					}
					if (file != null && file.id != histories.get(0).filebase_id) {
						throw new GLib.IOError.EXISTS("A different file is already indexed at the rejected path");
					}
					var backups = new Gee.ArrayList<FileHistory>();
					FileHistory.query(db).select(
						("WHERE filebase_id = %lld AND change_type = 'revert' " +
							"AND backup_path != '' ORDER BY id DESC LIMIT 1").printf(
							histories.get(0).filebase_id), backups);
					if (backups.size == 0) {
						throw new GLib.IOError.NOT_FOUND("No backup for the rejected file");
					}
					var reindex = file == null;
					if (reindex) {
						var found = new Gee.ArrayList<FileBase>();
						FileBase.query(db, history.rpc_manager).select(
							"WHERE id = %lld".printf(histories.get(0).filebase_id), found);
						if (found.size == 0) {
							throw new GLib.IOError.NOT_FOUND("Rejected file metadata is missing");
						}
						file = new File(history.rpc_manager);
						file.copy_from(found.get(0), { "manager", "buffer", "parent" });
						file.parent = project.project_files.folder_map.get(GLib.Path.get_dirname(file.path));
						if (file.parent == null) {
							throw new GLib.IOError.NOT_FOUND("Rejected file's folder is missing");
						}
					}
					yield GLib.File.new_for_path(backups.get(0).backup_path).copy_async(
						GLib.File.new_for_path(file.path), GLib.FileCopyFlags.NONE);
					file.buffer = null;
					file.delete_id = 0;
					file.last_modified = file.mtime_on_disk();
					file.is_need_approval = action == 0;
					file.last_change_type = action == 0 ? "added" : "";
					file.saveToDB(db, null, false);
					if (reindex) {
						file.parent.children.append(file);
						history.rpc_manager.file_cache.set(file.path, file);
						project.project_files.update_from(project);
					}
					this.new_line_end = this.new_line_start + this.hunk_add.split("\n").length - 1;
					history.live_stamp.set((int) this.file_history_id, (int) file.last_modified);
				}
```

#### Add — `commit`, mark the cached part as current for an absent file after clearing its new line range

```vala
					history.live_stamp.set((int) this.file_history_id, 0);
```

#### Replace with — `commit`, skip the generic splice after restoring the full file

```vala
				if (added_delete_id == 0 && !restore_added) {
```

#### Replace with — `commit`, publish a fresh queue delta when reopening the added row

```vala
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

#### Replace with — `commit`, restrict the sibling query to the same file

```vala
				"WHERE filebase_id = %lld AND reviewed = 0 ORDER BY timestamp DESC".printf(
					histories.get(0).filebase_id), left);
```

#### Replace with — `commit`, change only the current row's tombstone in the targets loop

```vala
				if (added_delete_id > 0 && target.id == row.id) {
```

#### Add — `commit`, return `added_delete_id` at the end and replace existing decision-only early returns with `return 0`

```vala
			return added_delete_id;
```

#### ✔️ `ollmfilesd/FileHistory.vala` — preserve the decided hunk and its baseline

#### Replace with — `parts`, compute the stamp for an added file even when intentionally absent

```vala
			var on_disk = file != null && GLib.FileUtils.test(file.path, GLib.FileTest.EXISTS);
			if (on_disk || histories.get(0).change_type == "added") {
				var stamp = on_disk ? file.mtime_on_disk() : (int64) 0;
```

#### Replace with — `rebuild_parts`, read backup history only for the matching file identity

```vala
				"WHERE filebase_id = %lld AND reviewed = 0 ORDER BY id ASC LIMIT 1".printf(
					history.filebase_id),
```

```vala
					("WHERE filebase_id = %lld AND id < %lld " +
						"AND backup_path != '' ORDER BY id DESC").printf(history.filebase_id, history.id),
```

#### Add — `commit_decided`, collect hunk deletion ids and return the same metadata on bulk reject

```vala
			var delete_id = (int64) 0;
```

```vala
					delete_id = int64.max(delete_id, yield part.commit(this, this.rpc_manager.db, action));
```

```vala
				msg = delete_id > 0 ? delete_id.to_string() : "",
```

#### ✔️ `liboccoder/Diff/ReviewBar.vala` — use the decision result before repaint

#### Add — `send_part`, consume the deletion id ahead of the buffer splice

```vala
			var delete_id = int64.parse(response.msg);
			if (delete_id > 0 && file != null && file == this.source_view.current_file) {
				file.delete_id = delete_id;
				yield this.source_view.manager.review_files.refresh();
				this.part_sending = false;
				return;
			}
```

#### Add — `send_part`, clear deleted state before repaint on successful reset

```vala
			if (file != null && file.delete_id > 0 && action == 0) {
				file.delete_id = 0;
				yield this.source_view.manager.review_files.refresh();
				this.part_sending = false;
				return;
			}
```

#### Add — `decide_file`, retain the decided hunk for file-level Reject and show the deleted state

```vala
			var delete_id = int64.parse(response.msg);
			if (delete_id > 0) {
				this.update_diff((Gee.ArrayList<OLLMfiles.FileDiffPart>) response.retval.get_object(),
					this.file_index);
				file.delete_id = delete_id;
				yield this.source_view.manager.review_files.refresh();
				return;
			}
```

#### Replace with — `on_map_clicked`, make the retained decided band selectable even though its queue entry is gone

```vala
			var rejected_file = this.source_view.current_file != null &&
				this.source_view.current_file.delete_id > 0 && this.queue.size == 0;
			if (this.active == i && !rejected_file) {
				return;
			}
			this.active = i;
			if (this.source_view.current_file == null ||
				(!rejected_file && (this.file_index >= this.queue.size ||
					this.source_view.current_file.path != this.queue.get(this.file_index).path))) {
```

#### Replace with — `update_diff`, keep the closed file caption when rejecting a newly added file

```vala
			this.file_nav.visible = this.live_queue
				? this.file_count > 0 || (editor_is_bar && this.source_view.current_file.delete_id > 0)
				: this.file_count > 1;
```

#### Replace with — `sync_pending`, label a closed review that deleted the file

```vala
					this.file_nav_btn.label = current_file.delete_id > 0
						? "Changes rejected" : "Changes accepted";
```

#### ✔️ `liboccoder/SourceView.vala` — keep deleted and restored presentation in sync

#### Add — `open_file` delete-id notify handler, exit the deleted presentation on reset

```vala
						return;
					}
					this.deleted_banner.visible = false;
					this.source_view.remove_css_class("file-deleted");
					this.scrolled_window.visible = true;
					this.save_button.sensitive = true;
	#if !ANDROID
					this.source_view.editable = true;
	#endif
```

#### Replace with — `show_pending_diff`, only read existing file contents

```vala
				if (repaint && !this.deleted_banner.visible) {
```

#### Replace with — `handle_file_deleted`, clear source marks before emptying the buffer

```vala
				var buffer = this.source_view.buffer as GtkSource.Buffer;
				var start = Gtk.TextIter();
				var end = Gtk.TextIter();
				buffer.get_bounds(out start, out end);
				buffer.remove_source_marks(start, end, null);
				buffer.set_text("", -1);
```

### LLM

- ℹ️ The live DB contained multiple filebase ids for the same path and an actual `revert` backup for the latest addition. Do not change the live project or its database in the test.
- ✔️ The existing `test-review-write-stream-fresh` scenario drives the editor against its stub file server. It presses Reject, checks the deleted banner and retained band, selects the band, and presses Unapprove. It checks that the original bytes are restored and every line is green with no red marks.
- ✔️ The base review-flow test and all three write-stream scenarios passed.
- ℹ️ Vala sections read: `temporary-variables`, `this-prefix`, `reducing-nesting`, `switch-case`, `defensive-code-null-checks`, `method-names-new-methods`, `line-length-breaking`, `brace-placement`, `agent-compliance-gate`, `string-interpolation`, `null-coalescing`, `glib-namespace-prefix`, `file-info-try-catch`, `try-catch-scope`, `avoiding-nullable-types`, `gee-hashmap-access`, `gee-arraylist-access`, `sql-table-aliases`, `signal-handlers-construct`, `property-initialization`, `debug-warning-statements`, `string-array-operations`, `docblocks`.
- ✅ Archived 2026-12-18. User closed with other **✔️** reports; device verify deferred to a later global sweep.
