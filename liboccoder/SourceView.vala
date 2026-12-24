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
		 * Editor buffer, gutter, diff, and review bar for the test app.
		 *
		 * Project and file selection stay on {@link CoderView}. This editor
		 * emits {@link file_changed} when the open file changes. It does not
		 * open projects or build a project dropdown.
		 * Manages buffer switching, language detection, and state persistence.
		 * 
		 * FIXME: Error handling and user interaction
		 * ===========================================
		 * Currently, many operations that can fail (file reading, database operations, etc.)
		 * silently fail or only log warnings. We need proper error handling with user
		 * interaction (dialogs, notifications) for:
		 * - File read/write failures
		 * - Database operation failures
		 * - File system errors
		 * - Buffer modification conflicts
		 * - Session restoration failures
		 * 
		 * Operations like refresh_file(), restore_active_state(), and file loading should
		 * provide user feedback and allow recovery/retry options.
		 */
	public class SourceView : Gtk.Box
		{
			public OLLMfiles.ProjectManager manager { get; private set; }
			/**
			 * Save the open file. Packed by {@link CoderView} on the
			 * top header, next to the file name. Disabled until a file
			 * is open.
			 */
			public Gtk.Button save_button { get; private set; }
			private OLLMcoder.Diff.ReviewBar review_bar;
			private Gtk.TextTagTable diff_tag_table {
					 get; set; default = new Gtk.TextTagTable(); 
			}
			private GtkSource.Buffer? diff_buffer = null;
			private GtkSource.Buffer? pre_diff_buffer = null;
			private Gee.ArrayList<int> diff_baseline {  get; set; default = new Gee.ArrayList<int>(); }
			private Gee.ArrayList<int> diff_remove_at { get; set; default = new Gee.ArrayList<int>(); }
			private Gee.ArrayList<int> diff_remove_n { get; set; default = new Gee.ArrayList<int>(); }
			private GtkSource.GutterRendererText baseline_gutter {
				get; set; default = new GtkSource.GutterRendererText();
			}
			private bool diff_active = false;
			public GtkSource.View source_view { get; private set; }
			/**
			 * Current change view. Constructed with the editor
			 * buffer. Starts empty. The secondary view is only
			 * the return from {@link ChangeView.proposal}.
			 */
			private ChangeView change_view;
			private Gtk.ScrolledWindow scrolled_window;
			private Gtk.Label deleted_banner;
			private Gtk.CssProvider font_css { get; set; default = new Gtk.CssProvider(); }
			private double source_font_px = 14;
			private double pinch_origin = 14;
			// ANDROID ONLY
			private Adw.ToastOverlay phone_toast;
			private Gtk.GestureLongPress phone_hold;
			private Gtk.GestureClick phone_tap;
			private bool phone_watch = false;
		
			/**
			* Timeout source for debouncing scroll position saves.
			*/
			private uint scroll_save_timeout_id = 0;

			/**
			 * Id of the pause that writes the open file after
			 * editing stops. Green lines and unchanged lines are
			 * that file. Each keystroke resets the pause. Zero
			 * while no pause is waiting.
			 */
			private uint save_timeout_id = 0;

			/**
			 * Currently active file.
			 */
			public OLLMfiles.File? current_file { get; private set; default = null; }

			/**
			 * Pending review rows from the last refresh, keyed by path.
			 *
			 * Same rows as {@link OLLMfiles.ReviewFiles.file_map}. A
			 * row that leaves was just reviewed. A row that arrives
			 * while {@link follow_new_change} is set is a new chat write.
			 */
			private Gee.HashMap<string, OLLMfiles.FileWithHistory> pending_files {
				get; set; default = new Gee.HashMap<string, OLLMfiles.FileWithHistory>();
			}

			/**
			 * The next refresh came from a change notification.
			 */
			private bool follow_new_change = false;

			/**
			 * True while {@link open_file} is running. A nested
			 * ''review_files.refreshed'' must not start a second
			 * {@link show_pending_diff} beside the open path.
			 */
			private bool opening_file = false;

			/**
			 * Bumped at each {@link show_pending_diff} entry. Yields
			 * abandon when a newer paint started (avoids read without apply).
			 */
			private ulong pending_paint_serial = 0;

			/**
			 * Emitted when opening a file starts.
			 *
			 * {@link CoderView} shows the loading overlay here. The
			 * file read and the markdown render both run after this.
			 */
			public signal void file_opening();

			/**
			 * Emitted when the open file changes.
			 *
			 * {@link CoderView} owns project and file selection and listens
			 * here. The editor does not activate a project.
			 *
			 * @param file File now shown
			 */
			public signal void file_changed(OLLMfiles.File file);

			/**
			 * Emitted for Ctrl+F.
			 */
			public signal void find();

			/**
			 * Emitted for Ctrl+G.
			 *
			 * @param back true for Ctrl+Shift+G
			 */
			public signal void find_again(bool back);

			/**
			 * Current buffer.
			 */
			public GtkSource.Buffer? current_buffer {
				get { return this.source_view.buffer as GtkSource.Buffer; }
			}
		
			/**
			 * Signal handler ID for delete_id notification on current file.
			 * Used to disconnect the handler when switching files.
			 */
			private ulong? delete_id_handler_id = null;
		
			/**
			 * Constructor.
			 * 
			 * @param manager The ProjectManager instance (required)
			 */
			public SourceView(OLLMfiles.ProjectManager manager)
			{
				Object(orientation: Gtk.Orientation.VERTICAL);
				this.manager = manager;
			
				this.manager.notification.connect((notif) => {
					if (notif.method != "event.project.invalidate_cache"
						|| this.manager.active_project == null
						|| notif.message != this.manager.active_project.path) {
						return;
					}
					if (this.review_bar.bulk_hold) {
						return;
					}
					if (this.review_bar.decision_hold) {
						this.review_bar.decision_refresh_pending = true;
						return;
					}
					this.follow_new_change = true;
					this.manager.review_files.refresh.begin();
					if (this.current_file == null) {
						return;
					}
					var file = this.current_file;
					file.check_changed.begin((obj, res) => {
						if (file.check_changed.end(res) == OLLMfiles.FileUpdateStatus.NO_CHANGE
							|| this.current_file != file
							|| (this.source_view.buffer as GtkSource.Buffer).get_modified()) {
							return;
						}
						if (file.writing_live) {
							return;
						}
						this.show_pending_diff.begin(file);
					});
				});

				this.manager.file_writing.connect((file) => {
					if (this.current_file != null) {
						return;
					}
					this.open_file.begin(file);
				});
				this.manager.file_staged.connect((file) => {
					if (this.current_file != file) {
						return;
					}
					if (this.review_bar.decision_hold) {
						this.review_bar.decision_staged_file = file;
						return;
					}
					this.apply_staged_edits.begin(file);
				});
			
				this.save_button = new Gtk.Button.from_icon_name("media-floppy") {
					tooltip_text = "Save file",
					hexpand = false,
					sensitive = false
				};
				this.save_button.clicked.connect(() => {
					this.save_file.begin();
				});

				this.manager.review_files.refreshed.connect(() => {
					if (this.review_bar.bulk_hold) {
						return;
					}
					if (this.review_bar.decision_hold) {
						this.review_bar.decision_refresh_pending = true;
						return;
					}
					var rows = new Gee.ArrayList<OLLMfiles.FileWithHistory>();
					rows.add_all(this.manager.review_files.file_map.values);
					var previous = this.pending_files;
					var now = new Gee.HashMap<string, OLLMfiles.FileWithHistory>();
					var arrived_path = "";
					var arrived_id = (int64) 0;
					foreach (var row in rows) {
						now.set(row.path, row);
						if (!this.follow_new_change || previous.has_key(row.path)) {
							continue;
						}
						if (arrived_path != "" && row.approve_id <= arrived_id) {
							continue;
						}
						arrived_path = row.path;
						arrived_id = row.approve_id;
					}
					this.follow_new_change = false;
					this.pending_files = now;
					var bar_was_visible = this.review_bar.visible;
					this.review_bar.sync_pending(rows, this.current_file);
					if (arrived_path != "" && this.current_file == null) {
						this.open_pending_path(arrived_path);
						return;
					}
					if (arrived_path != "" && !bar_was_visible && this.review_bar.visible) {
						this.manager.notification(new OLLMrpc.Notification() {
							method = "Toast.show",
							message = "A new change arrived"
						});
					}
					if (this.current_file != null && now.has_key(this.current_file.path)) {
						if (!this.opening_file) {
							this.show_pending_diff.begin(this.current_file);
						}
						return;
					}
					if (this.current_file != null && previous.has_key(this.current_file.path)) {
						var chunk_closed = this.review_bar.parts.size > 0;
						if (chunk_closed) {
							foreach (var part in this.review_bar.parts) {
								if (part.accepted == 0) {
									chunk_closed = false;
									break;
								}
							}
						}
						if (chunk_closed) {
							if (this.diff_active) {
								this.clear_diff();
							}
							var proposal = this.change_view.proposal(
								this.current_file, this.review_bar.parts);
							this.change_view.apply(proposal);
							(this.source_view.buffer as GtkSource.Buffer).set_modified(false);
							this.review_bar.update_diff(
								this.review_bar.parts, this.review_bar.file_index);
							return;
						}
						if (!this.opening_file) {
							this.show_pending_diff.begin(this.current_file);
						}
						return;
					}
					if (this.review_bar.queue.size < 1) {
						return;
					}
					if (this.current_file == null ||
						this.current_file.path != this.review_bar.queue.get(this.review_bar.file_index).path) {
						return;
					}
					var row = this.review_bar.queue.get(this.review_bar.file_index);
					var editor = this.current_file;
					this.manager.rpc.call.begin(new OLLMrpc.Request() {
						method = "FileHistory.parts",
						args = OLLMrpc.args("xb", row.id, true)
					}, (obj, res) => {
						OLLMrpc.Response response;
						try {
							response = this.manager.rpc.call.end(res);
						} catch (GLib.Error e) {
							GLib.warning("Failed to load diff parts for %s: %s", row.path, e.message);
							return;
						}
						if (this.current_file != editor) {
							return;
						}
						if (response.error != null) {
							GLib.warning("Failed to load diff parts for %s: %s",
								row.path, response.error.message);
							return;
						}
						if (response.retval.type() == GLib.Type.INVALID) {
							this.review_bar.update_diff(
								new Gee.ArrayList<OLLMfiles.FileDiffPart>(),
								this.review_bar.file_index);
							return;
						}
						this.review_bar.update_diff(
							(Gee.ArrayList<OLLMfiles.FileDiffPart>) response.retval.get_object(),
							this.review_bar.file_index);
					});
				});
			
				// Create ScrolledWindow for code editor
				this.scrolled_window = new Gtk.ScrolledWindow() {
					hexpand = true,
					vexpand = true
				};
			
				// Create SourceView
				this.source_view = new GtkSource.View() {
					editable = true,
					cursor_visible = true,
					show_line_numbers = true,
					highlight_current_line = true,
					show_line_marks = true,
					wrap_mode = Gtk.WrapMode.NONE,
					hexpand = true,
					vexpand = true
				};
				var editor_buffer = new GtkSource.Buffer(null);
				this.source_view.set_buffer(editor_buffer);
				this.change_view = new ChangeView(editor_buffer);
				// Add CSS class for monospace font styling
				this.source_view.add_css_class("source-view");
				this.font_css.load_from_string(".source-view { font-size: 14px; }");
				Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(),
					this.font_css, Gtk.STYLE_PROVIDER_PRIORITY_USER);
				var pinch = new Gtk.GestureZoom();
				pinch.propagation_phase = Gtk.PropagationPhase.CAPTURE;
				pinch.begin.connect((sequence) => {
					this.pinch_origin = this.source_font_px;
				});
				pinch.scale_changed.connect((scale) => {
					this.source_font_px = (this.pinch_origin * scale).clamp(8.0, 64.0);
					this.font_css.load_from_string(".source-view { font-size: %dpx; }".printf(
						(int) (this.source_font_px + 0.5)));
				});
				this.source_view.add_controller(pinch);
				var font_wheel = new Gtk.EventControllerScroll(
					Gtk.EventControllerScrollFlags.VERTICAL | Gtk.EventControllerScrollFlags.DISCRETE);
				font_wheel.propagation_phase = Gtk.PropagationPhase.CAPTURE;
				font_wheel.scroll.connect((dx, dy) => {
					if ((font_wheel.get_current_event_state() & Gdk.ModifierType.CONTROL_MASK) == 0 
						|| dy == 0) {
						return false;
					}
					this.source_font_px = (this.source_font_px - dy * 2).clamp(8.0, 64.0);
					this.font_css.load_from_string(".source-view { font-size: %dpx; }".printf(
						(int) (this.source_font_px + 0.5)));
					return true;
				});
				this.scrolled_window.add_controller(font_wheel);
				this.diff_tag_table.add(new Gtk.TextTag("diff-add") {
					paragraph_background_rgba = Gdk.RGBA() {
						red = 0.75f,
						green = 0.95f,
						blue = 0.75f,
						alpha = 1.0f
					}
				});
				this.diff_tag_table.add(new Gtk.TextTag("diff-remove") {
					paragraph_background_rgba = Gdk.RGBA() {
						red = 0.95f,
						green = 0.75f,
						blue = 0.75f,
						alpha = 1.0f
					},
					editable = false
				});
				var add_line = new GtkSource.MarkAttributes();
				add_line.set_background(Gdk.RGBA() {
					red = 0.75f,
					green = 0.95f,
					blue = 0.75f,
					alpha = 1.0f
				});
				this.source_view.set_mark_attributes("diff-add", add_line, 1);
				var remove_line = new GtkSource.MarkAttributes();
				remove_line.set_background(Gdk.RGBA() {
					red = 0.95f,
					green = 0.75f,
					blue = 0.75f,
					alpha = 1.0f
				});
				this.source_view.set_mark_attributes("diff-remove", remove_line, 1);
				var add_active_line = new GtkSource.MarkAttributes();
				add_active_line.set_background(Gdk.RGBA() {
					red = 0.75f,
					green = 0.95f,
					blue = 0.75f,
					alpha = 1.0f
				});
				this.source_view.set_mark_attributes("diff-add-active", add_active_line, 2);
				var remove_active_line = new GtkSource.MarkAttributes();
				remove_active_line.set_background(Gdk.RGBA() {
					red = 0.95f,
					green = 0.75f,
					blue = 0.75f,
					alpha = 1.0f
				});
				this.source_view.set_mark_attributes("diff-remove-active", remove_active_line, 2);
				this.baseline_gutter.xalign = 1.0f;
				this.baseline_gutter.xpad = 4;
				this.baseline_gutter.query_data.connect((lines, line) => {
					if (!this.diff_active || (int) line >= this.diff_baseline.size
						|| this.diff_baseline.get((int) line) <= 0) {
						this.baseline_gutter.set_text("", -1);
						return;
					}
					this.baseline_gutter.set_text(this.diff_baseline.get((int) line).to_string(), -1);
				});
				this.source_view.get_gutter(Gtk.TextWindowType.LEFT).insert(this.baseline_gutter, -40);
			
				// Enable whitespace display
				this.source_view.get_space_drawer().set_matrix(null);
				this.source_view.get_space_drawer().set_types_for_locations(
					GtkSource.SpaceLocationFlags.ALL,
					GtkSource.SpaceTypeFlags.ALL
				);
				this.source_view.get_space_drawer().set_enable_matrix(true);
				// Set tab width to 4 spaces (fixed)
				this.source_view.tab_width = 4;
			
				this.scrolled_window.set_child(this.source_view);
				// Hide sourceview initially until a file is opened
				this.scrolled_window.visible = false;
				this.review_bar = new OLLMcoder.Diff.ReviewBar(this);
				this.review_bar.visible = false;
				this.review_bar.responses(new Gee.ArrayList<OLLMcoder.Diff.ReviewResponse>());
				var editor_overlay = new Gtk.Overlay() {
					vexpand = true,
					hexpand = true,
				};
				editor_overlay.set_child(this.scrolled_window);
				editor_overlay.add_overlay(this.review_bar.review_overlay);
				this.deleted_banner = new Gtk.Label("This file was deleted") {
					visible = false,
					halign = Gtk.Align.CENTER,
					valign = Gtk.Align.CENTER,
					css_classes = { "oc-file-deleted-mask" },
				};
				editor_overlay.add_overlay(this.deleted_banner);
	#if ANDROID
				this.source_view.editable = false;
				this.source_view.cursor_visible = false;
				this.source_view.focus_on_click = false;
				this.source_view.focusable = false;
				this.source_view.can_focus = false;
				this.phone_toast = new Adw.ToastOverlay() {
					vexpand = true,
					hexpand = true
				};
				this.phone_toast.set_child(editor_overlay);
				this.append(this.phone_toast);
				this.phone_hold = new Gtk.GestureLongPress();
				this.phone_hold.propagation_phase = Gtk.PropagationPhase.CAPTURE;
				this.phone_hold.begin.connect((sequence) => {
					if (this.source_view.editable || this.diff_active ||
						this.deleted_banner.visible) {
						this.phone_hold.set_state(Gtk.EventSequenceState.DENIED);
						return;
					}
					if (this.current_file != null && this.current_file.delete_id > 0) {
						this.phone_hold.set_state(Gtk.EventSequenceState.DENIED);
					}
				});
				this.phone_hold.pressed.connect((x, y) => {
					if (this.source_view.editable || this.diff_active ||
						this.deleted_banner.visible) {
						return;
					}
					if (this.current_file != null && this.current_file.delete_id > 0) {
						return;
					}
					var bx = 0;
					var by = 0;
					this.source_view.window_to_buffer_coords(
						Gtk.TextWindowType.WIDGET, (int) x, (int) y, out bx, out by);
					Gtk.TextIter at;
					if (this.source_view.get_iter_at_location(out at, bx, by)) {
						this.source_view.buffer.place_cursor(at);
					}
					this.source_view.focusable = true;
					this.source_view.focus_on_click = true;
					this.source_view.can_focus = true;
					this.source_view.editable = true;
					this.source_view.cursor_visible = true;
					this.source_view.grab_focus();
				});
				this.source_view.add_controller(this.phone_hold);
				this.phone_tap = new Gtk.GestureClick();
				this.phone_tap.propagation_phase = Gtk.PropagationPhase.CAPTURE;
				this.phone_tap.begin.connect((sequence) => {
					if (!this.source_view.editable) {
						return;
					}
					this.phone_tap.set_state(Gtk.EventSequenceState.DENIED);
				});
				this.source_view.add_controller(this.phone_tap);
				this.map.connect(() => {
					if (this.source_view.editable || this.diff_active) {
						return;
					}
					if (this.current_file == null || this.current_file.delete_id > 0) {
						return;
					}
					this.phone_toast.add_toast(new Adw.Toast("Long hold to start editing") {
						timeout = 3
					});
				});
				this.map.connect(() => {
					if (this.phone_watch) {
						return;
					}
					this.phone_watch = true;
					var root = (Gtk.Widget) this.get_root();
					var watch = new Gtk.EventControllerLegacy();
					watch.propagation_phase = Gtk.PropagationPhase.BUBBLE;
					watch.event.connect((event) => {
						switch (event.get_event_type()) {
							case Gdk.EventType.BUTTON_RELEASE:
							case Gdk.EventType.TOUCH_END:
								break;

							default:
								return false;
						}
						if (!this.source_view.editable) {
							return false;
						}
						var x = 0.0;
						var y = 0.0;
						event.get_position(out x, out y);
						var picked = root.pick(x, y, Gtk.PickFlags.DEFAULT);
						for (var w = picked; w != null; w = w.get_parent()) {
							if (w == this.source_view || w == this.scrolled_window) {
								return false;
							}
						}
						this.source_view.editable = false;
						this.source_view.cursor_visible = false;
						this.source_view.focus_on_click = false;
						this.source_view.focusable = false;
						this.source_view.can_focus = false;
						((Gtk.Root) root).set_focus(null);
						this.phone_toast.add_toast(new Adw.Toast("View mode. Long hold to edit.") {
							timeout = 3
						});
						return false;
					});
					root.add_controller(watch);
				});
	#else
				this.append(editor_overlay);
	#endif
				this.append(this.review_bar);
				this.review_bar.file_index_changed.connect((index) => {
					if (index < 0 || index >= this.review_bar.queue.size) {
						return;
					}
					var path = this.review_bar.queue.get(index).path;
					if (this.current_file != null && this.current_file.path == path) {
						return;
					}
					var cached = this.manager.file_cache.get(path) as OLLMfiles.File;
					if (cached != null) {
						this.open_file.begin(cached);
						return;
					}
					if (this.manager.active_project == null) {
						return;
					}
					this.manager.active_project.fetch_file.begin(path, (obj, res) => {
						var file = this.manager.active_project.fetch_file.end(res);
						if (file == null) {
							return;
						}
						if (this.current_file != null && this.current_file.path == path) {
							return;
						}
						this.open_file.begin(file);
					});
				});
			
				// The server file is the green lines and the unchanged
				// lines. Two seconds after the last edit, write it.
				// The next writer on the server then reads this text.
				// Switching files or undoing the change drops the write.
				var source_buffer = this.source_view.buffer as GtkSource.Buffer;
				source_buffer.notify["modified"].connect(() => {
					if (this.current_file == null) {
						return;
					}
					this.current_file.is_unsaved = source_buffer.get_modified();
					if (!source_buffer.get_modified()) {
						return;
					}
					if (this.save_timeout_id != 0) {
						GLib.Source.remove(this.save_timeout_id);
					}
					var file = this.current_file;
					this.save_timeout_id = GLib.Timeout.add(2000, () => {
						this.save_timeout_id = 0;
						if (this.current_file != file || !source_buffer.get_modified()) {
							return false;
						}
						this.save_file.begin();
						return false;
					});
				});
			
				// TODO: Clipboard feature needs proper design - see TODO.md
				// Connect to copy-clipboard signal to store file reference metadata
				// this.source_view.copy_clipboard.connect(() => {
				// 	this.on_copy_clipboard();
				// });
			
				// Connect to scroll events to track scroll position
				var vadjustment = this.scrolled_window.vadjustment;
				if (vadjustment != null) {
					vadjustment.value_changed.connect(() => {
						this.on_scroll_changed();
					});
				}
			
				// Add keyboard shortcuts
				var controller = new Gtk.EventControllerKey();
				controller.key_pressed.connect((keyval, keycode, state) => {
					var ctrl = (state & Gdk.ModifierType.CONTROL_MASK) != 0;
					var shift = (state & Gdk.ModifierType.SHIFT_MASK) != 0;
				
					if (ctrl && keyval == Gdk.Key.s) {
						this.save_file.begin();
						return true;
					}
				
					if (ctrl && keyval == Gdk.Key.f) {
						this.find();
						return true;
					}
					if (ctrl && keyval == Gdk.Key.g) {
						this.find_again(shift);
						return true;
					}
					return false;
				});
				this.add_controller(controller);
		
			
				// Editor state restoration should be called from view switching code
				// after projects are loaded from database
			}
		
			/**
			 * Open/switch to a file, optionally navigate to a specific line.
			 * 
			 * @param file The file to open
			 * @param line_number Line to navigate to (0-based); use -1 to restore saved cursor/scroll
			 */
			public async void open_file(OLLMfiles.File file, int line_number = -1)
			{
				this.file_opening();
				this.opening_file = true;
				try {
				// Leave diff before saving state (save reads source_view.buffer)
				if (this.diff_active) {
					this.clear_diff();
				}
				// Save current file state if switching away
				if (this.current_file != null && this.current_file != file) {
					this.save_current_file_state();
					// Disconnect delete_id signal handler from previous file
					this.disconnect_delete_id_handler();
				}
			
				// Notify manager to activate file
				this.manager.activate_file(file);
			
				// Ensure buffer exists and is a GtkSource.Buffer (GtkSourceFileBuffer extends it)
				this.manager.buffer_provider.create_buffer(file);
			
				// Get GtkSource.Buffer (GtkSourceFileBuffer extends it)
				var gtk_buffer = file.buffer as GtkSource.Buffer;
			 
			
				// Load file content asynchronously if buffer hasn't been loaded
				var missing = false;
				if (!file.buffer.is_loaded) {
					try {
						yield file.read();
					} catch (Error e) {
						GLib.warning("Failed to read file %s: %s", file.path, e.message);
						gtk_buffer.text = "";
						missing = true;
					}
					GLib.debug("file read path=%s loaded=%s chars=%d",
						file.path, file.buffer.is_loaded.to_string(),
						gtk_buffer.text.length);
				}
			
				if (this.current_file != file) {
					this.change_view.parts.clear();
					this.change_view.empty = true;
				}
				this.source_view.set_buffer(gtk_buffer);
				this.change_view = new ChangeView(gtk_buffer);
				this.current_file = file;
				this.file_changed(file);
			
				// Apply detected indentation settings to configure editor behavior
				var gtk_source_buffer = file.buffer as OLLMcoder.GtkSourceFileBuffer;
				if (gtk_source_buffer != null) {
					// Configure whether Tab inserts spaces or tabs based on detected file style
					// insert_spaces_instead_of_tabs: true = insert spaces, false = insert tabs
					this.source_view.insert_spaces_instead_of_tabs = 
						!gtk_source_buffer.uses_tabs;
				
					// Set indent width to match detected indent_size (for auto-indentation)
					// If using tabs, indent_width should match tab_width (4), otherwise use indent_size
					this.source_view.indent_width = gtk_source_buffer.uses_tabs ? 4 :
						 gtk_source_buffer.indent_size;
				}
			
				// Connect to delete_id signal to monitor file deletion
				// Disconnect any existing handler first
				this.disconnect_delete_id_handler();
				// Connect to notify::delete_id signal
				this.delete_id_handler_id = file.notify["delete-id"].connect(() => {
					if (file.delete_id > 0) {
						this.handle_file_deleted(file);
						this.show_pending_diff.begin(file);
						return;
					}
					this.deleted_banner.visible = false;
					this.source_view.remove_css_class("file-deleted");
					this.scrolled_window.visible = true;
					this.save_button.sensitive = true;
	#if !ANDROID
					this.source_view.editable = true;
	#endif
				});

				yield this.manager.review_files.refresh();
				if (missing || file.delete_id > 0) {
					this.handle_file_deleted(file);
					var rows = new Gee.ArrayList<OLLMfiles.FileWithHistory>();
					rows.add_all(this.manager.review_files.file_map.values);
					this.review_bar.sync_pending(rows, file);
					yield this.show_pending_diff(file);
				}
				if (!missing && file.delete_id == 0) {
					this.deleted_banner.visible = false;
					this.scrolled_window.visible = true;
					this.source_view.remove_css_class("file-deleted");
				
					// Enable save button when file is open
					this.save_button.sensitive = true;

					// Phone stays in view mode until a long-press. Desktop edits.
	#if ANDROID
					this.source_view.editable = false;
					this.source_view.cursor_visible = false;
					this.source_view.focus_on_click = false;
					this.source_view.focusable = false;
					this.source_view.can_focus = false;
					if (this.source_view.has_focus) {
						((Gtk.Root) this.get_root()).set_focus(null);
					}
					if (this.get_mapped()) {
						this.phone_toast.add_toast(new Adw.Toast("Long hold to start editing") {
							timeout = 3
						});
					}
	#else
					this.source_view.editable = true;
	#endif

					var rows = new Gee.ArrayList<OLLMfiles.FileWithHistory>();
					rows.add_all(this.manager.review_files.file_map.values);
					this.review_bar.sync_pending(rows, file);
					yield this.show_pending_diff(file);
				}
				if (this.current_file == file &&
					this.manager.review_files.file_map.has_key(file.path)) {
					file.keep_review(
						file.buffer.contents(),
						this.review_bar.parts,
						this.manager.review_files.file_map.get(file.path).approve_id, false);
				}

				GLib.Idle.add(() => {
					if (this.current_file != file) {
						return false;
					}
					if (line_number > -1) {
						this.navigate_to_line(line_number);
						return false;
					}
					this.restore_cursor_position(file);
					this.restore_scroll_position(file);
					return false;
				});
			
				// Update last_viewed timestamp when file is actually opened (saved to database)
				var now = new DateTime.now_local();
				file.last_viewed = now.to_unix();
				// V2: last_modified comes from daemon metadata — no local disk read
				this.manager.on_file_metadata_change(file);
			
				// Update placeholder text with file basename
				// Note: selected_file is now read-only and set when dialog closes
				} finally {
					this.opening_file = false;
				}
			}

			/**
			 * Show inline unified diff from a caller-owned {@link OLLMfiles.Diff.Differ}.
			 *
			 * Builds interleaved equal / removed / added rows. Green and red come from
			 * buffer tags; removed lines are non-editable but selectable/copyable.
			 * The gutter shows the new file's line numbers. Removed lines are blank.
			 * Does not write disk.
			 * Caller restores with {@link clear_diff}.
			 *
			 * @param differ already constructed (text1 = V_backup, text2 = V_disk)
			 */
			public void show_diff(OLLMfiles.Diff.Differ differ)
			{
				if (this.diff_active) {
					this.clear_diff();
				}
				differ.diff();
				var display = new Gee.ArrayList<string>();
				var kinds = new Gee.ArrayList<int>();
				this.diff_baseline.clear();
				this.diff_remove_at.clear();
				this.diff_remove_n.clear();
				var old_i = 1, new_i = 1;
				foreach (var patch in differ.patches) {
					while (old_i < patch.old_line_start && new_i < patch.new_line_start
						&& old_i <= differ.lines1.length && new_i <= differ.lines2.length) {
						display.add(differ.lines2[new_i - 1]);
						this.diff_baseline.add(new_i);
						kinds.add(0);
						old_i++;
						new_i++;
					}
					if (patch.old_line_start > patch.old_line_end) {
						old_i = patch.old_line_start;
					} else {
						for (var ln = patch.old_line_start; ln <= patch.old_line_end; ln++) {
							display.add(differ.lines1[ln - 1]);
							this.diff_baseline.add(0);
							kinds.add(2);
						}
						this.diff_remove_at.add(patch.new_line_start);
						this.diff_remove_n.add(patch.old_line_end - patch.old_line_start + 1);
						old_i = patch.old_line_end + 1;
					}
					if (patch.new_line_start > patch.new_line_end) {
						new_i = patch.new_line_start;
						continue;
					}
					for (var ln = patch.new_line_start; ln <= patch.new_line_end; ln++) {
						display.add(differ.lines2[ln - 1]);
						this.diff_baseline.add(ln);
						kinds.add(1);
					}
					new_i = patch.new_line_end + 1;
				}
				while (old_i <= differ.lines1.length && new_i <= differ.lines2.length) {
					display.add(differ.lines2[new_i - 1]);
					this.diff_baseline.add(new_i);
					kinds.add(0);
					old_i++;
					new_i++;
				}
				this.diff_buffer = new GtkSource.Buffer(this.diff_tag_table);
				this.diff_buffer.set_text(string.joinv("\n", display.to_array()), -1);
				var add_tag = this.diff_tag_table.lookup("diff-add");
				var remove_tag = this.diff_tag_table.lookup("diff-remove");
				for (var i = 0; i < kinds.size; i++) {
					if (kinds.get(i) == 0) {
						continue;
					}
					Gtk.TextIter iter;
					this.diff_buffer.get_iter_at_line(out iter, i);
					var line_end = iter;
					if (!line_end.ends_line()) {
						line_end.forward_to_line_end();
					}
					if (!line_end.is_end()) {
						line_end.forward_char();
					}
					this.diff_buffer.apply_tag(kinds.get(i) == 1 ? add_tag : remove_tag, iter, line_end);
					// Text tags skip empty lines. Source marks paint them.
					this.diff_buffer.create_source_mark(null,
						kinds.get(i) == 1 ? "diff-add" : "diff-remove", iter);
				}
				this.pre_diff_buffer = this.source_view.buffer as GtkSource.Buffer;
				this.source_view.set_buffer(this.diff_buffer);
				this.source_view.show_line_numbers = false;
				this.diff_active = true;
				this.scrolled_window.visible = true;
			}

			/**
			 * Leave diff mode and restore the previous buffer.
			 */
			public void clear_diff()
			{
				if (!this.diff_active) {
					return;
				}
				if (this.pre_diff_buffer != null) {
					this.source_view.set_buffer(this.pre_diff_buffer);
				}
				this.diff_buffer = null;
				this.pre_diff_buffer = null;
				this.diff_baseline.clear();
				this.diff_remove_at.clear();
				this.diff_remove_n.clear();
				this.source_view.show_line_numbers = true;
				this.diff_active = false;
			}

			public async void apply_staged_edits(OLLMfiles.File file)
			{
				if (this.current_file != file) {
					return;
				}
				var parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
				var differ = new OLLMfiles.Diff.Differ(file.staged_before, file.buffer.contents());
				differ.diff();
				foreach (var patch in differ.patches) {
					var part = new OLLMfiles.FileDiffPart() {
						hunk_remove = string.joinv("\n", patch.old_lines()),
						hunk_add = string.joinv("\n", patch.new_lines()),
						old_line_start = patch.old_line_start,
						old_line_end = patch.old_line_end,
						new_line_start = patch.new_line_start,
						new_line_end = patch.new_line_end
					};
					part.update_sum();
					parts.add(part);
				}
				for (var i = 0; i < parts.size; i++) {
					if (i >= file.staged_parts.size) {
						break;
					}
					parts.get(i).accepted = file.staged_parts.get(i).accepted;
				}
				file.staged_parts = parts;
				var gtk = file.buffer as GtkSource.Buffer;
				var remove_tag = gtk.tag_table.lookup("diff-remove");
				Gtk.TextIter cursor;
				gtk.get_start_iter(out cursor);
				while (!cursor.is_end()) {
					if (cursor.has_tag(remove_tag)) {
						var line_end = cursor;
						if (!line_end.ends_line()) {
							line_end.forward_to_line_end();
						}
						if (!line_end.is_end()) {
							line_end.forward_char();
						}
						gtk.delete(ref cursor, ref line_end);
						continue;
					}
					if (!cursor.forward_line()) {
						break;
					}
				}
				var add_tag = gtk.tag_table.lookup("diff-add");
				Gtk.TextIter tag_start;
				Gtk.TextIter tag_end;
				gtk.get_start_iter(out tag_start);
				gtk.get_end_iter(out tag_end);
				gtk.remove_tag(add_tag, tag_start, tag_end);
				gtk.remove_tag(remove_tag, tag_start, tag_end);
				gtk.remove_source_marks(tag_start, tag_end, "diff-add");
				gtk.remove_source_marks(tag_start, tag_end, "diff-remove");
				var proposal = this.change_view.proposal(file, parts);
				if (this.change_view.parts.size < 1) {
					this.change_view.apply(proposal);
					Gtk.TextIter empty_line1;
					Gtk.TextIter empty_hunk;
					gtk.get_iter_at_line(out empty_line1, 0);
					gtk.get_iter_at_line(out empty_hunk,
						parts.size > 0 ? int.max(parts.get(0).new_line_start - 1, 0) : 0);
					GLib.debug("staged paint path=%s parts=%d proposal=%d lines=%d new_start=%d new_end=%d line1_add=%d hunk_add=%d",
						file.path, parts.size, proposal.parts.size, gtk.get_line_count(),
						parts.size > 0 ? parts.get(0).new_line_start : 0,
						parts.size > 0 ? parts.get(0).new_line_end : 0,
						empty_line1.has_tag(add_tag) ? 1 : 0,
						empty_hunk.has_tag(add_tag) ? 1 : 0);
					this.review_bar.update_diff(parts, this.review_bar.file_index);
					return;
				}
				var kept = this.change_view.proposal(file,
					new Gee.ArrayList<OLLMfiles.FileDiffPart>());
				var lines = kept.parts.get(0).hunk_add.split("\n");
				this.change_view.parts.clear();
				for (var i = 0; i < proposal.parts.size; i++) {
					var inc = proposal.parts.get(i);
					var add = "";
					if (inc.new_line_end >= inc.new_line_start &&
						inc.new_line_start >= 1 &&
						inc.new_line_end <= lines.length) {
						add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
					}
					var live = new OLLMfiles.FileDiffPart() {
						unchanged = true,
						old_line_start = inc.old_line_start,
						old_line_end = inc.old_line_end,
						new_line_start = inc.new_line_start,
						new_line_end = inc.new_line_end,
						hunk_add = add
					};
					live.update_sum();
					this.change_view.parts.add(live);
				}
				this.change_view.apply(proposal);
				Gtk.TextIter staged_line1;
				Gtk.TextIter staged_hunk;
				gtk.get_iter_at_line(out staged_line1, 0);
				gtk.get_iter_at_line(out staged_hunk,
					parts.size > 0 ? int.max(parts.get(0).new_line_start - 1, 0) : 0);
				GLib.debug("staged paint path=%s parts=%d proposal=%d lines=%d new_start=%d new_end=%d line1_add=%d hunk_add=%d",
					file.path, parts.size, proposal.parts.size, gtk.get_line_count(),
					parts.size > 0 ? parts.get(0).new_line_start : 0,
					parts.size > 0 ? parts.get(0).new_line_end : 0,
					staged_line1.has_tag(add_tag) ? 1 : 0,
					staged_hunk.has_tag(add_tag) ? 1 : 0);
				this.review_bar.update_diff(parts, this.review_bar.file_index);
			}

			/**
			 * Paint ''file'' through the current change view.
			 *
			 * Pending paths load ''FileHistory.parts'' with
			 * ''oldest_pending'' true (filebase id). Any other path leaves
			 * ''parts'' empty.
			 * {@link ChangeView.proposal} then {@link ChangeView.apply}.
			 * A deleted file that is not on the review list
			 * keeps the editor hidden. The review bar is
			 * redrawn after apply.
			 *
			 * @param file open project file; ''buffer'' is the plain text
			 */
			public async void show_pending_diff(OLLMfiles.File file)
			{
				this.pending_paint_serial++;
				var paint_serial = this.pending_paint_serial;
				var parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
				if (file.pending_update && file.staged_parts.size > 0) {
					parts = file.staged_parts;
				} else if (this.manager.review_files.file_map.has_key(file.path)) {
					OLLMrpc.Response response;
					try {
						response = yield this.manager.rpc.call(new OLLMrpc.Request() {
							method = "FileHistory.parts",
							args = OLLMrpc.args("xb",
								this.manager.review_files.file_map.get(file.path).id,
								true)
						});
					} catch (GLib.Error e) {
						GLib.warning("Failed to load diff parts for %s: %s", file.path, e.message);
						return;
					}
					if (paint_serial != this.pending_paint_serial || this.current_file != file) {
						return;
					}
					if (response.error != null) {
						GLib.warning("Failed to load diff parts for %s: %s", file.path, response.error.message);
						return;
					}
					if (response.retval.type() != GLib.Type.INVALID) {
						parts = (Gee.ArrayList<OLLMfiles.FileDiffPart>) response.retval.get_object();
					}
				}
				if (paint_serial != this.pending_paint_serial || this.current_file != file) {
					return;
				}
				var refresh_place = false;
				if (this.review_bar.parts.size > 0 && parts.size > 0) {
					refresh_place = this.review_bar.parts.get(0).file_history_id ==
						parts.get(0).file_history_id;
				}
				if (refresh_place) {
					this.save_scroll_position();
				}
				if (this.diff_active) {
					this.clear_diff();
				}
				if (!file.pending_update) {
					this.change_view.parts.clear();
					this.change_view.empty = true;
					if (!this.deleted_banner.visible) {
						try {
							yield file.read();
						} catch (GLib.Error e) {
							GLib.warning(
								"Failed to reload file for diff repaint %s: %s",
								file.path, e.message);
							return;
						}
						GLib.debug("pending reload path=%s chars=%d lines=%d parts=%d new_start=%d new_end=%d",
							file.path, file.buffer.get_text().length,
							(this.source_view.buffer as GtkSource.Buffer).get_line_count(),
							parts.size,
							parts.size > 0 ? parts.get(0).new_line_start : 0,
							parts.size > 0 ? parts.get(0).new_line_end : 0);
						if (paint_serial != this.pending_paint_serial || this.current_file != file) {
							return;
						}
					}
				}
				if (paint_serial != this.pending_paint_serial || this.current_file != file) {
					return;
				}
				var view_parts = this.change_view.parts.size;
				var proposal = this.change_view.proposal(file, parts);
				this.change_view.apply(proposal);
				Gtk.TextIter line1;
				Gtk.TextIter hunk_line;
				(this.source_view.buffer as GtkSource.Buffer).get_iter_at_line(out line1, 0);
				(this.source_view.buffer as GtkSource.Buffer).get_iter_at_line(out hunk_line,
					parts.size > 0 ? int.max(parts.get(0).new_line_start - 1, 0) : 0);
				GLib.debug("pending paint path=%s parts=%d pending_update=%s view_parts=%d proposal=%d prop0_unchanged=%s prop0_start=%d lines=%d add_len=%u new_start=%d new_end=%d line1_add=%d hunk_add=%d",
					file.path, parts.size, file.pending_update.to_string(),
					view_parts, proposal.parts.size,
					proposal.parts.size > 0 ? proposal.parts.get(0).unchanged.to_string() : "none",
					proposal.parts.size > 0 ? proposal.parts.get(0).new_line_start : 0,
					(this.source_view.buffer as GtkSource.Buffer).get_line_count(),
					parts.size > 0 ? parts.get(0).hunk_add.length : 0,
					parts.size > 0 ? parts.get(0).new_line_start : 0,
					parts.size > 0 ? parts.get(0).new_line_end : 0,
					line1.has_tag((this.source_view.buffer as GtkSource.Buffer).tag_table.lookup("diff-add")) ? 1 : 0,
					hunk_line.has_tag((this.source_view.buffer as GtkSource.Buffer).tag_table.lookup("diff-add")) ? 1 : 0);
				(this.source_view.buffer as GtkSource.Buffer).set_modified(false);
				if (!this.manager.review_files.file_map.has_key(file.path)) {
					this.review_bar.update_diff(new Gee.ArrayList<OLLMfiles.FileDiffPart>(), -1);
					if (!this.deleted_banner.visible) {
						this.scrolled_window.visible = true;
						return;
					}
					this.scrolled_window.visible = false;
					this.deleted_banner.valign = Gtk.Align.CENTER;
					return;
				}
				this.scrolled_window.visible = true;
				this.review_bar.update_diff(parts, this.review_bar.file_index);
				if (refresh_place && this.review_bar.place_kept) {
					this.restore_scroll_position(file);
				}
				if (!this.deleted_banner.visible) {
					return;
				}
				var shown = (this.source_view.buffer as GtkSource.Buffer).text != "";
				this.scrolled_window.visible = shown;
				this.deleted_banner.valign = shown ? Gtk.Align.START : Gtk.Align.CENTER;
			}
		
			/**
			 * Open a pending path from the cache, or fetch it.
			 *
			 * A fetch that finishes after the user has opened a
			 * pending file leaves that file alone.
			 *
			 * @param path absolute path from the review queue
			 */
			private void open_pending_path(string path)
			{
				var cached = this.manager.file_cache.get(path) as OLLMfiles.File;
				if (cached != null) {
					this.open_file.begin(cached);
					return;
				}
				if (this.manager.active_project == null) {
					return;
				}
				this.manager.active_project.fetch_file.begin(path, (obj, res) => {
					var file = this.manager.active_project.fetch_file.end(res);
					if (file == null) {
						return;
					}
					if (this.current_file != null &&
						this.manager.review_files.file_map.has_key(this.current_file.path)) {
						return;
					}
					this.open_file.begin(file);
				});
			}

			/**
			 * Navigate to a line in the current file.
			 *
			 * When a whole-file diff is showing, ''line_number''
			 * is a disk line and removed lines shift the buffer.
			 * Review jumps pass a buffer line and center it.
			 * A line past the buffer scrolls to the end.
			 *
			 * @param line_number 0-based line to show
			 * @param align_middle put that line in the middle of the view
			 */
			public void navigate_to_line(int line_number, bool align_middle = false)
			{
				var buffer = this.source_view.buffer;
				var display_line = line_number;
				if (this.diff_active) {
					var extras = 0;
					var disk = line_number + 1;
					// walk diff's should be ok as long as there are not too many
					for (var i = 0; i < this.diff_remove_at.size; i++) {
						if (this.diff_remove_at.get(i) >= disk) {
							break;
						}
						extras += this.diff_remove_n.get(i);
					}
					display_line = line_number + extras;
				}
				Gtk.TextIter iter;
				if (!buffer.get_iter_at_line(out iter, display_line)) {
					buffer.get_end_iter(out iter);
				}
				buffer.place_cursor(iter);
				this.source_view.scroll_to_iter(iter, 0.0, align_middle, 0.0, 0.5);
			}
		
			/**
			 * Refresh current file from disk (if no unsaved changes).
			 * 
			 * FIXME: This should prompt the user about unsaved changes and handle errors
			 * with user interaction (dialogs, notifications).
			 */
			public async void refresh_file()
			{
				if (this.current_file == null || this.current_file.buffer == null) {
					return;
				}
			
				var buffer = this.current_file.buffer as GtkSource.Buffer;
				if (buffer == null) {
					return;
				}
			
				if (buffer.get_modified()) {
					// FIXME: Prompt user about unsaved changes
					GLib.error("File has unsaved changes, not reloading");
					return;
				}
			
				try {
					yield this.current_file.buffer.read_async();
				} catch (Error e) {
					// FIXME: Show error dialog to user
					GLib.warning("Failed to reload file %s: %s", this.current_file.path, e.message);
				}
			}
		
			/**
			 * Save current file state (cursor position and scroll position).
			 */
			private void save_current_file_state()
			{
				if (this.current_file == null) {
					return;
				}
			
				// Cancel any pending scroll save timeout
				if (this.scroll_save_timeout_id != 0) {
					GLib.Source.remove(this.scroll_save_timeout_id);
					this.scroll_save_timeout_id = 0;
				}
			
				var buffer = this.source_view.buffer;
				// Save cursor position
				Gtk.TextIter cursor_iter;
				buffer.get_iter_at_mark(out cursor_iter, buffer.get_insert());
				this.current_file.cursor_line = cursor_iter.get_line();
				this.current_file.cursor_offset = cursor_iter.get_line_offset();
			
				// Save scroll position (first visible line)
				this.save_scroll_position();
			
				// Update last_viewed timestamp
				var now = new DateTime.now_local();
				this.current_file.last_viewed = now.to_unix();
			
				// Notify manager to save to database (metadata-only change - cursor/scroll position)
				this.manager.on_file_metadata_change(this.current_file);
			}
		
			/**
			 * Save scroll position (first visible line) to current file.
			 */
			private void save_scroll_position()
			{
				if (this.current_file == null) {
					return;
				}
			
				// Get visible rectangle
				Gdk.Rectangle visible_rect;
				this.source_view.get_visible_rect(out visible_rect);
			
				// Get iter at top of visible area
				Gtk.TextIter top_iter;
				if (this.source_view.get_iter_at_location(out top_iter, visible_rect.x, visible_rect.y)) {
					// Get line number of first visible line
					this.current_file.scroll_position = top_iter.get_line();
				}
			}
		
			/**
			 * Handle scroll change event.
			 * Rate-limited: only saves scroll position after scrolling stops (500ms delay).
			 */
			private void on_scroll_changed()
			{
				if (this.current_file == null) {
					return;
				}
			
				// Cancel existing timeout if any
				if (this.scroll_save_timeout_id != 0) {
					GLib.Source.remove(this.scroll_save_timeout_id);
				}
			
				// Set up new timeout to save scroll position after scrolling stops
				this.scroll_save_timeout_id = GLib.Timeout.add(500, () => {
					// Save scroll position and update database (metadata-only change)
					this.save_scroll_position();
					this.manager.on_file_metadata_change(this.current_file);
					this.scroll_save_timeout_id = 0;
					return false; // Only run once
				});
			}
		
			/**
			 * Restore cursor position from file state and scroll it into view.
			 */
			private void restore_cursor_position(OLLMfiles.File file)
			{
				var buffer = this.source_view.buffer;
			
				// Restore cursor position and scroll into view
				if (file.cursor_line < 0 || file.cursor_offset < 0) {
					return;
				}
				// Use navigate_to_line to handle line navigation and scrolling
				this.navigate_to_line(file.cursor_line);
				if (this.diff_active) {
					return;
				}
				// Then adjust the offset (character position within the line)
				Gtk.TextIter iter;
				if (!buffer.get_iter_at_line_offset(out iter, file.cursor_line, file.cursor_offset)) {
					return;
				}
				buffer.place_cursor(iter);
			}
		
			/**
			 * Restore scroll position from file state.
			 */
			private void restore_scroll_position(OLLMfiles.File file)
			{
				var scroll_line = file.scroll_position > 0 ? file.scroll_position : 0;
				GLib.Idle.add(() => {
					if (this.current_file != file) {
						return false;
					}
					var buffer = this.source_view.buffer;
					Gtk.TextIter iter;
					if (!buffer.get_iter_at_line(out iter, scroll_line)) {
						return false;
					}
					this.source_view.scroll_to_iter(iter, 0.0, false, 0.0, 0.0);
					return false;
				});
			}
		
			// TODO: Clipboard feature needs proper design - see TODO.md
			// /**
			//  * Handle copy-clipboard signal to store file reference metadata.
			//  */
			// private void on_copy_clipboard()
			// {
			// 	if (this.current_file == null) {
			// 		return;
			// 	}
			// 	
			// 	var buffer = this.source_view.buffer as GtkSource.Buffer;
			// 	if (buffer == null) {
			// 		return;
			// 	}
			// 	
			// 	// Get selection bounds
			// 	Gtk.TextIter start_iter, end_iter;
			// 	if (!buffer.get_selection_bounds(out start_iter, out end_iter)) {
			// 		// No selection, don't store metadata
			// 		return;
			// 	}
			// 	
			// 	// Get line numbers (0-based)
			// 	int start_line = start_iter.get_line();
			// 	int end_line = end_iter.get_line();
			// 	
			// 	// Get selected text
			// 	string? selected_text = buffer.get_text(start_iter, end_iter, false);
			// 	
			// 	// Store metadata for later retrieval on paste
			// 	// Use static method directly since we're in the same library and have File object
			// 	OLLMcoder.ClipboardMetadata.store_file(this.current_file, start_line, end_line, selected_text);
			// }
		
			/**
			 * Write the open file to the server and rebuild the diff.
			 *
			 * The text is every editor line without a ''diff-remove''
			 * tag. Green lines and unchanged lines are the server
			 * file, including edits. Red lines are the old text and
			 * are left out. A waiting pause is cancelled first so
			 * the timed save does not write the file a second time.
			 */
			public async void save_file()
			{
				if (this.current_file == null || this.current_file.buffer == null) {
					return;
				}
				// A manual save takes the place of the waiting pause.
				if (this.save_timeout_id != 0) {
					GLib.Source.remove(this.save_timeout_id);
					this.save_timeout_id = 0;
				}
			
				// FIXME: User interaction needed - show warning dialog when trying to save deleted file
				// Currently silently returns, but should warn user that file is deleted and cannot be saved.
				// Could show a dialog like "File has been deleted and cannot be saved. Would you like to restore it?"
				// or at minimum show a notification/warning message to the user.
				if (this.current_file.delete_id > 0) {
					GLib.warning("Cannot save file %s: file has been deleted (delete_id=%lld)", 
						this.current_file.path, this.current_file.delete_id);
					// TODO: Show user-visible warning/notification dialog
					return;
				}
			
				// Red lines are the old text. They are not on the server.
				var file = this.current_file;
				var kept = file.buffer.contents();
				(file.buffer as GtkSource.Buffer).set_text(kept, -1);
				try {
					yield file.buffer.sync_to_file();
				} catch (Error e) {
					GLib.warning("Failed to save file %s: %s", file.path, e.message);
					return;
				}
				file.is_unsaved = false;
				this.save_current_file_state();
				yield this.show_pending_diff(file);
			}
		
			/**
			 * Close the editor when no file should stay open.
			 */
			public void close_file()
			{
				if (this.diff_active) {
					this.clear_diff();
				}
				this.disconnect_delete_id_handler();
				if (this.current_file != null) {
					this.save_current_file_state();
				}
				this.change_view.parts.clear();
				this.change_view.empty = true;
				(this.source_view.buffer as GtkSource.Buffer).set_text("", -1);
				(this.source_view.buffer as GtkSource.Buffer).set_modified(false);
				this.deleted_banner.visible = false;
				this.scrolled_window.visible = true;
				this.source_view.remove_css_class("file-deleted");
				this.source_view.editable = true;
				this.save_button.sensitive = false;
				this.current_file = null;
				this.manager.activate_file(null);
				var rows = new Gee.ArrayList<OLLMfiles.FileWithHistory>();
				rows.add_all(this.manager.review_files.file_map.values);
				this.review_bar.sync_pending(rows, null);
				this.review_bar.update_diff(
					new Gee.ArrayList<OLLMfiles.FileDiffPart>(), -1);
			}

			/**
			 * Disconnect delete_id signal handler.
			 */
			private void disconnect_delete_id_handler()
			{
				if (this.delete_id_handler_id == null || this.current_file == null) {
					return;
				}
				this.current_file.disconnect(this.delete_id_handler_id);
				this.delete_id_handler_id = null;
			}
		
			/**
			 * Show a deleted file as not editable.
			 *
			 * The mask says the file was deleted. The editor stays
			 * hidden until a diff paints removed text.
			 *
			 * @param file The deleted file
			 */
			private void handle_file_deleted(OLLMfiles.File file)
			{
				var buffer = this.source_view.buffer as GtkSource.Buffer;
				var start = Gtk.TextIter();
				var end = Gtk.TextIter();
				buffer.get_bounds(out start, out end);
				buffer.remove_source_marks(start, end, null);
				buffer.set_text("", -1);
				this.change_view.parts.clear();
				this.change_view.empty = true;
				this.source_view.editable = false;
				this.save_button.sensitive = false;
				this.source_view.add_css_class("file-deleted");
				this.scrolled_window.visible = false;
				this.deleted_banner.label = "This file was deleted";
				this.deleted_banner.valign = Gtk.Align.CENTER;
				this.deleted_banner.visible = true;
			}
		
		}
}
