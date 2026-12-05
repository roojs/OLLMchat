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
	 * Central coordinator for all file system operations.
	 * 
	 * ProjectManager is the entry point for all file system operations. It manages
	 * file cache, tracks active project and active file, provides buffer and git
	 * providers, handles database persistence, and emits signals for state changes.
	 * 
	 * The file_cache provides O(1) lookup by path. Projects are folders with
	 * is_project = true (no separate Project class). Database operations are optional
	 * (can work without database).
	 */
	public class ProjectManager : Object
	{
		public static void rpc_register()
		{
			OLLMrpc.Request.add_class(
				"ProjectManager", typeof(ProjectManager),
				"remove_project", "s",
				"db_projects", "",
				"rpc_create_project", "s",
				"rpc_activate_project", "sb"
			);
		}

		/**
		 * Provider instances (default to base class with no-op implementations).
		 */
		public BufferProviderBase buffer_provider { get; set; default = new BufferProviderBase(); }
		public GitProviderBase git_provider { get; set; default = new GitProvider (); }
		
		/**
		 * Database instance for persistence.
		 * Set this to enable database operations.
		 */
		public SQ.Database? db { get; set; default = null; }
		
		public Gee.HashMap<string,FileBase> file_cache {
			get; set; default = new Gee.HashMap<string,FileBase>(); 
		}
		
		/**
		 * Cache of Tree instances for AST path lookup.
		 * Maps file path to Tree instance.
		 */
		public Gee.HashMap<string,Tree> tree_cache {
			get; private set; default = new Gee.HashMap<string,Tree>(); 
		}
		
		/**
		 * List of all projects (folders where is_project = true).
		 */
		public ProjectList projects { get; private set; default = new ProjectList(); }
		
		/**
		 * Folder paths currently inside a {@link Folder.read_dir} pass (main thread only).
		 * Callers add/remove entries; replace the map to clear.
		 * {@link Gee.HashMap.unset} on a missing key is safe (returns false, does not throw).
		 */
		public Gee.HashMap<string, Folder> scanning {
			get; set; default = new Gee.HashMap<string, Folder> ();
		}

		/**
		 * Emitted when no folder {@link Folder.read_dir} pass is active.
		 */
		public signal void scan_idle ();

		/**
		 * Yield until no folder {@link Folder.read_dir} pass is active.
		 */
		public async void wait_scan_idle()
		{
			if (this.scanning.size == 0) {
				return;
			}
			SourceFunc resume = wait_scan_idle.callback;
			var hid = 0UL;
			hid = this.scan_idle.connect(() => {
				this.disconnect(hid);
				resume();
			});
			yield;
		}
		
		/**
		 * Currently active project (folder with is_project = true).
		 */
		public Folder? active_project { get; private set; default = null; }
		
		/**
		 * Currently active file.
		 */
		public File? active_file { get; private set; default = null; }
		
		/**
		 * Emitted when active file changes.
		 */
		public signal void active_file_changed(File? file);
		
		/**
		 * Emitted when active project changes.
		 * Note: Projects are Folders with is_project = true.
		 */
		public signal void active_project_changed(Folder? project);
		
		/**
		 * Emitted when file metadata changes (last_viewed, etc.).
		 * This signal is emitted for metadata-only updates that don't require background scanning.
		 */
		public signal void file_metadata_changed(File file);
		
		/**
		 * Emitted when file content changes (saved, edited, etc.).
		 * This signal is emitted when file content is written to disk and triggers background scanning.
		 */
		public signal void file_contents_changed(File file);

		/**
		 * Out-of-band RPC notification (filesystem scan, etc.).
		 * {@link OllmfilesdApplication} connects this to {@link OllmfilesdApplication.broadcast}.
		 */
		public signal void notification(OLLMrpc.Notification notif);
		
		/**
		 * DeleteManager instance for handling file deletions.
		 */
		public DeleteManager delete_manager { get; private set; }

		/**
		 * Path to codedb.faiss.vectors under the daemon data directory.
		 */
		public string vector_db_path { get; set; default = ""; }

		/**
		 * FAISS vector store for semantic indexing.
		 */
		public OLLMvector2.Database vector_db { get; set; }

		/**
		 * Semantic (FAISS) index queue — not filesystem {@link Folder.read_dir}.
		 */
		public OLLMfilesd.Vector.BackgroundScan vector_scan { get; set; }
		
		/**
		 * Constructor.
		 * 
		 * @param db Optional database instance for persistence
		 */
		public ProjectManager(SQ.Database? db = null)
		{
			this.db = db;
			if (this.db != null) {
				// Initialize database tables
				FileBase.init_db(this.db);
				FileHistory.init_db(this.db);
				FileDiffPart.init_db(this.db);
				ClientCert.init_db(this.db);
				OLLMvector2.SQT.VectorMetadata.initDB(this.db);
			}
			// Initialize git provider if set
			this.git_provider.initialize();
			
			// Create DeleteManager instance
			this.delete_manager = new DeleteManager(this);
		}

		construct
		{
			this.file_contents_changed.connect((file) => {
				if (this.vector_scan != null) {
					this.vector_scan.queue_file(
						file, this.active_project);
				}
			});
		}

		/**
		 * ''ProjectManager.db_projects'' — load project
		 * rows from SQLite, then reply with the list.
		 *
		 * @param request inbound RPC; no extra args
		 */
		public void db_projects(OLLMrpc.Request request)
		{
			this.load_projects_from_db.begin((obj, res) => {
				this.load_projects_from_db.end(res);
				var list = new Gee.ArrayList<GLib.Object>();
				for (uint i = 0; i < this.projects.get_n_items(); i++) {
					list.add(this.projects.get_item(i));
				}
				request.reply(new OLLMrpc.Response() {
					retval = OLLMrpc.val("o", list)
				});
			});
		}

		/**
		 * ''ProjectManager.rpc_create_project'' — ensure a project at
		 * ''path'' and reply with the folder row.
		 *
		 * @param request inbound RPC
		 * @param path project path
		 */
		public void rpc_create_project(OLLMrpc.Request request, string path)
		{
			var project = this.create_project(path);
			request.reply(new OLLMrpc.Response() {
				retval = OLLMrpc.val("o", project)
			});
		}

		/**
		 * ''ProjectManager.rpc_activate_project'' — open ''path'' on the
		 * daemon (scan / index). Empty path clears the active project.
		 *
		 * @param request inbound RPC
		 * @param path project path, or empty to clear
		 * @param skip_scan when true, skip {@link Folder.read_dir}
		 */
		public void rpc_activate_project(
			OLLMrpc.Request request,
			string path,
			bool skip_scan
		) {
			this.activate_project.begin(
				request,
				path.length > 0 ? this.projects.path_map.get(path) : null,
				skip_scan
			);
		}

		/**
		 * Open a project path on the daemon: load tree, optional
		 * ''read_dir'', queue vector scan.
		 *
		 * Does not persist UI ''is_active''. Client Config2 owns
		 * which project a window shows. Sets {@link active_project}
		 * for scan / index coordination only.
		 *
		 * A project that is already {@link active_project} still runs
		 * ''read_dir'' and the vector queue. ''skip_fs_scan'' is the
		 * only way that second open skips the filesystem walk.
		 *
		 * @param request RPC request to reply
		 * @param project Project folder, or null to clear
		 * @param skip_fs_scan When true, skip {@link Folder.read_dir}
		 */
		public async void activate_project(
			OLLMrpc.Request request,
			Folder? project,
			bool skip_fs_scan = false
		)
		{
			if (this.active_project == project && project != null && skip_fs_scan) {
				GLib.debug ("opening project skipped already active path=%s", project.path);
				request.reply(new OLLMrpc.Response() {
					msg = "ok"
				});
				return;
			}

			if (this.active_project == project && project != null) {
				GLib.debug ("opening project rescan already active path=%s", project.path);
			}
			if (this.active_project != project || project == null) {
				this.active_project = project;
				if (project != null && project.is_project) {
					GLib.debug ("opening project path=%s", project.path);
					if (this.db != null && project.children.items.size == 0) {
						yield project.load_files_from_db();
						project.project_files.update_from(project);
					}
				}
				this.active_project_changed(project);
			}

			request.reply(new OLLMrpc.Response() {
				msg = "ok"
			});

			if (project == null || !project.is_project) {
				return;
			}

			// --- Filesystem scan (read_dir): walk disk, refresh project_files ---
			if (!skip_fs_scan) {
				var filesystem_scanned = false;
				if (this.scanning.has_key (project.path)) {
					GLib.debug ("filesystem scan already active path=%s", project.path);
				} else {
					GLib.debug ("filesystem scan queued path=%s", project.path);
					this.notification(new OLLMrpc.Notification() {
						method = "event.filesystem.scan_start",
						object_type = "Project",
						args = OLLMrpc.args("s", project.path),
					});
					yield project.read_dir(new DateTime.now_local().to_unix(), true);
					GLib.debug (
						"filesystem scan yield returned path=%s scanning_active=%u",
						project.path,
						this.scanning.size);
					filesystem_scanned = true;
				}
				project.project_files.update_from(project);
				if (filesystem_scanned) {
					this.notification(new OLLMrpc.Notification() {
						method = "event.filesystem.scan_end",
						object_type = "Project",
						args = OLLMrpc.args("su",
							project.path, project.project_files.get_n_items()),
					});
				}
			}

			// --- Vector scan (FAISS): semantic index queue; waits if read_dir still active ---
			if (this.vector_scan == null) {
				return;
			}
			if (this.vector_db == null || this.vector_db.dimension == 0) {
				yield this.vector_scan.open_vector_db ();
			}
			if (this.vector_db == null || this.vector_db.dimension == 0) {
				if (this.vector_scan.tool_fault != OLLMchat.Settings.SearchFault.NONE) {
					this.notification(new OLLMrpc.Notification() {
						method = "Banner.show",
						object_type = "SearchFault",
						args = OLLMrpc.args("iis",
							(int) this.vector_scan.tool_fault,
							(int) OLLMchat.Settings.SearchSlot.NONE,
							"")
					});
				}
				if (this.vector_scan.embed_fault != OLLMchat.Settings.SearchFault.NONE) {
					this.notification(new OLLMrpc.Notification() {
						method = "Banner.show",
						object_type = "SearchFault",
						args = OLLMrpc.args("iis",
							(int) this.vector_scan.embed_fault,
							(int) OLLMchat.Settings.SearchSlot.EMBED,
							this.vector_scan.embed_detail)
					});
				}
				if (this.vector_scan.analysis_fault != OLLMchat.Settings.SearchFault.NONE) {
					this.notification(new OLLMrpc.Notification() {
						method = "Banner.show",
						object_type = "SearchFault",
						args = OLLMrpc.args("iis",
							(int) this.vector_scan.analysis_fault,
							(int) OLLMchat.Settings.SearchSlot.ANALYSIS,
							this.vector_scan.analysis_detail)
					});
				}
			}
			this.vector_scan.queue_project (project);

		}
		
		
		/**
		 * Notify that a file's metadata has changed (save to database and emit signal).
		 * 
		 * This method is used for metadata-only updates such as
		 * or last_viewed timestamp. It does NOT trigger background scanning.
		 * 
		 * @param file The file whose metadata changed
		 */
		public void on_file_metadata_change(File file)
		{
			if (this.db != null) {
				file.saveToDB(this.db, null, false);
				this.db.is_dirty = true;
			}
			this.file_metadata_changed(file);
		}
		
		/**
		 * Notify that a file's content has changed (save to database and emit signal).
		 * 
		 * This method is used when file content is written to disk (saved, edited, etc.).
		 * It triggers background scanning via the file_contents_changed signal.
		 * 
		 * @param file The file whose content changed
		 */
		public void on_file_contents_change(File file)
		{
			if (this.db != null) {
				file.saveToDB(this.db, null, false);
				this.db.is_dirty = true;
			}
			this.file_contents_changed(file);
		}
		
		/**
		 * Notify that a project's state has changed (save to database).
		 * Note: Projects are Folders with is_project = true.
		 * 
		 * @param project The project folder that changed (must have is_project = true)
		 */
		public void notify_project_changed(Folder project)
		{
			if (this.db != null) {
				project.saveToDB(this.db,null, false);
				this.db.is_dirty = true;
			}
		}
		
		/**
		 * Load projects from database.
		 *
		 * Queries folders where is_project = 1. Project rows do not store
		 * last_viewed. Each loaded folder gets the newest last_viewed of a
		 * file under that path, so Recent can list projects that were opened.
		 * That value stays in memory. The project row in filebase is not updated.
		 */
		public async void load_projects_from_db()
		{
			if (this.db == null) {
				return;
			}
			var query = FileBase.query(this.db, this);
			var projects_list = new Gee.ArrayList<Folder>();
			yield query.select_async("WHERE is_project = 1 AND delete_id = 0", projects_list);
			var stmt = query.selectPrepare("SELECT MAX(last_viewed) FROM filebase"
				+ " WHERE delete_id = 0 AND is_project = 0 AND path LIKE ?");
			foreach (var project in projects_list) {
				stmt.reset();
				stmt.bind_text(1, project.path + "/%");
				var viewed = query.fetchAllInt64(stmt);
				if (viewed.size > 0 && viewed.get(0) > 0) {
					project.last_viewed = viewed.get(0);
				}
				this.projects.append(project);
			}
		}
		
		/**
		 * Loaded project root row by absolute path.
		 *
		 * Checks {@link active_project} before {@link ProjectList.project_map}.
		 * Does not query the database — use {@link get_folder_at_path} for any
		 * folder path including subfolders and DB-only rows.
		 *
		 * @param project_path Project root absolute path
		 * @return The project folder, or null if not loaded in memory
		 */
		public Folder? project_root(string project_path)
		{
			if (project_path == "") {
				return null;
			}
			if (this.active_project != null
				&& this.active_project.path == project_path) {
				return this.active_project;
			}
			foreach (var entry in this.projects.project_map.entries) {
				if (entry.value.path == project_path && entry.value.is_project) {
					return entry.value;
				}
			}
			return null;
		}

		/**
		 * Find a Folder at the given path (e.g. subfolder of a project, or in DB).
		 * Caller must have already verified the path is not already a project (path_map).
		 * Checks each project's folder_map, then the database. Does not check path_map or file_cache.
		 *
		 * @param path Normalized absolute path
		 * @return The Folder if found, null otherwise
		 */
		public Folder? get_folder_at_path(string path)
		{
			var folder = this.projects.get_folder_in_any_project(path);
			if (folder != null) {
				return folder;
			}
			if (this.db == null) {
				return null;
			}
			var query = FileBase.query(this.db, this);
			var list = new Gee.ArrayList<FileBase>();
			query.select(
				"WHERE path = '%s' AND base_type = 'd' AND delete_id = 0 LIMIT 1".printf(
					path.replace("'", "''")), list);
			return list.size == 0 ? null : list.get(0) as Folder;
		}

		/**
		 * Ensure a project exists at the given path.
		 * Caller must have verified the path is not already a project (path_map).
		 * If we have a Folder at this path (folder_map or DB), promote it; otherwise create new.
		 *
		 * @param path Normalized absolute path to the folder
		 * @return The Folder that is the project at that path (existing or new)
		 */
		public Folder create_project(string path)
		{
			var existing = this.get_folder_at_path(path);
			var project = existing != null
				? existing
				: new Folder(this) {
					is_project = true,
					path = path
				};
			project.is_project = true;
			this.file_cache.set(project.path, project);
			this.projects.append(project);
			project.saveToDB(this.db, null, false);
			this.db.is_dirty = true;
			this.notification(new OLLMrpc.Notification() {
				method = "event.project.list_dirty"
			});
		
			return project;
		}

		/**
		 * Remove a project from the projects list by clearing the
		 * is_project flag. Does not delete any filebase or
		 * file_history data.
		 *
		 * @param request inbound RPC
		 * @param path project path
		 */
		public void remove_project(OLLMrpc.Request request, string path)
		{
			var project = this.projects.path_map.get(path);
			if (this.active_project == project) {
				this.active_project = null;
				this.active_project_changed(null);
			}
			this.projects.remove(project);
			project.saveToDB(this.db, null, false);
			this.db.is_dirty = true;
			request.reply(new OLLMrpc.Response() {
				msg = "ok"
			});
		}
		
		/**
		 * Check if a file path is in the active project.
		 * 
		 * @param file_path The normalized file path to check
		 * @return The File object if found in active project, null otherwise
		 */
		public File? get_file_from_active_project(string file_path)
		{
			if (this.active_project == null) {
				return null;
			}
			
			var project_file = this.active_project.project_files.child_map.get(file_path);
			return (project_file == null) ? null : project_file.file;
			
		}
		
		/**
		 * Get or create a Tree instance for the given file.
		 * 
		 * Returns cached Tree instance if available, otherwise creates a new one
		 * and adds it to the cache.
		 * 
		 * @param file The file to get/create Tree for
		 * @return Tree instance for the file
		 */
		public Tree tree_factory(File file)
		{
			// Check cache first
			if (this.tree_cache.has_key(file.path)) {
				return this.tree_cache.get(file.path);
			}
			
			// Create new Tree instance and cache it
			var tree = new Tree(file);
			this.tree_cache.set(file.path, tree);
			return tree;
		}
		
	}
}
