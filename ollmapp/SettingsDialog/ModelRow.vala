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

namespace OLLMapp.SettingsDialog
{
	/**
	 * Model row widget that extends Adw.ExpanderRow.
	 * 
	 * Stores the model object and options data, handles expansion/collapse
	 * and option editing using a shared Options widget that gets reparented.
	 * 
	 * @since 1.0
	 */
	public class ModelRow : Adw.ExpanderRow
	{
		/**
		 * The model object from the connection.
		 */
		public OLLMchat.Response.Model model { get; construct; }

		/**
		 * The connection this model belongs to.
		 */
		public OLLMchat.Settings.Connection connection { get; construct; }

		/**
		 * The model's options (can be modified).
		 */
		public OLLMchat.Call.Options options { get; private set; }

		public ModelsPage models_page { get; construct; }
		private bool is_expanding = false;
		private Rows.Options? options_widget = null;

		/**
		 * Creates a new ModelRow.
		 * 
		 * @param model The model object
		 * @param connection The connection object
		 * @param options Initial options (will be cloned)
		 * @param models_page Parent ModelsPage containing the shared options widget
		 */
		public ModelRow( 
			OLLMchat.Response.Model model,
			OLLMchat.Settings.Connection connection,
			OLLMchat.Call.Options options,
			ModelsPage models_page
		)
		{
			Object(
				model: model,
				connection: connection,
				models_page: models_page,
				title: model.display_name,
				subtitle: model.subtitle_markup
			);
			this.options = options.clone();

			// Connect expand/collapse signal
			this.notify["expanded"].connect(() => {
				if (this.expanded) {
					this.expand();
				} else {
					this.collapse();
				}
			});
		}

		/**
		 * Loads options from config into this model row (called when refreshing).
		 * 
		 * @param new_options New options to load
		 */
		public void load_options(OLLMchat.Call.Options new_options)
		{
			this.options = new_options.clone();
			// Update widget values if currently expanded
			if (this.expanded) {
				this.load_defaults();
			}
		}


		/**
		 * Called when the row is expanded. Collapses others, then waits for collapse
		 * to settle before doing expand setup (options widget, load_defaults, scroll).
		 */
		private void expand()
		{
			if (this.is_expanding) {
				return;
			}
			this.is_expanding = true;

			foreach (var row in this.models_page.model_rows.values) {
				if (row != this && row.expanded) {
					row.collapse();
				}
			}

			this.models_page.scroll_to(this);
			this.expand_when_collapse_stable();
		}

		/**
		 * Schedules expand setup once the list height has been stable for 2 frames
		 * (i.e. other rows' collapse animations have finished).
		 */
		private void expand_when_collapse_stable()
		{
			var list = this.get_parent();
			var last_height = -1;
			var stable_count = 0;
			list.add_tick_callback((widget, frame_clock) => {
				Gdk.Rectangle alloc;
				widget.get_allocation(out alloc);
				var h = alloc.height;

				if (h != last_height) {
					last_height = h;
					stable_count = 0;
					return true;
				}
				stable_count++;
				if (stable_count < 2) {
					return true;
				}
				this.models_page.scroll_to(this);
				this.expand_phase2();
				return false;
			});
		}

		/**
		 * Runs after collapse has settled: create options if needed, load defaults, scroll to row.
		 */
		private void expand_phase2()
		{
			if (this.options_widget != null) {
				this.load_defaults();
				this.scroll_when_height_stable();
				this.is_expanding = false;
				return;
			}

			var dummy_config = new OLLMchat.Settings.ModelUsage() {
				options = this.options,
				connection = this.connection.url,
				model_obj = this.model
			};
			var dummy_pspec = dummy_config.get_class().find_property("options");
			this.options_widget = new Rows.Options(this.models_page.dialog, dummy_pspec, dummy_config);

			foreach (var row in this.options_widget.rows) {
				this.add_row(row);
			}

			if (this.connection.ollama_native != 1) {
				this.load_defaults();
				this.scroll_when_height_stable();
				this.is_expanding = false;
				return;
			}

			var remove_btn = new Gtk.Button.with_label("Remove model from server") {
				css_classes = { "destructive-action" },
				vexpand = false,
				valign = Gtk.Align.CENTER
			};
			var remove_row = new Adw.ActionRow();
			remove_row.add_suffix(remove_btn);
			remove_row.set_activatable_widget(remove_btn);
			this.add_row(remove_row);

			remove_btn.clicked.connect(() => {
				this.confirm_and_delete.begin();
			});

			this.load_defaults();
			this.scroll_when_height_stable();
			this.is_expanding = false;
		}

		/**
		 * Schedules a scroll once this row’s height has been stable for 2 frames
		 * (i.e. expand animation has finished). Measures allocated height each frame.
		 */
		private void scroll_when_height_stable()
		{
			var last_height = -1;
			var stable_count = 0;
			this.add_tick_callback((widget, frame_clock) => {
				Gdk.Rectangle alloc;
				widget.get_allocation(out alloc);
				var h = alloc.height;

				if (h != last_height) {
					last_height = h;
					stable_count = 0;
					return true;
				}
				stable_count++;
				if (stable_count < 2) {
					return true;
				}
				this.models_page.scroll_to(this);
				return false;
			});
		}
		
		/**
		 * Loads default values from model.options and then loads options.
		 */
		private void load_defaults()
		{
			// Use model.options for default values (automatically filled from parameters)
			foreach (var row in this.options_widget.rows) {
				// Convert underscore to hyphen for GObject property name
				var property_name = row.pspec.get_name().replace("_", "-");
				
				// Load user's options first
				row.load_options(this.options);
				
				// Then check if model has a default value and set it if user option is unset
				// Use switch case on property name (with hyphens - Vala uses hyphens for GObject)
				switch (property_name) {
					// Integer properties (-1 = unset)
					case "seed":
					case "top-k":
					case "num-predict":
					case "num-ctx":
					case "repeat-last-n":
						Value model_value = Value(typeof(int));
						((GLib.Object)this.model.options).get_property(property_name, ref model_value);
						var int_val = model_value.get_int();
						if (int_val != -1) {
							row.set_model_value(model_value);
						}
						break;
					
					// Double properties
					case "temperature":
					case "top-p":
					case "min-p":
					case "typical-p":
					case "repeat-penalty":
					case "presence-penalty":
					case "frequency-penalty":
						Value model_value = Value(typeof(double));
						((GLib.Object)this.model.options).get_property(property_name, ref model_value);
						var double_val = model_value.get_double();
						if (double_val != -1.0) {
							row.set_model_value(model_value);
						}
						break;
					
					default:
						break;
				}
			}
		}

		/**
		 * Called when the row is collapsed - saves options and reparents widget back.
		 * Can be called externally when another row expands.
		 */
		internal void collapse()
		{
			// Recursion guard - prevent re-entry
			if (this.is_expanding) {
				return;
			}
			this.is_expanding = true;

			// Only save if widget exists (meaning row was expanded and has options to save)
			// Note: When user manually collapses, expanded is already false, so we check widget instead
			if (this.options_widget == null) {
				this.is_expanding = false;
				return;
			}

			// Save options from widget
			this.options_widget.save_options(this.options);

			// Set expanded property to false to keep UI in sync
			// (This will trigger the signal handler, but the early return prevents recursion)
			this.expanded = false;
			
			// Save options to config - ModelsPage.save_options() will check if options
			// have non-default values and only save to config if they do
			this.models_page.save_options(this.model.name, this.options);
			
			this.is_expanding = false;
		}

		private async void confirm_and_delete()
		{
			var message = "Are you sure you want to delete '%s'? This will permanently remove the model from the server. Models are large files and re-downloading them may take a significant amount of time. Only delete if you're certain or running low on disk space.".printf(this.model.name);
			var dialog = new Adw.AlertDialog("Delete Model?", message);
			dialog.add_response("cancel", "Cancel");
			dialog.add_response("delete", "Delete");
			dialog.set_response_appearance("delete", Adw.ResponseAppearance.DESTRUCTIVE);

			var response = yield dialog.choose(this.models_page.dialog, null);
			if (response != "delete") {
				return;
			}

			this.expanded = false;
			this.sensitive = false;
			try {
				var delete_call = new OLLMchat.Call.Delete(this.connection, this.model.name);
				yield delete_call.exec_delete();
				yield this.models_page.connection_models.refresh();
			} catch (GLib.Error e) {
				this.sensitive = true;
				var err_dialog = new Adw.AlertDialog("Delete failed", e.message);
				err_dialog.add_response("ok", "OK");
				yield err_dialog.choose(this.models_page.dialog, null);
			}
		}
	}
}

