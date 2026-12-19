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

namespace OLLMchatGtk
{
	/**
	 * Chat model picker: closed face plus the model popover.
	 *
	 * {@link ChatBar} places this beside the tool toggles. The popover
	 * filters {@link OLLMchat.Settings.ConnectionModels} by connection
	 * and search text. Desktop focuses search when the popover opens.
	 * Android keeps search behind a button so the keyboard stays down.
	 *
	 * == Example ==
	 *
	 * {{{
	 * var models = new ModelPopover(manager);
	 * chat_bar.append(models);
	 * models.init_models();
	 * }}}
	 *
	 * @since 1.0
	 */
	public class ModelPopover : Gtk.Box
	{
		private Gtk.MenuButton button;
		private Gtk.Popover popup;
		private Gtk.ListBox list;
		private Gtk.DropDown connection_dropdown;
		private Gtk.SearchEntry search_entry;
		private Gtk.CustomFilter filter;
		private Gtk.Box face;
		private Gtk.Image tools;
		private Gtk.Image thinking;
		private Gtk.Label label;
#if ANDROID
		private Gtk.Button search_button;
		private Gtk.Box search_row;
#endif
		private OLLMchatGtk.List.SortedList<OLLMchat.Settings.ModelUsage> sorted_models;
		private OLLMchat.History.Manager manager;

		/**
		 * Build the closed model face. Call {@link init_models} after
		 * {@link OLLMchat.History.Manager.connection_models} is ready.
		 *
		 * @param manager History manager that owns the session and model store
		 */
		public ModelPopover(OLLMchat.History.Manager manager)
		{
			Object(orientation: Gtk.Orientation.HORIZONTAL, spacing: 0);
			this.manager = manager;
			this.visible = false;
			this.hexpand = false;
			this.tools = new Gtk.Image.from_icon_name("document-properties-symbolic") {
				visible = false,
				tooltip_text = "Supports tool calling"
			};
			this.thinking = new Gtk.Image.from_icon_name("weather-fog-symbolic") {
				visible = false,
				tooltip_text = "Supports thinking output"
			};
			this.label = new Gtk.Label("") {
				hexpand = true,
				halign = Gtk.Align.START,
				xalign = 0,
				ellipsize = Pango.EllipsizeMode.END,
				max_width_chars = 22
			};
			this.face = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 5);
			this.face.append(this.tools);
			this.face.append(this.thinking);
			this.face.append(this.label);
			this.button = new Gtk.MenuButton() {
				always_show_arrow = true,
				child = this.face
			};
			this.button.add_css_class("chat-bar-model");
			this.append(this.button);
		}

		/**
		 * Bind the model list, connection combo, and search field.
		 *
		 * Call once from {@link ChatBar.init_models}.
		 */
		public void init_models()
		{
			this.manager.connection_models.items_changed.connect((position, removed, added) => {
				this.visible = this.manager.connection_models.get_n_items() > 0;
			});
			this.connection_dropdown = new Gtk.DropDown(this.manager.config.connections, null) {
				vexpand = false,
				valign = Gtk.Align.CENTER
			};
			this.connection_dropdown.expression = new Gtk.PropertyExpression(
				typeof(OLLMchat.Settings.Connection), null, "name");
			this.connection_dropdown.selected = this.manager.config.connections.default_index;
			this.search_entry = new Gtk.SearchEntry() {
				placeholder_text = "Search Models",
				hexpand = true
			};
			this.filter = new Gtk.CustomFilter((item) => {
				var usage = (OLLMchat.Settings.ModelUsage) item;
				if (usage.model.has_prefix("ollmchat-temp/")) {
					return false;
				}
				var selected = this.connection_dropdown.selected_item as OLLMchat.Settings.Connection;
				if (selected != null && usage.connection != selected.url) {
					return false;
				}
				var needle = this.search_entry.text.down().strip();
				if (needle == "") {
					return true;
				}
				return usage.display_name_with_size().down().contains(needle) || usage.model.down().contains(needle);
			});
			this.sorted_models = new OLLMchatGtk.List.SortedList<OLLMchat.Settings.ModelUsage>(
				this.manager.connection_models,
				new OLLMchatGtk.List.ModelUsageSort(),
				this.filter
			);
			this.list = new Gtk.ListBox() {
				selection_mode = Gtk.SelectionMode.NONE,
				activate_on_single_click = true,
				can_focus = false
			};
			this.list.bind_model(this.sorted_models, (item) => {
				var model_usage = (OLLMchat.Settings.ModelUsage) item;
				var box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 5) {
					margin_start = 5,
					margin_end = 5
				};
				var tools_icon = new Gtk.Image.from_icon_name("document-properties-symbolic") {
					visible = model_usage.model_obj != null && model_usage.model_obj.can_call,
					tooltip_text = "Supports tool calling"
				};
				var thinking_icon = new Gtk.Image.from_icon_name("weather-fog-symbolic") {
					visible = model_usage.model_obj != null && model_usage.model_obj.is_thinking,
					tooltip_text = "Supports thinking output"
				};
				box.append(tools_icon);
				box.append(thinking_icon);
				box.append(new Gtk.Label(model_usage.display_name_with_size()) {
					hexpand = true,
					halign = Gtk.Align.START,
					xalign = 0
				});
				box.set_data<OLLMchat.Settings.ModelUsage>("model_usage", model_usage);
				return box;
			});
			this.list.set_placeholder(new Gtk.Label("No models") {
				xalign = 0,
				halign = Gtk.Align.START,
				margin_start = 12,
				margin_top = 8,
				margin_bottom = 8,
				css_classes = { "dim-label" }
			});
			var popup_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
#if ANDROID
			popup_box.append(new Gtk.Label("Models") {
				xalign = 0,
				margin_start = 12,
				margin_end = 12,
				margin_top = 8,
				margin_bottom = 4,
				css_classes = { "title-2" }
			});
#endif
			popup_box.append(new Gtk.ScrolledWindow() {
				child = this.list,
				hexpand = true,
				vexpand = true,
				min_content_width = 280,
				min_content_height = 200,
				max_content_height = 400,
				propagate_natural_height = true,
				hscrollbar_policy = Gtk.PolicyType.NEVER
			});
#if ANDROID
			this.search_entry.can_focus = false;
			this.search_entry.focus_on_click = false;
			this.search_row = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0) {
				visible = false,
				margin_start = 8,
				margin_end = 8,
				margin_top = 4,
				margin_bottom = 4
			};
			this.search_row.append(this.search_entry);
			popup_box.append(this.search_row);
			this.search_button = new Gtk.Button.from_icon_name("system-search-symbolic") {
				tooltip_text = "Search",
				valign = Gtk.Align.CENTER
			};
			this.connection_dropdown.hexpand = true;
			var bottom = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6) {
				margin_start = 8,
				margin_end = 8,
				margin_top = 4,
				margin_bottom = 8
			};
			bottom.append(this.search_button);
			bottom.append(this.connection_dropdown);
			popup_box.append(bottom);
			this.search_button.clicked.connect(() => {
				this.search_row.visible = true;
				this.search_entry.can_focus = true;
				this.search_entry.focus_on_click = true;
				var child = this.search_entry.get_first_child();
				while (child != null) {
					child.can_focus = true;
					child.focus_on_click = true;
					child = child.get_next_sibling();
				}
				this.search_entry.grab_focus();
			});
#else
			var bottom = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6) {
				margin_start = 8,
				margin_end = 8,
				margin_top = 4,
				margin_bottom = 8
			};
			bottom.append(this.connection_dropdown);
			bottom.append(this.search_entry);
			popup_box.append(bottom);
#endif
			this.popup = new Gtk.Popover() {
				child = popup_box
			};
			this.popup.set_offset(0, 10);
			this.button.popover = this.popup;
			this.connection_dropdown.notify["selected"].connect(() => {
				this.filter.changed(Gtk.FilterChange.DIFFERENT);
			});
			this.search_entry.changed.connect(() => {
				this.filter.changed(Gtk.FilterChange.DIFFERENT);
			});
			this.list.row_activated.connect((line) => {
				var model_usage = line.get_child().get_data<OLLMchat.Settings.ModelUsage>("model_usage");
				if (model_usage.model_obj == null) {
					return;
				}
				this.manager.session.activate_model(model_usage);
				this.manager.default_model_usage.connection = model_usage.connection;
				this.manager.default_model_usage.model = model_usage.model;
				this.manager.default_model_usage.options = model_usage.options.clone();
				this.manager.config.save();
				this.button.popdown();
				this.sync_models.begin();
			});
			this.popup.show.connect(() => {
				this.search_entry.text = "";
				this.connection_dropdown.selected = this.manager.config.connections.default_index;
				this.filter.changed(Gtk.FilterChange.DIFFERENT);
#if ANDROID
				this.search_row.visible = false;
				this.search_entry.can_focus = false;
				this.search_entry.focus_on_click = false;
				var search_inner = this.search_entry.get_first_child();
				while (search_inner != null) {
					search_inner.can_focus = false;
					search_inner.focus_on_click = false;
					search_inner = search_inner.get_next_sibling();
				}
#else
				Idle.add(() => {
					this.search_entry.grab_focus();
					this.search_entry.set_position(-1);
					return false;
				});
#endif
			});
			this.manager.session_activated.connect((session) => {
				if (this.manager.connection_models.get_n_items() == 0) {
					return;
				}
				Idle.add(() => {
					this.sync_models.begin();
					return false;
				});
			});
			if (this.manager.connection_models.get_n_items() > 0) {
				Idle.add(() => {
					this.sync_models.begin();
					return false;
				});
			}
		}

		/**
		 * Refresh the closed face from the active session model.
		 */
		public async void sync_models()
		{
			if (this.manager.session == null) {
				return;
			}

			var usage = this.manager.connection_models.find_model(
				this.manager.session.model_usage.connection,
				this.manager.session.model_usage.model);
			if (usage == null) {
				usage = this.manager.session.model_usage;
			}
			this.label.label = usage.display_name_with_size();
			this.label.tooltip_text = usage.display_name_with_size();
			this.tools.visible = usage.model_obj != null && usage.model_obj.can_call;
			this.thinking.visible = usage.model_obj != null && usage.model_obj.is_thinking;
			this.visible = this.manager.connection_models.get_n_items() > 0;
		}
	}
}
