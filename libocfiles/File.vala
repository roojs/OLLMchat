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

namespace OLLMfiles
{
	/**
	 * Result of checking if a file has been updated on disk.
	 */
	public enum FileUpdateStatus {
		NO_CHANGE, // File hasn't changed on disk
		CHANGED    // File changed on disk; client decides banner vs reload via is_modified
	}

	/**
	 * Represents a file in the project.
	 * 
	 * Files can be in multiple projects (due to softlinks/symlinks).
	 * All alias references are tracked in ProjectManager's alias_map.
	 * 
	 * Constructors: {@link File}(manager) for RPC-hydrated rows; {@link File.new_fake}
	 * for paths not yet in the DB (''id == -1'') until {@link to_real}.
	 *
	 * Client {@link File} — buffers and Gtk helpers stay local; disk/DB via RPC.
	 *
	 * == Content Access ==
	 * 
	 * All content access methods delegate to file.buffer. Ensure buffer is created before use:
	 * {{{
	 * if (file.buffer == null) {
	 *     file.manager.buffer_provider.create_buffer(file);
	 * }
	 * if (!(yield file.read())) {
	 *     // not found on daemon
	 * }
	 * var contents = file.buffer.get_text();
	 * }}}
	 */
	public class File : FileBase
	{
		/**
		 * This response has staged the open file, and the end
		 * save has not finished.
		 */
		public bool pending_update = false;

		/**
		 * Always-on ''<<write>>'' is streaming a new file into
		 * this path. Local only. While true, the editor must not
		 * ''read()'' over the live buffer on invalidate.
		 */
		public bool writing_live = false;

		/**
		 * Hunks staged onto this file during the current response.
		 * Cleared when the model reply is sent.
		 */
		public Gee.ArrayList<FileChange> staged_edits {
			get; set; default = new Gee.ArrayList<FileChange>();
		}

		/**
		 * Local diff parts for the staged open file.
		 * Accept and Reject set {@link OLLMfiles.FileDiffPart.accepted}
		 * here until {@link OLLMtools.EditMode.Stream.flush} sends them.
		 */
		public Gee.ArrayList<FileDiffPart> staged_parts {
			get; set; default = new Gee.ArrayList<FileDiffPart>();
		}

		/**
		 * Source text from before the first staged block of this response.
		 *
		 * Empty when this file is not pending an update.
		 */
		public string staged_before = "";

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

		public static void rpc_register()
		{
			OLLMrpc.Bin.register("File", typeof(File));
		}

		/**
		 * Constructor.
		 * 
		 * @param manager The ProjectManager instance (required)
		 */
		public File(ProjectManager manager)
		{
			base(manager);
			this.base_type = "f";
		}

		/**
		 * Byte count shown in the file grid.
		 *
		 * Under 1000 the digits stand alone. K, M, G, T, and
		 * P follow the number with no space. Under ten of a
		 * unit keeps one decimal. Zero is an empty file.
		 */
		public string display_size {
			owned get {
				if (this.size < 1000) {
					return this.size.to_string();
				}
				string[] marks = { "K", "M", "G", "T", "P" };
				var scaled = (double) this.size / 1000.0;
				var step = 0;
				while (scaled >= 1000.0 && step < marks.length - 1) {
					scaled = scaled / 1000.0;
					step++;
				}
				if (scaled >= 999.5 && step < marks.length - 1) {
					scaled = scaled / 1000.0;
					step++;
				}
				if (scaled < 9.95) {
					return "%.1f".printf(scaled) + marks[step];
				}
				return "%.0f".printf(scaled) + marks[step];
			}
		}

		/**
		 * Modified time shown in the file grid.
		 *
		 * Today is the clock time. The past week is the weekday and the time.
		 * The same year is the day and month. A previous year adds the year.
		 * Empty when {@link last_modified} is unset.
		 */
		public string display_modified {
			owned get {
				if (this.last_modified < 1) {
					return "";
				}
				var when = new GLib.DateTime.from_unix_local(this.last_modified);
				var now = new GLib.DateTime.now_local();
				if (when.get_year() == now.get_year()
					&& when.get_day_of_year() == now.get_day_of_year()) {
					var clock = when.format("%H:%M");
					return clock != null ? clock : "";
				}
				if (now.difference(when) <= 7 * GLib.TimeSpan.DAY) {
					var recent = when.format("%a %H:%M");
					return recent != null ? recent : "";
				}
				if (when.get_year() == now.get_year()) {
					var same_year = when.format("%e %b");
					if (same_year != null) {
						return same_year.strip();
					}
					return "";
				}
				var older = when.format("%e %b %Y");
				if (older != null) {
					return older.strip();
				}
				return "";
			}
		}

		/**
		 * Named constructor: create a {@link File} from {@link GLib.FileInfo} during scan.
		 *
		 * Removed — use {@link read} or {@link register}.
		 */
		
		/**
		 * Named constructor: Create a fake File object for files not in database.
		 * 
		 * Fake files are used for accessing files outside the project scope.
		 * They have id = -1 and skip database operations.
		 * 
		 * @param manager The ProjectManager instance (required)
		 * @param path The full path to the file
		 */
		public File.new_fake(ProjectManager manager, string path)
		{
			base(manager);
			this.base_type = "f";
			this.path = path;
			this.id = -1; // Indicates not in database (fake file)
			
			// Detect language from filename
			this.detect_language();
			this.is_text = this.language != "";
		}
		
		/**
		 * Detect programming language from file extension using buffer provider.
		 * Sets the language property if a match is found.
		 */
		private void detect_language()
		{
			if (this.path == null || this.path == "") {
				return;
			}
			
			var detected = this.manager.buffer_provider.detect_language(this);
			if (detected != "") {
				this.language = detected;
				//GLib.debug("File.detect_language: Detected language '%s' for file '%s'", 
				//	this.language, this.path);
			}
		}
		
		/**
		 * Last cursor line number (per-window; agent config — not on daemon).
		 */
		public int cursor_line { get; set; default = 0; }
		
		/**
		 * Last cursor character offset (per-window; agent config).
		 */
		public int cursor_offset { get; set; default = 0; }
		
		/**
		 * Last scroll position (per-window; agent config).
		 */
		public int scroll_position { get; set; default = 0; }
		
		/**
		 * Whether file is currently open in editor.
		 * Computed property: Returns true if file was viewed within last week.
		 */
		public bool is_open {
			get {
				if (this.last_viewed == 0) {
					return false;
				}
				var now = new DateTime.now_local();
				var one_week_ago = now.add_days(-7);
				var viewed_time = new DateTime.from_unix_local(this.last_viewed);
				return viewed_time.compare(one_week_ago) > 0;
			}
		}
		
		
		/**
		 * Whether the file needs approval.
		 * true = needs approval, false = approved.
		 */
		public bool is_need_approval { get; set; default = false; }
		
		/**
		 * Whether the file has unsaved changes.
		 */
		public bool is_unsaved { get; set; default = false; }
		
		private string _icon_name = "";
		public override string to_summary(Gee.HashMap<int, OLLMfiles.SQT.VectorMetadata> keymap, string indent)
		{
			var type = "file";
			var description = "";
			if (keymap.has_key((int)this.id)) {
				var vm = keymap.get((int)this.id);
				if (vm.category != "" && vm.category != "other") {
					type = vm.category;
				}
				description = vm.description != "" ? ": " + vm.description : "";
			}
			if (type == "file" && this.language != "") {
				type = this.language;
			}
			return indent + "- (" + type + ") " + GLib.Path.get_basename(this.path) + description;
		}
		
		/**
		 * Icon name for binding in lists.
		 *
		 * Uses {@link mime_type} from the daemon.
		 * ''text/x-vala'' becomes ''text-x-vala''. A row
		 * with no type uses ''text-x-generic''.
		 */
		public override string icon_name {
			get {
				if (this._icon_name != "") {
					return this._icon_name;
				}
				if (this.mime_type != "") {
					this._icon_name = this.mime_type.replace("/", "-");
					return this._icon_name;
				}
				return "text-x-generic";
			}
			set {
				this._icon_name = value;
			}
		}
		
		/**
		 * Display name with path: basename on first line, dirname on second line in grey.
		 * Format: {basename}\n<span grey small dirname>
		 */
		public string display_with_path {
			owned get {
				return GLib.Path.get_basename(this.path) +
					 "\n<span foreground=\"grey\" size=\"small\">" + 
					GLib.Markup.escape_text(GLib.Path.get_dirname(this.path)) + 
					"</span>";
			}
		}
		
		/**
		 * Display name with basename only: basename on first line.
		 * Format: {basename}\n
		 */
		public string display_basename {
			owned get {
				return GLib.Path.get_basename(this.path) + "\n";
			}
		}
		// we need the private to get around woned issues...
		private string _display_with_indicators = "";
		/**
		 * Display text with status indicators (approved, unsaved).
		 */
		public override string display_with_indicators {
			get {
				this._display_with_indicators = 
					this.display_basename + (this.is_need_approval ? " ✗" : "") 
					+ (this.is_unsaved ? " ●" : "");
				return this._display_with_indicators; // X mark (✗) when needs approval (is_need_approval)
			}
		}
		
		/**
		 * File buffer instance (nullable).
		 * 
		 * Created by buffer provider when needed. Each File object has at most one
		 * buffer instance. Buffer is created lazily when first accessed. Buffer can
		 * be null if not yet created or after cleanup. Buffer type depends on
		 * BufferProvider implementation (GTK vs non-GTK).
		 * 
		 * == Key Points ==
		 * 
		 *  * Each File object has at most one buffer instance
		 *  * Buffer is created lazily when needed
		 *  * Buffer can be null if not yet created or after cleanup
		 *  * Buffer type depends on BufferProvider implementation (GTK vs non-GTK)
		 * 
		 * == Usage ==
		 * 
		 * Always check for null before using buffer methods:
		 * {{{
		 * if (file.buffer == null) {
		 *     file.manager.buffer_provider.create_buffer(file);
		 * }
		 * if (!(yield file.read())) {
		 *     // not found on daemon
		 * }
		 * var contents = file.buffer.get_text();
		 * }}}
		 */
		public FileBuffer? buffer { get; set; default = null; }
		
		/**
		 * Emitted when file content changes.
		 */
		public signal void changed();

		// --- Daemon RPC ---

		/**
		 * Daemon disk probe (''File.exists'').
		 *
		 * Distinct from index membership ({@link Folder.fetch_file}) and content
		 * load ({@link read}). Callers use this for create-vs-modify and validate;
		 * **🚫** do not probe existence via {@link read}.
		 *
		 * Wire: ''response.msg'' is ''((int) GLib.FileType)'' as decimal
		 * ({@link GLib.FileType.UNKNOWN} = path absent).
		 *
		 * @return File type on daemon disk; {@link GLib.FileType.UNKNOWN} when absent
		 * @throws GLib.Error if the RPC fails
		 */
		public async GLib.FileType exists() throws GLib.Error
		{
			if (this.path.length == 0) {
				return GLib.FileType.UNKNOWN;
			}

			var response = yield this.manager.rpc.call(new OLLMrpc.Request() {
				method = "File.exists",
				args = OLLMrpc.args("s", this.path)
			});
			if (response.msg == "") {
				return GLib.FileType.UNKNOWN;
			}
			int type_code;
			if (!int.try_parse(response.msg, out type_code)) {
				return GLib.FileType.UNKNOWN;
			}
			return (GLib.FileType) type_code;
		}

		/**
		 * Load filebase + content from daemon (''File.read'').
		 *
		 * Wire: ''result'' is the {@link File} row (indexed id when in project,
		 * else ''id == -1''); ''response.msg'' is file content;
		 * ''response.msg_encode'': ''0'' when ''result.is_text'',
		 * ''1'' = base64 otherwise. Populates {@link buffer} from decoded
		 * ''msg'' — **🚫** no local disk read on thin client.
		 *
		 * Whether the path may be read (project vs permission-granted) is a
		 * tool/client decision; the daemon reads ''params.path'' on disk.
		 *
		 * @throws GLib.Error if the RPC fails
		 */
		public async bool read() throws GLib.Error
		{
			if (this.path.length == 0) {
				return false;
			}

			var response = yield this.manager.rpc.call(new OLLMrpc.Request() {
				method = "File.read",
				args = OLLMrpc.args("s", this.path)
			});

			if (response.retval.type() != GLib.Type.INVALID) {
				this.copy_from((File) response.retval.get_object(), {
					"manager",
					"buffer",
					"parent",
					"cursor-line",
					"cursor-offset",
					"scroll-position",
					"is-unsaved",
				});
			}

			if (this.buffer == null) {
				this.manager.buffer_provider.create_buffer(this);
			}
			var contents = response.msg;
			if (response.msg_encode == 1) {
				contents = (string) GLib.Base64.decode(response.msg);
			}
			this.buffer.replace_text(contents);
			this.buffer.is_modified = false;
			this.buffer.last_read_timestamp = GLib.get_monotonic_time();
			return true;
		}

		/**
		 * Line range for an AST path (''File.ast_lookup'').
		 *
		 * ''response.msg'' is ''start end comment_start'' (1-based lines).
		 * Empty msg means the path was not found.
		 *
		 * @param ast_path tree-sitter path
		 * @param start_line element start line
		 * @param end_line element end line
		 * @param comment_start preceding comment start, or start_line
		 * @return false when path/ast_path is empty or the AST path is missing
		 * @throws GLib.Error if the RPC fails
		 */
		public async bool ast_lookup(
			string ast_path,
			out int start_line,
			out int end_line,
			out int comment_start
		) throws GLib.Error
		{
			start_line = 0;
			end_line = 0;
			comment_start = 0;
			if (this.path.length == 0 || ast_path == "") {
				return false;
			}
			var response = yield this.manager.rpc.call(new OLLMrpc.Request() {
				method = "File.ast_lookup",
				args = OLLMrpc.args("ss", this.path, ast_path)
			});
			var parts = response.msg.split(" ");
			if (parts.length != 3) {
				return false;
			}
			int.try_parse(parts[0], out start_line);
			int.try_parse(parts[1], out end_line);
			int.try_parse(parts[2], out comment_start);
			return true;
		}

		/**
		 * Write on daemon (''File.rpc_write'').
		 *
		 * ''base_type'': ''f'' file (default), ''d'' directory,
		 * ''fa'' symlink. Directories and symlinks use empty ''content'';
		 * symlinks set ''target''. Optional ''unix_mode'' applies rwx after
		 * the op. ''fill_empty'' true copies the buffer when ''content''
		 * is empty. Pass false to write an empty file.
		 *
		 * @param fill_empty use the buffer when content is empty
		 * @return false when path is empty
		 * @throws GLib.Error if the RPC fails
		 */
		public async bool rpc_write(
			string content = "",
			string base_type = "f",
			string target = "",
			uint unix_mode = 0,
			bool fill_empty = true
		) throws GLib.Error
		{
			if (this.path.length == 0) {
				return false;
			}
			var write_content = content;
			if (fill_empty && write_content == "" && this.buffer != null && base_type == "f") {
				write_content = this.buffer.get_text();
			}

			yield this.manager.rpc.call(new OLLMrpc.Request() {
				method = "File.rpc_write",
				args = OLLMrpc.args(
					"ssssu",
					this.path,
					write_content,
					base_type,
					target,
					unix_mode
				)
			});
			if (this.buffer != null) {
				this.buffer.is_modified = false;
			}
			return true;
		}

		/**
		 * Check disk change vs buffer (''File.changed.check'').
		 *
		 * @throws GLib.Error if the RPC fails
		 */
		public async FileUpdateStatus check_changed() throws GLib.Error
		{
			if (this.path.length == 0) {
				return FileUpdateStatus.NO_CHANGE;
			}

			var response = yield this.manager.rpc.call(new OLLMrpc.Request() {
				method = "File.changed.check",
				args = OLLMrpc.args("sx", this.path, this.last_modified)
			});
			int status_code;
			if (int.try_parse(response.msg, out status_code)) {
				return (FileUpdateStatus) status_code;
			}
			return FileUpdateStatus.NO_CHANGE;
		}

		/**
		 * Register fake file (''id == -1'') on daemon (''File.register'').
		 *
		 * On success, {@link Copyable.copy_from} merges ''response.retval'' onto
		 * this instance (same object for buffer/UI).
		 *
		 * @throws GLib.Error if the RPC fails
		 */
		public async bool register() throws GLib.Error
		{
			if (this.path.length == 0) {
				return false;
			}
			if (this.id != -1) {
				return true;
			}

			var response = yield this.manager.rpc.call(new OLLMrpc.Request() {
				method = "File.register",
				args = OLLMrpc.args("s", this.path)
			});

			if (response.retval.type() != GLib.Type.INVALID) {
				this.copy_from((File) response.retval.get_object(), {
					"manager",
					"buffer",
					"parent",
					"cursor-line",
					"cursor-offset",
					"scroll-position",
					"is-unsaved",
				});
				this.manager.file_cache.set(this.path, this);
			}
			return true;
		}

		/**
		 * Promote fake file (''id == -1'') to indexed row on daemon.
		 * Does not write disk bytes — call {@link write} first when needed.
		 *
		 * @throws GLib.Error if the RPC fails
		 */
		public async void to_real() throws GLib.Error
		{
			if (this.id != -1) {
				return;
			}
			yield this.register();
		}

		/**
		 * Delete file on daemon (''File.rpc_delete'').
		 *
		 * @return false when path is empty
		 * @throws GLib.Error if the RPC fails
		 */
		public async bool rpc_delete() throws GLib.Error
		{
			if (this.path.length == 0) {
				return false;
			}

			yield this.manager.rpc.call(new OLLMrpc.Request() {
				method = "File.rpc_delete",
				args = OLLMrpc.args("s", this.path)
			});
			return true;
		}

		/**
		 * Apply unix rwx permissions on daemon (''File.apply_permissions'').
		 *
		 * @param unix_mode Rwx bits (''0777'') from bubble overlay
		 * @return false when path is empty
		 * @throws GLib.Error if the RPC fails
		 */
		public async bool apply_permissions(uint unix_mode) throws GLib.Error
		{
			if (this.path.length == 0) {
				return false;
			}

			yield this.manager.rpc.call(new OLLMrpc.Request() {
				method = "File.apply_permissions",
				args = OLLMrpc.args("su", this.path, unix_mode)
			});
			return true;
		}
		
		/**
		 * Gets file contents: either a head slice (first ''N'' lines) or a 1-based line range.
		 * 
		 * Convenience method that delegates to ''file.buffer.get_text()''. Requires
		 * ''file.buffer'' to be non-null. Ensure buffer is created before use.
		 * 
		 * == Important ==
		 * 
		 * This method requires ''file.buffer'' to be non-null. Ensure buffer is created
		 * before use:
		 * {{{
		 *         if (file.buffer == null) {
		 *                 file.manager.buffer_provider.create_buffer(file);
		 *         }
		 *         var all = file.contents();
		 * }}}
		 * Buffer must be loaded first (via {@link read} or after edits).
		 * 
		 * == Two modes (second parameter) ==
		 * 
		 *  * ''end_line == -1'' (default) — ''start_or_count'' is how many lines to take
		 *    from the **start** of the file:
		 *    ''-1'' or ''0'' (or any value less than or equal to zero) means the **whole** file;
		 *    ''N > 0'' means the first ''N'' lines (e.g. ''contents(2)'' is the first two lines).
		 *  * ''end_line != -1'' — ''start_or_count'' and ''end_line'' are
		 *    **1-based inclusive** line numbers (e.g. ''contents(2, 5)'' is lines 2 through 5).
		 *    The lower and upper lines are ''int.min'' / ''int.max'' so the pair may be passed
		 *    in either order. Further bounds and clamping are handled by ''buffer.get_text()''.
		 * 
		 * @param start_or_count Head mode: line count from the top; ''-1'' or ''0'' =
		 *   entire file. Range mode: first line number, **1-based inclusive** (unchanged).
		 * @param end_line ''-1'' = head mode; else end line (1-based inclusive)
		 * @return File contents, or empty string if not available
		 */
		public string contents(int start_or_count = -1, int end_line = -1)
		{
			if (this.buffer == null) {
				return "";
			}
			if (end_line == -1) {
				return this.buffer.get_text(0, start_or_count > 0 ? start_or_count - 1 : -1);
			}
			// Range: start ''0'' or ''-1'' → first line (0-based start ''0'').
			return this.buffer.get_text(int.max(1, start_or_count) - 1, end_line - 1);
		}
		
		/**
		 * Gets the total number of lines in the file.
		 * 
		 * Convenience method that delegates to file.buffer.get_line_count().
		 * Requires file.buffer to be non-null. Ensure buffer is created before use.
		 * 
		 * @return Line count, or 0 if not available
		 */
		public int line_count()
		{
			if (this.buffer == null) {
				return 0;
			}
			return this.buffer.get_line_count();
		}
		
		/**
		 * Gets the currently selected text (only valid for active file).
		 *
		 * Delegates to {@link buffer}. Updates {@link cursor_line} / {@link cursor_offset}
		 * in memory only.
		 */
		public string get_selected_code()
		{
			if (this.buffer == null) {
				return "";
			}
			
			int cursor_line, cursor_offset;
			var selected = this.buffer.get_selection(out cursor_line, out cursor_offset);
			
			this.cursor_line = cursor_line;
			this.cursor_offset = cursor_offset;
			
			return selected;
		}
		
		/**
		 * Gets the content of a specific line.
		 * 
		 * Convenience method that delegates to file.buffer.get_line(). Requires
		 * file.buffer to be non-null. Ensure buffer is created before use.
		 * 
		 * == Line Numbering ==
		 * 
		 * Uses 0-based line numbers (internal format). For user-facing APIs,
		 * convert from 1-based to 0-based.
		 * 
		 * @param line Line number (0-based)
		 * @return Line content, or empty string if not available
		 */
		public string get_line_content(int line)
		{
			if (this.buffer == null) {
				return "";
			}
			return this.buffer.get_line(line);
		}
		
		/**
		 * Gets the current cursor position (line number).
		 *
		 * Delegates to {@link buffer}. Updates {@link cursor_line} / {@link cursor_offset}
		 * in memory only.
		 *
		 * @return Line number (0-based), or -1 if not available
		 */
		public int get_cursor_position()
		{
			if (this.buffer == null) {
				return -1;
			}
			
			int line, offset;
			this.buffer.get_cursor(out line, out offset);
			
			this.cursor_line = line;
			this.cursor_offset = offset;
			
			return this.cursor_line;
		}

		public override void bin_write_prop(
			OLLMrpc.Bin.Stream ctx,
			GLib.ParamSpec prop
		) throws GLib.Error
		{
			switch (prop.name) {
				case "buffer":
				case "is-open":
				case "display-with-path":
				case "display-basename":
				case "display-size":
				case "display-modified":
				case "review-open":
				case "review-agent":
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
				case "buffer":
				case "is-open":
				case "display-with-path":
				case "display-basename":
				case "display-size":
				case "display-modified":
				case "review-open":
				case "review-agent":
					OLLMrpc.Bin.StreamValue.read(ctx, type_byte);
					return;
				default:
					base.bin_read_prop(ctx, prop, type_byte);
					return;
			}
		}

	}
}
