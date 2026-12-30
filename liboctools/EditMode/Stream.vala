/*
 * Streaming content processor for EditMode.
 *
 * Phase 1: Introduce Stream class and FileChange extensions.
 * Request integration and migration of streaming logic will be done in later phases.
 */

namespace OLLMtools.EditMode
{
	/**
	 * Handles streaming content parsing for EditMode.
	 * 
	 * Request will construct this class and delegate streaming-related
	 * responsibilities in a later phase. For Phase 1, this class
	 * provides the full interface and internal state, ready to be wired.
	 */
	public class Stream : Markdown.RenderBase
	{
		// Parent Request reference (for UI messages)
		internal OLLMtools.EditMode.Request request { get; private set; }
		private bool watch_actions = false;

		private enum Phase {
			OFF,
			CHECK,
			HOLD,
			LIVE,
			EDIT
		}

		private enum State {
			OPEN,
			BUSY,
			CLOSED
		}

		private Phase phase = Phase.OFF;
		private State state = State.OPEN;
		private string held = "";
		private OLLMfiles.File? new_file = null;
		private Markdown.ActionBlock live_block;
		public bool streamed = false;
		private bool in_replace = false;
		private bool opened_live = false;
		private string search_text = "";
		private string block_before = "";
		private string hunk_before = "";
		private bool matched = false;
		private int insert_at = 0;
		private int search_len = 0;
		private int pushed = 0;

		private Tool apply_tool;
		public int applying { get; set; default = 0; }
		public bool turn_done { get; set; default = false; }

		/**
		 * Clean working text for each existing path in this response.
		 */
		public Gee.HashMap<string, string> staged {
			get; private set; default = new Gee.HashMap<string, string>();
		}

		/**
		 * Clean text from the first time each path was staged.
		 * The start of {@link staged}, kept for the pending review.
		 */
		public Gee.HashMap<string, string> baseline {
			get; private set; default = new Gee.HashMap<string, string>();
		}

		private bool flushing = false;

		/**
		 * Write summary from the flush that just finished.
		 * Empty when nothing was staged.
		 */
		public string saved_summary = "";
		
		// Fence streams set this. Always-on streams never read it.
		private OLLMfiles.File? fence_file = null;
		private OLLMfiles.File file {
			get { return (!) this.fence_file; }
			set { this.fence_file = value; }
		}
		
		
		// Streaming state
		private string current_line = "";
		private OLLMfiles.FileChange? current_change = null;
		
		// Captured changes and non-change errors
		public Gee.ArrayList<OLLMfiles.FileChange> changes { 
			get; private set; default = new Gee.ArrayList<OLLMfiles.FileChange>(); }
		
		// Indicates whether any changes have been captured
		public bool has_changes { get; private set; default = false; }
		
		// Queue state for async change application
		private Gee.Queue<OLLMfiles.FileChange> pending_changes = new Gee.LinkedList<OLLMfiles.FileChange>();
		private bool processing_change = false;
		
		
		public Stream(
			OLLMtools.EditMode.Request request,
			OLLMfiles.File file
		)
		{
			this.request = request;
			this.file = file;
			this.apply_tool = (Tool) request.tool;
		}

		/**
		 * Always-on parser. Fence streams leave ''watch_actions'' false.
		 *
		 * @param tool Edit tool that applies closed blocks
		 * @param request Request used to reply when the turn finishes
		 */
		public Stream.with_tool(Tool tool, Request request)
		{
			this.watch_actions = true;
			this.apply_tool = tool;
			this.request = request;
		}

		/**
		 * Action block from the always-on parser.
		 * The opener arms a new file. The closer applies an
		 * existing file, or finishes the new-file stream.
		 *
		 * @param is_start true on the opener
		 * @param block live block, including ''changes'' on close
		 */
		public override void on_action(bool is_start, Markdown.ActionBlock block)
		{
			if (!this.watch_actions) {
				return;
			}
			if (!this.apply_tool.active) {
				return;
			}
			if (!is_start && this.phase == Phase.OFF) {
				if (block.has_error) {
					this.changes.add(new OLLMfiles.FileChange.with_error(
						null, "<<" + block.tag + ">> ended without <</" + block.tag + ">>."));
					return;
				}
				this.apply_tool.apply_action.begin(block, this);
				return;
			}
			if (!is_start) {
				if (this.state == State.BUSY || this.phase == Phase.CHECK) {
					this.state = State.CLOSED;
					this.live_block = block;
					return;
				}
				this.state = State.CLOSED;
				this.live_block = block;
				if (this.phase == Phase.HOLD && this.held.length > 0) {
					this.push_stream.begin();
					return;
				}
				if (this.phase == Phase.EDIT) {
					this.push_stream.begin();
					return;
				}
				if (this.new_file != null) {
					this.new_file.writing_live = false;
				}
				return;
			}
			this.phase = Phase.OFF;
			this.state = State.OPEN;
			this.held = "";
			this.new_file = null;
			this.streamed = false;
			this.in_replace = false;
			this.opened_live = false;
			this.search_text = "";
			this.block_before = "";
			this.hunk_before = "";
			this.matched = false;
			this.insert_at = 0;
			this.search_len = 0;
			this.pushed = 0;
			this.live_block = block;
			if (block.tag != "write" || !block.attrs.has_key("file")) {
				return;
			}
			if (this.apply_tool.project_manager == null ||
				this.apply_tool.project_manager.active_project == null) {
				return;
			}
			var path = block.attrs.get("file");
			if (!GLib.Path.is_absolute(path)) {
				path = GLib.Path.build_filename(
					this.apply_tool.project_manager.active_project.path, path);
			}
			var dir_path = GLib.Path.get_dirname(path);
			if (dir_path != this.apply_tool.project_manager.active_project.path &&
				!dir_path.has_prefix(
					this.apply_tool.project_manager.active_project.path + "/")) {
				return;
			}
			var file = new OLLMfiles.File.new_fake(this.apply_tool.project_manager, path);
			this.new_file = file;
			this.phase = Phase.CHECK;
			file.exists.begin((obj, res) => {
				if (this.new_file != file) {
					return;
				}
				var missing = false;
				try {
					missing = file.exists.end(res) == GLib.FileType.UNKNOWN;
				} catch (GLib.Error e) {
					GLib.warning("Could not check whether %s exists: %s", file.path, e.message);
				}
				if (!missing) {
					this.phase = Phase.EDIT;
					file.writing_live = true;
					if (this.state == State.CLOSED) {
						this.apply_tool.apply_action.begin(this.live_block, this);
						file.writing_live = false;
						return;
					}
					this.push_stream.begin();
					return;
				}
				this.apply_tool.project_manager.buffer_provider.create_buffer(file);
				file.writing_live = true;
				this.phase = Phase.HOLD;
				if (this.held.length > 0) {
					this.push_stream.begin();
				}
			});
		}

		/**
		 * Body text of the open action block.
		 * A new file appends it and fires ''push_stream''.
		 *
		 * @param text chunk of body text
		 */
		public override void on_action_body(string text)
		{
			if (text.length == 0) {
				return;
			}
			if (this.phase == Phase.OFF || this.state == State.CLOSED) {
				return;
			}
			this.held += text;
			if (this.phase == Phase.CHECK || this.state == State.BUSY) {
				return;
			}
			if (this.phase == Phase.EDIT && !this.in_replace) {
				return;
			}
			this.push_stream.begin();
		}

		/**
		 * Hunk marker on an existing-file write.
		 * SEARCH end starts REPLACE streaming. REPLACE end keeps that hunk.
		 *
		 * @param is_start true at marker start
		 * @param kind SEARCH, divider, or REPLACE
		 */
		public override void on_action_marker(bool is_start, Markdown.ActionKind kind)
		{
			if (!this.watch_actions || !this.apply_tool.active) {
				return;
			}
			if (this.phase != Phase.EDIT && this.phase != Phase.CHECK) {
				return;
			}
			if (kind == Markdown.ActionKind.SEARCH && is_start) {
				this.held = "";
				this.search_text = "";
				this.in_replace = false;
				return;
			}
			if (kind == Markdown.ActionKind.DIVIDER && !is_start) {
				this.search_text = this.held;
				this.held = "";
				this.in_replace = true;
				this.push_stream.begin();
				return;
			}
			if (kind != Markdown.ActionKind.REPLACE || is_start) {
				return;
			}
			this.in_replace = false;
			this.push_stream.begin();
		}

		/**
		 * Write the held text of a new file.
		 * Callers fire ''begin'' and do not wait.
		 * The first write registers the file and emits ''file_writing''.
		 */
		private async void push_stream()
		{
			if (this.phase == Phase.EDIT) {
				yield this.push_edit();
				return;
			}
			if (this.phase != Phase.HOLD && this.phase != Phase.LIVE) {
				return;
			}
			var file = this.new_file;
			if (this.state == State.BUSY || file == null) {
				return;
			}
			if (file.buffer == null) {
				return;
			}
			var snap = this.held;
			var was_closed = this.state == State.CLOSED;
			this.state = State.BUSY;
			file.buffer.is_loaded = true;
			if (file.buffer.get_class().find_property("text") != null) {
				file.buffer.set("text", snap);
			}
			try {
				yield file.rpc_write(snap);
			} catch (GLib.Error e) {
				if (this.new_file == file && this.state == State.BUSY) {
					this.state = was_closed ? State.CLOSED : State.OPEN;
				}
				file.writing_live = false;
				return;
			}
			if (this.new_file != file) {
				return;
			}
			if (this.phase == Phase.HOLD) {
				this.phase = Phase.LIVE;
				var registered = false;
				try {
					yield file.to_real();
					registered = true;
				} catch (GLib.Error e) {
					GLib.warning("Could not register %s after writing it: %s", file.path, e.message);
				}
				if (this.new_file != file) {
					return;
				}
				if (registered) {
					this.apply_tool.project_manager.file_writing(file);
				}
			}
			if (this.state == State.BUSY) {
				this.state = was_closed ? State.CLOSED : State.OPEN;
			}
			if (this.held != snap) {
				yield this.push_stream();
			}
			if (file.writing_live && this.held == snap && this.state == State.CLOSED) {
				file.writing_live = false;
			}
		}

		/**
		 * Stream REPLACE into an existing file after SEARCH matches.
		 *
		 * Callers fire this through {@link push_stream}. Disk stays unsaved until
		 * response-end {@link flush}.
		 */
		private async void push_edit()
		{
			var file = this.new_file;
			if (this.state == State.BUSY || file == null) {
				return;
			}
			var snap = this.held;
			var was_closed = this.state == State.CLOSED;
			this.state = State.BUSY;
			if (this.block_before == "" || this.new_file.id <= 0) {
				OLLMfiles.File? loaded = null;
				try {
					loaded = yield this.apply_tool.project_manager.active_project.fetch_file(file.path);
				} catch (GLib.Error e) {
					GLib.warning("Could not load %s for live write: %s", file.path, e.message);
				}
				if (loaded != null) {
					file.writing_live = false;
					this.new_file = loaded;
					file = loaded;
					file.writing_live = true;
				}
				if (file.buffer == null || !file.buffer.is_loaded) {
					this.apply_tool.project_manager.buffer_provider.create_buffer(file);
					try {
						yield file.buffer.read_async();
					} catch (GLib.Error e) {
						GLib.warning("Could not read %s for live write: %s", file.path, e.message);
					}
				}
				if (this.staged.has_key(file.path)) {
					this.block_before = this.staged.get(file.path);
				}
				if (!this.staged.has_key(file.path) && file.buffer != null && file.buffer.is_loaded) {
					this.block_before = file.buffer.contents();
				}
			}
			if (this.search_text == "" || this.block_before == "") {
				this.state = was_closed ? State.CLOSED : State.OPEN;
				if (this.held != snap && this.in_replace) {
					yield this.push_edit();
					return;
				}
				if (this.state != State.CLOSED || this.new_file == null) {
					return;
				}
				this.new_file.writing_live = false;
				this.apply_tool.apply_action.begin(this.live_block, this);
				return;
			}
			var paint = this.apply_tool.project_manager.active_file == file ||
				this.apply_tool.project_manager.active_file == null;
			if (!this.matched) {
				var match_parts = new Gee.ArrayList<OLLMfiles.FileChangePart>();
				match_parts.add(new OLLMfiles.FileChangePart(0, this.search_text));
				match_parts.add(new OLLMfiles.FileChangePart(1, ""));
				match_parts.add(new OLLMfiles.FileChangePart(2, this.search_text));
				var match = new OLLMfiles.FileChange.with_changes(file, match_parts);
				match.from_source = true;
				match.source_text = this.block_before;
				yield match.apply_changes();
				if (match.result != "applied") {
					this.state = was_closed ? State.CLOSED : State.OPEN;
					if (this.held != snap && this.in_replace) {
						yield this.push_edit();
						return;
					}
					if (this.state != State.CLOSED || this.new_file == null) {
						return;
					}
					this.new_file.writing_live = false;
					this.apply_tool.apply_action.begin(this.live_block, this);
					return;
				}
				this.hunk_before = this.block_before;
				var lines = this.hunk_before.split("\n");
				var match_line = match.start - 1;
				var after = match.end - 1;
				var byte_offset = 0;
				for (var i = 0; i < match_line; i++) {
					byte_offset += lines[i].length + 1;
				}
				this.insert_at = byte_offset;
				var end_offset = byte_offset;
				for (var i = match_line; i < after; i++) {
					end_offset = int.min(this.hunk_before.length, end_offset + lines[i].length + 1);
				}
				this.search_len = end_offset - this.insert_at;
				this.block_before = this.hunk_before.substring(0, this.insert_at) +
					this.hunk_before.substring(this.insert_at + this.search_len);
				this.matched = true;
				this.pushed = 0;
				this.streamed = true;
				if (!this.baseline.has_key(file.path)) {
					this.baseline.set(file.path, this.hunk_before);
				}
				this.staged.set(file.path, this.block_before);
				if (paint) {
					file.pending_update = true;
					if (file.staged_before == "") {
						file.staged_before = this.baseline.get(file.path);
					}
					var gone = new Gee.ArrayList<OLLMfiles.FileChange>();
					gone.add(new OLLMfiles.FileChange(file) {
						start = match.start,
						end = match.end,
						replacement = ""
					});
					file.buffer.apply_ranges(gone, this.block_before);
				}
				if (!this.opened_live) {
					this.opened_live = true;
					this.apply_tool.project_manager.file_writing(file);
				}
			}
			if (snap.length > this.pushed) {
				var delta = snap.substring(this.pushed);
				if (paint) {
					file.buffer.insert_text(this.insert_at + this.pushed, delta);
				}
				this.pushed = snap.length;
				this.staged.set(file.path, this.block_before.substring(0, this.insert_at) + snap +
					this.block_before.substring(this.insert_at));
			}
			if (this.in_replace && !was_closed) {
				this.state = State.OPEN;
				if (this.held != snap) {
					yield this.push_edit();
				}
				return;
			}
			var parts = new Gee.ArrayList<OLLMfiles.FileChangePart>();
			parts.add(new OLLMfiles.FileChangePart(0, this.search_text));
			parts.add(new OLLMfiles.FileChangePart(1, ""));
			parts.add(new OLLMfiles.FileChangePart(2, snap));
			var edit = new OLLMfiles.FileChange.with_changes(file, parts);
			edit.from_source = true;
			edit.source_text = this.hunk_before;
			yield edit.apply_changes();
			if (edit.result != "applied") {
				this.state = was_closed ? State.CLOSED : State.OPEN;
				if (this.state != State.CLOSED || this.new_file == null) {
					return;
				}
				this.new_file.writing_live = false;
				this.apply_tool.apply_action.begin(this.live_block, this);
				return;
			}
			this.staged.set(file.path, edit.source_text);
			if (paint && edit.replacement != snap) {
				var raw_count = 0;
				if (snap != "") {
					raw_count = snap.split("\n").length - (snap.has_suffix("\n") ? 1 : 0);
				}
				var fix = new Gee.ArrayList<OLLMfiles.FileChange>();
				fix.add(new OLLMfiles.FileChange(file) {
					start = edit.start,
					end = edit.start + raw_count,
					replacement = edit.replacement
				});
				file.buffer.apply_ranges(fix, edit.source_text);
			}
			this.block_before = edit.source_text;
			this.search_text = "";
			this.held = "";
			this.hunk_before = "";
			this.matched = false;
			this.insert_at = 0;
			this.search_len = 0;
			this.pushed = 0;
			this.in_replace = false;
			this.state = was_closed ? State.CLOSED : State.OPEN;
			if (this.state != State.CLOSED || this.new_file == null) {
				return;
			}
			this.new_file.writing_live = false;
			this.apply_tool.apply_action.begin(this.live_block, this);
		}

		
		/**
		 * Process a streaming chunk of content.
		 * 
		 * This mirrors Request.on_stream_chunk(), but without any direct
		 * dependency on Response.Chat. Integration will be handled
		 * by Request in a later phase.
		 */
		public void process_chunk(string new_text, bool is_thinking)
		{
			if (is_thinking || new_text.length == 0) {
				return;
			}
			
			if (!this.request.tool.active) {
				return;
			}
			
			if (!new_text.contains("\n")) {
				this.add_text(new_text);
				return;
			}
			
			var parts = new_text.split("\n");
			for (int i = 0; i < parts.length; i++) {
				this.add_text(parts[i]);
				if (i < parts.length - 1) {
					this.add_linebreak();
				}
			}
		}
		
		/**
		 * Process non-streaming content (fallback mode).
		 */
		public void process_complete_content(string content)
		{
			if (content == "") {
				return;
			}
			
			var parts = content.split("\n");
			for (int i = 0; i < parts.length; i++) {
				this.add_text(parts[i]);
				this.add_linebreak();
			}
		}
		
		//
		// Internal helpers (migrated from Request in later phase)
		//
		
		private void add_text(string text)
		{
			this.current_line += text;
			
			if (this.current_change != null) {
				this.current_change.replacement += text;
			}
		}

		private string describe_mode(string mode)
		{
			switch (mode) {
				case "line_numbers":
					return "line number";
				case "complete_file":
					return "complete file";
				default:
					return "AST path";
			}
		}


		private bool ensure_mode_allows(string detected_mode)
		{
			if (this.request.edit_mode == detected_mode) {
				return true;
			}
			
			var required_format = (this.request.edit_mode == "line_numbers")
					? "type:startline:endline"
				: (this.request.edit_mode == "complete_file"
						? "bare language tag"
						: "type:Namespace-Class-Method");
			var detected_text = (detected_mode == "line_numbers")
				? "Line number format specified but AST path mode is active."
				: (detected_mode == "ast_path"
					? "AST path format specified but line number mode is active."
					: "Format specified but complete file mode is active.");
			
			var message = detected_text + " Use format: `" + required_format + "` instead.";
			if (this.request.edit_mode == "complete_file") {
				message = "Complete file mode is active. Use a bare language tag (e.g., ```vala) without line numbers or AST path.";
			}
			
			this.current_line = "";
			this.current_change = new OLLMfiles.FileChange.with_error(this.file, message);
			
			return false;
		}
		
		private bool try_parse_code_block_opener(string stripped_line)
		{
			var tag = stripped_line.substring(3).strip();
			
			if (this.request.edit_mode == "complete_file" && this.changes.size > 0) {
				this.current_line = "";
				this.current_change = new OLLMfiles.FileChange.with_error(
					this.file,
					"Complete file mode allows only one code block. This block was ignored."
				);
				return true;
			}



			if (tag == "") {
				if (this.request.edit_mode != "complete_file") {
					this.current_line = "";
					this.current_change = new OLLMfiles.FileChange.with_error(
						this.file,
						"Unlabeled code block not allowed in " + this.describe_mode(this.request.edit_mode) + " mode. " +
						"Use `type:Namespace-Class-Method` or `type:startline:endline`."
					);
					return true;
				}
				this.current_line = "";
				this.current_change = new OLLMfiles.FileChange(this.file);
				return true;
			}
				
			if (this.request.edit_mode == "complete_file" && !tag.contains(":")) {
				// Allow bare language tag for complete file replacement.
				this.current_line = "";
				this.current_change = new OLLMfiles.FileChange(this.file);
				return true;
			}
			
			if (!tag.contains(":")) {
				this.current_line = "";
				this.current_change = new OLLMfiles.FileChange.with_error(
					this.file,
					"Bare language tags are only allowed in complete_file mode. " +
					"Use `type:Namespace-Class-Method` or `type:startline:endline`."
				);
				return true;
			}
			
			var parts = tag.split(":");
			if (parts.length < 2) {
				this.current_line = "";
				this.current_change = new OLLMfiles.FileChange.with_error(
					this.file,
					"Invalid code block format: expected format with ':' separator"
				);
				return true;
			}

			int start_line = -1;
			int end_line = -1;
			var is_line_range = false;
			try {
				var line_range_regex = new GLib.Regex(".*:(\\d+):(\\d+)$");
				GLib.MatchInfo match_info;
				if (line_range_regex.match(tag, 0, out match_info)) {
					is_line_range = true;
					int.try_parse(match_info.fetch(1), out start_line);
					int.try_parse(match_info.fetch(2), out end_line);
				}
			} catch (GLib.RegexError e) {
				is_line_range = false;
			}

			if (is_line_range) {
				if (!this.ensure_mode_allows("line_numbers")) {
					return true;
				}
				
				if (start_line < 1 || end_line < start_line) {
					this.current_line = "";
					this.current_change = new OLLMfiles.FileChange.with_error(
						this.file,
						"Invalid code block format: start line must be >= 1 and end line must be >= start line"
					);
					return true;
				}
				
				this.current_line = "";
				this.current_change = new OLLMfiles.FileChange(this.file) {
					start = start_line,
					end = end_line
				};
				return true;
			}
			
			if (!this.ensure_mode_allows("ast_path")) {
				return true;
			}
			
			if (parts.length < 2 || parts[1] == "") {
				this.current_line = "";
				this.current_change = new OLLMfiles.FileChange.with_error(
					this.file,
					"Invalid code block format: AST path is missing"
				);
				return true;
			}
			
			if (parts.length > 3) {
				this.current_line = "";
				this.current_change = new OLLMfiles.FileChange.with_error(
					this.file,
					"Invalid code block format: expected type:ast-path or type:ast-path:suffix"
				);
				return true;
			}

			var ast_path = parts[1];
			var suffix = parts.length == 3 ? parts[2] : "";
			var operation_type = OLLMfiles.OperationType.REPLACE;
			var include_comments = false;
			switch (suffix) {
				case "":
					break;
				case "with-comment":
					include_comments = true;
					break;
				case "before-comment":
					include_comments = true;
					operation_type = OLLMfiles.OperationType.BEFORE;
					break;
				case "before":
					operation_type = OLLMfiles.OperationType.BEFORE;
					break;
				case "after":
					operation_type = OLLMfiles.OperationType.AFTER;
					break;
				case "remove":
					include_comments = true;
					operation_type = OLLMfiles.OperationType.DELETE;
					break;
				default:
					this.current_line = "";
					this.current_change = new OLLMfiles.FileChange.with_error(
						this.file,
						"Invalid code block format: unknown AST suffix '" + suffix + "'"
					);
					return true;
			}
			
			
			// For Phase 1, we enter a code block without resolved line numbers.
			// Resolution is done by FileChange.resolve_ast_path() which is
			// a placeholder for now and will be fully implemented in Phase 2.
			this.current_line = "";
			this.current_change = new OLLMfiles.FileChange(this.file) {
				operation_type = operation_type,
				ast_path = ast_path,
				include_comments = include_comments
			};
			return true;
		}
		
		public void add_linebreak()
		{
			if (this.current_change == null && this.current_line.has_prefix("```")) {
				if (this.try_parse_code_block_opener(this.current_line)) {
					return;
				}
			}
				
			if (this.current_line != "```") {
				if (this.current_change != null) {
					this.current_change.add_linebreak(false);
				}
				
				this.current_line = "";
				return;
			}
				
			if (this.current_change == null) {
				this.current_line = "";
				this.current_change = new OLLMfiles.FileChange(this.file);
				return;
			}
			
			// Check if there are format errors before closing
			if (this.current_change.has_error) {
				// Format error already set in try_parse_code_block_opener
				// Just add to changes and reset
				this.changes.add(this.current_change);
				this.has_changes = true;
				this.current_line = "";
				this.current_change = null;
				return;
			}
			
			this.current_change.add_linebreak(true);
			
			// Add change to changes array (for tracking)
			this.changes.add(this.current_change);
			this.has_changes = true;
			
			// Handle AST path changes vs line number changes differently
			if (this.current_change.ast_path != "") {
				// AST path change: add to queue for async processing
				this.pending_changes.offer(this.current_change);
				
				// Start processing queue if not already processing
				if (!this.processing_change) {
					this.process_next_change.begin();
				}
			}
			// Line number changes: do NOT add to queue
			// They will be processed serially after message completion
			
			this.current_line = "";
			this.current_change = null;
		}
		
		/**
		 * Process the next change in the queue.
		 * 
		 * This method processes AST-based changes asynchronously (but not concurrently).
		 * When a change completes, it processes the next queue item, or if the end message
		 * has been received and queue is empty, syncs metadata and sends the response.
		 */
		private async void process_next_change()
		{
			if (this.processing_change) {
				return; // Already processing
			}
			
			if (this.pending_changes.size == 0) {
				// Queue is empty - sync buffer to file and update metadata for AST changes
				// then send response if message is completed
				if (this.request.message_completed) {
					try {
						yield this.sync_and_update_metadata();
					} catch (GLib.Error e) {
						this.changes.add (new OLLMfiles.FileChange.with_error (
							this.file,
							"Error syncing changes: " + e.message));
					}
					yield this.flush();
				}
				return;
			}
			
			this.processing_change = true;
			var change = this.pending_changes.poll();
			
			// Wait for AST resolution if needed
			// Since resolve_ast_path() is async, we can yield on it directly
			// Changes in queue are not completed yet (they're added when code block closes)
			if (change.ast_path != "") {
				// Yield for resolution - no timeout loops needed
				yield change.resolve_ast_path();
			}

			// Apply change after resolution (change is already in changes array, don't add again)
			// apply_change() sets result and completed - does not throw errors
			yield change.apply_change(this.request.edit_mode == "complete_file");
			// result and completed are already set by apply_change()
			// Note: apply_edit() only applies to buffer - does not sync to file
			// Buffer sync and metadata updates happen when queue is empty (before sending response)
			
			this.processing_change = false;
			
			// Process next item in queue, or send response if queue is empty and message completed
			// This is the key: when a change completes, either process next queue item
			// or if end message received and queue empty, sync metadata and send response
			this.process_next_change.begin();
		}
		
		/**
		 * Finalizes stream processing and handles response sending.
		 * 
		 * This should be called when message is completed. It finalizes any remaining
		 * content, sets message_completed flag, and handles response sending based on
		 * queue status. Line-based changes are applied serially after message completion.
		 * AST-based changes are handled by the queue.
		 * 
		 * @param response The chat response object
		 */
		public async void finalize_and_handle_response(OLLMchat.Response.Chat response)
		{
			// Response state is stored on Request so it owns lifecycle and cleanup.
			// Caller is responsible for setting request.chat_response and request.message_completed.
			
			// Check if we have any changes
			if (this.changes.size == 0 && this.pending_changes.size == 0) {
				// No changes were captured - send message to LLM
				this.send_no_changes_response(response);
				return;
			}
			
			// Check for line-based changes (changes without ast_path)
			// These need to be applied serially after message completion
			var has_line_based_changes = false;
			foreach (var change in this.changes) {
				if (change.ast_path == "") {
					has_line_based_changes = true;
					break;
				}
			}
			
			if (has_line_based_changes) {
				// Apply line-based changes serially
				yield this.apply_line_based_changes();
			}
			
			// Check queue status (not changes array - both line-based and AST changes go in changes array)
			// If queue is processing or has items, queue processing will handle response when done
			if (this.processing_change || this.pending_changes.size > 0) {
				return;
			}
			
			// Check if AST queue is empty - if so, send response immediately
			// Otherwise, queue processing will send response when done
			if (this.pending_changes.size == 0 && !this.processing_change) {
				yield this.flush();
			}
		}
		
		/**
		 * Apply line-based changes serially from start to end.
		 * 
		 * Line-based changes must be applied serially from start to end
		 * to ensure line numbers remain valid. File and project_manager
		 * are already set up (file is stored in Stream, project_manager via file.manager).
		 */
		private async void apply_line_based_changes() throws Error
		{
			// Line-based changes must be applied serially from start to end
			// to ensure line numbers remain valid
			// File and project_manager are already set up (file is stored in Stream, project_manager via file.manager)
			
			var valid_changes = new Gee.ArrayList<OLLMfiles.FileChange>();
			foreach (var change in this.changes) {
				if (!change.completed && change.ast_path == "") {
					valid_changes.add(change);
				}
			}
			
			if (valid_changes.size == 0) {
				return;
			}
			
			this.file.manager.buffer_provider.create_buffer(this.file);
			
			// V2: no client FileHistory pre-commit; daemon records on register/write
			try {
				this.validate_complete_file_changes();
			} catch (GLib.Error e) {
				this.changes.insert(0, new OLLMfiles.FileChange.with_error(
					this.file,
					"Error validating complete file changes: " + e.message
				));
				return;
			}
			
			// Apply line-based changes serially (from end to start)
			// The LLM line numbers are based on the original file snapshot.
			// Applying from end to start keeps earlier line numbers valid.
			// Sort by start line (descending) to preserve those positions.
			valid_changes.sort((a, b) => {
				if (a.start < b.start) {
					return 1;
				}
				if (a.start > b.start) {
					return -1;
				}
				return 0;
			});
			
			
			if (this.request.edit_mode == "complete_file") {
				yield valid_changes.get(0).apply_change(true);
			} else {
				// Apply in reverse order for line-based changes
				// apply_change() updates result and completed
				foreach (var change in valid_changes) {
					yield change.apply_change(false);
				}
			}
			
			// Sync buffer to file and update metadata
			try {
				yield this.sync_and_update_metadata();
			} catch (GLib.Error e) {
				this.changes.add(new OLLMfiles.FileChange.with_error(
					this.file,
					"Error syncing changes: " + e.message
				));
			}
		}
		
		/**
		 * Send no changes response to LLM.
		 * 
		 * Called when edit mode was enabled but no changes were provided.
		 */
		private void send_no_changes_response(OLLMchat.Response.Chat response)
		{
			// Send message to LLM that edit mode was enabled but no changes were provided
			this.request.reply_with_errors(
				response,
				"",
				"You ended this turn without a fenced edit for '" + this.request.normalized_path +
					"'. Re-read the write tool result above — it explains how edit mode works " +
					"(output markdown code blocks in the assistant message, not in the tool call). " +
					"Output a properly formatted fence next. Do not call write again for this file " +
					"until you have emitted the fence in the assistant message."
			);
		}
		
		/**
		 * Save each staged file, then continue the model reply.
		 *
		 * An open file saves {@link OLLMfiles.FileBuffer.contents}
		 * so unsaved editor text is included and red review lines
		 * are not. Any other path saves the staged string. A failed
		 * path is recorded and the loop continues. Local Accept and
		 * Reject for that open file are sent after its save.
		 * The always-on stream hands the summary to the agent
		 * with {@link OLLMchat.Agent.Interface.want_reply}.
		 * The old edit-mode stream still calls {@link send_response}.
		 *
		 * @return the write summary
		 */
		public async string flush()
		{
			if (this.flushing) {
				while (this.flushing) {
					GLib.Idle.add(this.flush.callback);
					yield;
				}
				return this.saved_summary;
			}
			this.flushing = true;
			while (this.applying > 0) {
				GLib.Idle.add(this.flush.callback);
				yield;
			}
			var paths = new Gee.ArrayList<string>();
			foreach (var stage_path in this.staged.keys) {
				paths.add(stage_path);
			}
			foreach (var stage_path in paths) {
				var staged_file = this.apply_tool.project_manager.file_cache.get(stage_path)
					as OLLMfiles.File;
				if (staged_file == null) {
					continue;
				}
				var save_text = this.staged.get(stage_path);
				if (staged_file.pending_update && staged_file.buffer != null) {
					save_text = staged_file.buffer.contents();
					if (!save_text.has_suffix("\n") &&
						this.staged.get(stage_path).has_suffix("\n") &&
						save_text == this.staged.get(stage_path)[0:this.staged.get(stage_path).length - 1]) {
						save_text = this.staged.get(stage_path);
					}
				}
				try {
					yield staged_file.rpc_write(save_text, "f", "", 0, false);
				} catch (GLib.Error e) {
					foreach (var change in this.changes) {
						if (change.file == null || change.file.path != stage_path) {
							continue;
						}
						if (change.result != "applied") {
							continue;
						}
						change.result = "Error writing " + stage_path + ": " + e.message;
					}
					continue;
				}
				if (!staged_file.pending_update) {
					continue;
				}
				yield staged_file.manager.review_files.refresh();
				if (!staged_file.manager.review_files.file_map.has_key(stage_path)) {
					foreach (var change in this.changes) {
						if (change.file == null || change.file.path != stage_path) {
							continue;
						}
						if (change.result != "applied") {
							continue;
						}
						change.result = "No history row for " + stage_path + " after writing it.";
					}
					staged_file.pending_update = false;
					continue;
				}
				var review_entry = staged_file.manager.review_files.file_map.get(stage_path);
				var filebase_id = review_entry.id;
				OLLMrpc.Response parts_response;
				try {
					parts_response = yield staged_file.manager.rpc.call(new OLLMrpc.Request() {
						method = "FileHistory.parts",
						args = OLLMrpc.args("xb", filebase_id, true)
					});
				} catch (GLib.Error e) {
					foreach (var change in this.changes) {
						if (change.file == null || change.file.path != stage_path) {
							continue;
						}
						if (change.result != "applied") {
							continue;
						}
						change.result = "Error loading parts for " + stage_path + ": " + e.message;
					}
					staged_file.pending_update = false;
					continue;
				}
				if (parts_response.error != null ||
					parts_response.retval.type() == GLib.Type.INVALID) {
					foreach (var change in this.changes) {
						if (change.file == null || change.file.path != stage_path) {
							continue;
						}
						if (change.result != "applied") {
							continue;
						}
						change.result = "Error loading parts for " + stage_path + ".";
					}
					staged_file.pending_update = false;
					continue;
				}
				var server_parts =
					(Gee.ArrayList<OLLMfiles.FileDiffPart>) parts_response.retval.get_object();
				if (server_parts.size != staged_file.staged_parts.size) {
					foreach (var change in this.changes) {
						if (change.file == null || change.file.path != stage_path) {
							continue;
						}
						if (change.result != "applied") {
							continue;
						}
						change.result = "Staged parts for " + stage_path +
							" do not match the saved history row.";
					}
					staged_file.pending_update = false;
					continue;
				}
				for (var i = 0; i < staged_file.staged_parts.size; i++) {
					var local = staged_file.staged_parts.get(i);
					if (local.accepted == 0) {
						continue;
					}
					var server = server_parts.get(i);
					server.accepted = local.accepted;
					try {
						yield staged_file.manager.rpc.call(new OLLMrpc.Request() {
							method = "FileDiffPart.apply",
							args = OLLMrpc.args("xi", server.id, local.accepted)
						});
					} catch (GLib.Error e) {
						foreach (var change in this.changes) {
							if (change.file == null || change.file.path != stage_path) {
								continue;
							}
							if (change.result != "applied") {
								continue;
							}
							change.result = "Error sending a decision for " + stage_path +
								": " + e.message;
						}
					}
				}
				staged_file.keep_review(save_text, server_parts, review_entry.approve_id, true);
				staged_file.pending_update = false;
			}
			foreach (var stage_path in paths) {
				var staged_file = this.apply_tool.project_manager.file_cache.get(stage_path)
					as OLLMfiles.File;
				if (staged_file == null) {
					continue;
				}
				staged_file.pending_update = false;
				staged_file.staged_edits.clear();
				staged_file.staged_parts.clear();
				staged_file.staged_before = "";
			}
			this.staged.clear();
			this.baseline.clear();
			var applied_count = 0;
			var failed_count = 0;
			string[] summary_lines = {};
			foreach (var change in this.changes) {
				if (change.result != "applied") {
					failed_count++;
					summary_lines += "  • " + change.get_description() + " was not applied: " +
						(change.result != "" ? change.result : "unknown error");
					continue;
				}
				applied_count++;
				summary_lines += "  • " + change.get_description() + " applied";
			}
			var summary = "All changes were applied.\n\n";
			if (failed_count > 0 && applied_count > 0) {
				summary = "Some changes were applied.\n\n" +
					string.joinv("\n", summary_lines) + "\n";
			}
			if (failed_count > 0 && applied_count == 0) {
				summary = "No changes were applied.\n\n" +
					string.joinv("\n", summary_lines) + "\n";
			}
			this.saved_summary = summary;
			if (this.watch_actions && this.request.agent != null) {
				this.request.agent.want_reply(new OLLMchat.Message("user", summary));
			}
			if (!this.watch_actions && this.request.message_completed &&
				this.request.chat_response != null) {
				this.send_response();
			}
			this.changes.clear();
			this.parser.start();
			this.turn_done = false;
			this.request.message_completed = false;
			this.flushing = false;
			return this.saved_summary;
		}

		/**
		 * Send response to LLM after all changes are applied.
		 * 
		 * Builds summary of applied changes and sends response to LLM.
		 * This will trigger the "messages completed" signal to UI after response is sent.
		 */
		internal void send_response()
		{
			if (!this.request.message_completed) {
				return; // Message not completed yet
			}
			
			if (this.processing_change || this.pending_changes.size > 0) {
				return; // Still processing changes
			}
			
			if (this.request.chat_response == null) {
				return; // No response to send
			}
			
			// Build summary and send response
			int applied_count = 0;
			int failed_count = 0;
			string[] summary_lines = {};
			
			foreach (var change in this.changes) {
				if (change.result != "applied") {
					failed_count++;
					summary_lines += "  • " + change.get_description() + " was not applied: " +
						(change.result != "" ? change.result : "unknown error");
					continue;
				}
				
				applied_count++;
				summary_lines += "  • " + change.get_description() + " applied";
			}
			
			// Build summary message
			var summary = "All changes were applied.\n\n";
			if (failed_count > 0 && applied_count > 0) {
				summary = "Some changes were applied.\n\n"  +
				 	string.joinv("\n", summary_lines) + "\n";
					
			} else if (failed_count > 0) {
				summary = "No changes were applied.\n\n" +
				 	string.joinv("\n", summary_lines) + "\n";
			}

			if (this.watch_actions) {
				this.request.reply_with_errors(this.request.chat_response, summary, "");
				return;
			}
			
			// Calculate line count for success message
			var line_count = 0;
			try {
				line_count = this.count_file_lines();
			} catch (GLib.Error e) {
				GLib.warning("Error counting lines in %s: %s", this.request.normalized_path, e.message);
			}
			
			// Send tool reply to LLM
			// This will trigger the "messages completed" signal to UI after response is sent
			this.request.reply_with_errors(
				this.request.chat_response,
				summary,
				"File '" + this.request.normalized_path +
					"' has been updated. It now has " +
					line_count.to_string() + " lines."
			);
		}
		
		/**
		 * Sync buffer to file and update metadata after all changes have been applied.
		 *
		 * This method syncs the buffer to file and updates metadata after all changes
		 * have been applied. Called by both line-based and AST-based change processing
		 * when all changes are done, before sending the response.
		 *
		 * V2: {@link File.rpc_write} RPC sends buffer content; daemon records history.
		 * Client refreshes {@link ReviewFiles} after RPC.
		 */
		private async void sync_and_update_metadata() throws Error
		{
			var dir_path = GLib.Path.get_dirname(this.request.normalized_path);
			var is_in_project = this.file.id > 0;
			if (!is_in_project && this.file.manager.active_project != null
				&& (dir_path == this.file.manager.active_project.path
					|| dir_path.has_prefix(this.file.manager.active_project.path + "/"))) {
				is_in_project = true;
			}
			
			var change_type = this.request.creating_file ? "added" : "modified";
			
			this.file.is_need_approval = true;
			this.file.last_change_type = change_type;
			
			try {
				yield this.file.rpc_write();
			} catch (GLib.Error e) {
				throw new GLib.IOError.FAILED (
					"Failed to write file via RPC: "
						+ this.request.normalized_path
						+ ": "
						+ e.message);
			}
			
			if (change_type == "added" && this.file.id <= 0 && is_in_project) {
				yield this.file.to_real();
				if (this.file.id > 0) {
					is_in_project = true;
				}
			}
			
			this.send_success_ui_message(is_in_project);
			
			if (is_in_project) {
				yield this.file.manager.review_files.refresh();
			}
			
			if (this.request.creating_file) {
				this.request.creating_file = false;
			}
		}
		
		private void validate_complete_file_changes() throws Error
		{
			if (this.request.edit_mode != "complete_file") {
				if (this.request.creating_file) {
					throw new GLib.IOError.NOT_FOUND(
						"File does not exist: " + this.request.normalized_path + ". Use complete_file=true to create a new file.");
				}
				return;
			}
			
			var valid_changes = new Gee.ArrayList<OLLMfiles.FileChange>();
			foreach (var change in this.changes) {
				if (!change.completed || change.result == "") {
					valid_changes.add(change);
				}
			}
			
			if (valid_changes.size == 0) {
				return;
			}
			
			if (!this.request.creating_file && !this.request.overwrite) {
				throw new GLib.IOError.EXISTS(
					"File already exists: " + this.request.normalized_path + ". Use overwrite=true to overwrite it.");
			}
		}
		
		private void send_success_ui_message(bool is_in_project)
		{
			GLib.debug("Successfully applied changes to file %s", this.request.normalized_path);
			
			var mode_text = (this.request.edit_mode == "complete_file")
				? "Complete file replacement"
				: (this.request.edit_mode == "ast_path" ? "AST path edits" : "Line range edits");
			var success_message = "Successfully applied changes to file: " + this.request.normalized_path + "\n" +
				"Changes applied: " + this.changes.size.to_string() + "\n" +
				"Project file: " + (is_in_project ? "yes" : "no") + "\n" +
				"Mode: " + mode_text;
			this.request.agent.add_message(new OLLMchat.Message("ui",
				 OLLMchat.Message.fenced("text.oc-frame-success.collapsed Changes Applied", success_message)));
		}
		
		/**
		 * Counts the total number of lines in a file using buffer.
		 */
		public int count_file_lines() throws Error
		{
			var project_manager = ((Tool) this.request.tool).project_manager;
			if (project_manager == null) {
				throw new GLib.IOError.FAILED("ProjectManager is not available");
			}
			
			this.file.manager.buffer_provider.create_buffer(this.file);
			return this.file.buffer.get_line_count();
		}
		
	}
}

