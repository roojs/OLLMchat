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
	 * Represents a file change history entry.
	 * Handles backup creation and database storage for file changes.
	 * 
	 * This class tracks what happened to each file during command execution
	 * and edit file actions. It is organized around files (what users understand),
	 * not operations (implementation details).
	 * 
	 * == Key Purpose ==
	 * 
	 * This table is primarily for user review, approval, and restoration of changes:
	 * - User thinks in terms of files: "What happened to file X?" rather than "What operations occurred?"
	 * - Listing file changes for user review before applying them
	 * - Backing up files so they can be compared (diff)
	 * - Approving/rejecting file changes with ability to restore if rejected
	 * - Restoring files if changes are rejected
	 * - Reviewing what changed and when for each file
	 * 
	 * == Ignored Files ==
	 * 
	 * Files with `is_ignored = true` are filtered out and not tracked in the
	 * file_history table. Only non-ignored files are recorded in the history
	 * for user review and approval.
	 */
	public class FileHistory : Object
	{
		/**
		 * Database ID.
		 */
		public int64 id { get; set; default = 0; }
		
		/**
		 * The file path (primary identifier - what user cares about).
		 */
		public string path { get; set; default = ""; }
		
		/**
		 * Reference to filebase record (0 for new files or deleted files).
		 * Deleted files are removed from filebase.
		 */
		public int64 filebase_id { get; set; default = 0; }
		
		/**
		 * When the change occurred (when file was removed or changed).
		 * For overlay/command execution updates, all timestamps for the same
		 * command/run/edit should be the same (based on when the command/run/edit
		 * started, NOT when the record was created).
		 */
		public int64 timestamp { get; set; default = 0; }
		
		/**
		 * Change type: "added", "modified", or "deleted".
		 * User-friendly: "file X was deleted", "file Y was modified", "file Z was added".
		 * 
		 * Note: Type changes (file→folder, folder→file) are just delete + add, not a separate action.
		 * Note: Renames use change_type="deleted" with moved_to filled in (file was deleted from original path, moved to new path).
		 * Note: Renames also use change_type="added" with moved_from filled in (file was added at new path, moved from old path).
		 */
		public string change_type { get; set; default = ""; }
		
		/**
		 * The file type before it was changed (matches filebase base_type standard).
		 * Type identifiers: "f" = File, "d" = Folder/Directory, "fa" = FileAlias (alias/symlink).
		 * 
		 * Note: FileAlias always uses "fa" regardless of whether it points to a file or folder (no "da" distinction).
		 * 
		 * For history purposes - represents what the file was before the change:
		 * - For "added": represents the type of the new file
		 * - For "deleted": represents what type it was before deletion
		 * - For "modified": represents the file type (usually "f")
		 */
		public string base_type { get; set; default = ""; }
		
		/**
		 * Path where the old version will be saved (empty string "" for new files).
		 * This is the path where FileHistory class will save the backup of the original file.
		 * Used for restoration if change is rejected.
		 * 
		 * For new files: backup_path = "" (empty string, no backup needed)
		 * For modified/deleted files: backup_path = path where backup file will be created
		 * 
		 * Note: backup_path will be removed from filebase table - this is the only place to store it.
		 * Note: FileHistory class is responsible for creating backups (this responsibility used to be in ProjectManager or elsewhere).
		 * Note: The filebase contains the 'new file' info and the real file has the contents - so backup_path will be empty "" for new files.
		 */
		public string backup_path { get; set; default = ""; }
		
		/**
		 * Chunk review closed flag (0 = open, 1 = every hunk decided or whole-file done).
		 *
		 * {@link FileDiffPart.accepted} is 0 undecided, 1 accepted, -1 rejected.
		 * Whole-file approve/reject sets {@code reviewed=1}.
		 */
		public int reviewed { get; set; default = 0; }

		/**
		 * Sync poke for pending-list delta fetch.
		 * Default {@code 0} on insert (new rows use {@link id} &gt; marker).
		 * Set to {@code MAX(id)+1} on in-place reviewed flip.
		 */
		public int64 since_id { get; set; default = 0; }
		
		/**
		 * Target path if file was previously an alias (symlink target).
		 * Empty string "" if file was not an alias.
		 * Stored for restoration purposes.
		 */
		public string alias_target { get; set; default = ""; }
		
		/**
		 * Destination path (for rename operations when file was deleted - file was moved to here).
		 * For renames: change_type="deleted", path = original path, moved_to = destination path.
		 * Empty string "" for non-rename operations (regular delete, add, modify).
		 * 
		 * NOTE: Rename tracking (moved_to/moved_from) is not currently supported.
		 * This would require additional tracking in the scanning system to detect and correlate
		 * MOVED events with source and destination paths. For now, renames are tracked
		 * as separate "deleted" and "added" events without the moved_to/moved_from fields.
		 * This is a future enhancement to keep the initial implementation simple.
		 */
		public string moved_to { get; set; default = ""; }
		
		/**
		 * Source path (for rename operations when file was added - file was moved from here).
		 * For renames: change_type="added", path = new path, moved_from = original path.
		 * Empty string "" for non-rename operations (regular add, delete, modify).
		 * 
		 * NOTE: Rename tracking (moved_to/moved_from) is not currently supported.
		 * This would require additional tracking in the scanning system to detect and correlate
		 * MOVED events with source and destination paths. For now, renames are tracked
		 * as separate "deleted" and "added" events without the moved_to/moved_from fields.
		 * This is a future enhancement to keep the initial implementation simple.
		 */
		public string moved_from { get; set; default = ""; }
		
		/**
		 * Agent identifier (0 for now, may be used later to track which agent/tool made the change).
		 */
		public int agent_id { get; set; default = 0; }
		
		// Internal fields
		private SQ.Database db;
		private FileBase filebase_object;
		
		// Static field for cleanup throttling
		private static int64 last_cleanup_timestamp = 0;
		
		/**
		* Constructor - creates a FileHistory object for a change.
		* 
		* @param db Database instance
		* @param filebase_object FileBase object (File or Folder) - required (even for new files, create a fake/temporary one)
		* @param change_type "added", "modified", or "deleted"
		* @param timestamp Timestamp when change occurred (same for all changes in same command/run/edit)
		*/
		public FileHistory(
			SQ.Database db,
			FileBase filebase_object,
			string change_type,
			GLib.DateTime timestamp)
		{
			this.db = db;
			this.filebase_object = filebase_object;
			this.change_type = change_type;
			this.timestamp = timestamp.to_unix();
			
			// Set path and filebase_id from filebase_object
			this.path = filebase_object.path;
			this.filebase_id = filebase_object.id;
			this.base_type = filebase_object.base_type;
			
			// Store alias target if it's an alias
			if (filebase_object is FileAlias && filebase_object.target_path != "") {
				this.alias_target = filebase_object.target_path;
			}
		}
		
		/**
		 * Commit the change to database.
		 * 
		 * This method:
		 * 1. Checks if file is ignored (skips if so)
		 * 2. Inserts change record into database (to get id)
		 * 3. Creates backup file if needed (for modified/deleted files)
		 * 4. Updates database record with backup_path
		 * 
		 * @throws Error if backup creation or database insert fails
		 */
		public async void commit() throws Error
		{
			// Ignored paths are still omitted from history for normal edits, but deletions must
			// insert a row so filebase.delete_id can reference file_history.id (soft delete).
			if (this.filebase_object.is_ignored && this.change_type != "deleted") {
				return;
			}
			
			// Insert into database first (to get id)
			yield this.save_to_db();
			
			if (!(this.filebase_object is File)) {
				return;
			}
			// No backup for ignored files; deletion still needs a history id only.
			if (this.filebase_object.is_ignored) {
				return;
			}
			// Create backup if needed (for modified/deleted/revert files, but not for symlinks)
			if ((this.change_type == "modified" || 
				this.change_type == "deleted" || this.change_type == "revert")) {
				yield this.create_backup();
				// Update database record with backup_path
				yield this.save_to_db();
			}
		}
		
		/**
		 * Create backup file for modified/deleted files.
		 * 
		 * Uses the same system as edit file tool: ~/.cache/ollmchat/edited/
		 * Format: {timestamp}-{id}-{basename}
		 * 
		 * Uses timestamp-based date format (Y-m-d) from this.timestamp.
		 * Sets this.backup_path to the backup file path.
		 * 
		 * For deleted files: Copies file from its current path to backup location.
		 * For modified files: Copies file from its current path to backup location.
		 * 
		 * @throws Error if backup creation fails
		 */
		private async void create_backup() throws Error
		{
			// File already gone (e.g. moved or deleted outside the app) — record deletion, no backup.
			if (this.change_type == "deleted") {
				var src = GLib.File.new_for_path(this.path);
				if (!GLib.FileUtils.test(src.get_path(), GLib.FileTest.EXISTS)) {
					//GLib.debug("FileHistory.create_backup: skip backup (path already absent): %s", this.path);
					return;
				}
			}
			
			try {
				var cache_dir = GLib.Path.build_filename(
					GLib.Environment.get_home_dir(),
					".cache",
					"ollmchat",
					"edited"
				);
				
				// Create cache directory if it doesn't exist
				var cache_dir_file = GLib.File.new_for_path(cache_dir);
				if (!GLib.FileUtils.test(cache_dir_file.get_path(), GLib.FileTest.EXISTS)) {
					cache_dir_file.make_directory_with_parents(null);
				}
				
				// Generate backup filename using timestamp-based date and id
				var basename = GLib.Path.get_basename(this.path);
				var date_time = new GLib.DateTime.from_unix_local(this.timestamp);
				this.backup_path = GLib.Path.build_filename(
					cache_dir,
					"%s-%lld-%s".printf(
						date_time.format("%Y-%m-%d"),
						this.id,
						basename
					)
				);
				
				// Copy file synchronously (GLib.File.copy() is synchronous, called from async method)
				var source_file = GLib.File.new_for_path(this.path);
				var backup_file = GLib.File.new_for_path(this.backup_path);
				source_file.copy(
					backup_file,
					GLib.FileCopyFlags.OVERWRITE,
					null,
					null
				);
				
				// Note: cleanup_old_backups() should be called separately with db and config
				// (e.g., on startup or periodically) - not called here since we don't have config access
			} catch (GLib.Error e) {
				GLib.warning("FileHistory.create_backup: Failed to create backup for %s: %s", 
					this.path, e.message);
				throw e;
			}
		}
		
		/**
		 * Save FileHistory record to database.
		 * 
		 * @throws Error if database insert fails
		 */
		private async void save_to_db() throws Error
		{
			var sq = FileHistory.query(this.db);
			if (this.id == 0) {
				// Insert new record
				this.id = sq.insert(this);
			} else {
				// Update existing record
				sq.updateById(this);
			}
		}
		
		/**
		 * Delete the backup file from disk.
		 * 
		 * Removes the backup file at backup_path from the filesystem.
		 * If backup_path is empty or the file doesn't exist, does nothing.
		 * 
		 * Uses GLib.FileUtils.unlink() which handles errors silently.
		 */
		public void unlink()
		{
			if (this.backup_path == "") {
				return;
			}
			if (!GLib.FileUtils.test(this.backup_path, GLib.FileTest.EXISTS)) {
				return;
			}
			GLib.debug("FileHistory.unlink: Deleting backup file %s", this.backup_path);
			GLib.FileUtils.unlink(this.backup_path);
		}
		
		/**
		 * Create a query object for file_history table.
		 * 
		 * @param db The database instance
		 * @return A configured Query object ready to use
		 */
		public static SQ.Query<FileHistory> query(SQ.Database db)
		{
			return new SQ.Query<FileHistory>(db, "file_history");
		}
		
		/**
		 * Cleanup old backup files from the backup directory and database records.
		 * 
		 * Removes backup files and database records older than max_deleted_days
		 * from ~/.cache/ollmchat/edited/ and the database.
		 * 
		 * This method:
		 * 1. Selects FileHistory records older than max_deleted_days
		 * 2. Deletes database records (filebase and file_history)
		 * 3. Deletes backup files from disk
		 * 
		 * This should be called on startup or periodically to prevent backup directory
		 * and database from growing indefinitely.
		 * 
		 * Only runs once per day to avoid excessive file system and database operations.
		 * 
		 * @param db Database instance (required)
		 * @param max_deleted_days Number of days to retain deleted file records (default: 30 if <= 0)
		 */
		public static async void cleanup_old_backups(SQ.Database db, int max_deleted_days = 30)
		{
			var now = new GLib.DateTime.now_local().to_unix();
			
			if (last_cleanup_timestamp > now - (24 * 60 * 60)) {
				return;
			}
			
			last_cleanup_timestamp = now;
			
			// Calculate cutoff timestamp based on max_deleted_days
			var cutoff_timestamp = new GLib.DateTime.now_local().add_days(
				-1 * (max_deleted_days > 0 ? max_deleted_days : 30)
			).to_unix().to_string();
			
			// Step 1: Select FileHistory records older than max_deleted_days
			var old_records = new Gee.ArrayList<FileHistory>();
			try {
				yield FileHistory.query(db).select_async(
					"WHERE timestamp < " + cutoff_timestamp, old_records);
			} catch (GLib.Error e) {
				GLib.warning("FileHistory.cleanup_old_backups: Failed to select old records: %s", e.message);
				return;
			}
			
			if (old_records.size == 0) {
				// No old records to clean up
				return;
			}
			
			// Step 2: Delete database records (before deleting files from disk)
			string errmsg;
			
			// Delete filebase records for deleted files (where delete_id points to old FileHistory records)
			if (Sqlite.OK != db.db.exec("""
				DELETE FROM 
					filebase 
				WHERE 
				delete_id IN (
					SELECT 
						id 
					FROM 
						file_history 
					WHERE 
						timestamp < """ + cutoff_timestamp + """
				)"""	
				, null, out errmsg)) {
				GLib.warning("FileHistory.cleanup_old_backups: Failed to delete filebase records: %s", errmsg);
				return;
			}
			
			// Delete all old FileHistory records (added, modified, deleted - no filtering by change_type needed)
			if (Sqlite.OK != db.db.exec(
				"""
				DELETE FROM 
					file_history 
				WHERE 
					timestamp < """ + cutoff_timestamp, null, out errmsg)) {
				GLib.warning("FileHistory.cleanup_old_backups: Failed to delete file_history records: %s", errmsg);
				return;
			}
			
			// Step 3: Delete backup files from disk (only if database deletion succeeded)
			// Iterate through FileHistory objects from Step 1 (we already have them in old_records)
			foreach (var history in old_records) {
				history.unlink();
			}
		}
		
		internal ProjectManager rpc_manager;
		internal Gee.HashMap<int, Gee.ArrayList<FileDiffPart>> live {
			get; set; default = new Gee.HashMap<int, Gee.ArrayList<FileDiffPart>>();
		}
		internal Gee.HashMap<int, int> live_stamp {
			get; set; default = new Gee.HashMap<int, int>();
		}
		internal Gee.HashMap<int, FileDiffPart> part {
			get; set; default = new Gee.HashMap<int, FileDiffPart>();
		}

		public static void rpc_register()
		{
			OLLMrpc.Request.add_class(
				"FileHistory", typeof(FileHistory),
				"rpc_approve", "sx",
				"rpc_revert", "sx",
				"parts", "xb",
				"decide", "xi"
			);
		}

		/**
		 * Wire dispatch singleton ({@code FileHistory.rpc_approve} /
		 * {@code FileHistory.rpc_revert} / {@code FileHistory.parts}).
		 */
		public FileHistory.for_rpc(ProjectManager manager)
		{
			Object();
			FileHistory.rpc_register();
			this.rpc_manager = manager;
		}

		/**
		 * Diff items for one file_history row.
		 *
		 * Returns the remembered list when the project file's
		 * modification stamp still matches the stamp from
		 * {@link rebuild_parts}. Otherwise calls {@link rebuild_parts}
		 * and replies with that array.
		 *
		 * @param request inbound RPC
		 * @param id ''file_history.id'', or ''filebase.id'' when
		 *     ''oldest_pending'' is true
		 * @param oldest_pending when true, ''id'' is ''filebase.id''
		 *     and the oldest ''reviewed = 0'' row is diffed vs disk
		 */
		public void parts(OLLMrpc.Request request, int64 id, bool oldest_pending)
		{
			if (oldest_pending) {
				var oldest = new Gee.ArrayList<FileHistory>();
				FileHistory.query(this.rpc_manager.db).select(
					"WHERE filebase_id = %lld AND reviewed = 0 ORDER BY id ASC LIMIT 1".printf(
						id),
					oldest
				);
				if (oldest.size < 1) {
					request.reply(new OLLMrpc.Response() {
						id = request.id,
						error = new OLLMrpc.Error.INTERNAL_ERROR(
							"no pending history for file")
					});
					return;
				}
				id = oldest.get(0).id;
			}
			var histories = new Gee.ArrayList<FileHistory>();
			FileHistory.query(this.rpc_manager.db).select(
				"WHERE id = %lld".printf(id),
				histories
			);
			if (histories.size == 0) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INTERNAL_ERROR("history row not found")
				});
				return;
			}
			var file = this.rpc_manager.get_file_from_active_project(
				histories.get(0).path);
			var on_disk = file != null && GLib.FileUtils.test(file.path, GLib.FileTest.EXISTS);
			if (on_disk || histories.get(0).change_type == "added") {
				var stamp = on_disk ? file.mtime_on_disk() : (int64) 0;
				if (this.live.has_key((int) id) && this.live_stamp.has_key((int) id) &&
					this.live_stamp.get((int) id) == (int) stamp) {
					if (this.live.get((int) id).size > 0) {
						request.reply(new OLLMrpc.Response() {
							id = request.id,
							retval = OLLMrpc.val("o", this.live.get((int) id))
						});
						return;
					}
					request.reply(new OLLMrpc.Response() {
						id = request.id
					});
					return;
				}
			}
			Gee.ArrayList<FileDiffPart> rows;
			try {
				rows = this.rebuild_parts(histories.get(0));
			} catch (GLib.Error e) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INTERNAL_ERROR(e.message)
				});
				return;
			}
			if (rows.size > 0) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					retval = OLLMrpc.val("o", rows)
				});
				return;
			}
			request.reply(new OLLMrpc.Response() {
				id = request.id
			});
		}

		/**
		 * ''FileHistory.decide'' — accept, reject, or reset every
		 * hunk on one history row.
		 *
		 * Does not call {@code FileDiffPart.apply} on the wire.
		 * Runs {@link FileDiffPart.commit} from the bottom upward.
		 *
		 * @param request inbound RPC
		 * @param id file_history.id
		 * @param action 1 accept, -1 reject, 0 reset
		 */
		public void decide(OLLMrpc.Request request, int64 id, int action)
		{
			if (!this.live.has_key((int) id)) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INTERNAL_ERROR("diff items are not loaded")
				});
				return;
			}
			var rows = new Gee.ArrayList<FileDiffPart>();
			rows.add_all(this.live.get((int) id));
			rows.sort((a, b) => {
				return b.new_line_start - a.new_line_start;
			});
			this.commit_decided.begin(request, (int) id, rows, action);
		}

		/**
		 * Yields {@link FileDiffPart.commit} from the bottom upward,
		 * then replies with the remembered list.
		 *
		 * @param request inbound RPC
		 * @param id file_history.id cast for the {@code live} key
		 * @param rows hunks, highest {@code new_line_start} first
		 * @param action 1 accept, -1 reject, 0 reset
		 */
		private async void commit_decided(
			OLLMrpc.Request request,
			int id,
			Gee.ArrayList<FileDiffPart> rows,
			int action
		)
		{
			if (rows.size < 1) {
				if (action == 0) {
					request.reply(new OLLMrpc.Response() {
						id = request.id
					});
					return;
				}
				var histories = new Gee.ArrayList<FileHistory>();
				FileHistory.query(this.rpc_manager.db).select(
					"WHERE id = %lld".printf(id),
					histories
				);
				if (histories.size < 1) {
					request.reply(new OLLMrpc.Response() {
						id = request.id,
						error = new OLLMrpc.Error.INTERNAL_ERROR(
							"history row not found")
					});
					return;
				}
				var path = histories.get(0).path;
				var file = this.rpc_manager.get_file_from_active_project(path);
				if (file == null) {
					var found = new Gee.ArrayList<FileBase>();
					FileBase.query(this.rpc_manager.db, this.rpc_manager).select(
						"WHERE path = '" + path.replace("'", "''")
							+ "' AND is_need_approval = 1 AND is_ignored = 0"
							+ " AND base_type = 'f'",
						found
					);
					if (found.size < 1) {
						request.reply(new OLLMrpc.Response() {
							id = request.id,
							error = new OLLMrpc.Error.INTERNAL_ERROR(
								"file not found")
						});
						return;
					}
					file = new File(this.rpc_manager);
					file.copy_from(found.get(0), {
						"manager", "buffer", "parent"
					});
				}
				if (action == 1) {
					histories.get(0).approve(this.rpc_manager.db, file);
					request.reply(new OLLMrpc.Response() {
						id = request.id
					});
					return;
				}
				yield histories.get(0).revert(request, this.rpc_manager);
				return;
			}
			var delete_id = (int64) 0;
			try {
				foreach (var part in rows) {
					delete_id = int64.max(delete_id, yield part.commit(this, this.rpc_manager.db, action));
				}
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
				retval = OLLMrpc.val("o", this.live.get(id))
			});
		}

		/**
		 * Build the diff items for one history row.
		 *
		 * Reads the backup and the project file, then runs
		 * {@link OLLMfiles.Diff.Differ}. When the oldest pending
		 * row for ''path'' is ''added'' with an empty
		 * ''backup_path'', the backup side is empty (stacked
		 * edits on a new file) while that file is still on disk.
		 * A missing file uses the newest backup that has data
		 * and is still unreviewed. An already-approved row stops
		 * that walk. No stored rows: insert one part per patch.
		 * Stored rows are indexed by
		 * ''old_line_start'' and checked with
		 * {@link FileDiffPart.compare}. ''3'' keeps the row.
		 * ''1'' replaces the hunk text and clears the decision.
		 * ''2'' keeps the decision and writes the new line range.
		 * ''0'' deletes that row and inserts the new part.
		 * A stored part with no new part at its start line is
		 * deleted. Old parts come from the remembered list.
		 * A load from the table does not have the hunk text.
		 * Does not write the hunk strings into the table.
		 *
		 * @param history the file_history row to diff
		 * @return the parts to paint, in file order
		 * @throws GLib.Error the backup or project file could not be read
		 */
		public Gee.ArrayList<FileDiffPart> rebuild_parts(FileHistory history) throws GLib.Error
		{
			var rows = new Gee.ArrayList<FileDiffPart>();
			FileDiffPart.query(this.rpc_manager.db).select(
				"WHERE file_history_id = %lld ORDER BY part_index".printf(history.id),
				rows
			);
			var backup = "";
			var oldest = new Gee.ArrayList<FileHistory>();
			FileHistory.query(this.rpc_manager.db).select(
				"WHERE filebase_id = %lld AND reviewed = 0 ORDER BY id ASC LIMIT 1".printf(
					history.filebase_id),
				oldest
			);
			var stack_added = oldest.size > 0
				&& oldest.get(0).change_type == "added"
				&& oldest.get(0).backup_path == "";
			var on_disk = GLib.FileUtils.test(history.path, GLib.FileTest.EXISTS);
			var backup_path = "";
			if (history.backup_path != "" && (!stack_added || !on_disk) &&
				GLib.FileUtils.test(history.backup_path, GLib.FileTest.EXISTS)) {
				var info = GLib.File.new_for_path(history.backup_path).query_info(
					GLib.FileAttribute.STANDARD_SIZE, GLib.FileQueryInfoFlags.NONE, null);
				if (info.get_size() > 0) {
					backup_path = history.backup_path;
				}
			}
			if (backup_path == "" && !on_disk) {
				var earlier = new Gee.ArrayList<FileHistory>();
				FileHistory.query(this.rpc_manager.db).select(
					("WHERE filebase_id = %lld AND id < %lld " +
						"AND backup_path != '' ORDER BY id DESC").printf(history.filebase_id, history.id),
					earlier);
				foreach (var old in earlier) {
					if (old.reviewed != 0) {
						break;
					}
					if (!GLib.FileUtils.test(old.backup_path, GLib.FileTest.EXISTS)) {
						continue;
					}
					var old_info = GLib.File.new_for_path(old.backup_path).query_info(
						GLib.FileAttribute.STANDARD_SIZE, GLib.FileQueryInfoFlags.NONE, null);
					if (old_info.get_size() < 1) {
						continue;
					}
					backup_path = old.backup_path;
					break;
				}
			}
			if (backup_path != "") {
				var backup_bytes = GLib.File.new_for_path(backup_path).load_bytes(null);
				var backup_text = (string) backup_bytes.get_data();
				if (!backup_text.validate()) {
					backup_text = backup_text.make_valid();
				}
				backup = backup_text;
			}
			var project = "";
			var stamp = (int64) 0;
			var file = this.rpc_manager.get_file_from_active_project(history.path);
			if (file != null && GLib.FileUtils.test(file.path, GLib.FileTest.EXISTS)) {
				if (file.buffer == null) {
					file.manager.buffer_provider.create_buffer(file);
				}
				project = file.buffer.get_text();
				stamp = file.mtime_on_disk();
			}
			GLib.debug("rebuild path=%s backup_chars=%d project_chars=%d project_lines=%d",
				history.path, backup.length, project.length, (int) project.split("\n").length);
			var differ = new OLLMfiles.Diff.Differ(backup, project);
			var patches = differ.diff();
			var fresh = new Gee.ArrayList<FileDiffPart>();
			var index = 0;
			foreach (var patch in patches) {
				var part = new FileDiffPart() {
					file_history_id = history.id,
					part_index = index,
					hunk_remove = string.joinv("\n", patch.old_lines()),
					hunk_add = string.joinv("\n", patch.new_lines()),
					old_line_start = patch.old_line_start,
					old_line_end = patch.old_line_end,
					new_line_start = patch.new_line_start,
					new_line_end = patch.new_line_end
				};
				part.update_sum();
				fresh.add(part);
				index++;
			}
			if (rows.size == 0) {
				foreach (var part in fresh) {
					FileDiffPart.query(this.rpc_manager.db).insert(part);
				}
				if (this.live.has_key((int) history.id)) {
					foreach (var old in this.live.get((int) history.id)) {
						this.part.unset((int) old.id);
					}
				}
				foreach (var part in fresh) {
					this.part.set((int) part.id, part);
				}
				this.live.set((int) history.id, fresh);
				this.live_stamp.set((int) history.id, (int) stamp);
				return fresh;
			}
			if (this.live.has_key((int) history.id) && this.live.get((int) history.id).size > 0) {
				rows = this.live.get((int) history.id);
			}
			var next_index = rows.get(rows.size - 1).part_index + 1;
			var older = new Gee.HashMap<int, FileDiffPart>();
			foreach (var part in rows) {
				older.set(part.old_line_start, part);
			}
			var kept = new Gee.ArrayList<FileDiffPart>();
			foreach (var part in fresh) {
				if (!older.has_key(part.old_line_start)) {
					part.part_index = next_index;
					next_index++;
					FileDiffPart.query(this.rpc_manager.db).insert(part);
					kept.add(part);
					continue;
				}
				var old = older.get(part.old_line_start);
				older.unset(part.old_line_start);
				switch (old.compare(part)) {
					case 3:
						kept.add(old);
						break;

					case 1:
						old.hunk_remove = part.hunk_remove;
						old.hunk_add = part.hunk_add;
						old.update_sum();
						old.accepted = 0;
						old.decided_at = 0;
						FileDiffPart.query(this.rpc_manager.db).updateById(old);
						kept.add(old);
						break;

					case 2:
						old.old_line_end = part.old_line_end;
						old.new_line_start = part.new_line_start;
						old.new_line_end = part.new_line_end;
						kept.add(old);
						break;

					default:
						FileDiffPart.query(this.rpc_manager.db).deleteId(old.id);
						part.part_index = next_index;
						next_index++;
						FileDiffPart.query(this.rpc_manager.db).insert(part);
						kept.add(part);
						break;
				}
			}
			foreach (var old in older.values) {
				FileDiffPart.query(this.rpc_manager.db).deleteId(old.id);
			}
			if (this.live.has_key((int) history.id)) {
				foreach (var old in this.live.get((int) history.id)) {
					this.part.unset((int) old.id);
				}
			}
			foreach (var part in kept) {
				this.part.set((int) part.id, part);
			}
			this.live.set((int) history.id, kept);
			this.live_stamp.set((int) history.id, (int) stamp);
			return kept;
		}

		/**
		 * ''FileHistory.rpc_approve'' — approve pending history for a file.
		 *
		 * @param request inbound RPC
		 * @param path file path
		 * @param id history row id
		 */
		public void rpc_approve(OLLMrpc.Request request, string path, int64 id)
		{
			var file = this.rpc_manager.get_file_from_active_project(path);
			if (file == null) {
				var found = new Gee.ArrayList<FileBase>();
				FileBase.query(this.rpc_manager.db, this.rpc_manager).select(
					"WHERE path = '" + path.replace("'", "''")
						+ "' AND is_need_approval = 1 AND is_ignored = 0"
						+ " AND base_type = 'f'",
					found
				);
				if (found.size < 1) {
					request.reply(new OLLMrpc.Response() {
						id = request.id,
						error = new OLLMrpc.Error.INTERNAL_ERROR(
							"file not found")
					});
					return;
				}
				file = new File(this.rpc_manager);
				file.copy_from(found.get(0), {
					"manager", "buffer", "parent"
				});
			}
			var rows = new Gee.ArrayList<FileHistory>();
			FileHistory.query(this.rpc_manager.db).select(
				"WHERE id = %lld".printf(id),
				rows
			);
			if (rows.size == 0) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INTERNAL_ERROR("history row not found")
				});
				return;
			}
			rows.get(0).approve(this.rpc_manager.db, file);
			var row = new File(this.rpc_manager);
			row.copy_from(file, {
				"manager",
				"buffer",
				"parent"
			});
			request.reply(new OLLMrpc.Response() {
				id = request.id,
				retval = OLLMrpc.val("o", row),
				msg = "ok"
			});
		}

		/**
		 * ''FileHistory.rpc_revert'' — revert a history row's backup.
		 *
		 * @param request inbound RPC
		 * @param path file path
		 * @param id history row id
		 */
		public void rpc_revert(OLLMrpc.Request request, string path, int64 id)
		{
			var rows = new Gee.ArrayList<FileHistory>();
			FileHistory.query(this.rpc_manager.db).select(
				"WHERE id = %lld".printf(id),
				rows
			);
			if (rows.size == 0) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INTERNAL_ERROR("history row not found")
				});
				return;
			}
			rows.get(0).revert.begin(
				request,
				this.rpc_manager,
				(obj, res) => {
					rows.get(0).revert.end(res);
				}
			);
		}

		/**
		 * Approve pending history through this row (head) for @file.
		 */
		public void approve(SQ.Database db, File file)
		{
			var pending = new Gee.ArrayList<FileHistory>();
			FileHistory.query(db).select(
				"WHERE path = '" + this.path.replace("'", "''") + "' AND reviewed = 0", pending);
			var max_stmt = FileHistory.query(db).selectPrepare(
				"SELECT MAX(id) FROM file_history"
			);
			var max_ids = FileHistory.query(db).fetchAllInt64(max_stmt);
			var poke = (max_ids.size > 0 ? max_ids.get(0) : (int64) 0) + 1;
			foreach (var row in pending) {
				row.reviewed = 1;
				row.since_id = poke;
				FileHistory.query(db).updateById(row);
			}
			var targets = new Gee.ArrayList<FileBase>();
			FileBase.query(db, file.manager).select(
				"WHERE path = '" + this.path.replace("'", "''") + "'",
				targets
			);
			foreach (var target in targets) {
				target.is_need_approval = false;
				target.last_change_type = "";
				target.saveToDB(db, null, false);
			}
			file.is_need_approval = false;
			file.last_change_type = "";
			file.saveToDB(db, null, true);
		}

		/**
		 * Revert @file from this row's backup; reply with updated {@link File} row.
		 * Client loads buffer via {@code File.read} — no content on this response.
		 */
		public async void revert(
			OLLMrpc.Request request,
			ProjectManager manager
		) {
			var file = manager.get_file_from_active_project(this.path);
			if (file == null) {
				var found = new Gee.ArrayList<FileBase>();
				FileBase.query(manager.db, manager).select(
					"WHERE path = '" + this.path.replace("'", "''")
						+ "' AND is_need_approval = 1 AND is_ignored = 0"
						+ " AND base_type = 'f'",
					found
				);
				if (found.size < 1) {
					request.reply(new OLLMrpc.Response() {
						id = request.id,
						error = new OLLMrpc.Error.INTERNAL_ERROR(
							"file not found")
					});
					return;
				}
				file = new File(manager);
				file.copy_from(found.get(0), {
					"manager", "buffer", "parent"
				});
			}
			if (this.change_type == "added") {
				var now = new GLib.DateTime.now_local();
				var revert_history = new FileHistory(manager.db, file, "revert", now);
				revert_history.reviewed = 1;
				try {
					yield revert_history.commit();
					if (GLib.FileUtils.test(this.path, GLib.FileTest.EXISTS)) {
						yield GLib.File.new_for_path(this.path).delete_async();
					}
				} catch (GLib.Error e) {
					request.reply(new OLLMrpc.Response() {
						id = request.id,
						error = new OLLMrpc.Error.INTERNAL_ERROR(e.message)
					});
					return;
				}
				this.reviewed = 1;
				var max_ids = FileHistory.query(manager.db).fetchAllInt64(
					FileHistory.query(manager.db).selectPrepare("SELECT MAX(id) FROM file_history"));
				this.since_id = (int64) 1;
				if (max_ids.size > 0) {
					this.since_id = max_ids.get(0) + 1;
				}
				FileHistory.query(manager.db).updateById(this);
				file.delete_id = revert_history.id;
				file.last_change_type = "";
				file.is_need_approval = false;
				file.saveToDB(manager.db, null, true);
				yield manager.delete_manager.cleanup();
				var row = new File(manager);
				row.copy_from(file, { "manager", "buffer", "parent" });
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					retval = OLLMrpc.val("o", row),
					msg = "ok"
				});
				return;
			}
			var restore_path = this.backup_path;
			if (restore_path != "" &&
				GLib.FileUtils.test(restore_path, GLib.FileTest.EXISTS)) {
				try {
					var info = GLib.File.new_for_path(restore_path).query_info(
						GLib.FileAttribute.STANDARD_SIZE, GLib.FileQueryInfoFlags.NONE, null);
					if (info.get_size() < 1) {
						restore_path = "";
					}
				} catch (GLib.Error e) {
					restore_path = "";
				}
			}
			if (restore_path == "" ||
				!GLib.FileUtils.test(restore_path, GLib.FileTest.EXISTS)) {
				restore_path = "";
				var earlier = new Gee.ArrayList<FileHistory>();
				FileHistory.query(manager.db).select(
					"WHERE path = '" + this.path.replace("'", "''") +
						"' AND id < " + this.id.to_string() +
						" AND backup_path != '' ORDER BY id DESC",
					earlier);
				foreach (var old in earlier) {
					if (old.reviewed != 0) {
						break;
					}
					if (!GLib.FileUtils.test(old.backup_path, GLib.FileTest.EXISTS)) {
						continue;
					}
					try {
						var old_info = GLib.File.new_for_path(old.backup_path).query_info(
							GLib.FileAttribute.STANDARD_SIZE,
							GLib.FileQueryInfoFlags.NONE, null);
						if (old_info.get_size() < 1) {
							continue;
						}
					} catch (GLib.Error e) {
						continue;
					}
					restore_path = old.backup_path;
					break;
				}
			}
			if (restore_path == "") {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INTERNAL_ERROR("backup file does not exist")
				});
				return;
			}
			var now = new GLib.DateTime.now_local();
			var revert_history = new FileHistory(
				manager.db,
				file,
				"revert",
				now
			);
			revert_history.reviewed = 1;
			try {
				yield revert_history.commit();
			} catch (GLib.Error e) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INTERNAL_ERROR(e.message)
				});
				return;
			}
			var backup_file = GLib.File.new_for_path(restore_path);
			var target_file = GLib.File.new_for_path(this.path);
			var parent_dir = target_file.get_parent();
			try {
				if (parent_dir != null && !GLib.FileUtils.test(parent_dir.get_path(), GLib.FileTest.EXISTS)) {
					parent_dir.make_directory_with_parents(null);
				}
				backup_file.copy(
					target_file,
					GLib.FileCopyFlags.OVERWRITE,
					null,
					null
				);
			} catch (GLib.Error e) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INTERNAL_ERROR(e.message)
				});
				return;
			}
			file.delete_id = 0;
			file.last_modified = now.to_unix();
			var parent_folder = manager.get_folder_at_path(
				GLib.Path.get_dirname(file.path));
			if (parent_folder != null) {
				file.parent = parent_folder;
				file.parent_id = parent_folder.id;
				parent_folder.children.append(file);
			}
			manager.file_cache.set(file.path, file);
			file.saveToDB(manager.db, null, false);
			this.reviewed = 1;
			var max_stmt = FileHistory.query(manager.db).selectPrepare(
				"SELECT MAX(id) FROM file_history"
			);
			var max_ids = FileHistory.query(manager.db).fetchAllInt64(max_stmt);
			this.since_id = (max_ids.size > 0 ? max_ids.get(0) : (int64) 0) + 1;
			FileHistory.query(manager.db).updateById(this);
			file.last_change_type = "";
			file.is_need_approval = false;
			file.saveToDB(manager.db, null, false);
			var row = new File(manager);
			row.copy_from(file, {
				"manager",
				"buffer",
				"parent"
			});
			request.reply(new OLLMrpc.Response() {
				id = request.id,
				retval = OLLMrpc.val("o", row),
				msg = "ok"
			});
		}
		
		/**
		 * Initialize file_history table in database.
		 * 
		 * @param db Database instance
		 */
		public static void init_db(SQ.Database db)
		{
			string errmsg;
			var query = "CREATE TABLE IF NOT EXISTS file_history (" +
				"id INTEGER PRIMARY KEY, " +
				"path TEXT NOT NULL DEFAULT '', " +
				"filebase_id INT64 NOT NULL DEFAULT 0, " +
				"timestamp INT64 NOT NULL DEFAULT 0, " +
				"change_type TEXT NOT NULL DEFAULT '', " +
				"base_type TEXT NOT NULL DEFAULT '', " +
				"backup_path TEXT NOT NULL DEFAULT '', " +
				"reviewed INTEGER NOT NULL DEFAULT 0, " +
				"since_id INT64 NOT NULL DEFAULT 0, " +
				"alias_target TEXT NOT NULL DEFAULT '', " +
				"moved_to TEXT NOT NULL DEFAULT '', " +
				"moved_from TEXT NOT NULL DEFAULT '', " +
				"agent_id INTEGER NOT NULL DEFAULT 0" +
				");";
			if (Sqlite.OK != db.db.exec(query, null, out errmsg)) {
				GLib.warning("Failed to create file_history table: %s", db.db.errmsg());
			}
			var migrate_since = "ALTER TABLE file_history ADD COLUMN since_id INT64 NOT NULL DEFAULT 0";
			if (Sqlite.OK != db.db.exec(migrate_since, null, out errmsg)) {
				if (!errmsg.contains("duplicate column name")) {
					GLib.debug("Migration note (may be expected): %s", errmsg);
				}
			}
			var migrate_reviewed = "ALTER TABLE file_history ADD COLUMN reviewed INTEGER NOT NULL DEFAULT 0";
			if (Sqlite.OK != db.db.exec(migrate_reviewed, null, out errmsg)) {
				if (!errmsg.contains("duplicate column name")) {
					GLib.debug("Migration note (may be expected): %s", errmsg);
				}
			}
			if (Sqlite.OK != db.db.exec("UPDATE file_history SET reviewed = 1 WHERE status != 0",
				null, out errmsg)) {
				if (!errmsg.contains("no such column")) {
					GLib.debug("Migration note (may be expected): %s", errmsg);
				}
			}
			if (Sqlite.OK != db.db.exec("ALTER TABLE file_history DROP COLUMN status",
				null, out errmsg)) {
				if (!errmsg.contains("no such column")) {
					GLib.debug("Migration note (may be expected): %s", errmsg);
				}
			}
		}
	}
}
