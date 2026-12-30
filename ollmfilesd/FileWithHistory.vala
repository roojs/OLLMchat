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
	 * Pending-approval list row ({@code Folder.fetch_pending_approvals}).
	 * Wire / SQL row only — not a {@link FileBase} tree node.
	 */
	public class FileWithHistory : Object, OLLMrpc.Bin.Serializable
	{
		public static void rpc_register()
		{
			OLLMrpc.Bin.register("FileWithHistory", typeof(FileWithHistory));
		}

		public int64 id { get; set; default = 0; }
		public string path { get; set; default = ""; }
		public string last_change_type { get; set; default = ""; }
		public int64 last_modified { get; set; default = 0; }

		/** Newest pending {@code file_history.id}. */
		public int64 approve_id { get; set; default = 0; }

		/** Newest backup {@code file_history.id} for reject. */
		public int64 reject_id { get; set; default = 0; }

		/**
		 * Chunk review flag from {@code file_history.reviewed}.
		 * Pending-list delta: {@code 0} = upsert still-pending; non-zero = leave pending set.
		 */
		public int reviewed { get; set; default = 0; }

		/**
		 * Backup snapshot path for the newest pending chunk ({@code reviewed=0}).
		 * Empty when the pending write has no backup (e.g. added).
		 */
		public string backup_path { get; set; default = ""; }

		/**
		 * {@code Folder.fetch_pending_approvals} — history rows since marker.
		 * Project scope from {@link Folder.roots} (not {@code project.path} alone).
		 *
		 * @param manager Project manager / DB
		 * @param project Project folder for root scope
		 * @param since_id Client marker ({@code MAX(file_history.id)}); {@code 0} = replay from start
		 */
		public static Gee.ArrayList<GLib.Object> pending(
			ProjectManager manager,
			Folder project,
			int64 since_id = 0
		) throws Error {
			var list = new Gee.ArrayList<GLib.Object>();
			var root_folders = project.roots();
			string[] path_conds = {};
			foreach (var root in root_folders) {
				var escaped_path = root.path.replace("'", "''");
				path_conds += "(instr(file_history.path, '"
					+ escaped_path + "/') = 1 OR file_history.path = '"
					+ escaped_path + "')";
			}
			var root_scope = " AND (" + string.joinv(" OR ", path_conds) + ")";
			if (path_conds.length == 0) {
				return list;
			}
			var pending_rows = new Gee.ArrayList<FileHistory>();
			FileHistory.query(manager.db).select(
				"WHERE reviewed = 0" +
				" AND filebase_id IN (SELECT id FROM filebase WHERE is_need_approval = 1)" +
				root_scope + " ORDER BY id DESC",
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
			var delta = """
	AND
	(
		file_history.reviewed = 0
		AND
		filebase.is_need_approval = 1
	)
""";
			if (since_id > 0) {
				delta = """
	AND
	(
		(
			file_history.reviewed != 0
			AND
			COALESCE(filebase.is_need_approval, 0) = 0
		)
		OR
		(
			file_history.reviewed = 0
			AND
			filebase.is_need_approval = 1
		)
	)
""";
			}
			var q = """
SELECT
	file_history.filebase_id AS id,
	file_history.path,
	file_history.change_type AS last_change_type,
	filebase.last_modified,
	file_history.reviewed,
	(
		SELECT
			file_history.id
		FROM
			file_history
		WHERE
				file_history.filebase_id = filebase.id
			AND
				file_history.reviewed = 0
		ORDER BY
			file_history.timestamp DESC
		LIMIT 1
	) AS approve_id,
	(
		SELECT
			file_history.id
		FROM
			file_history
		WHERE
				file_history.filebase_id = filebase.id
			AND
				file_history.backup_path != ''
		ORDER BY
			file_history.timestamp DESC
		LIMIT 1
	) AS reject_id,
	(
		SELECT
			file_history.backup_path
		FROM
			file_history
		WHERE
				file_history.filebase_id = filebase.id
			AND
				file_history.reviewed = 0
		ORDER BY
			file_history.timestamp DESC
		LIMIT 1
	) AS backup_path
FROM
	file_history
LEFT JOIN
	filebase
ON
	filebase.id = file_history.filebase_id
WHERE
	(
		file_history.id > """ + since_id.to_string() + """
		OR
		file_history.since_id > """ + since_id.to_string() + """
	)""" + root_scope + """
	AND
		COALESCE(filebase.base_type, file_history.base_type) = 'f'
	AND
		COALESCE(filebase.is_ignored, 0) = 0
""" + delta + """
ORDER BY
	file_history.id ASC,
	file_history.since_id ASC
""";
			var rows = new Gee.ArrayList<FileWithHistory>();
			var query = new SQ.Query<FileWithHistory>(
				manager.db,
				"file_history"
			);
			query.selectQuery(q, rows);
			foreach (var row in rows) {
				if (project.check_path_ignored(row.path)) {
					continue;
				}
				list.add(row);
			}
			return list;
		}
	}
}
