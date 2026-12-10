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

namespace OLLMcoder
{
	/**
	 * Code Assistant factory.
	 * 
	 * Combines static sections from resources with dynamic context
	 * to create complete system prompts for code-assistant agents.
	 */
	public class AgentFactory : OLLMchat.Agent.Factory
	{
		public override string name { get; protected set; default = "code-assistant"; }
		public override bool has_editor { get; protected set; default = true; }
		public override string title { get; protected set; default = "Coding Assistant"; }
		public override string long_title { get; protected set; default = "Code-aware assistant with project context, tools, and editor integration."; }

		/**
		 * ProjectManager instance for project/file management.
		 */
		public OLLMfiles.ProjectManager project_manager { get; private set; }
		
		/**
		 * Cached widget instance (lazy initialization).
		 */
		private Form form;
		private CoderView? widget = null;
		
		/**
		 * Constructor.
		 * 
		 * Automatically sets shell from SHELL environment variable, falling back to /usr/bin/bash.
		 * The shell property is public and can be overridden after construction if needed.
		 * 
		 * @param project_manager The ProjectManager instance (required)
		 * @param form Layout selected by the application
		 */
		public AgentFactory(OLLMfiles.ProjectManager project_manager, Form form)
		{
			this.project_manager = project_manager;
			this.form = form;
			this.shell = GLib.Environment.get_variable("SHELL") ?? "/usr/bin/bash";
		}
		
		/**
		 * Returns the active project's path as the working directory for commands.
		 * Falls back to home directory if no project is selected.
		 */
		public override string get_working_directory()
		{
			if (this.project_manager.active_project != null) {
				return this.project_manager.active_project.path;
			}
			return GLib.Environment.get_home_dir();
		}
		
		/**
		 * Gets the workspace path.
		 * 
		 * Overrides Factory default to return active project path from ProjectManager.
		 * 
		 * @return The workspace path, or empty string if not available
		 */
		public override string get_workspace_path()
		{
			if (this.project_manager.active_project != null) {
				return this.project_manager.active_project.path;
			}
			return "";
		}
		
		/**
		 * Gets the list of currently open files, sorted by modification time (most recent first).
		 * Limited to 15 most recent files, ignoring files older than a day.
		 * Always includes the active file if it exists, even if not in recent list.
		 * 
		 * @return A list of file paths
		 */
		public override Gee.ArrayList<string> get_open_files()
		{
			GLib.debug("AgentFactory.get_open_files: Starting, active_project=%s, active_file=%s",
				this.project_manager.active_project != null ? this.project_manager.active_project.path : "null",
				this.project_manager.active_file != null ? this.project_manager.active_file.path : "null");
			
			var result = new Gee.ArrayList<string>();
			if (this.project_manager.active_project == null) {
				GLib.debug("AgentFactory.get_open_files: No active project");
				// Even if no active project, include active file if it exists
				if (this.project_manager.active_file != null) {
					GLib.debug("AgentFactory.get_open_files: Adding active_file (no project): %s", this.project_manager.active_file.path);
					result.add(this.project_manager.active_file.path);
				} else {
					GLib.debug("AgentFactory.get_open_files: No active file either");
				}
				return result;
			}
			
			GLib.debug("AgentFactory.get_open_files: Getting recent list from file_cache for project: %s",
				this.project_manager.active_project.path);
			var cutoff_time = new GLib.DateTime.now_local().add_days(-1);
			var filtered_files = new Gee.ArrayList<OLLMfiles.File>();
			var project_prefix = this.project_manager.active_project.path + "/";

			foreach (var entry in this.project_manager.file_cache.values) {
				if (!(entry is OLLMfiles.File)) {
					continue;
				}
				var cached_file = (OLLMfiles.File) entry;
				if (!cached_file.path.has_prefix(project_prefix)) {
					continue;
				}
				if (!cached_file.is_open || cached_file.last_modified < 1) {
					continue;
				}
				if ((new GLib.DateTime.from_unix_local(cached_file.last_modified)).compare(cutoff_time) < 1) {
					continue;
				}
				filtered_files.add(cached_file);
			}

			filtered_files.sort((a, b) => {
				if (a.last_modified == b.last_modified) {
					return 0;
				}
				return a.last_modified < b.last_modified ? 1 : -1;
			});

			var files = filtered_files;
			GLib.debug("AgentFactory.get_open_files: file_cache recents returned %d files", files.size);
			
			// Limit to 15 most recent
			var limited_files = files.size > 15 ? files.slice(0, 15) : files;
			foreach (var file in limited_files) {
				GLib.debug("AgentFactory.get_open_files: Adding recent file: %s (is_active=%s, last_modified=%lld)",
					file.path, file.is_active.to_string(), file.last_modified);
				result.add(file.path);
			}
			
			// Always include active file if it exists and not already in the list
			if (this.project_manager.active_file != null) {
				bool found = false;
				foreach (var path in result) {
					if (path == this.project_manager.active_file.path) {
						found = true;
						break;
					}
				}
				if (!found) {
					GLib.debug("AgentFactory.get_open_files: Adding active_file (not in recent list): %s", this.project_manager.active_file.path);
					// Insert at beginning since it's the current file
					result.insert(0, this.project_manager.active_file.path);
				} else {
					GLib.debug("AgentFactory.get_open_files: Active file already in list: %s", this.project_manager.active_file.path);
				}
			}
			
			GLib.debug("AgentFactory.get_open_files: Returning %d files", result.size);
			return result;
		}
		
		/**
		 * Gets the cursor position for the currently active file.
		 * 
		 * @return The cursor position (line number as string), or empty string if not available
		 */
		public override string get_current_cursor_position()
		{
			if (this.project_manager.active_file == null) {
				return "";
			}
			
			var line = this.project_manager.active_file.get_cursor_position();
			if (line < 0) {
				return "";
			}
			
			return line.to_string();
		}
		
		/**
		 * Gets the content of a specific line in the currently active file.
		 * 
		 * @param cursor_pos The cursor position (line number as string)
		 * @return The line content, or empty string if not available
		 */
		public override string get_current_line_content(string cursor_pos)
		{
			if (this.project_manager.active_file == null) {
				return "";
			}
			
			int line;
			if (!int.try_parse(cursor_pos, out line)) {
				return "";
			}
			
			return this.project_manager.active_file.get_line_content(line);
		}
		
		/**
		 * Gets the full contents of a file.
		 *
		 * Content is read only via the File (buffer). Uses active file when path matches, else
		 * {@link ProjectManager.file_cache}. create_buffer is always called (no-op if buffer exists).
		 * Returns "Problem loading file contents: &lt;path&gt;" if the file is not found. No disk fallback.
		 *
		 * @param file The file path
		 * @return The file contents, or an error message if not available
		 */
		public override string get_file_contents(string file)
		{
			GLib.debug("AgentFactory.get_file_contents: Looking for file: %s", file);

 
			if (this.project_manager.active_file != null 
					&& this.project_manager.active_file.path == file) {
			 
				
				return this.project_manager.active_file.contents(200);
			}
			OLLMfiles.File? found_file = null;
			if (this.project_manager.file_cache.has_key(file)) {
				var cached = this.project_manager.file_cache.get(file);
				if (cached is OLLMfiles.File) {
					found_file = (OLLMfiles.File) cached;
				}
			}
			if (found_file == null) {
				GLib.critical("Problem loading file contents: %s", file);
				return "Problem loading file contents: " + file;
			}
			this.project_manager.buffer_provider.create_buffer(found_file);
			return found_file.contents(20);
		}
		
		/**
		 * Gets the currently selected code from the active file.
		 * 
		 * @return The selected code text, or empty string if nothing is selected
		 */
		public override string get_selected_code()
		{
			if (this.project_manager.active_file == null) {
				return "";
			}
			
			return this.project_manager.active_file.get_selected_code();
		}
		
		/**
		 * Generates the complete system prompt for a code-assistant agent.
		 * 
		 * Overrides Factory.system_message() to generate system prompt with current context.
		 * This includes: introduction, communication rules, tool calling,
		 * search/reading rules, code changes rules, debugging, external APIs,
		 * user info (OS, workspace, shell), and citation format.
		 * 
		 * @param handler Optional Base instance (can access session, client, etc.)
		 * @return Complete system prompt string
		 * @throws Error if system message generation fails
		 */
		public override string system_message(OLLMchat.Agent.Base? handler = null) throws Error
		{
			return this.generate_introduction() + "\n\n" +
				"<communication>\n" +
					this.load_section("communication") +
				"\n</communication>\n\n" +
					this.load_section("tool_calling") + "\n\n" +
				"<search_and_reading>\n" +
					this.load_section("search_and_reading") +
				"\n</search_and_reading>\n\n" +
				"<making_code_changes>\n" +
					this.load_section("making_code_changes") +
				"\n</making_code_changes>\n\n" +
					this.load_section("debugging") + "\n\n" +
					this.load_section("calling_external_apis") + "\n\n" +
					this.generate_user_info_section() + "\n\n" +
					this.load_section("citation_format");
		}
		
		/**
		 * Generates the user prompt with additional context data.
		 * 
		 * Based on Cursor's implementation, this includes:
		 * - <additional_data> section with <current_file>, <attached_files>, <manually_added_selection>
		 * - <user_query> tag with the actual user query
		 * 
		 * @param user_query The actual user query/message
		 * @return User prompt string with additional context
		 */
		public override string generate_user_prompt(string user_query) throws Error
		{
			return this.generate_context_section() + "\n\n" +
				"<user_query>\n" +
				user_query +
				"\n</user_query>";
		}
		
		/**
		 * Generates the introduction section with model name replacement.
		 */
		private string generate_introduction() throws Error
		{
			return this.load_section("introduction").replace("$(model_name)", "an AI");
		}
		
		/**
		 * Generates the user info section for system prompt.
		 * 
		 * Coder-specific implementation that includes OS version, workspace path, and shell.
		 * This is specific to code assistants and not needed for simple agents like JustAsk.
		 */
		private string generate_user_info_section()
		{
			var result = "<user_info>\n";
			result += "OS Version: " + this.get_os_version() + "\n";
			
			// Add current date
			var now = new DateTime.now_local();
			var date_str = now.format("%Y-%m-%d");
			result += "Current Date: " + date_str + "\n";
			
			var workspace_path = this.get_workspace_path();
			if (workspace_path != "") {
				result += "Workspace Path: " + workspace_path + "\n";
			}
			
			if (this.shell != "") {
				result += "Shell: " + this.shell + "\n";
			}
			result += "</user_info>";
			return result;
		}
		
		/**
		 * Format content with line numbers (e.g. "1: first line", "2: second line").
		 *
		 * @param content The content string
		 * @param start_line_number The starting line number (1-based)
		 * @return Content with line numbers prefixed
		 */
		private string format_with_line_numbers(string content, int start_line_number = 1)
		{
			if (content == null || content == "") {
				return "";
			}
			var lines = content.split("\n");
			var parts = new string[lines.length];
			for (int i = 0; i < lines.length; i++) {
				parts[i] = "%d: %s".printf(start_line_number + i, lines[i]);
			}
			return string.joinv("\n", parts);
		}

		/**
		 * Generates the context data section from application state.
		 * 
		 * Matches Cursor's format with <current_file>, <attached_files>, and <manually_added_selection>.
		 * File contents are shown with line numbers to make it easier to identify which lines to edit.
		 */
		private string generate_context_section()
		{
			
			var result = "<additional_data>\n" +
				"Below are some helpful pieces of information about the current state:\n\n";
			
			// Current file = active file when set, otherwise first in open list
			var open_files = this.get_open_files();
			string? current_file_path = null;
			if (this.project_manager.active_file != null) {
				current_file_path = this.project_manager.active_file.path;
			} else if (open_files.size > 0) {
				current_file_path = open_files[0];
			}

			if (current_file_path != null) {
				var cursor_pos_str = this.get_current_cursor_position();
				var contents = this.get_file_contents(current_file_path);
				var numbered = this.format_with_line_numbers(contents, 1);

				result += "<current_file>\n" +
					"File path: " + current_file_path + "\n";
				if (cursor_pos_str != "") {
					result += "Cursor is at this Line: " + cursor_pos_str + "\n";
				}
				result += "Content of the file with line numbers:\n\n" +
					(numbered != "" ? numbered + "\n" : "") +
					"</current_file>\n\n";
			}

			// Attached files: other open files only (exclude current/active), when any exist
			var attached_count = 0;
			foreach (var path in open_files) {
				if (path == current_file_path) {
					continue;
				}
				var contents = this.get_file_contents(path);
				if (contents == "") {
					continue;
				}
				if (attached_count == 0) {
					result += "<attached_files>\n";
				}
				attached_count++;
				var line_count = contents.split("\n").length;
				var numbered = this.format_with_line_numbers(contents, 1);
				result += "<file_contents path=\"" + path + "\" lines=\"1-" + line_count.to_string() + "\">\n" +
					"File contents with line numbers (e.g. 1: …) to make it easier to identify which lines to edit.\n\n" +
					numbered +
					"\n</file_contents>\n";
			}
			if (attached_count > 0) {
				result += "</attached_files>\n\n";
			}
			
			// Manually added selection (selected code)
			var selection = this.get_selected_code();
			if (selection != "") {
				result += "<manually_added_selection>\n" +
					selection +
					"\n</manually_added_selection>\n\n";
			}
			
			result += "</additional_data>";
			
			return result;
		}
		
		/**
		 * Creates an agent instance for a specific request.
		 * 
		 * Returns an Agent which handles system message regeneration
		 * on each call to include current context.
		 */
		public override OLLMchat.Agent.Base create_agent(OLLMchat.History.SessionBase session)
		{
			// Agent is in the same namespace
			return new Agent(this, session);
		}
		
		public override async void activate(GLib.Object window)
		{
			var host = (OLLMchat.ChatDesktopInterface) window;
			if (this.widget == null) {
				this.widget = new CoderView(this.project_manager, this.form);
				yield this.initialize_widget(host);
			}
			var widget_id = this.name + "-widget";
			this.widget.name = widget_id;
			var tabs = (Adw.ViewStack) host.tab_view();
			if (tabs.get_child_by_name(widget_id) == null) {
				tabs.add_named(this.widget, widget_id);
			}
			this.widget.visible = true;
			tabs.set_visible_child_name(widget_id);
		}

		/**
		 * Initializes the widget asynchronously.
		 * 
		 * Loads projects from database, restores active state, and applies UI state.
		 */
		private async void initialize_widget(OLLMchat.ChatDesktopInterface host)
		{
			host.notification(new OLLMrpc.Notification() {
				method = "client.project.load_start",
			});
			try {
				var win_cfg = host.window_config();
				yield this.project_manager.db_projects();
				yield this.project_manager.restore_active_state(
					win_cfg.project,
					win_cfg.file
				);
				if (this.project_manager.active_project != null) {
					this.widget.projects.label.label =
						this.project_manager.active_project.path_basename;
					this.widget.projects.button.tooltip_text =
						this.project_manager.active_project.path;
					this.widget.files.project = this.project_manager.active_project;
				}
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
			} catch (GLib.Error e) {
				GLib.critical ("initialize AgentFactory widget: %s", e.message);
				if (e.code == (int) OLLMrpc.RpcErrorCode.NOT_CONNECTED) {
					host.notification (new OLLMrpc.Notification () {
						method = "client.filesd.unreachable",
						id = e.code
					});
				}
				if (e.code != (int) OLLMrpc.RpcErrorCode.NOT_CONNECTED) {
					host.notification (new OLLMrpc.Notification () {
						method = "Alert.show",
						message = "Could not load projects: " + e.message
					});
				}
			} finally {
				host.notification(new OLLMrpc.Notification() {
					method = "client.project.load_end",
				});
			}
		}
	}
}

