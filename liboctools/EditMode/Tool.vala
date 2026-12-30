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

namespace OLLMtools.EditMode
{
	/**
	 * Tool for editing files by activating "edit mode" for a file.
	 * 
	 * This tool activates edit mode for a file. While edit mode is active, code blocks
	 * with type:startline:endline format are automatically captured. When chat is done,
	 * all captured changes are applied to the file.
	 */
	public class Tool : OLLMchat.Tool.BaseTool
	{
		
		public override string name { get { return "edit_mode"; } }
		
		public override Type config_class() { return typeof(OLLMchat.Settings.BaseToolConfig); }
		public override string title { get { return "Edit Mode Tool"; } }
		public override string example_call {
			get { return "{\"name\": \"edit_mode\", \"arguments\": {\"file_path\": \"src/main.vala\", \"edit_mode\": \"ast_path\"}}"; }
		}
		public override string description {
			get {
				return "";
			}
		}

		public override string system_message {
			get {
				return """
## Writing files

File creates and edits are not a tool call. Put each one in the assistant message as a whole-line block.

To create a file, or replace the whole file, output only the file contents:

<<write file="PATH">>
entire file contents
<</write>>

To edit part of an existing file, output SEARCH, then =======, then REPLACE:

<<write file="PATH">>
<<<<<<< SEARCH
exact existing lines
=======
replacement lines
>>>>>>> REPLACE
<</write>>

- PATH is absolute, or relative to the current working directory.
- Each hunk is SEARCH, then =======, then REPLACE. Repeat hunks in the same block for several edits.
- SEARCH must match one range of whole lines. Leading spaces and tabs are ignored.
- If SEARCH matches more than one range, include enough surrounding lines to make it unique.
- A block with no SEARCH or REPLACE lines replaces the whole file. Use that only to **create** a file that does not exist yet.
- On a path that already exists, a body-only block is **rejected**; use SEARCH/REPLACE hunks.
- Finish the block with <</write>> on its own line. That closer is exactly two < characters, a slash, the word write, then two > characters. No other closer is accepted.
- Do not use bash to create or edit file contents. The lag while that tool call is built is a really bad user experience.
""";
			}
		}

		public override string parameter_description { get {
			return """
@param file_path {string} [required] The path to the file to edit.
@param edit_mode {string} [optional] One of: ast_path, line_numbers, complete_file. Default is ast_path.
@param overwrite {boolean} [optional] If true and edit_mode=complete_file, overwrite existing file. If false and file exists, return error. Default is false.""";
		} }
		
		/**
		 * Signal emitted when a change is actually applied to a file.
		 * This signal is emitted for each change as it is applied, allowing UI
		 * components to track and preview changes non-blockingly.
		 */
		public signal void change_done(string file_path, OLLMfiles.FileChange change);

		/**
		 * Apply one closed ''<<write>>'' block.
		 *
		 * In-project paths write immediately. Every other outcome
		 * is a ''FileChange.with_error'' on ''capture.changes''.
		 * The WRITE permission prompt replaces the outside-project
		 * error later.
		 *
		 * @param block Closed action block from the tool parser
		 * @param capture Always-on stream that stores the rows
		 */
		public async void apply_action(Markdown.ActionBlock block, Stream capture)
		{
			if (block.tag != "write") {
				capture.changes.add(new OLLMfiles.FileChange.with_error(
					null, "Unsupported action <<" + block.tag + ">>."));
				return;
			}
			if (!block.attrs.has_key("file")) {
				capture.changes.add(new OLLMfiles.FileChange.with_error(
					null, "<<write>> is missing file=."));
				return;
			}
			if (this.project_manager == null || this.project_manager.active_project == null) {
				capture.changes.add(new OLLMfiles.FileChange.with_error(
					null, "No active project for <<write>>."));
				return;
			}
			var path = block.attrs.get("file");
			if (!GLib.Path.is_absolute(path)) {
				path = GLib.Path.build_filename(
					this.project_manager.active_project.path, path);
			}
			var dir_path = GLib.Path.get_dirname(path);
			var in_project = this.project_manager.file_cache.has_key(path);
			if (!in_project &&
				(dir_path == this.project_manager.active_project.path ||
				dir_path.has_prefix(this.project_manager.active_project.path + "/"))) {
				in_project = true;
			}
			// Permission placeholder. Later: one WRITE question, then apply or drop.
			if (!in_project) {
				capture.changes.add(new OLLMfiles.FileChange.with_error(
					null, "Rejected " + path + " (outside the project)."));
				return;
			}
			capture.applying += 1;
			if (capture.request != null && capture.request.agent != null) {
				capture.request.agent.pause(true);
			}
			OLLMfiles.File? loaded = null;
			try {
				loaded = yield this.project_manager.active_project.fetch_file(path);
			} catch (GLib.Error e) {
				capture.changes.add(new OLLMfiles.FileChange.with_error(
					null, "Error loading " + path + ": " + e.message));
				if (capture.request != null && capture.request.agent != null) {
					capture.request.agent.pause(false, false);
				}
				capture.applying -= 1;
				if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
					capture.flush.begin();
				}
				return;
			}
			var file = loaded;
			if (file == null) {
				file = new OLLMfiles.File.new_fake(this.project_manager, path);
			}
			if (capture.streamed) {
				var streamed_edit = new OLLMfiles.FileChange(file);
				streamed_edit.result = "applied";
				capture.changes.add(streamed_edit);
				if (this.project_manager.active_file == file) {
					file.pending_update = true;
					this.project_manager.file_staged(file);
				}
				this.change_done(path, streamed_edit);
				if (capture.request != null && capture.request.agent != null) {
					capture.request.agent.pause(false);
				}
				capture.applying -= 1;
				capture.streamed = false;
				if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
					capture.flush.begin();
				}
				return;
			}
			var parts = new Gee.ArrayList<OLLMfiles.FileChangePart>();
			foreach (var row in block.changes) {
				parts.add(new OLLMfiles.FileChangePart((int) row.kind, row.body));
			}
			var edit = new OLLMfiles.FileChange.with_changes(file, parts);
			if (block.changes.size == 0) {
				edit.replacement = block.segment_body;
			}
			var before = "";
			if (capture.staged.has_key(file.path)) {
				before = capture.staged.get(file.path);
			}
			if (!capture.staged.has_key(file.path)) {
				if (file.buffer == null || !file.buffer.is_loaded) {
					this.project_manager.buffer_provider.create_buffer(file);
					try {
						yield file.buffer.read_async();
					} catch (GLib.Error e) {
						edit.result = "Error loading " + path + ": " + e.message;
						capture.changes.add(edit);
						if (capture.request != null && capture.request.agent != null) {
							capture.request.agent.pause(false, false);
						}
						capture.applying -= 1;
						if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
							capture.flush.begin();
						}
						return;
					}
				}
				before = file.buffer.contents();
			}
			edit.from_source = true;
			edit.source_text = before;
			yield edit.apply_changes();
			capture.changes.add(edit);
			if (edit.result != "applied") {
				if (capture.request != null && capture.request.agent != null) {
					capture.request.agent.pause(false, false);
				}
				capture.applying -= 1;
				if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
					capture.flush.begin();
				}
				return;
			}
			if (!capture.baseline.has_key(file.path)) {
				capture.baseline.set(file.path, before);
			}
			capture.staged.set(file.path, edit.source_text);
			if (this.project_manager.active_file == file) {
				file.pending_update = true;
				if (file.staged_before == "") {
					file.staged_before = before;
				}
				if (edit.edits.size == 0) {
					file.staged_edits.clear();
					file.buffer.replace_text(edit.source_text);
				}
				if (edit.edits.size > 0) {
					file.buffer.apply_ranges(edit.edits, edit.source_text);
				}
				foreach (var hunk in edit.edits) {
					file.staged_edits.add(hunk);
				}
				this.project_manager.file_staged(file);
			}
			this.change_done(path, edit);
			if (capture.request != null && capture.request.agent != null) {
				capture.request.agent.pause(false);
			}
			capture.applying -= 1;
			if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
				capture.flush.begin();
			}
		}
		
		/**
		 * ProjectManager instance for accessing project context.
		 * Optional - set to null if not available.
		 */
		public OLLMfiles.ProjectManager? project_manager { get; set; default = null; }
		
		/**
		 * List to keep active requests alive so signal handlers can be called.
		 * Hidden from serialization (public field, not a property).
		 * Uses request_id for equality comparison so remove() works correctly.
		 */
		public Gee.ArrayList<Request> active_requests = new Gee.ArrayList<Request>((a, b) => {
			return a.request_id == b.request_id;
		});

		public Stream capture { get; set; }

		public Tool(OLLMfiles.ProjectManager? project_manager = null)
		{
			base();
			this.project_manager = project_manager;
		}
		
		public OLLMchat.Tool.BaseTool? clone()
		{
			return new Tool(this.project_manager);
		}
		
		/**
		 * Activates a request, adding it to the active requests list.
		 * 
		 * Note: Multiple requests for the same file are allowed (e.g., when a single
		 * agent restarts the tool). Handling conflicts between multiple agents editing
		 * the same file is deferred (multi-window chat / concurrent agents).
		 * 
		 * @param request The request to activate
		 */
		public void activate_request(Request request)
		{
			// Clean up any existing active request for the same file before starting a new one
			// in theory this should not be needed - 
			// and it may cause issues if to processes are editing the same file.
			// 
			var existing_requests = new Gee.ArrayList<Request>();
			foreach (var req in this.active_requests) {
				if (req.normalized_path == request.normalized_path && req.request_id != request.request_id) {
					existing_requests.add(req);
				}
			}
			foreach (var req in existing_requests) {
				GLib.debug("Tool.activate_request: Cleaning up existing request for file %s (request_id=%d)", 
					req.normalized_path, req.request_id);
				// Unregister from agent if registered
				req.agent.remove_stream_monitor(req.request_id);
				this.active_requests.remove(req);
			}
			
			// Keep this request alive so signal handlers can be called
			this.active_requests.add(request);
			GLib.debug("Tool.activate_request: Added request to active_requests (total=%zu, file=%s, request_id=%d)", 
				this.active_requests.size, request.normalized_path, request.request_id);
			
			// TODO: Handle conflicts when multiple agents edit the same file
			// Currently we allow multiple requests for the same file, which works for
			// single agent restarting the tool, but could cause issues with multiple agents.
		}
		
		protected override OLLMchat.Tool.RequestBase? deserialize(Json.Node parameters_node)
		{
			return Json.gobject_deserialize(typeof(Request), parameters_node) as OLLMchat.Tool.RequestBase;
		}

		// Intentionally no execute() override like ReadFile/RunCommand: task skills apply edits via
		// write_file (and related paths), not edit_mode, so the skills agent does not need a fenced
		// "markdown path" wrapper for this tool's activation text.
	}
}

