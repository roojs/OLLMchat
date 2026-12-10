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

namespace OLLMcoder.Skill
{
	/**
	 * Lightweight factory: creates Manager and Runner only. Message building lives in Runner.
	 */
	public class Factory : OLLMchat.Agent.Factory
	{
		public override string name { get; protected set; default = "skill-runner"; }
		public override bool has_editor { get; protected set; default = true; }
		public override string title { get; protected set; default = "Skills Agent"; }
		public override string long_title { get; protected set; default = "Runs multi-step skills and structured task workflows."; }

		public OLLMfiles.ProjectManager project_manager { get; private set; }
		public Manager skill_manager { get; private set; }
		public string skill_name { get; private set; }

		private OLLMcoder.Form form;
		private OLLMcoder.CoderView? widget = null;
		private OLLMcoder.Task.ProgressView? progress_view = null;
		/**
		 * Set after {@link #initialize_widget} completes its first run (including
		 * after a caught error) so project/SourceView state loads once per
		 * factory.
		 */
		private bool done_init = false;

		/**
		 * Build the skill factory for one application layout.
		 *
		 * @param project_manager Shared project and file manager
		 * @param skills_directories Directories containing skills
		 * @param form Layout selected by the application
		 * @param skill_name Initial skill name, or empty for task creator
		 */
		public Factory(
			OLLMfiles.ProjectManager project_manager,
			Gee.ArrayList<string> skills_directories,
			OLLMcoder.Form form,
			string skill_name = ""
		) {
			this.project_manager = project_manager;
			this.form = form;
			this.skill_manager = new Manager(skills_directories);
			this.skill_name = skill_name != "" ? skill_name : "task_creator";
		}

		/** Returns active file; ensures buffer exists so caller can call contents(). */
		public OLLMfiles.File? current_file()
		{
			var file = this.project_manager.active_file;
			if (file == null) {
				return null;
			}
			this.project_manager.buffer_provider.create_buffer(file);
			return file;
		}

		public override OLLMchat.Agent.Base create_agent(OLLMchat.History.SessionBase session)
		{
			return new Runner(this, session);
		}

		/**
		 * Shows the Skills agent UI: progress strip, SourceView tab, and pane
		 * sizing.
		 *
		 * On first activation, binds {@link Task.ProgressView} to
		 * {@link OLLMcoder.Task.ProgressList} on the session runner before
		 * {@link #initialize_widget} runs so session restore can update the
		 * progress model while project state loads asynchronously.
		 *
		 * @param window main window implementing {@link OLLMchat.ChatDesktopInterface}
		 */
		public override async void activate(GLib.Object window)
		{
			var host = (OLLMchat.ChatDesktopInterface) window;
			if (this.widget == null) {
				this.progress_view = new OLLMcoder.Task.ProgressView();
				((Gtk.Box) host.above_input_widget()).append(this.progress_view);
				this.widget = new OLLMcoder.CoderView(
					this.project_manager, this.form);
			}
			this.progress_view.set_runner(
				(OLLMcoder.Skill.Runner) host.session_agent());
			this.progress_view.window = host;
			yield this.initialize_widget(host);
			var widget_id = this.name + "-widget";
			this.widget.name = widget_id;
			var tabs = (Adw.ViewStack) host.tab_view();
			if (tabs.get_child_by_name(widget_id) == null) {
				tabs.add_named(this.widget, widget_id);
			}
			this.widget.visible = true;
			tabs.set_visible_child_name(widget_id);
			this.progress_view.visible = true;
		}

		public override async void deactivate(GLib.Object window)
		{
			this.progress_view.visible = false;
		}

		/**
		 * Loads project list and active project state for the SourceView manager.
		 * Only the first completed attempt runs the DB restore; later calls return
		 * immediately.
		 */
		private async void initialize_widget(OLLMchat.ChatDesktopInterface host)
		{
			if (this.done_init) {
				return;
			}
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
				GLib.critical ("initialize Skills Agent widget: %s", e.message);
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
			this.done_init = true;
		}
	}
}
