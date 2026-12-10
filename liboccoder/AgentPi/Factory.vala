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

namespace OLLMcoder.AgentPi
{
	/**
	 * Factory for Agent Pi (id ''agent-pi'').
	 *
	 * Project-aware like other liboccoder factories. Loads templates from the
	 * ''pi-prompts'' gresource (Pi-derived system prompt). SourceView follows
	 * coding-agent weight. {@link Agent} uses a chat FIFO; Phase 5 compaction
	 * runs on threshold via {@link PendingMessage} (''pi-prompts/compact.md'').
	 */
	public class Factory : OLLMchat.Agent.Factory
	{
		public override string name { get; protected set; default = "agent-pi"; }
		public override bool has_editor { get; protected set; default = true; }
		public override string title { get; protected set; default = "Agent 𝚷"; }
		public override string long_title {
			get; protected set;
			default = "implementation of the Pi agent harness";
		}

		public OLLMfiles.ProjectManager project_manager { get; private set; }

		private OLLMcoder.Form form;
		private OLLMcoder.CoderView? widget = null;

		/**
		 * @param project_manager shared project/file manager for workspace UI
		 * @param form Layout selected by the application
		 */
		public Factory(
			OLLMfiles.ProjectManager project_manager,
			OLLMcoder.Form form
		) {
			this.project_manager = project_manager;
			this.form = form;
			var env_shell = GLib.Environment.get_variable("SHELL");
			this.shell = env_shell != null && env_shell != "" ? env_shell : "/usr/bin/bash";
		}

		/**
		 * Seed agent config if missing.
		 *
		 * @param config application config
		 * @param tools manager tool map (after fill_tools)
		 */
		public override void register_config(
			OLLMchat.Settings.Config2 config,
			Gee.Map<string, OLLMchat.Tool.BaseTool> tools
		)
		{
			if (!config.agents.has_key(this.name)) {
				config.agents.set(this.name, new OLLMchat.Settings.AgentConfig() {
					forbid = "write_file,edit_mode,read_file,run_command"
				});
			}
			var agent_cfg = config.agents.get(this.name);
			if (!agent_cfg.skills_from_file) {
				agent_cfg.skills.clear();
				agent_cfg.skills.add_all_array({
					"writing-plans",
					"executing-plans",
					"brainstorming",
					"research-codebase",
					"debug-review",
					"senior-solution-architect",
					"prompt-engineer",
					"deep-research",
					"webpage-reader",
				});
			}
		}

		public override string get_working_directory()
		{
			if (this.project_manager.active_project != null) {
				return this.project_manager.active_project.path;
			}
			return GLib.Environment.get_home_dir();
		}

		public override string get_workspace_path()
		{
			if (this.project_manager.active_project != null) {
				return this.project_manager.active_project.path;
			}
			return "";
		}

		public override OLLMchat.Agent.Base create_agent(OLLMchat.History.SessionBase session)
		{
			return new Agent(this, session);
		}

		/**
		 * Loads a pi-prompts template.
		 *
		 * @param filename template file name (e.g. initial.md)
		 * @return loaded template
		 */
		public OLLMchat.Prompt.Template load_prompt(string filename) throws GLib.Error
		{
			var tpl = new OLLMchat.Prompt.Template(filename) {
				source = "resource:///",
				base_dir = "pi-prompts"
			};
			tpl.load();
			return tpl;
		}

		/**
		 * Loads AGENTS.md / CLAUDE.md for the system prompt (uncapped).
		 *
		 * Order: ''~/.local/share/ollmchat/AGENTS.md'', then parent dirs from
		 * outermost under ''$HOME'' to project root. Empty string when nothing
		 * found.
		 *
		 * @param project_path active project path (may be empty)
		 * @return markdown block for ''{agents_md}'', or empty
		 */
		public string build_agents_md(string project_path)
		{
			var paths = new Gee.ArrayList<string>();
			var home = GLib.Environment.get_home_dir();
			var project = project_path.strip();
			if (project != "") {
				this.collect_agents(project, home, paths);
			}

			var global_path = GLib.Path.build_filename(
				GLib.Environment.get_user_data_dir(), "ollmchat", "AGENTS.md");
			if (GLib.FileUtils.test(global_path, GLib.FileTest.EXISTS)) {
				paths.insert(0, global_path);
			}

			string[] blocks = {};
			foreach (var path in paths) {
				try {
					uint8[] raw;
					string etag;
					GLib.File.new_for_path(path).load_contents(null, out raw, out etag);
					blocks += "<project_instructions path=\"" + path + "\">\n"
						+ (string) raw + "\n</project_instructions>";
				} catch (GLib.Error e) {
				}
			}
			if (blocks.length == 0) {
				return "";
			}
			return "<project_context>\n\n"
				+ "Project-specific instructions and guidelines:\n\n"
				+ string.joinv("\n\n", blocks) + "\n\n"
				+ "</project_context>\n";
		}

		/**
		 * Recursively collect context-file paths from ''dir'' up toward ''home''.
		 *
		 * Prefers ''AGENTS.md'', else ''CLAUDE.md''. Inserts at the front
		 * (outer-to-inner). Recurses only while the parent is ''home'' or under
		 * ''home''.
		 *
		 * @param dir directory to scan
		 * @param home do not walk to a parent outside this directory
		 * @param paths collected absolute file paths
		 */
		private void collect_agents(string dir, string home, Gee.ArrayList<string> paths)
		{
			var bare = dir;
			if (bare.has_suffix(GLib.Path.DIR_SEPARATOR_S)) {
				bare = bare.substring(0, bare.length - GLib.Path.DIR_SEPARATOR_S.length);
			}
			var prefix = bare + GLib.Path.DIR_SEPARATOR_S;
			if (GLib.FileUtils.test(prefix + "AGENTS.md", GLib.FileTest.EXISTS)) {
				paths.insert(0, prefix + "AGENTS.md");
			} else if (GLib.FileUtils.test(prefix + "CLAUDE.md", GLib.FileTest.EXISTS)) {
				paths.insert(0, prefix + "CLAUDE.md");
			}
			var parent = GLib.Path.get_dirname(bare);
			if (parent == bare) {
				return;
			}
			if (parent != home && !parent.has_prefix(home + GLib.Path.DIR_SEPARATOR_S)) {
				return;
			}
			this.collect_agents(parent, home, paths);
		}

		/**
		 * Date, OS, and optional current editor file for the system prompt
		 * (project root is presented as ''{cwd}'').
		 *
		 * @return markdown bullet list
		 */
		public string build_environment()
		{
			var ret = "- **Date** - `" + new GLib.DateTime.now_local().format("%Y-%m-%d") + "`";
			var os_info = GLib.Environment.get_os_info("PRETTY_NAME");
			ret += "\n- **OS** - `" + (os_info != null && os_info != "" ? os_info : this.get_os_version()) + "`";
			if (this.project_manager.active_file != null) {
				ret += "\n- **Current file** - `" + this.project_manager.active_file.path + "`";
			}
			return ret;
		}

		public override async void activate(GLib.Object window)
		{
			var ui = (OLLMchat.ChatDesktopInterface) window;
			if (this.widget == null) {
				this.widget = new OLLMcoder.CoderView(
					this.project_manager, this.form);
				ui.notification(new OLLMrpc.Notification() {
					method = "client.project.load_start",
				});
				try {
					var win_cfg = ui.window_config();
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
				GLib.critical ("initialize Agent Pi widget: %s", e.message);
				if (e.code == (int) OLLMrpc.RpcErrorCode.NOT_CONNECTED) {
					ui.notification (new OLLMrpc.Notification () {
						method = "client.filesd.unreachable",
						id = e.code
					});
				}
				if (e.code != (int) OLLMrpc.RpcErrorCode.NOT_CONNECTED) {
					ui.notification (new OLLMrpc.Notification () {
						method = "Alert.show",
						message = "Could not load projects: " + e.message
					});
				}
			} finally {
					ui.notification(new OLLMrpc.Notification() {
						method = "client.project.load_end",
					});
				}
			}
			var widget_id = this.name + "-widget";
			this.widget.name = widget_id;
			var tabs = (Adw.ViewStack) ui.tab_view();
			if (tabs.get_child_by_name(widget_id) == null) {
				tabs.add_named(this.widget, widget_id);
			}
			this.widget.visible = true;
			tabs.set_visible_child_name(widget_id);
			var coder = ui.session_agent() as Agent;
			if (coder == null) {
				return;
			}
			var queue = ui.chat_message_queue();
			queue.items = coder.session.queued_messages;
			queue.can_queue(true);
			coder.message_queue = queue;
		}

		public override async void deactivate(GLib.Object window)
		{
			var ui = (OLLMchat.ChatDesktopInterface) window;
			ui.chat_message_queue().can_queue(false);
		}
	}
}
