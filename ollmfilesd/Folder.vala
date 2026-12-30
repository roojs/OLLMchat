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
	 * Represents a directory/folder in the project.
	 * 
	 * Can also represent a project when is_project = true. Projects are folders with
	 * is_project = true (no separate Project class).
	 * 
	 * == Project Management ==
	 * 
	 * The project_files property provides a flat list of all files in the project (for
	 * dropdowns/search), while the children property provides the hierarchical tree
	 * structure (for tree views).
	 * 
	 * == Git Integration ==
	 * 
	 * Automatically discovers git repositories and checks if paths are ignored by git.
	 * Uses manager.git_provider for git operations.
	 */
	public class Folder : FileBase
	{
		public static void rpc_register()
		{
			OLLMrpc.Bin.register("Folder", typeof(Folder));
			OLLMrpc.Request.add_class(
				"Folder", typeof(Folder),
				"fetch", "s",
				"contains_folder", "ss",
				"fetch_pending_approvals", "sx",
				"rpc_project_description", "s",
				"rpc_roots", "s",
				"fetch_files", "sisSbb",
				"fetch_children", "s",
				"fetch_dir", "s"
			);
		}
		/**
		 * Whether to use background (idle callback) processing for recursive folder scanning.
		 * Default: true (use background processing for better UI responsiveness)
		 */
		public static bool background_recurse { get; set; default = true; }

		/**
		 * ListStore of all files in project (used by dropdowns).
		 */
		public ProjectFiles project_files { get; set; default = new ProjectFiles(); }
		
		/**
		 * Unix timestamp of last view (stored in database, default: 0, used for projects).
		 */
		public int64 last_viewed { get; set; default = 0; }
		
		/**
		 * List of children (files and subfolders) - used for tree view hierarchy.
		 * Implements ListModel interface with add/remove methods.
		 */
		public FolderFiles children { get; set; default = new FolderFiles(); }
		
		/**
		 * Last check time for this folder (prevents re-checking during recursive scans).
		 */
		public int64 last_check_time { get; set; default = 0; }
		
		/**
		 * Timestamp of last database load (in-memory only, not stored in database).
		 * Used to determine if we need to reload from database.
		 */
		private int64 last_db_load = 0;

		/**
		 * Constructor.
		 * 
		 * @param manager The ProjectManager instance (required)
		 */
		public Folder(ProjectManager manager)
		{
			base(manager);
			this.base_type = "d";
		}
		/**
		 * Named constructor: Create a Folder from FileInfo.
		 * 
		 * @param parent The parent Folder (required)
		 * @param info The FileInfo object from directory enumeration
		 * @param path The full path to the folder
		 */
		public Folder.new_from_info(
			ProjectManager manager,
			Folder? parent,
			GLib.FileInfo info,
			string path)
		{
			base(manager);
			this.base_type = "d";
			this.path = path;
			if (parent != null) {
				this.parent = parent;
				this.parent_id = parent.id;
			}
			
			// Set last_modified from FileInfo
			var mod_time = info.get_modification_date_time();
			if (mod_time != null) {
				this.last_modified = mod_time.to_unix();
			}
		}

		/**
		 * ''Folder.fetch_files'' — file page, name search, or path batch.
		 *
		 * A name query matches the filename and ignores case. A star or
		 * a question mark is an ordinary character. The parent ids are
		 * the project folders, including one linked in by an alias.
		 * Matching files and folders come back as native-endian int32
		 * folder ids in a byte blob. A file contributes its parent id.
		 * A folder contributes its own id. More than 100 matches fails with
		 * {@link OLLMrpc.RpcErrorCode.TOO_MANY_RESULTS} and sends no rows.
		 * An empty query is still one file page, and ''msg'' is that total.
		 * ''recent'' is {@link recent_reply}: viewed files, newest
		 * ''last_viewed'' first, at most ''limit'' rows.
		 *
		 * @param request inbound RPC
		 * @param path project path
		 * @param limit page size
		 * @param query name filter; empty browses files
		 * @param paths path-filter batch (empty = search or page)
		 * @param metadata_only unused on the daemon today
		 * @param recent viewed files only, newest first
		 */
		public void fetch_files(
			OLLMrpc.Request request,
			string path,
			int limit,
			string query,
			string[] paths,
			bool metadata_only,
			bool recent
		) {
			var project = this.manager.project_root(path);
			if (project == null) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INVALID_PARAMS("project not found")
				});
				return;
			}
			if (recent) {
				this.recent_reply.begin(request, project, limit, query);
				return;
			}
			this.fetch_files_reply.begin(
				request, project, limit, query, paths);
		}

		/**
		 * Reply to a recent {@link fetch_files} after the scan is idle.
		 *
		 * The ids come from ''filebase'', scoped to the project folders
		 * the same way a tree name search is. Viewed text files only,
		 * newest ''last_viewed'' first, at most ''limit'' rows. A name
		 * query matches the filename and ignores case. Each id is then
		 * the file on the project list.
		 *
		 * @param request the RPC request to reply to
		 * @param project resolved project folder for this fetch
		 * @param limit page size; below 1 means 50
		 * @param query name filter; empty returns the newest viewed files
		 */
		private async void recent_reply(
			OLLMrpc.Request request,
			Folder project,
			int limit,
			string query
		) {
			yield this.manager.wait_scan_idle();
			var parents = new Gee.ArrayList<string>();
			foreach (var folder in project.project_files.folder_map.values) {
				if (folder.delete_id != 0) {
					continue;
				}
				parents.add(folder.id.to_string());
			}
			if (parents.size < 1) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INVALID_REQUEST("no folders")
				});
				return;
			}
			var needle = query.strip().down();
			var lookup = FileBase.query(this.manager.db, this.manager);
			var stmt = lookup.selectPrepare("""
				SELECT
					filebase.id
				FROM
					filebase
				WHERE
					filebase.base_type = 'f'
					AND 
					filebase.is_text = 1
					AND 
					filebase.is_ignored = 0
					AND 
					(
						(
							filebase.delete_id = 0
							AND 
							filebase.last_viewed >= 1
							AND 
							filebase.parent_id IN ("""
						+ string.joinv(", ", parents.to_array()) + """
							)
						)
						OR 
						(
							filebase.is_need_approval = 1
							AND 
							(
								instr(filebase.path, '"""
						+ project.path.replace("'", "''") + """/') = 1
								OR 
								filebase.path = '"""
						+ project.path.replace("'", "''") + """'
							)
						)
					)
					AND 
					(
						$needle = ''
						OR 
						instr(lower(replace(
							filebase.path,
							rtrim(filebase.path, replace(filebase.path, '/', '')),
							''
						)), $needle) > 0
					)
				ORDER BY
					filebase.last_viewed DESC
				LIMIT
			""" + (limit < 1 ? 50 : limit).to_string());
			stmt.bind_text(stmt.bind_parameter_index("$needle"), needle);
			var ids = lookup.fetchAllInt64(stmt);
			var list = new Gee.ArrayList<GLib.Object>();
			foreach (var id in ids) {
				var file = project.project_files.get_by_id(id);
				if (file == null) {
					continue;
				}
				list.add(file);
			}
			request.reply(new OLLMrpc.Response() {
				id = request.id,
				retval = OLLMrpc.val("o", list),
				msg = list.size.to_string()
			});
		}

		/**
		 * Every folder under ''path'', in one list. The rows come
		 * from the project's ''folder_map''. A link target is left
		 * out and the alias is sent in its place, with ''points_to''
		 * set to that folder. Files are left out.
		 * A path that is a project uses that project. The same path
		 * stored under another project is not used.
		 * ''path'' is the first row. A deleted folder is left out.
		 * Each row carries ''file_count'',
		 * ''folder_count'', ''document_count'', and ''code_count''
		 * from the load query. Gitignored children are not in those
		 * counts. A document is markdown or plain text. Other text
		 * is code. The row is a copy, so the live child list is not
		 * sent.
		 *
		 * @param request inbound RPC
		 * @param path folder path
		 */
		public void fetch_children(OLLMrpc.Request request, string path)
		{
			var folder = this.manager.get_folder_at_path(path);
			if (this.manager.projects.path_map.has_key(path)) {
				folder = this.manager.projects.path_map.get(path);
			}
			if (folder == null) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					msg = "folder not found"
				});
				return;
			}
			var project = folder.is_project ? folder : folder.find_project_root();
			var rows = new Gee.ArrayList<Folder>();
			rows.add(folder);
			if (project != null) {
				foreach (var item in project.project_files.folder_map.values) {
					if (item.path == "" || item.path == folder.path || item.delete_id != 0) {
						continue;
					}
					if (!folder.is_project && !item.path.has_prefix(folder.path + "/")) {
						continue;
					}
					rows.add(item);
				}
			}
			var list = new Gee.ArrayList<GLib.Object>();
			foreach (var next in rows) {
				var row = new Folder(this.manager);
				row.copy_from(next, {
					"manager", "children", "project-files", "parent",
					"points-to", "buffer"
				});
				// The alias row stands in for this solid folder.
				if (project != null &&
					project.project_files.link_parent.has_key((int) row.id)) {
					continue;
				}
				list.add(row);
			}
			if (project != null) {
				foreach (var item in project.project_files.all_files.values) {
					// File rows and a removed alias are not tree rows.
					if (!(item is FileAlias) || item.delete_id != 0) {
						continue;
					}
					// A link to a file stays out of the tree.
					if (item.points_to_id != -1 && !(item.points_to is Folder)) {
						continue;
					}
					// A resolved alias is sent only for the one
					// link_parent kept. points_to_id -1 is a broken
					// link and has no entry there.
					if (item.points_to_id != -1 &&
						(!project.project_files.link_parent.has_key((int) item.points_to_id) ||
						project.project_files.link_parent.get((int) item.points_to_id) != (int) item.parent_id)) {
						continue;
					}
					// A fetch of one folder only includes a link inside it.
					if (!folder.is_project && !item.path.has_prefix(folder.path + "/")) {
						continue;
					}
					// The list is decoded as Folder. Build one with the
					// alias path and points_to. The counts are the solid
					// folder's, so the row is not an empty folder.
					// File properties stay off.
					var link = new Folder(this.manager) {
						id = item.id,
						path = item.path,
						parent_id = item.parent_id,
						points_to_id = item.points_to_id,
						points_to = item.points_to,
						file_count = item.points_to == null ? 0 : item.points_to.file_count,
						folder_count = item.points_to == null ? 0 : item.points_to.folder_count,
						document_count = item.points_to == null ? 0 : item.points_to.document_count,
						code_count = item.points_to == null ? 0 : item.points_to.code_count
					};
					list.add(link);
				}
				// A child of the solid folder is parented at that
				// folder. Hang it off the alias row.
				foreach (var row in list) {
					var child = row as Folder;
					if (child == null || child.points_to_id == -1) {
						continue;
					}
					foreach (var other in list) {
						var link = other as Folder;
						if (link == null || link.points_to_id != child.parent_id) {
							continue;
						}
						child.parent_id = link.id;
						break;
					}
				}
			}
			var with_counts = 0;
			foreach (var obj in list) {
				var child = obj as Folder;
				if (child == null) {
					continue;
				}
				if (child.file_count == 0 && child.folder_count == 0) {
					continue;
				}
				with_counts++;
			}
			GLib.debug("children=%d with_counts=%d map=%d path=%s",
				list.size, with_counts,
				project != null ? project.project_files.folder_map.size : 0,
				path);
			request.reply(new OLLMrpc.Response() {
				id = request.id,
				retval = OLLMrpc.val("o", list),
				msg = list.size.to_string()
			});
		}

		/**
		 * Files directly inside ''path''. Subfolders are left out.
		 * A symlink whose stored target is a folder is left out.
		 * A broken link is kept. It is not a folder.
		 * A symlink to a file is kept. Each row is a copy of the
		 * stored file. Nothing here reads the filesystem. A link is
		 * opened by passing the solid folder's path. A path that is
		 * a project uses that project. A project whose children are
		 * not in memory is loaded from the database before the reply.
		 *
		 * @param request inbound RPC
		 * @param path folder path
		 */
		public void fetch_dir(OLLMrpc.Request request, string path)
		{
			var folder = this.manager.get_folder_at_path(path);
			if (this.manager.projects.path_map.has_key(path)) {
				folder = this.manager.projects.path_map.get(path);
			}
			if (folder == null) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					msg = "folder not found"
				});
				return;
			}
			if (folder.children.items.size == 0 && folder.id > 0 && folder.needs_reload()) {
				folder.load_files_from_db.begin((obj, res) => {
					folder.load_files_from_db.end(res);
					this.fetch_dir(request, path);
				});
				return;
			}
			var list = new Gee.ArrayList<GLib.Object>();
			foreach (var child in folder.children.items) {
				if (child.delete_id != 0) {
					continue;
				}
				if (child.base_type != "f" && child.base_type != "fa") {
					continue;
				}
				if (child.points_to is Folder) {
					continue;
				}
				var row = new File(this.manager);
				row.copy_from((File) child, {
					"manager", "buffer", "parent", "points-to"
				});
				list.add(row);
			}
			request.reply(new OLLMrpc.Response() {
				id = request.id,
				retval = OLLMrpc.val("o", list),
				msg = list.size.to_string()
			});
		}

		public void fetch(OLLMrpc.Request request, string path)
		{
			var folder = this.manager.get_folder_at_path(path);
			if (folder == null) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					msg = "folder not found"
				});
				return;
			}
			request.reply(new OLLMrpc.Response() {
				id = request.id,
				retval = OLLMrpc.val("o", folder)
			});
		}

		public void contains_folder(
			OLLMrpc.Request request,
			string project_path,
			string path
		) {
			var project = this.manager.project_root(project_path);
			if (project == null) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					msg = "project not found"
				});
				return;
			}
			if (!project.project_files.folder_map.has_key(path)) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					msg = "directory not in project"
				});
				return;
			}
			request.reply(new OLLMrpc.Response() {
				id = request.id,
				msg = "true"
			});
		}

		public void fetch_pending_approvals(
			OLLMrpc.Request request,
			string path,
			int64 since_id
		) {
			var project = this.manager.project_root(path);
			if (project == null) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					msg = "project not found"
				});
				return;
			}
			var result = new Gee.ArrayList<GLib.Object>();
			try {
				result = FileWithHistory.pending(
					this.manager,
					project,
					since_id
				);
			} catch (GLib.Error e) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INTERNAL_ERROR(e.message)
				});
				return;
			}
			var max_stmt = FileHistory.query(this.manager.db).selectPrepare(
				"SELECT MAX(id) FROM file_history"
			);
			var max_ids = FileHistory.query(this.manager.db).fetchAllInt64(max_stmt);
			var marker = max_ids.size > 0 ? max_ids.get(0) : (int64) 0;
			request.reply(new OLLMrpc.Response() {
				id = request.id,
				retval = OLLMrpc.val("o", result),
				msg = marker.to_string()
			});
		}

		/**
		 * ''Folder.rpc_project_description'' — project-level description
		 * text from vector metadata.
		 *
		 * @param request inbound RPC
		 * @param path project path
		 */
		public void rpc_project_description(OLLMrpc.Request request, string path)
		{
			var project = this.manager.project_root(path);
			if (project == null) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					msg = "project not found"
				});
				return;
			}
			request.reply(new OLLMrpc.Response() {
				id = request.id,
				msg = project.project_description()
			});
		}

		/**
		 * ''Folder.rpc_roots'' — distinct write-root folders for a project.
		 *
		 * @param request inbound RPC
		 * @param path project path
		 */
		public void rpc_roots(OLLMrpc.Request request, string path)
		{
			var project = this.manager.project_root(path);
			if (project == null) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					msg = "project not found"
				});
				return;
			}
			var roots = new Gee.ArrayList<Folder>();
			try {
				roots = project.roots();
			} catch (GLib.Error e) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INTERNAL_ERROR(e.message)
				});
				return;
			}
			var list = new Gee.ArrayList<GLib.Object>();
			foreach (var source in roots) {
				var row = new Folder(this.manager);
				row.copy_from(source, {"manager", "buffer", "parent"});
				list.add(row);
			}
			request.reply(new OLLMrpc.Response() {
				id = request.id,
				retval = OLLMrpc.val("o", list),
				msg = list.size.to_string()
			});
		}

		/**
		 * Reply to {@link fetch_files} after the scan is idle.
		 *
		 * A path batch looks up those paths. A name query matches
		 * filenames whose parent is a project folder, including a
		 * folder linked in by an alias, or fails past 100 matches.
		 * An empty query returns one file page from the start.
		 *
		 * @param request the RPC request to reply to
		 * @param project resolved project folder for this fetch
		 * @param limit page size
		 * @param query name filter; empty browses files
		 * @param paths path-filter batch (empty = search or page)
		 */
		private async void fetch_files_reply(
			OLLMrpc.Request request,
			Folder project,
			int limit,
			string query,
			string[] paths
		) {
			yield this.manager.wait_scan_idle();
			if (paths.length > 0) {
				var list = new Gee.ArrayList<GLib.Object>();
				foreach (var lookup_path in paths) {
					if (!project.project_files.all_files.has_key(lookup_path)) {
						continue;
					}
					var source = project.project_files.all_files.get(lookup_path);
					var row = new File(this.manager);
					row.copy_from(source, {
						"manager",
						"buffer",
						"parent",
						"last-modified"
					});
					if (project.project_files.link_parent.has_key((int) row.id)) {
						row.parent_id = project.project_files.link_parent.get((int) row.id);
					}
					list.add(row);
				}
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					retval = OLLMrpc.val("o", list),
					msg = list.size.to_string()
				});
				return;
			}
			var needle = query.strip().down();
			if (needle == "") {
				limit = limit < 1 ? 50 : limit;
				var matched = project.project_files.cached_search(needle);
				var list = new Gee.ArrayList<GLib.Object>();
				var take = int.min(limit, matched.size);
				for (var i = 0; i < take; i++) {
					var source = matched.get(i);
					if (!project.project_files.link_parent.has_key((int) source.id)) {
						list.add(source);
						continue;
					}
					var row = new File(this.manager);
					row.copy_from(source, {
						"manager", "buffer", "parent", "points-to"
					});
					row.parent_id = project.project_files.link_parent.get((int) row.id);
					list.add(row);
				}
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					retval = OLLMrpc.val("o", list),
					msg = matched.size.to_string()
				});
				return;
			}
			/* folder_map is the project folders, including a
			 * folder linked in through an alias. Search the
			 * rows whose parent is one of those ids.
			 */
			var parents = new Gee.ArrayList<string>();
			foreach (var folder in project.project_files.folder_map.values) {
				if (folder.delete_id != 0) {
					continue;
				}
				parents.add(folder.id.to_string());
			}
			if (parents.size < 1) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = new OLLMrpc.Error.INVALID_REQUEST("no folders")
				});
				return;
			}
			var lookup = FileBase.query(this.manager.db, this.manager);
			var stmt = lookup.selectPrepare("""
				SELECT
				""" + string.joinv(", ", lookup.getColsExcept(null)) + """
				FROM
					filebase
				WHERE
					filebase.delete_id = 0
					AND 
					filebase.parent_id IN ("""
						+ string.joinv(", ", parents.to_array()) + """
					)
					AND 
					instr(lower(replace(
						filebase.path,
						rtrim(filebase.path, replace(filebase.path, '/', '')),
						''
					)), $needle) > 0
				LIMIT 101
			""");
			stmt.bind_text(stmt.bind_parameter_index("$needle"), needle);
			var rows = new Gee.ArrayList<FileBase>();
			lookup.selectExecute(stmt, rows);
			if (rows.size > 100) {
				request.reply(new OLLMrpc.Response() {
					id = request.id,
					error = OLLMrpc.RpcErrorCode.to_error(
						(int) OLLMrpc.RpcErrorCode.TOO_MANY_RESULTS
					)
				});
				return;
			}
			var ids = new Gee.ArrayList<int>();
			foreach (var item in rows) {
				var id = (int) item.parent_id;
				if (item.base_type == "d" || item.base_type == "da") {
					id = (int) item.id;
				}
				if (id < 1) {
					continue;
				}
				ids.add(id);
			}
			var reply = new OLLMrpc.Response() {
				id = request.id
			};
			if (ids.size > 0) {
				var native = ids.to_array();
				var raw = new uint8[native.length * sizeof(int)];
				GLib.Memory.copy(raw, native, raw.length);
				reply.retval = OLLMrpc.val("ay", new GLib.Bytes(raw));
			}
			request.reply(reply);
		}

		/**
		 * Project-level description from vector_metadata (ProjectAnalysis). Uses this.manager.db. Caller guarantees manager.db and id are set.
		 * When multiple project rows exist (e.g. from repeated --project-summary runs), returns the most recent (highest id).
		 */
		public string project_description()
		{
			var results = new Gee.ArrayList<OLLMvector2.SQT.VectorMetadata>();
			OLLMvector2.SQT.VectorMetadata.query(this.manager.db).select(
				"WHERE file_id = " + this.id.to_string() + " AND element_type = 'project' ORDER BY id DESC",
				results);
			if (results.size == 0) {
				return "";
			}
			return results.get(0).description;
		}
		public override string to_summary(
			Gee.HashMap<int, OLLMvector2.SQT.VectorMetadata> keymap, 
			string indent)
		{
			var description = "";
			if (keymap.has_key((int)this.id)) {
				var vm = keymap.get((int)this.id);
				description = vm.description != "" ? ": " + vm.description : "";
			}
			var line = indent + "- (folder) " + GLib.Path.get_basename(this.path) + description;
			var child_indent = indent + "  ";
			for (var i = 0; i < int.min(20, this.children.items.size); i++) {
				line += "\n" + this.children.items.get(i).to_summary(keymap, child_indent);
			}
			if (this.children.items.size > 20) {
				line += "\n" + child_indent + "(truncated) ... total 20 out of %d files shown".printf(
					 this.children.items.size);
			}
			return line;
		}
		/**
		 * Check if a path is ignored by git.
		 * 
		 * @param path The full path to check
		 * @return true if the path is ignored, false otherwise
		 */
		internal bool check_path_ignored(string path)
		{
			// If parent is already ignored, child is also ignored
			if (this.is_ignored) {
				return true;
			}
			
			if (!this.manager.git_provider.repository_exists(this)) {
				this.discover_repository(this.is_project);
			}
			if (!this.manager.git_provider.repository_exists(this)) {
				return false;
			}
			
			var workdir_path = this.manager.git_provider.get_workdir_path(this);
			if (workdir_path == null || !path.has_prefix(workdir_path)) {
				return false;
			}
			
			// Get relative path from repository workdir
			var relative_path = path.substring(workdir_path.length);
			// Remove leading slash if present
			if (relative_path.has_prefix("/")) {
				relative_path = relative_path.substring(1);
			}
			
			// Check if path is ignored using provider
			return this.manager.git_provider.path_is_ignored(this, relative_path);
		}
		/**
		 * Discover and open git repository for this folder.
		 * Checks if folder is a git repository and opens it if found.
		 */
		private void discover_repository(bool force = false)
		{
			// If already ignored, no need to discover repository
			if (this.is_ignored) {
				// Reset repo status when ignored (we don't care about repo status for ignored folders)
				this.is_repo = -1;
				return;
			}
			
			switch (this.is_repo) {
				case 0:
					// Already checked and not a repo
					if (!force) {
						return;
					}
					break;
				
				case 1:
					// Already checked and is a repo
					if (this.manager.git_provider.repository_exists(this)) {
						// Check if .git directory still exists
						var git_dir = GLib.File.new_for_path(GLib.Path.build_filename(this.path, ".git"));
						if (GLib.FileUtils.test(git_dir.get_path(), GLib.FileTest.EXISTS)) {
							// .git exists, we're all good
							return;
						}
					}
					// repo is null or .git doesn't exist, fall through to rediscover
					break;
				
				default: // -1 (not checked)
					break;
			}
			
			// Try to discover repository from this folder (for case 1 when repo is null/.git missing, or default -1)
			this.manager.git_provider.discover_repository(this);
			
			// Update is_repo based on whether repository exists
			this.is_repo = this.manager.git_provider.repository_exists(this) ? 1 : 0;
		}
		/**
		 * Load children from filesystem for this folder.
		 * Handles async file enumeration, symlink resolution, and updates Folder.children.
		 * Excludes .git directories and other hidden/system folders.
		 * 
		 * @param check_time Timestamp for this check operation (prevents re-checking during recursion)
		 * @param recurse Whether to recursively read subdirectories (default: false)
		 * @throws Error if directory cannot be read
		 */
		public async void read_dir(int64 check_time, bool recurse = false) throws Error
		{
			//GLib.debug("Folder.read_dir: Starting scan for path='%s', is_project=%s, check_time=%lld, recurse=%s, last_check_time=%lld", 
			//	this.path, this.is_project.to_string(), check_time, recurse.to_string(), this.last_check_time);
			
			// If this folder was already checked in this scan, skip it
			if (this.last_check_time == check_time) {
				//GLib.debug("Folder.read_dir: Already checked in this scan (check_time=%lld), skipping path='%s'", 
				//	check_time, this.path);
				return;
			}
			
			// Mark this folder as checked
			this.last_check_time = check_time;
			
			// Check if folder contains .generated file - if so, ignore this folder and all children
			var generated_path = GLib.Path.build_filename(this.path, ".generated");
			if (GLib.FileUtils.test(generated_path, GLib.FileTest.EXISTS)) {
				this.is_ignored = true;
				// Reset repo status when ignored (we don't care about repo status for ignored folders)
				this.is_repo = -1;
				// Don't need to discover repository or scan children if folder is ignored
 			}
			
			// Discover repository for this folder
			this.discover_repository(this.is_project);
			// temp added - not sure if this is what we want... - 
			// we think it might have solved an issue with projects dir's getting saved
			this.saveToDB(this.manager.db, null, false);
			
			// Keep a copy of old children to detect removals
			var old_children = new Gee.ArrayList<FileBase>();
			foreach (var child in this.children.items) {
				old_children.add(child);
			}
			var old_child_map = new Gee.HashMap<string, FileBase>();
			foreach (var entry in this.children.child_map.entries) {
				old_child_map.set(entry.key, entry.value);
			}
			
			var new_items = yield this.read_dir_scan();
			foreach (var new_item in new_items) {
				yield this.read_dir_update(new_item, old_child_map, check_time);
			}
			yield this.read_dir_remove(new_items, old_children, check_time);
			this.folder_count = 0;
			this.file_count = 0;
			this.document_count = 0;
			this.code_count = 0;
			foreach (var child in this.children.items) {
				if (child.delete_id != 0 || child.is_ignored) {
					continue;
				}
				if (child.base_type == "d") {
					this.folder_count++;
					continue;
				}
				if (child.base_type != "f" && child.base_type != "fa") {
					continue;
				}
				this.file_count++;
				if (!child.is_text) {
					continue;
				}
				var kind = child.language.down();
				if (kind == "" || kind == "markdown" || kind == "txt" ||
					kind == "text" || kind == "plaintext") {
					this.document_count++;
					continue;
				}
				this.code_count++;
			}
			this.manager.scanning.set(this.path, this);
			
			// If not recursing, do backup and return early
			if (!recurse) {
				this.manager.db.backupDB();
				this.manager.scanning.unset (this.path);
				if (this.manager.scanning.size == 0) {
					//GLib.debug("filesystem scan idle scanning_active=0");
					this.manager.scan_idle();
				}
				return;
			}
			

			// Collect all folders that need recursive reading (skip ignored folders)
			var folders_to_process = new Gee.ArrayList<Folder>();
			foreach (var child in this.children.items) {
				if (child.is_ignored) {
					continue;
				}
				
				if (child is Folder) {
					folders_to_process.add((Folder)child);
					continue;
				}
				if (!(child is FileAlias && child.points_to is Folder)) {
					continue;
				}
				var target_folder = (Folder)child.points_to;
				if (target_folder.is_ignored) {
					continue;
				}
				folders_to_process.add(target_folder);
			}

			if (!background_recurse) {
				// Process folders synchronously using yield
				foreach (var folder in folders_to_process) {
					yield folder.read_dir(check_time, true);
				}
				// All folders processed
				this.manager.db.backupDB();
				if (this.is_project) {
					this.project_files.update_from(this);
					this.project_files.review_files.refresh();
				}
				this.manager.scanning.unset(this.path);
				if (this.manager.scanning.size == 0) {
					//GLib.debug("filesystem scan idle scanning_active=0");
					this.manager.scan_idle();
				}
				return;
			}
			GLib.Idle.add(() => {
				this.process_folders(folders_to_process, check_time);
				return false;
			});

		}
		/**
		 * Process one folder from the queue and schedule the next one.
		 * 
		 * @param folders_to_process Queue of folders to process recursively
		 * @param check_time Timestamp for this check operation
		 */
		private void process_folders(Gee.ArrayList<Folder> folders_to_process, int64 check_time)
		{
			if (folders_to_process.size == 0) {
				// All folders processed, do final operations
				this.manager.db.backupDB();
				if (this.is_project) {
					GLib.debug (
						"filesystem scan complete path=%s scanning_active=%u",
						this.path,
						this.manager.scanning.size);
					this.project_files.update_from(this);
					this.project_files.review_files.refresh();
				}
				this.manager.scanning.unset(this.path);
				if (this.manager.scanning.size == 0) {
					//GLib.debug("filesystem scan idle scanning_active=0");
					this.manager.scan_idle();
				}
				return;
			}
			
			var folder = folders_to_process.remove_at(0);

			folder.read_dir.begin(check_time, true, (obj, res) => {
				try {
					folder.read_dir.end(res);
				} catch (Error e) {
					GLib.warning("Error reading directory: %s", e.message);
				}
				
				if (!background_recurse) {
					this.process_folders(folders_to_process, check_time);
					return;
				} 
					// Start processing folders in idle callback (non-blocking)
				Idle.add(() => {
					this.process_folders(folders_to_process, check_time);
					return false;
				});
			});
		}
		/**
		 * Enumerate directory contents and create FileBase objects for all items found.
		 * 
		 * @param dir The GLib.File object for the directory to enumerate
		 * @param new_items List to populate with newly created FileBase objects
		 * @throws Error if directory enumeration fails
		 */
		public void enumerate_directory_contents(GLib.File dir, Gee.ArrayList<FileBase> new_items) throws Error
		{
			// Execute directory enumeration
			var enumerator = dir.enumerate_children(
				GLib.FileAttribute.STANDARD_NAME + "," + 
					GLib.FileAttribute.STANDARD_TYPE + "," +
					GLib.FileAttribute.STANDARD_IS_SYMLINK + "," +
					GLib.FileAttribute.STANDARD_SYMLINK_TARGET + "," +
					GLib.FileAttribute.STANDARD_CONTENT_TYPE + "," +
					GLib.FileAttribute.STANDARD_SIZE + "," +
					GLib.FileAttribute.TIME_MODIFIED,
				GLib.FileQueryInfoFlags.NONE,
				null
			);
			
			GLib.FileInfo? info;
			while ((info = enumerator.next_file(null)) != null) {
				var name = info.get_name();
				
				// Skip "." and ".." entries explicitly (shouldn't appear, but be safe)
				if (name == "." || name == "..") {
					continue;
				}
				
				var cpath = GLib.Path.build_filename(this.path, name);
				
				// Check if this file/folder is ignored
				
				if (info.get_is_symlink()) {
					new_items.add(new FileAlias.new_from_info(this, info, cpath) {
						is_ignored = this.check_path_ignored(cpath)
					});
					continue;
				}
				
				if (info.get_file_type() == GLib.FileType.DIRECTORY) {
					var is_ignored_flag = this.check_path_ignored(cpath);
					//GLib.debug(
					//	"path=%s is_ignored=%s is_repo=%d",
					//	cpath,
					//	is_ignored_flag.to_string(),
					//	is_ignored_flag ? -1 : this.is_repo);
					var new_folder = new Folder.new_from_info( this.manager, this, info, cpath) {
						is_ignored = is_ignored_flag,
						is_repo = is_ignored_flag ? -1 : this.is_repo
					};
					new_items.add(new_folder);
					continue;
				}
				
				new_items.add(new File.new_from_info( this.manager, this, info, cpath) {
					is_ignored = this.check_path_ignored(cpath)
				});
			}
			
			enumerator.close(null);
		}
		/**
		 * Scan directory and create FileBase objects for all items found.
		 * 
		 * When background_recurse is false, this executes synchronously on the main thread.
		 * When background_recurse is true, this executes in a background thread to avoid
		 * blocking the main thread during file system operations.
		 * 
		 * @return List of newly created FileBase objects
		 * @throws Error if directory does not exist or thread creation fails
		 */
		private async Gee.ArrayList<FileBase> read_dir_scan() throws Error, ThreadError
		{
			var dir = GLib.File.new_for_path(this.path);
			if (!GLib.FileUtils.test(dir.get_path(), GLib.FileTest.EXISTS)) {
				throw new GLib.IOError.NOT_FOUND("Directory does not exist: " + this.path);
			}
			
			var new_items = new Gee.ArrayList<FileBase>();
			
			// If background_recurse is false, execute synchronously
			if (!background_recurse) {
				this.enumerate_directory_contents(dir, new_items);
				return new_items;
			}
			
			// Otherwise, execute in background thread
			SourceFunc callback = read_dir_scan.callback;
			Error? thread_error = null;
			
			// Hold reference to closure to keep it from being freed whilst thread is active
			ThreadFunc<bool> run = () => {
				try {
					this.enumerate_directory_contents(dir, new_items);
				} catch (Error e) {
					thread_error = e;
				}
				
				// Schedule callback on main thread
				Idle.add((owned) callback);
				return true;
			};
			
			new Thread<bool>("read-dir-scan", run);
			
			// Wait for background thread to schedule our callback
			yield;
			
			// Re-throw any error that occurred in the thread
			if (thread_error != null) {
				throw thread_error;
			}
			
			return new_items;
		}
		/**
		 * Compare a new item with old items and handle updates/inserts.
		 * 
		 * @param new_item The newly scanned FileBase object
		 * @param old_child_map Map of old children by name
		 * @param check_time Scan timestamp (for soft-deleting replaced entries)
		 */
		private async void read_dir_update(
			FileBase new_item,
			Gee.HashMap<string, FileBase> old_child_map,
			int64 check_time) throws GLib.Error
		{
			var name = GLib.Path.get_basename(new_item.path);
			var old_item = old_child_map.get(name);
			
			// we do not need to deal with DB/cache as 
			// we have created the origial data from there.
			if (!new_item.is_ignored &&
					new_item is FileAlias && new_item.points_to_id > -1 &&
					new_item.points_to != null) {
				if (this.manager.projects.path_map.has_key(new_item.target_path)) {
					new_item.points_to = this.manager.projects.path_map.get(new_item.target_path);
					new_item.points_to_id = new_item.points_to.id;
				}
				if (new_item.points_to.id == 0 &&
						this.manager.file_cache.has_key(new_item.target_path)) {
					new_item.points_to = this.manager.file_cache.get(new_item.target_path);
					new_item.points_to_id = new_item.points_to.id;
				}
				if (new_item.points_to.id == 0 &&
						old_item != null &&
						old_item.target_path == new_item.target_path) {
					new_item.points_to = old_item.points_to;
					new_item.points_to_id = old_item.points_to_id;
				}
				if (new_item.points_to.id == 0) {
					new_item.points_to.saveToDB(this.manager.db, null, false);
					new_item.points_to_id = new_item.points_to.id;
				}
				/* A link into a project retargets points_to at that
				 * project. The project row already has an id, so the
				 * save above does not run, and its children are still
				 * empty until they are loaded.
				 */
				if (new_item.points_to is Folder &&
					((Folder) new_item.points_to).children.items.size == 0) {
					yield ((Folder) new_item.points_to).load_files_from_db();
				}
				new_item.mime_type = new_item.points_to.mime_type;
			}
				// TODO: Resolve points_to_id for FileAlias objects
			// When a FileAlias has target_path set but points_to_id is 0, query the database
			// to find the target FileBase by target_path and set points_to_id and points_to.
			// Check: old_item, file_cache, then database query by target_path.




			// New item - append and insert into DB
			if (old_item == null) {
				this.children.append(new_item);
				this.children.child_map.set(name, new_item);

				// TODO: If our item is a FileAlias, resolve points_to_id before saving
				// Query database for target by target_path and set points_to_id and points_to
				
				// Ensure last_modified is set from filesystem (in case FileInfo didn't have it)
				new_item.last_modified = new_item.mtime_on_disk();

				new_item.saveToDB(this.manager.db, null, false);
				return;
			}
			
			// Old item exists - check if same
			if (!old_item.compare(new_item)) {
				// Totally different — soft-delete old row (delete_id + history), then add replacement
				var ts = new GLib.DateTime.from_unix_local(check_time);
				yield this.manager.delete_manager.remove(old_item, ts);
				this.children.remove(old_item);
				// Add new item
				this.children.append(new_item);
				this.children.child_map.set(name, new_item);
				// Ensure last_modified is set from filesystem
				new_item.last_modified = new_item.mtime_on_disk();
				new_item.saveToDB(this.manager.db, null, false);
				
				return;
			}
			
			// Same item - copy DB fields to preserve them, then update only changed fields
			//GLib.debug(
			//	"path=%s is_ignored=%s is_repo=%d",
			//	new_item.path,
			//	new_item.is_ignored.to_string(),
			//	new_item.is_repo);
			new_item.copy_from(old_item, {
				// except these...
				"manager", "path", "parent-id",
				"target-path", "base-type", "parent",
				"is-ignored", "is-repo",
				"is-text", "language", "size",
				"mime-type",
			});
			//GLib.debug(
			//	"path=%s is_ignored=%s is_repo=%d",
			//	new_item.path,
			//	new_item.is_ignored.to_string(),
			//	new_item.is_repo);
			// Update last_modified from filesystem (preserve filesystem mtime, not DB value)
			// This ensures the database reflects the actual file modification time
			new_item.last_modified = new_item.mtime_on_disk();
			old_item.saveToDB(this.manager.db, new_item, false);
			old_item.is_ignored = new_item.is_ignored;
			old_item.is_repo = new_item.is_repo;
			old_item.is_text = new_item.is_text;
			old_item.language = new_item.language;
			old_item.size = new_item.size;
			old_item.mime_type = new_item.mime_type;
			
			// Ensure it's in children list
			// this will not actually do anything as it's 
			this.children.append(old_item);
		}
		/**
		 * Check for removed items: soft-delete in DB (delete_id) and detach from children.
		 * 
		 * @param new_items List of newly scanned FileBase objects
		 * @param old_children List of old children that existed before the scan
		 * @param check_time Scan timestamp (used for FileHistory)
		 */
		private async void read_dir_remove(
			Gee.ArrayList<FileBase> new_items,
			Gee.ArrayList<FileBase> old_children,
			int64 check_time) throws GLib.Error
		{
			// Third pass: Check for removed items
			var seen_names = new Gee.HashSet<string>();
			foreach (var new_item in new_items) {
				seen_names.add(GLib.Path.get_basename(new_item.path));
			}
			var ts = new GLib.DateTime.from_unix_local(check_time);
			foreach (var old_child in old_children) {
				if (seen_names.contains(GLib.Path.get_basename(old_child.path))) {
					continue; // Still exists
				}
				yield this.manager.delete_manager.remove(old_child, ts);
				this.children.remove(old_child);
			}
		}
		/**
		 * Check if this folder needs to be reloaded from the database.
		 * 
		 * Compares the project's last_db_load timestamp with the maximum last_modified
		 * timestamp in the database. If any file in the database has been modified
		 * more recently than the last load, a reload is needed.
		 * 
		 * @return true if reload is needed, false otherwise
		 */
		private bool needs_reload()
		{
			if (this.manager.db == null) {
				return false; // No DB, can't check
			}
			
			// If last_db_load is 0, we've never loaded - always reload
			if (this.last_db_load == 0) {
				return true;
			}
			
			// Query: SELECT MAX(last_modified) FROM filebase
			var query = FileBase.query(this.manager.db, this.manager);
			var stmt = query.selectPrepare("SELECT MAX(last_modified) FROM filebase");
			var results = query.fetchAllInt64(stmt);
			
			int64 max_mtime = 0;
			if (results.size > 0) {
				max_mtime = results.get(0);
			}
			
			// If max mtime in DB is greater than last_db_load, reload needed
			return max_mtime > this.last_db_load;
		}
		/**
		 * Load project files from database.
		* 
		* This method performs a three-step process:
		* a) Load files/folders/aliases from DB, creating appropriate objects and an id=>FileBase map
		* b) Recursively load any aliased data until no more data is available
		* c) Build the tree structure by adding children to parents based on parent_id
		*/
		public async void load_files_from_db()
		{
			if (this.id <= 0 || this.manager.db == null) {
				//GLib.debug("Folder.load_files_from_db: Skipping (id=%lld or db=null)", this.id);
				return;
			}

			// Check if reload is needed (optimization: skip if database hasn't changed)
			if (!this.needs_reload()) {
				return;
			}

			// Step a: Create id => FileBase map and add self (root folder) to it
			var id_map = new Gee.HashMap<int, FileBase>();
			id_map.set((int)this.id, this);
			//GLib.debug("Folder.load_files_from_db: Starting for '%s' (id=%lld)", this.path, this.id);
			
		// Step b: Load children starting from project path using while loop
			string[] paths = { this.path };
			var seen_ids = new Gee.ArrayList<string>();
			seen_ids.add(this.id.to_string());
			int iteration = 0;
			while (paths.length > 0) {
				iteration++;
				//GLib.debug("Folder.load_files_from_db: Iteration %d, loading %d paths", iteration, paths.length);
				paths = yield this.load_children(id_map, paths, seen_ids);
				//GLib.debug("Folder.load_files_from_db: After iteration %d, id_map has %d items, next_paths=%d", iteration, id_map.size, paths.length);
			}
			/* Ignored children do not count. A document is markdown
			 * or plain text. Other text is code. */
			var count_stmt = FileBase.query(this.manager.db, this.manager).selectPrepare("""
SELECT
	filebase.parent_id,
	SUM(filebase.base_type = 'd' AND filebase.is_ignored = 0) AS folder_count,
	SUM(filebase.base_type IN ('f', 'fa') AND filebase.is_ignored = 0) AS file_count,
	SUM(filebase.base_type IN ('f', 'fa') AND filebase.is_ignored = 0
		AND filebase.is_text != 0
		AND (filebase.language IS NULL OR filebase.language = ''
			OR lower(filebase.language) IN
				('markdown', 'txt', 'text', 'plaintext'))) AS document_count,
	SUM(filebase.base_type IN ('f', 'fa') AND filebase.is_ignored = 0
		AND filebase.is_text != 0
		AND filebase.language != ''
		AND lower(filebase.language) NOT IN
			('markdown', 'txt', 'text', 'plaintext')) AS code_count
FROM
	filebase
WHERE
	filebase.delete_id = 0
	AND
		filebase.parent_id IN (""" + string.joinv(", ", seen_ids.to_array()) + """)
GROUP BY
	filebase.parent_id
""");
			this.manager.db.db_mutex.lock();
			while (count_stmt.step() == Sqlite.ROW) {
				var parent_id = (int) count_stmt.column_int64(0);
				if (!id_map.has_key(parent_id)) {
					continue;
				}
				id_map.get(parent_id).folder_count = (int) count_stmt.column_int64(1);
				id_map.get(parent_id).file_count = (int) count_stmt.column_int64(2);
				id_map.get(parent_id).document_count = (int) count_stmt.column_int64(3);
				id_map.get(parent_id).code_count = (int) count_stmt.column_int64(4);
			}
			this.manager.db.db_mutex.unlock();
			
			//GLib.debug("Folder.load_files_from_db: Loaded %d items total, building tree structure", id_map.size);
			// Step c: Build the tree structure
			// Skip the root folder itself (it's already in the tree, doesn't need to be added to a parent)
			foreach (var file_base in id_map.values) {
				// Root folder (this) doesn't need tree building - it's already the root
				if (file_base.id == this.id) {
					continue;
				}
				this.build_tree_structure(file_base, id_map);
			}
			
			// Populate project_files from children
			this.project_files.update_from(this);
			
			// Refresh review_files
			this.project_files.review_files.refresh();
			
			// Update last_db_load timestamp to current time
			this.last_db_load = new GLib.DateTime.now_local().to_unix();
		}
	/**
	 * Load children using path-based queries, following symlinks via target_path.
	 * 
	 * @param id_map The id => FileBase map to update
	 * @param paths Array of paths to search under
	 * @param seen_ids ArrayList of IDs we've already loaded (modified inline)
	 * @return Array of next paths to search, or empty array if done
	 */
	private async string[] load_children(
		Gee.HashMap<int, FileBase> id_map,
		string[] paths,
		Gee.ArrayList<string> seen_ids)
		{
			// Build path conditions using instr() to check if path column starts with path + "/"
			// or if path exactly matches (for files that are the path itself)
			// SQLite instr() syntax: instr(haystack, needle) - we want instr(path, 'prefix/') = 1
			string[] path_conds = {};
			foreach (var path in paths) {
				var escaped_path = path.replace("'", "''");
				path_conds += "(instr(path, '" + 
					escaped_path + "/') = 1 OR path = '" + 
					escaped_path + "')";
			}
			
			var query = FileBase.query(this.manager.db, this.manager);
			var ignored_rows = new Gee.ArrayList<FileBase>();
			yield query.select_async("WHERE (" +
				string.joinv(" OR ", path_conds) +
				") AND is_ignored = 1 AND delete_id = 0",
				ignored_rows);
			foreach (var ignored_row in ignored_rows) {
				this.manager.db.exec(
					"UPDATE filebase SET is_ignored = 1 WHERE delete_id = 0 AND is_ignored = 0 AND instr(path, '" +
					ignored_row.path.replace("'", "''") + "/') = 1");
			}
			string[] skip_conds = {};
			foreach (var ignored_row in ignored_rows) {
				skip_conds += "instr(path, '" +
					ignored_row.path.replace("'", "''") + "/') != 1";
			}
			var skip_sql = "";
			if (skip_conds.length > 0) {
				skip_sql = " AND " + string.joinv(" AND ", skip_conds);
			}
			var new_files = new Gee.ArrayList<FileBase>();
			yield query.select_async("WHERE (" +
				string.joinv(" OR ", path_conds) + ") AND id NOT IN (" +
				string.joinv(", ", seen_ids.to_array()) +
				") AND delete_id = 0" + skip_sql,
				new_files);
			GLib.debug("load children=%d ignored_roots=%d", new_files.size, ignored_rows.size);
				
			// If no new files found, we're done
			if (new_files.size == 0) {
				return {};
			}
			
		// Build id map and seen_ids (first pass)
			foreach (var file_base in new_files) {
				id_map.set((int)file_base.id, file_base);
				seen_ids.add(file_base.id.to_string());
			}
			string[] next_paths = {};
			
			// Second pass: fill in parent references and set aliased files
			foreach (var file_base in new_files) {
				// Fill in parent reference if available
				if (file_base.parent_id > 0 && id_map.has_key((int)file_base.parent_id)) {
					file_base.parent = id_map.get((int)file_base.parent_id) as Folder;
				}
				
				
				// Use target_path to follow symlinks/aliases
				if (file_base.is_ignored) {
					continue;
				}
				if (file_base.target_path == "") {
					continue;
				}

				if (file_base.points_to_id > 0 && id_map.has_key((int)file_base.points_to_id)) {
					file_base.points_to = id_map.get((int)file_base.points_to_id);
				}

				if (file_base.path in next_paths) {
					continue;
				}
				
				// do we already have it?
				if (id_map.has_key((int)file_base.points_to_id)) {
					continue;
				}

				

				next_paths += file_base.target_path;

			}
			
			return next_paths;
		}
		/**
		 * Build the tree structure for a single file_base by adding it to its parent's children.
		 * 
		 * @param file_base The FileBase object to process
		 * @param id_map The id => FileBase map for resolving references
		 */
		private void build_tree_structure(FileBase file_base, 
			Gee.HashMap<int, FileBase> id_map)
		{
			// Set points_to reference for aliases first
			if (file_base.points_to_id > 0 && file_base.points_to == null) {
				// i dont think points to id will ever be not available...
				file_base.points_to = id_map.get((int)file_base.points_to_id);
			}
			
			// Get or set parent reference
 			if (file_base.parent != null) {
				file_base.parent.children.append(file_base);
				return;
			} 
			// Set parent reference if not already set
			if (file_base.parent_id < 1 || !id_map.has_key((int)file_base.parent_id)) {
				return;
			}
				
			var	parent = id_map.get((int)file_base.parent_id) as Folder;
			if (parent == null) {
				return;
			}
				
			file_base.parent = parent;
			
			// Add to parent's children (append handles duplicates)
			parent.children.append(file_base);
		}
		/**
		 * Creates child folders recursively until reaching the target file path.
		 * 
		 * Starting from this folder, creates any missing intermediate folders
		 * needed to reach the parent directory of the target file path. Returns
		 * the final folder (the parent directory of the file).
		 * 
		 * @param file_path The target file path
		 * @return The Folder object for the parent directory of the file, or null on error
		 */
		public async Folder? make_children(string file_path) throws Error
		{
			// Get the parent directory of the file
			var target_dir = GLib.Path.get_dirname(file_path);
			
			// If target_dir is this folder's path, return this folder
			if (target_dir == this.path) {
				return this;
			}
			
			// Check if target_dir is within this folder
			if (!target_dir.has_prefix(this.path)) {
				GLib.warning("Folder.make_children: Target path %s is not within folder %s", target_dir, this.path);
				return null;
			}
			
			// Get relative path from this folder to target directory
			var relative_path = target_dir.substring(this.path.length);
			if (relative_path.has_prefix("/")) {
				relative_path = relative_path.substring(1);
			}
			if (relative_path == "") {
				return this;
			}
			
			// Get the first component of the relative path
			var components = relative_path.split("/");
			var first_component = components[0];
			if (first_component == "") {
				return this;
			}
			
			// Check if folder exists in children
			Folder? child_folder = null;
			if (this.children.child_map.has_key(first_component)) {
				var child = this.children.child_map.get(first_component);
				if (child is Folder) {
					child_folder = child as Folder;
				}
			}
			
			// If folder exists, recursively call make_children on it
			if (child_folder != null) {
				return yield child_folder.make_children(file_path);
			}
			
			// Folder doesn't exist, create it
			var child_path = GLib.Path.build_filename(this.path, first_component);
			
			// Query folder info from disk
			var gfile = GLib.File.new_for_path(child_path);
			if (!GLib.FileUtils.test(gfile.get_path(), GLib.FileTest.EXISTS)) {
				GLib.warning("Folder.make_children: Folder does not exist on disk: %s", child_path);
				return null;
			}
			
			GLib.FileInfo folder_info;
			try {
				folder_info = gfile.query_info(
					GLib.FileAttribute.TIME_MODIFIED,
					GLib.FileQueryInfoFlags.NONE,
					null
				);
			} catch (GLib.Error e) {
				GLib.warning("Folder.make_children: Could not query folder info for %s: %s", child_path, e.message);
				return null;
			}
			
			// Create new folder
			child_folder = new Folder.new_from_info(
				this.manager,
				this,
				folder_info,
				child_path
			) {
				is_ignored = this.check_path_ignored(child_path)
			};
			
			// Add to parent's children
			this.children.append(child_folder);
			
			// Add to project's folder_map if this is a project folder
			var project_root = this.is_project ? this : this.find_project_root();
			if (project_root != null && project_root.project_files != null) {
				project_root.project_files.folder_map.set(child_folder.path, child_folder);
			}
			
			// Save to DB (this will also add to file_cache automatically)
			if (this.manager.db != null) {
				child_folder.saveToDB(this.manager.db, null, false);
			} else {
				// If no DB, manually add to file_cache for immediate lookup
				this.manager.file_cache.set(child_folder.path, child_folder);
			}
			
			// Recursively call make_children on the newly created child folder
			return yield child_folder.make_children(file_path);
		}
		/**
		 * Finds the project root folder by walking up the parent chain.
		 * 
		 * @return The project root folder, or null if not found
		 */
		private Folder? find_project_root()
		{
			var current = this;
			while (current != null) {
				if (current.is_project) {
					return current;
				}
				current = current.parent;
			}
			return null;
		}
		/**
		 * Clears all in-memory data for this folder to free memory.
		 * 
		 * This method:
		 * - Clears the hierarchical tree structure (children)
		 * - Clears the flat file list (project_files)
		 * - Clears the in-memory tree structure
		 * 
		 * After calling this method, the folder will appear as if it has never been
		 * loaded. The next call to load_files_from_db() will reload all data from the
		 * database (since needs_reload() will return true).
		 * 
		 * This is useful for memory management when switching between projects or
		 * when you want to force a reload on the next access.
		 * 
		 * Note: This does NOT update the database - it only clears in-memory state.
		 */
		public void clear_data()
		{
			// Clear hierarchical tree structure
			this.children.remove_all();
			
			// Clear flat file list (for projects)
			this.project_files.remove_all();
			
			// Reset last_db_load so that needs_reload() will return true on next access
			this.last_db_load = 0;
		}
		/**
		 * Refresh review_files list.
		 * 
		 * Wrapper method that calls review_files.refresh().
		 * Only works for projects (folders with is_project = true).
		 */
		public void refresh_review()
		{
			if (!this.is_project) {
				return;
			}
			this.project_files.review_files.refresh();
		}
		/**
		 * Build list of root directories that need write access for bubblewrap sandboxing.
		 * 
		 * Returns an ArrayList of Folder objects that need to be writable in the sandbox. Follows symlinks
		 * within the project to find all directories that need write access. For Phase 1,
		 * returns folders with realpaths (actual filesystem paths with symlinks resolved). In later phases,
		 * will return folders with overlay mount points instead of realpaths.
		 * 
		 * Algorithm:
		 * 1. Collect all Folder objects from project_files.folder_map (paths are already realpaths)
		 * 2. Sort folders by path
		 * 3. Add first folder, then iterate through and add if next folder doesn't start with last added (this avoids duplicates where one folder is a parent of another)
		 * 
		 * @return ArrayList of Folder objects that need write access
		 */
		public Gee.ArrayList<Folder> roots() throws Error
		{
			var folders = new Gee.ArrayList<Folder>();
			
			// Add project root itself
			folders.add(this);
			
			// Get all Folder objects from project_files.folder_map (paths are already realpaths)
			foreach (var folder in this.project_files.folder_map.values) {
				// Only add if not already in list
				if (!folders.contains(folder)) {
					folders.add(folder);
				}
			}
			
			// Sort folders by path
			folders.sort((a, b) => {
				return strcmp(a.path, b.path);
			});
			
			// Apply algorithm: add first folder, then iterate and add if next doesn't start with last added
			var distinct_roots = new Gee.ArrayList<Folder>();
			// Add first folder
			distinct_roots.add(folders.get(0));
			
			// Iterate through remaining folders
			for (int i = 1; i < folders.size; i++) {
				// If current folder path starts with last added folder path (plus "/"), skip it (it's a subdirectory)
				if (folders.get(i).path.has_prefix(distinct_roots.get(distinct_roots.size - 1).path + "/")) {
					continue;
				}
				distinct_roots.add(folders.get(i));
			}
			
			return distinct_roots;
		}
		/**
		 * Promote fake folder ({@code id == -1}) to indexed row.
		 */
		public async void to_real() throws Error
		{
			if (this.id != -1) {
				return;
			}
			if (this.manager.active_project == null) {
				return;
			}
			var parent_folder = this.manager.active_project.project_files.folder_map.get(
				GLib.Path.get_dirname(this.path)
			);
			if (parent_folder == null) {
				parent_folder = this.manager.active_project;
			}
			this.parent = parent_folder;
			this.parent_id = parent_folder.id;
			this.id = 0;
			this.is_ignored = this.manager.active_project.check_path_ignored(
				this.path
			);
			var file_history = new FileHistory(
				this.manager.db,
				this,
				"added",
				new GLib.DateTime.now_local()
			);
			yield file_history.commit();
			parent_folder.children.append(this);
			this.manager.active_project.project_files.folder_map.set(
				this.path,
				this
			);
			this.saveToDB(this.manager.db, null, false);
			this.manager.file_cache.set(this.path, this);
			this.manager.active_project.project_files.update_from(
				this.manager.active_project
			);
		}
		/**
		 * Apply mkdir and mode on disk.
		 *
		 * @param unix_mode optional rwx bits (''0'' skips chmod)
		 */
		public async void realize(uint unix_mode) throws Error
		{
			if (!GLib.FileUtils.test(this.path, GLib.FileTest.EXISTS)) {
				GLib.File.new_for_path(this.path).make_directory(null);
			}
			if (unix_mode == 0) {
				return;
			}
			if (Posix.chmod(this.path, (Posix.mode_t) (unix_mode & 0777)) != 0) {
				throw new GLib.IOError.FAILED(GLib.strerror(Posix.errno));
			}
		}

		public override void bin_write_prop(
			OLLMrpc.Bin.Stream ctx,
			GLib.ParamSpec prop
		) throws GLib.Error
		{
			switch (prop.name) {
				case "children":
				case "project-files":
				case "last-check-time":
					return;
				default:
					base.bin_write_prop(ctx, prop);
					return;
			}
		}

		public override void bin_read_prop(
			OLLMrpc.Bin.Stream ctx,
			GLib.ParamSpec prop,
			uint8 type_byte
		) throws GLib.Error
		{
			switch (prop.name) {
				case "children":
				case "project-files":
				case "last-check-time":
					return;
				default:
					base.bin_read_prop(ctx, prop, type_byte);
					return;
			}
		}
	}
}
