/*
 * Copyright (C) 2026 Alan Knowles <alan@roojs.com>
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 3 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public License
 * along with this library; if not, write to the Free Software Foundation,
 * Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA
 */

namespace OLLMfilesd
{
	/**
	 * One hunk on a {@link FileHistory} write.
	 *
	 * The row is stored when the diff is shown, before anyone decides.
	 * {@code hunk_remove} and {@code hunk_add} are on this object for
	 * the wire. They are not columns. No '+' or '-' prefix.
	 * {@code accepted} 0 is undecided, 1 accepted, -1 rejected.
	 */
	public class FileDiffPart : Object, OLLMrpc.Bin.Serializable
	{
		public static void rpc_register()
		{
			OLLMrpc.Bin.register("FileDiffPart", typeof(FileDiffPart));
			OLLMrpc.Request.add_class(
				"FileDiffPart", typeof(FileDiffPart),
				"apply", "xi"
			);
		}

		private ProjectManager rpc_manager;
		private FileHistory history;

		/**
		 * Wire handler for {@code FileDiffPart.apply}.
		 *
		 * @param manager daemon projects and the database
		 * @param history the registered {@code FileHistory} handler
		 */
		public FileDiffPart.for_rpc(ProjectManager manager, FileHistory history)
		{
			Object();
			this.rpc_manager = manager;
			this.history = history;
		}

		public int64 id { get; set; default = 0; }
		public int64 file_history_id { get; set; default = 0; }
		public int part_index { get; set; default = 0; }

		/**
		 * SHA256 of ''hunk_remove'', a NUL, then ''hunk_add''.
		 * A column. {@link compare} uses this instead of the hunk text.
		 */
		public string checksum { get; set; default = ""; }

		/**
		 * Removed lines, joined by newline. No '-' prefix. Not a column.
		 */
		public string hunk_remove { get; set; default = ""; }

		/**
		 * Added lines, joined by newline. No '+' prefix. Not a column.
		 */
		public string hunk_add { get; set; default = ""; }

		/**
		 * True for an unchanged run built in the editor.
		 * Not a database column. {@link hunk_remove} stays
		 * empty. {@link hunk_add} holds the file lines.
		 */
		public bool unchanged { get; set; default = false; }

		/**
		 * First old line, 1-based. Not a column.
		 */
		public int old_line_start { get; set; default = 0; }

		/**
		 * Last old line, 1-based inclusive. Not a column.
		 * Less than {@code old_line_start} means no removal.
		 */
		public int old_line_end { get; set; default = 0; }

		/**
		 * First new line, 1-based. Not a column.
		 */
		public int new_line_start { get; set; default = 0; }

		/**
		 * Last new line, 1-based inclusive. Not a column.
		 * Less than {@code new_line_start} means no addition.
		 */
		public int new_line_end { get; set; default = 0; }

		public int accepted { get; set; default = 0; }
		public int64 decided_at { get; set; default = 0; }

		/**
		 * Set {@code checksum} from {@code hunk_remove} and
		 * {@code hunk_add}. SHA256 of the remove text, a NUL,
		 * then the add text.
		 */
		public void update_sum()
		{
			var sum = new GLib.Checksum(GLib.ChecksumType.SHA256);
			sum.update((uint8[]) (this.hunk_remove + "\0" + this.hunk_add).to_utf8(), -1);
			this.checksum = sum.get_string();
		}

		/**
		 * Compare this part to another file part.
		 *
		 * {@code 0} neither. {@code 1} line numbers only.
		 * {@code 2} checksum only. {@code 3} both.
		 *
		 * @param other the other hunk
		 * @return 0, 1, 2, or 3
		 */
		public int compare(FileDiffPart other)
		{
			var lines = this.old_line_start == other.old_line_start
				&& this.old_line_end == other.old_line_end
				&& this.new_line_start == other.new_line_start
				&& this.new_line_end == other.new_line_end;
			var hunks = this.checksum != "" && this.checksum == other.checksum;
			return lines ? (hunks ? 3 : 1) : (hunks ? 2 : 0);
		}

		/**
		 * ''FileDiffPart.apply'' — accept, reject, or reset one hunk.
		 *
		 * @param request inbound RPC
		 * @param id file_diff_part.id
		 * @param action 1 accept, -1 reject, 0 reset
		 */
		public void apply(OLLMrpc.Request request, int64 id, int action)
		{
			if (!this.history.part.has_key((int) id)) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INTERNAL_ERROR("diff item is not loaded")
				});
				return;
			}
			var item = this.history.part.get((int) id);
			item.commit.begin(this.history, this.rpc_manager.db, action, (obj, res) => {
				var delete_id = (int64) 0;
				try {
					delete_id = item.commit.end(res);
				} catch (GLib.Error e) {
					request.reply(new OLLMrpc.Response() {
						id = request.id,
						error = new OLLMrpc.Error.INTERNAL_ERROR(e.message)
					});
					return;
				}
				var delete_msg = "";
				if (delete_id > 0) {
					delete_msg = delete_id.to_string();
				}
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					msg = delete_msg,
					retval = OLLMrpc.val("o", item)
				});
			});
		}

		/**
		 * Store one decision and write the project file when the
		 * hunk text on disk has to change.
		 *
		 * A file accept or file reject leaves a hunk that is
		 * already decided unchanged. Reset still runs.
		 * Reject writes ''hunk_remove'' and reset of a rejected hunk
		 * writes ''hunk_add''. For a newly added file, reject deletes
		 * the file and reset restores its backup. Later hunks on the
		 * remembered list shift by the line delta. Updates
		 * ''live_stamp'' from {@link File.mtime_on_disk} after the
		 * write, then stores the decision and updates review state.
		 *
		 * @param history the registered {@code FileHistory} handler
		 * @param db daemon database
		 * @param action 1 accept, -1 reject, 0 reset
		 * @return the deletion history id, or 0 if no file was deleted
		 * @throws GLib.Error the project file could not be read or written
		 */
		public async int64 commit(FileHistory history, SQ.Database db, int action) throws GLib.Error
		{
			var histories = new Gee.ArrayList<FileHistory>();
			FileHistory.query(db).select("WHERE id = %lld".printf(this.file_history_id), histories);
			if (histories.size == 0) {
				throw new GLib.IOError.FAILED("history row not found");
			}
			if (action != 0 && this.accepted != 0) {
				return 0;
			}
			var list = history.live.get((int) this.file_history_id);
			var added_delete_id = (int64) 0;
			var restore_added = histories.get(0).change_type == "added" &&
				this.accepted == -1 && action != -1;
			if ((action == -1 && this.accepted != -1) || (action != -1 && this.accepted == -1)) {
				var file = history.rpc_manager.get_file_from_active_project(histories.get(0).path);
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
				if (file == null) {
					throw new GLib.IOError.FAILED("file not found");
				}
				if (action == -1 && histories.get(0).change_type == "added") {
					var revert_history = new FileHistory(
						db, file, "revert", new GLib.DateTime.now_local());
					revert_history.reviewed = 1;
					yield revert_history.commit();
					added_delete_id = revert_history.id;
					if (GLib.FileUtils.test(file.path, GLib.FileTest.EXISTS)) {
						yield GLib.File.new_for_path(file.path).delete_async();
					}
					this.new_line_end = this.new_line_start - 1;
					history.live_stamp.set((int) this.file_history_id, 0);
				}
				if (added_delete_id == 0 && !restore_added) {
					var insert = this.hunk_add;
					if (action == -1) {
						insert = this.hunk_remove;
					}
					if (file.buffer == null) {
						file.manager.buffer_provider.create_buffer(file);
					}
					var span = this.new_line_end < this.new_line_start
						? 0 : (this.new_line_end - this.new_line_start + 1);
						
					if (this.accepted == -1) {
						span = this.old_line_end < this.old_line_start
							? 0 : (this.old_line_end - this.old_line_start + 1);
					}
					var inserted = 0;
					if (insert != "") {
						inserted = insert.split("\n").length;
					}
					var changes = new Gee.ArrayList<FileChange>();
					changes.add(new FileChange(file) {
						start = this.new_line_start,
						end = this.new_line_start + span,
						replacement = insert
					});
					GLib.debug("part write path=%s action=%d start=%d span=%d insert_chars=%d new_start=%d new_end=%d old_start=%d old_end=%d",
						file.path, action, this.new_line_start, span, insert.length,
						this.new_line_start, this.new_line_end, this.old_line_start, this.old_line_end);
					yield file.buffer.apply_edits(changes);
					var delta = inserted - span;
					this.new_line_end = inserted == 0
						? this.new_line_start - 1
						: this.new_line_start + inserted - 1;
					foreach (var other in list) {
						if (other.id == this.id || other.new_line_start < this.new_line_start + span) {
							continue;
						}
						other.new_line_start += delta;
						other.new_line_end += delta;
					}
					history.live_stamp.set((int) this.file_history_id, (int) file.mtime_on_disk());
				}
			}
			this.accepted = action == 0 ? 0 : action;
			this.decided_at = 0;
			if (action != 0) {
				this.decided_at = GLib.get_real_time();
			}
			FileDiffPart.query(db).updateById(this);
			var open = false;
			foreach (var item in list) {
				if (item.accepted == 0) {
					open = true;
				}
			}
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
			var left = new Gee.ArrayList<FileHistory>();
			FileHistory.query(db).select(
				"WHERE filebase_id = %lld AND reviewed = 0 ORDER BY timestamp DESC".printf(
					histories.get(0).filebase_id), left);
			if (left.size > 0) {
				if (action == 1) {
					var row = history.rpc_manager.get_file_from_active_project(
						histories.get(0).path);
					if (row == null) {
						var found = new Gee.ArrayList<FileBase>();
						FileBase.query(db, history.rpc_manager).select(
							"WHERE path = '" + histories.get(0).path.replace("'", "''") +
								"' AND base_type = 'f'", found);
						if (found.size == 0) {
							db.backupDB();
							return 0;
						}
						row = new File(history.rpc_manager);
						row.copy_from(found.get(0), {
							"manager", "buffer", "parent"
						});
					}
					histories.get(0).approve(db, row);
					db.backupDB();
					return 0;
				}
				left.get(0).since_id = poke;
				FileHistory.query(db).updateById(left.get(0));
				db.backupDB();
				return 0;
			}
			var row = history.rpc_manager.get_file_from_active_project(histories.get(0).path);
			if (row == null) {
				var found = new Gee.ArrayList<FileBase>();
				FileBase.query(db, history.rpc_manager).select(
					"WHERE path = '" + histories.get(0).path.replace("'", "''") +
						"' AND base_type = 'f'", found);
				if (found.size == 0) {
					db.backupDB();
					return 0;
				}
				row = new File(history.rpc_manager);
				row.copy_from(found.get(0), { "manager", "buffer", "parent" });
			}
			var targets = new Gee.ArrayList<FileBase>();
			FileBase.query(db, row.manager).select(
				"WHERE path = '" + histories.get(0).path.replace("'", "''") + "'", targets);
			foreach (var target in targets) {
				target.is_need_approval = false;
				target.last_change_type = "";
				if (added_delete_id > 0 && target.id == row.id) {
					target.delete_id = added_delete_id;
				}
				target.saveToDB(db, null, false);
			}
			row.is_need_approval = false;
			row.last_change_type = "";
			if (added_delete_id > 0) {
				row.delete_id = added_delete_id;
			}
			row.saveToDB(db, null, true);
			if (added_delete_id > 0) {
				yield history.rpc_manager.delete_manager.cleanup();
			}
			return added_delete_id;
		}

		/**
		 * Derived hunk patch path (not stored in SQLite).
		 *
		 * @param history parent write chunk
		 * @return cache path under edited/parts
		 */
		public string path(FileHistory history)
		{
			return GLib.Path.build_filename(
				GLib.Environment.get_user_cache_dir(), "ollmchat", "edited", "parts",
				"%lld-%lld-%d-%s.patch".printf(this.file_history_id, this.id, this.part_index,
					GLib.Path.get_basename(history.path)));
		}

		public static SQ.Query<FileDiffPart> query(SQ.Database db)
		{
			return new SQ.Query<FileDiffPart>(db, "file_diff_part");
		}

		/**
		 * Create file_diff_part table.
		 *
		 * @param db Database instance
		 */
		public static void init_db(SQ.Database db)
		{
			string errmsg;
			var query = "CREATE TABLE IF NOT EXISTS file_diff_part (" +
				"id INTEGER PRIMARY KEY, " +
				"file_history_id INT64 NOT NULL DEFAULT 0, " +
				"part_index INTEGER NOT NULL DEFAULT 0, " +
				"accepted INTEGER NOT NULL DEFAULT 0, " +
				"decided_at INT64 NOT NULL DEFAULT 0, " +
				"checksum TEXT NOT NULL DEFAULT '', " +
				"UNIQUE (file_history_id, part_index)" +
				");";
			if (Sqlite.OK != db.db.exec(query, null, out errmsg)) {
				GLib.warning("Failed to create file_diff_part table: %s", db.db.errmsg());
			}
			var migrate_checksum = "ALTER TABLE file_diff_part ADD COLUMN checksum TEXT NOT NULL DEFAULT ''";
			if (Sqlite.OK != db.db.exec(migrate_checksum, null, out errmsg)) {
				if (!errmsg.contains("duplicate column name")) {
					GLib.debug("Migration note (may be expected): %s", errmsg);
				}
			}
		}
	}
}
