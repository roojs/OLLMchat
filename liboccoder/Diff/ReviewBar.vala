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

namespace OLLMcoder.Diff
{
	public enum HunkDecision {
		PENDING,
		ACCEPTED,
		REJECTED
	}

	/**
	 * Programmable quick-review feedback to the LLM (label, tooltip, prompt text).
	 * Does not change hunk or file review state — consumer sends prompt to the LLM.
	 */
	public class ReviewResponse : Object
	{
		public string label { get; set; default = ""; }
		public string tooltip { get; set; default = ""; }
		public string prompt { get; set; default = ""; }
		public bool is_bulk { get; set; default = false; }
	}

	public class HunkBand : Object
	{
		public OLLMfiles.Diff.PatchOperation operation { get; construct; }
		public int line_count { get; construct; }
		public int scroll_line { get; construct; }
		public int line_start { get; construct; }
		public int line_end { get; construct; }
		public HunkDecision decision = HunkDecision.PENDING;
		public int band_index = 0;
		public double map_start = 0.0;
		public double map_width = 0.0;

		public HunkBand(OLLMfiles.Diff.Patch patch)
		{
			var lc = 0;
			var sl = 0;
			var ls = 0;
			var le = 0;
			switch (patch.operation) {
				case OLLMfiles.Diff.PatchOperation.ADD:
					lc = patch.new_line_end - patch.new_line_start + 1;
					sl = patch.new_line_start - 1;
					ls = patch.new_line_start;
					le = patch.new_line_end;
					break;

				case OLLMfiles.Diff.PatchOperation.REMOVE:
					lc = patch.old_line_end - patch.old_line_start + 1;
					sl = patch.new_line_start - 1;
					ls = patch.old_line_start;
					le = patch.old_line_end;
					break;

				default:
					lc = (patch.new_line_end - patch.new_line_start + 1)
						+ (patch.old_line_end - patch.old_line_start + 1);
					sl = patch.new_line_start - 1;
					ls = patch.new_line_start;
					le = patch.new_line_end;
					break;
			}
			Object(
				operation: patch.operation,
				line_count: lc,
				scroll_line: sl,
				line_start: ls,
				line_end: le
			);
		}
	}

	public class HunkList : Gee.ArrayList<HunkBand>
	{
		public int index_at(double x)
		{
			if (this.size < 1) {
				return -1;
			}
			var work = new Gee.ArrayList<HunkBand>();
			work.add_all(this);
			work.sort((a, b) => {
				var da = x < a.map_start ? a.map_start - x
					: (x >= a.map_start + a.map_width ? x - a.map_start - a.map_width : 0.0);
				var db = x < b.map_start ? b.map_start - x
					: (x >= b.map_start + b.map_width ? x - b.map_start - b.map_width : 0.0);
				return da < db ? -1 : (da > db ? 1 : 0);
			});
			var best = work.get(0);
			var d = x < best.map_start ? best.map_start - x
				: (x >= best.map_start + best.map_width ? x - best.map_start - best.map_width : 0.0);
			return d > 0 ? -1 : best.band_index;
		}

		public int pending_after(int after_index)
		{
			if (this.size < 1) {
				return -1;
			}
			var work = new Gee.ArrayList<HunkBand>();
			work.add_all(this);
			work.sort((a, b) => {
				var pa = a.decision == HunkDecision.PENDING ? 0 : 1;
				var pb = b.decision == HunkDecision.PENDING ? 0 : 1;
				if (pa != pb) {
					return pa < pb ? -1 : 1;
				}
				var da = after_index < 0 ? a.band_index
					: (a.band_index - after_index + this.size) % this.size;
				var db = after_index < 0 ? b.band_index
					: (b.band_index - after_index + this.size) % this.size;
				da = after_index >= 0 && da < 1 ? this.size : da;
				db = after_index >= 0 && db < 1 ? this.size : db;
				return da < db ? -1 : (da > db ? 1 : 0);
			});
			return work.get(0).decision != HunkDecision.PENDING ? -1 : work.get(0).band_index;
		}
	}

	/**
	 * Footer diff review bar + centre Accept/Reject overlay (Phase A mock).
	 */
	public class ReviewBar : Gtk.Box
	{
		public Gtk.Box review_overlay;

		public signal void file_index_changed(int index);
		public signal void accept_all_files();
		public signal void reject_all_files();

		public signal void review_response(ReviewResponse response, int file_index, int hunk_index);

		private OLLMcoder.SourceView source_view;
		private HunkList hunks { get; set; default = new HunkList(); }
		public Gee.ArrayList<OLLMfiles.FileDiffPart> parts {
			get; set; default = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		}
		private int active = -1;
		/**
		 * True when {@link update_diff} kept the active hunk.
		 *
		 * Set when that hunk's part id is still in the new list.
		 * The editor restores the scroll only in that case.
		 */
		public bool place_kept { get; private set; default = false; }
		/**
		 * True while Accept All or Reject All is running.
		 *
		 * Queue paints wait until this is false.
		 */
		public bool bulk_hold { get; private set; default = false; }
		/**
		 * True while a hunk or file decision RPC is in flight.
		 *
		 * The editor is locked on desktop. Extra decisions and queue
		 * paints wait until this is false.
		 */
		public bool decision_hold { get; private set; default = false; }
		/**
		 * Set by {@link OLLMcoder.SourceView} when refresh or invalidate
		 * runs during {@link decision_hold}.
		 */
		public bool decision_refresh_pending { get; set; default = false; }
		/**
		 * Open file that received {@link OLLMfiles.ProjectManager.file_staged}
		 * during {@link decision_hold}; replayed when the hold ends.
		 */
		public OLLMfiles.File? decision_staged_file { get; set; }
		private Gee.ArrayList<int> pending_part_actions = new Gee.ArrayList<int>();
		private int64 pending_file_history_id = 0;
		private int pending_file_action = 0;
		private int file_count = 1;
		public int file_index = 0;
		private bool mock_inactive = false;
		private HunkDecision[] file_bulk = {};
		private int map_height = 28;
		private int map_width = 0;
		private double map_gap_width = 0.0;
		private bool map_scroll_mode = false;
		private double map_scroll_x = 0.0;
		private double map_content_width = 0.0;
		private double map_drag_scroll_start = 0.0;

		private Gtk.Label add_swatch;
		private Gtk.Label remove_swatch;
		private Gtk.Label add_active_swatch;
		private Gtk.Label remove_active_swatch;
		private Gtk.Label accepted_swatch;
		private Gtk.Label rejected_swatch;
		private Gtk.Button file_prev;
		private Gtk.Button file_next;
		private Gtk.Button file_nav_btn;
		private Gtk.Box file_nav;
		private Gtk.Box map_host;
		private Gtk.DrawingArea map_area;
		private Gtk.Button map_scroll_left;
		private Gtk.Button map_scroll_right;
		private Gtk.Label pending_label;
		private Gtk.Button bulk_btn;
		private Gtk.Popover file_menu_popover;
		private Gtk.ListBox file_list;
		private Gtk.PopoverMenu bulk_menu_popover;
		private uint file_popover_hide_id = 0;
		private uint bulk_popover_hide_id = 0;
		private string[] file_labels = {};
		private bool live_queue = false;
		public Gee.ArrayList<OLLMfiles.FileWithHistory> queue {
			get; private set;
			default = new Gee.ArrayList<OLLMfiles.FileWithHistory>();
		}
		private Gtk.Button accept_btn;
		private Gtk.Button reject_btn;
		private Gtk.Button unapprove_btn;
		private Gtk.Button feedback_btn;
		private Gtk.PopoverMenu feedback_menu_popover;
		private GLib.Menu feedback_menu;
		private GLib.MenuItem[] feedback_menu_items = {};
		private uint feedback_popover_hide_id = 0;
		private Gtk.Box review_decision_box;
		private Gee.ArrayList<ReviewResponse> review_responses {
			get; set; default = new Gee.ArrayList<ReviewResponse>();
		}
		private GLib.SimpleActionGroup feedback_response_actions {
			get; set; default = new GLib.SimpleActionGroup();
		}

		public ReviewBar(
			OLLMcoder.SourceView source_view,
			int file_count = 1,
			bool mock_inactive = false,
			int initial_file_index = 0,
			owned string[] file_labels = {})
		{
			Object(orientation: Gtk.Orientation.VERTICAL, spacing: 0);
			this.source_view = source_view;
			this.file_count = int.max(1, file_count);
			this.file_bulk = new HunkDecision[this.file_count];
			this.file_labels = file_labels;
			this.mock_inactive = mock_inactive;
			this.file_index = initial_file_index;
			this.add_css_class("oc-diff-review-bar");

			var footer = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6) {
				margin_top = 4,
				margin_bottom = 4,
				margin_start = 6,
				margin_end = 6,
				hexpand = true,
			};
			this.file_prev = new Gtk.Button() {
				icon_name = "go-previous-symbolic",
			};
			this.file_prev.clicked.connect(() => {
				((Gtk.Popover) this.file_menu_popover).popdown();
				this.file_index = (this.file_index - 1 + this.file_count) % this.file_count;
				this.file_nav_btn.label = "File %d of %d".printf(
					this.file_index + 1, this.file_count);
				if (this.queue.size > 1) {
					this.file_prev.tooltip_text = this.queue.get(
						(this.file_index - 1 + this.file_count) % this.file_count).path_basename;
					this.file_next.tooltip_text = this.queue.get(
						(this.file_index + 1) % this.file_count).path_basename;
				}
				if (this.queue.size < 2 && this.file_labels.length > 1) {
					this.file_prev.tooltip_text = this.file_labels[
						(this.file_index - 1 + this.file_count) % this.file_count];
					this.file_next.tooltip_text = this.file_labels[
						(this.file_index + 1) % this.file_count];
				}
				this.file_list.select_row(
					this.file_list.get_row_at_index(this.file_index));
				this.file_index_changed(this.file_index);
			});
			this.file_next = new Gtk.Button() {
				icon_name = "go-next-symbolic",
			};
			this.file_next.clicked.connect(() => {
				((Gtk.Popover) this.file_menu_popover).popdown();
				this.file_index = (this.file_index + 1) % this.file_count;
				this.file_nav_btn.label = "File %d of %d".printf(
					this.file_index + 1, this.file_count);
				if (this.queue.size > 1) {
					this.file_prev.tooltip_text = this.queue.get(
						(this.file_index - 1 + this.file_count) % this.file_count).path_basename;
					this.file_next.tooltip_text = this.queue.get(
						(this.file_index + 1) % this.file_count).path_basename;
				}
				if (this.queue.size < 2 && this.file_labels.length > 1) {
					this.file_prev.tooltip_text = this.file_labels[
						(this.file_index - 1 + this.file_count) % this.file_count];
					this.file_next.tooltip_text = this.file_labels[
						(this.file_index + 1) % this.file_count];
				}
				this.file_list.select_row(
					this.file_list.get_row_at_index(this.file_index));
				this.file_index_changed(this.file_index);
			});
			this.file_nav_btn = new Gtk.Button.with_label("");
			if (this.file_count > 1) {
				this.file_nav_btn.label = "File %d of %d".printf(
					this.file_index + 1, this.file_count);
			}
			this.file_nav = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 4);
			this.file_nav.append(this.file_prev);
			this.file_nav.append(this.file_nav_btn);
			this.file_nav.append(this.file_next);
			this.file_nav.visible = this.file_count > 1;
			if (this.file_labels.length > 1) {
				this.file_prev.tooltip_text = this.file_labels[
					(this.file_index - 1 + this.file_count) % this.file_count];
				this.file_next.tooltip_text = this.file_labels[
					(this.file_index + 1) % this.file_count];
			}

			this.file_list = new Gtk.ListBox() {
				selection_mode = Gtk.SelectionMode.NONE,
				activate_on_single_click = true,
				css_classes = { "oc-review-file-list" },
			};
			for (var fi = 0; fi < this.file_labels.length; fi++) {
				this.file_list.append(new Gtk.Label(this.file_labels[fi]) {
					xalign = 0.0f,
					hexpand = true,
				});
			}
			this.file_list.select_row(
				this.file_list.get_row_at_index(this.file_index));
			this.file_list.row_activated.connect((line) => {
				var pick = line.get_index();
				if (this.file_index == pick) {
					this.file_menu_popover.popdown();
					return;
				}
				this.file_index = pick;
				this.file_nav_btn.label = "File %d of %d".printf(
					pick + 1, this.file_count);
				if (this.queue.size > 1) {
					this.file_prev.tooltip_text = this.queue.get(
						(this.file_index - 1 + this.file_count) % this.file_count).path_basename;
					this.file_next.tooltip_text = this.queue.get(
						(this.file_index + 1) % this.file_count).path_basename;
				}
				if (this.queue.size < 2 && this.file_labels.length > 1) {
					this.file_prev.tooltip_text = this.file_labels[
						(this.file_index - 1 + this.file_count) % this.file_count];
					this.file_next.tooltip_text = this.file_labels[
						(this.file_index + 1) % this.file_count];
				}
				this.file_index_changed(pick);
				this.file_menu_popover.popdown();
			});
			this.file_menu_popover = new Gtk.Popover() {
				autohide = false,
				child = this.file_list,
				css_classes = { "oc-review-file-popover" },
			};
			this.file_menu_popover.set_parent(this.file_nav_btn);
			this.file_nav_btn.clicked.connect(() => {
				if (this.file_count < 1) {
					return;
				}
				if (this.file_popover_hide_id != 0) {
					GLib.Source.remove(this.file_popover_hide_id);
					this.file_popover_hide_id = 0;
				}
				if (this.file_menu_popover.visible) {
					((Gtk.Popover) this.file_menu_popover).popdown();
					return;
				}
				this.file_menu_popover.popup();
			});
#if !ANDROID
			var file_anchor_motion = new Gtk.EventControllerMotion();
			file_anchor_motion.enter.connect(() => {
				if (this.file_count < 1) {
					return;
				}
				if (this.file_popover_hide_id != 0) {
					GLib.Source.remove(this.file_popover_hide_id);
					this.file_popover_hide_id = 0;
				}
				this.file_menu_popover.popup();
			});
			file_anchor_motion.leave.connect(() => {
				if (this.file_popover_hide_id != 0) {
					GLib.Source.remove(this.file_popover_hide_id);
				}
				this.file_popover_hide_id = GLib.Timeout.add(750, () => {
					((Gtk.Popover) this.file_menu_popover).popdown();
					this.file_popover_hide_id = 0;
					return false;
				});
			});
			this.file_nav_btn.add_controller(file_anchor_motion);
			var file_popover_motion = new Gtk.EventControllerMotion();
			file_popover_motion.enter.connect(() => {
				if (this.file_popover_hide_id != 0) {
					GLib.Source.remove(this.file_popover_hide_id);
					this.file_popover_hide_id = 0;
				}
			});
			file_popover_motion.leave.connect(() => {
				if (this.file_popover_hide_id != 0) {
					GLib.Source.remove(this.file_popover_hide_id);
				}
				this.file_popover_hide_id = GLib.Timeout.add(750, () => {
					((Gtk.Popover) this.file_menu_popover).popdown();
					this.file_popover_hide_id = 0;
					return false;
				});
			});
			(this.file_menu_popover as Gtk.Widget).add_controller(file_popover_motion);
#endif

			this.map_host = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0) {
				hexpand = true,
				vexpand = false,
				height_request = this.map_height,
			};
			this.map_area = new Gtk.DrawingArea() {
				hexpand = true,
				vexpand = false,
				content_height = this.map_height,
				css_classes = { "oc-diff-hunk-map" },
			};
			this.map_area.set_draw_func((area, cr, w, h) => {
				this.draw_hunk_band(cr, w, h);
			});
			this.map_scroll_left = new Gtk.Button() {
				icon_name = "go-previous-symbolic",
				tooltip_text = "Previous change",
				css_classes = { "oc-diff-map-scroll-btn" },
				visible = false,
			};
			this.map_scroll_left.clicked.connect(() => {
				if (this.hunks.size < 1) {
					return;
				}
				if (this.source_view.current_file == null ||
					this.file_index >= this.queue.size ||
					this.source_view.current_file.path != this.queue.get(this.file_index).path) {
					this.file_index_changed(this.file_index);
					return;
				}
				this.active = this.active < 1 ? this.hunks.size - 1 : this.active - 1;
				this.source_view.navigate_to_line(this.buffer_line(this.active), true);
				switch (this.hunks.get(this.active).decision) {
					case HunkDecision.PENDING:
						this.accept_btn.visible = true;
						this.reject_btn.visible = true;
						this.unapprove_btn.visible = false;
						break;

					default:
						this.accept_btn.visible = false;
						this.reject_btn.visible = false;
						this.unapprove_btn.visible = true;
						break;
				}
				if (this.map_scroll_mode) {
					var ah = this.hunks.get(this.active);
					var vw = (double) this.map_area.get_allocated_width();
					var max_scroll = this.map_content_width - vw;
					if (max_scroll < 0) {
						max_scroll = 0;
					}
					this.map_scroll_x = ah.map_start + ah.map_width * 0.5 - vw * 0.5;
					if (this.map_scroll_x < 0) {
						this.map_scroll_x = 0;
					}
					if (this.map_scroll_x > max_scroll) {
						this.map_scroll_x = max_scroll;
					}
					this.map_scroll_left.sensitive = this.map_scroll_x > 0.5;
					this.map_scroll_right.sensitive = this.map_scroll_x < max_scroll - 0.5;
				}
				this.map_area.queue_draw();
			});
			this.map_scroll_right = new Gtk.Button() {
				icon_name = "go-next-symbolic",
				tooltip_text = "Next change",
				css_classes = { "oc-diff-map-scroll-btn" },
				visible = false,
			};
			this.map_scroll_right.clicked.connect(() => {
				if (this.hunks.size < 1) {
					return;
				}
				if (this.source_view.current_file == null ||
					this.file_index >= this.queue.size ||
					this.source_view.current_file.path != this.queue.get(this.file_index).path) {
					this.file_index_changed(this.file_index);
					return;
				}
				this.active = (this.active + 1) % this.hunks.size;
				this.source_view.navigate_to_line(this.buffer_line(this.active), true);
				switch (this.hunks.get(this.active).decision) {
					case HunkDecision.PENDING:
						this.accept_btn.visible = true;
						this.reject_btn.visible = true;
						this.unapprove_btn.visible = false;
						break;

					default:
						this.accept_btn.visible = false;
						this.reject_btn.visible = false;
						this.unapprove_btn.visible = true;
						break;
				}
				if (this.map_scroll_mode) {
					var ah = this.hunks.get(this.active);
					var vw = (double) this.map_area.get_allocated_width();
					var max_scroll = this.map_content_width - vw;
					if (max_scroll < 0) {
						max_scroll = 0;
					}
					this.map_scroll_x = ah.map_start + ah.map_width * 0.5 - vw * 0.5;
					if (this.map_scroll_x < 0) {
						this.map_scroll_x = 0;
					}
					if (this.map_scroll_x > max_scroll) {
						this.map_scroll_x = max_scroll;
					}
					this.map_scroll_left.sensitive = this.map_scroll_x > 0.5;
					this.map_scroll_right.sensitive = this.map_scroll_x < max_scroll - 0.5;
				}
				this.map_area.queue_draw();
			});
			var map_click = new Gtk.GestureClick();
			map_click.pressed.connect((n, x, y) => {
				this.on_map_clicked(x);
			});
			this.map_area.add_controller(map_click);
			var map_drag = new Gtk.GestureDrag();
			map_drag.drag_begin.connect((start_x, start_y) => {
				this.map_drag_scroll_start = this.map_scroll_x;
			});
			map_drag.drag_update.connect((offset_x, offset_y) => {
				if (!this.map_scroll_mode) {
					return;
				}
				var vw = (double) this.map_area.get_allocated_width();
				var max_scroll = this.map_content_width - vw;
				if (max_scroll < 0) {
					max_scroll = 0;
				}
				this.map_scroll_x = this.map_drag_scroll_start - offset_x;
				if (this.map_scroll_x < 0) {
					this.map_scroll_x = 0;
				}
				if (this.map_scroll_x > max_scroll) {
					this.map_scroll_x = max_scroll;
				}
				this.map_scroll_left.sensitive = this.map_scroll_x > 0.5;
				this.map_scroll_right.sensitive = this.map_scroll_x < max_scroll - 0.5;
				this.map_area.queue_draw();
			});
			this.map_area.add_controller(map_drag);
			var map_motion = new Gtk.EventControllerMotion();
			map_motion.motion.connect((x, y) => {
				var i = this.hunks.index_at(this.map_scroll_mode ? x + this.map_scroll_x : x);
				if (i < 0) {
					this.map_area.tooltip_text = "";
					return;
				}
				var hunk = this.hunks.get(i);
				this.map_area.tooltip_text = hunk.line_start == hunk.line_end
					? "Line %d".printf(hunk.line_start)
					: "Lines %d–%d".printf(hunk.line_start, hunk.line_end);
			});
			this.map_area.add_controller(map_motion);
			this.pending_label = new Gtk.Label("") {
				hexpand = true,
				xalign = 0.5f,
				css_classes = { "oc-diff-pending-label" },
				visible = false,
			};
			var pending_click = new Gtk.GestureClick();
			pending_click.pressed.connect(() => {
				if (this.live_queue) {
					if (this.file_count < 1) {
						return;
					}
					this.file_index_changed(0);
					return;
				}
				if (!this.mock_inactive) {
					return;
				}
				this.mock_inactive = false;
				this.file_index = 0;
				this.file_nav.visible = this.file_count > 1;
				this.pending_label.visible = false;
				this.map_area.visible = true;
				this.active = this.hunks.pending_after(-1);
				this.active = this.active < 0 && this.hunks.size > 0 ? 0 : this.active;
				if (this.active >= 0) {
					this.source_view.navigate_to_line(this.buffer_line(this.active), true);
				}
				var pending = this.active >= 0
					&& this.hunks.get(this.active).decision == HunkDecision.PENDING;
				this.accept_btn.visible = pending;
				this.reject_btn.visible = pending;
				this.unapprove_btn.visible = false;
				this.map_width = 0;
				this.file_index_changed(0);
				GLib.Idle.add_once(() => {
					this.on_width();
				});
			});
			this.pending_label.add_controller(pending_click);
			this.map_host.append(this.map_scroll_left);
			this.map_host.append(this.map_area);
			this.map_host.append(this.map_scroll_right);
			this.map_host.append(this.pending_label);
			this.map_host.notify["width"].connect(() => {
				this.on_width();
			});
			this.map_host.notify["allocated-width"].connect(() => {
				this.on_width();
			});
			this.map_host.realize.connect(() => {
				this.map_width = 0;
				this.on_width();
			});

			var bulk_menu = new GLib.Menu();
			var file_section = new GLib.Menu();
			var accept_file = new GLib.MenuItem("Accept file changes", "bulk.accept-file");
			accept_file.set_icon(new GLib.ThemedIcon("emblem-ok-symbolic"));
			file_section.append_item(accept_file);
			var reject_file = new GLib.MenuItem("Reject file changes", "bulk.reject-file");
			reject_file.set_icon(new GLib.ThemedIcon("dialog-cancel-symbolic"));
			file_section.append_item(reject_file);
			var undo_accept = new GLib.MenuItem("Undo full-file accept", "bulk.undo-accept");
			undo_accept.set_icon(new GLib.ThemedIcon("edit-undo-symbolic"));
			file_section.append_item(undo_accept);
			var undo_reject = new GLib.MenuItem("Undo full-file reject", "bulk.undo-reject");
			undo_reject.set_icon(new GLib.ThemedIcon("edit-undo-symbolic"));
			file_section.append_item(undo_reject);
			bulk_menu.append_section(null, file_section);
			var all_section = new GLib.Menu();
			var accept_all_files = new GLib.MenuItem("Accept changes to all files", null);
			accept_all_files.set_attribute("custom", "s", "accept-all-hold");
			all_section.append_item(accept_all_files);
			var reject_all_files = new GLib.MenuItem("Reject changes to all files", null);
			reject_all_files.set_attribute("custom", "s", "reject-all-hold");
			all_section.append_item(reject_all_files);
			bulk_menu.append_section(null, all_section);
			var bulk_actions = new GLib.SimpleActionGroup();
			var accept_file_action = new GLib.SimpleAction("accept-file", null);
			accept_file_action.activate.connect(() => {
				if (this.file_index >= this.queue.size) {
					return;
				}
				((Gtk.Popover) this.bulk_menu_popover).popdown();
				this.decide_file.begin(this.queue.get(this.file_index).approve_id, 1);
			});
			var reject_file_action = new GLib.SimpleAction("reject-file", null);
			reject_file_action.activate.connect(() => {
				if (this.file_index >= this.queue.size) {
					return;
				}
				((Gtk.Popover) this.bulk_menu_popover).popdown();
				this.decide_file.begin(this.queue.get(this.file_index).approve_id, -1);
			});
			var undo_accept_action = new GLib.SimpleAction("undo-accept", null);
			undo_accept_action.activate.connect(() => {
				this.undo_file.begin();
			});
			var undo_reject_action = new GLib.SimpleAction("undo-reject", null);
			undo_reject_action.activate.connect(() => {
				this.undo_file.begin();
			});
			bulk_actions.add_action(accept_file_action);
			bulk_actions.add_action(reject_file_action);
			bulk_actions.add_action(undo_accept_action);
			bulk_actions.add_action(undo_reject_action);
			this.insert_action_group("bulk", bulk_actions);
			this.bulk_menu_popover = new Gtk.PopoverMenu.from_model(bulk_menu);
			var accept_all_btn = new OLLMcoder.HoldButton() {
				label = "Accept changes to all files",
				icon_name = "emblem-ok-symbolic",
				halign = Gtk.Align.FILL,
			};
			accept_all_btn.short_click.connect(() => {
				if (this.bulk_hold) {
					return;
				}
				this.source_view.manager.notification(new OLLMrpc.Notification() {
					method = "Toast.show",
					message = "Hold to accept all files"
				});
			});
			accept_all_btn.confirmed.connect(() => {
				this.bulk.begin(1);
			});
			this.bulk_menu_popover.add_child(accept_all_btn, "accept-all-hold");
			var reject_all_btn = new OLLMcoder.HoldButton() {
				label = "Reject changes to all files",
				icon_name = "dialog-cancel-symbolic",
				halign = Gtk.Align.FILL,
			};
			reject_all_btn.short_click.connect(() => {
				if (this.bulk_hold) {
					return;
				}
				this.source_view.manager.notification(new OLLMrpc.Notification() {
					method = "Toast.show",
					message = "Hold to reject all files"
				});
			});
			reject_all_btn.confirmed.connect(() => {
				this.bulk.begin(-1);
			});
			this.bulk_menu_popover.add_child(reject_all_btn, "reject-all-hold");
			this.bulk_btn = new Gtk.Button() {
				icon_name = "open-menu-symbolic",
				tooltip_text = "Bulk review actions",
			};
			this.bulk_menu_popover.set_parent(this.bulk_btn);
			((Gtk.Popover) this.bulk_menu_popover).autohide = false;
			((Gtk.Popover) this.bulk_menu_popover).set_position(Gtk.PositionType.TOP);
			this.bulk_btn.clicked.connect(() => {
				if (this.bulk_popover_hide_id != 0) {
					GLib.Source.remove(this.bulk_popover_hide_id);
					this.bulk_popover_hide_id = 0;
				}
				if (this.bulk_menu_popover.visible) {
					((Gtk.Popover) this.bulk_menu_popover).popdown();
					return;
				}
				var undo_on = false;
				if (this.source_view.current_file != null) {
					undo_on = this.source_view.current_file.review_open != null ||
						this.source_view.current_file.review_agent != null;
				}
				((GLib.SimpleAction) bulk_actions.lookup_action(
					"undo-accept")).set_enabled(undo_on);
				((GLib.SimpleAction) bulk_actions.lookup_action(
					"undo-reject")).set_enabled(undo_on);
				this.bulk_menu_popover.popup();
			});
#if !ANDROID
			var bulk_anchor_motion = new Gtk.EventControllerMotion();
			bulk_anchor_motion.enter.connect(() => {
				if (this.bulk_popover_hide_id != 0) {
					GLib.Source.remove(this.bulk_popover_hide_id);
					this.bulk_popover_hide_id = 0;
				}
				this.bulk_menu_popover.popup();
			});
			bulk_anchor_motion.leave.connect(() => {
				if (this.bulk_popover_hide_id != 0) {
					GLib.Source.remove(this.bulk_popover_hide_id);
				}
				this.bulk_popover_hide_id = GLib.Timeout.add(750, () => {
					((Gtk.Popover) this.bulk_menu_popover).popdown();
					this.bulk_popover_hide_id = 0;
					return false;
				});
			});
			this.bulk_btn.add_controller(bulk_anchor_motion);
			var bulk_popover_motion = new Gtk.EventControllerMotion();
			bulk_popover_motion.enter.connect(() => {
				if (this.bulk_popover_hide_id != 0) {
					GLib.Source.remove(this.bulk_popover_hide_id);
					this.bulk_popover_hide_id = 0;
				}
			});
			bulk_popover_motion.leave.connect(() => {
				if (this.bulk_popover_hide_id != 0) {
					GLib.Source.remove(this.bulk_popover_hide_id);
				}
				this.bulk_popover_hide_id = GLib.Timeout.add(750, () => {
					((Gtk.Popover) this.bulk_menu_popover).popdown();
					this.bulk_popover_hide_id = 0;
					return false;
				});
			});
			(this.bulk_menu_popover as Gtk.Widget).add_controller(bulk_popover_motion);
#endif

			footer.append(this.file_nav);
			footer.append(this.map_host);
			footer.append(this.bulk_btn);
			this.append(footer);

			this.review_overlay = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 8) {
				halign = Gtk.Align.FILL,
				valign = Gtk.Align.END,
				vexpand = true,
				hexpand = true,
				spacing = 8,
				css_classes = { "oc-diff-review-overlay" },
			};
			this.feedback_btn = new Gtk.Button.with_label("Feedback") {
				visible = false,
				tooltip_text = "Quick review feedback to the LLM",
			};
			this.feedback_btn.clicked.connect(() => {
				if (this.feedback_menu_popover == null || this.review_responses.size < 1) {
					return;
				}
				if (this.feedback_popover_hide_id != 0) {
					GLib.Source.remove(this.feedback_popover_hide_id);
					this.feedback_popover_hide_id = 0;
				}
				if (this.feedback_menu_popover.visible) {
					((Gtk.Popover) this.feedback_menu_popover).popdown();
					return;
				}
				var hunk_ok = this.active >= 0 && this.active < this.hunks.size
					&& this.hunks.get(this.active).decision == HunkDecision.PENDING;
				for (var ri = 0; ri < this.review_responses.size; ri++) {
					var menu_action = this.feedback_response_actions.lookup(
						"response-%u".printf(ri)) as GLib.SimpleAction;
					if (menu_action == null) {
						continue;
					}
					var resp = this.review_responses.get(ri);
					if (resp.is_bulk) {
						menu_action.set_enabled(true);
						this.feedback_menu_items[ri].set_attribute(
							"tooltip", "s", resp.tooltip);
						continue;
					}
					menu_action.set_enabled(hunk_ok);
					this.feedback_menu_items[ri].set_attribute(
						"tooltip", "s",
						hunk_ok ? resp.tooltip : "Select a pending change");
				}
				this.feedback_menu_popover.popup();
			});
#if !ANDROID
			var feedback_anchor_motion = new Gtk.EventControllerMotion();
			feedback_anchor_motion.enter.connect(() => {
				if (this.feedback_menu_popover == null || this.review_responses.size < 1) {
					return;
				}
				if (this.feedback_popover_hide_id != 0) {
					GLib.Source.remove(this.feedback_popover_hide_id);
					this.feedback_popover_hide_id = 0;
				}
				var hunk_ok = this.active >= 0 && this.active < this.hunks.size
					&& this.hunks.get(this.active).decision == HunkDecision.PENDING;
				for (var ri = 0; ri < this.review_responses.size; ri++) {
					var menu_action = this.feedback_response_actions.lookup(
						"response-%u".printf(ri)) as GLib.SimpleAction;
					if (menu_action == null) {
						continue;
					}
					var resp = this.review_responses.get(ri);
					if (resp.is_bulk) {
						menu_action.set_enabled(true);
						this.feedback_menu_items[ri].set_attribute(
							"tooltip", "s", resp.tooltip);
						continue;
					}
					menu_action.set_enabled(hunk_ok);
					this.feedback_menu_items[ri].set_attribute(
						"tooltip", "s",
						hunk_ok ? resp.tooltip : "Select a pending change");
				}
				this.feedback_menu_popover.popup();
			});
			feedback_anchor_motion.leave.connect(() => {
				if (this.feedback_menu_popover == null) {
					return;
				}
				if (this.feedback_popover_hide_id != 0) {
					GLib.Source.remove(this.feedback_popover_hide_id);
				}
				this.feedback_popover_hide_id = GLib.Timeout.add(750, () => {
					((Gtk.Popover) this.feedback_menu_popover).popdown();
					this.feedback_popover_hide_id = 0;
					return false;
				});
			});
			this.feedback_btn.add_controller(feedback_anchor_motion);
#endif
			this.review_decision_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 8) {
				halign = Gtk.Align.END,
				spacing = 8,
			};
			this.accept_btn = new Gtk.Button.with_label("Accept") {
				css_classes = { "suggested-action" },
				visible = false,
			};
			this.accept_btn.clicked.connect(() => {
				if (this.parts.size < 1) {
					if (this.queue.size < 1 || this.file_index >= this.queue.size) {
						return;
					}
					this.decide_file.begin(
						this.queue.get(this.file_index).approve_id, 1);
					return;
				}
				if (this.active < 0 || this.active >= this.parts.size) {
					for (var i = 0; i < this.parts.size; i++) {
						if (this.parts.get(i).accepted != 0) {
							continue;
						}
						this.active = i;
						this.send_part.begin(1);
						return;
					}
					if (this.queue.size < 1 || this.file_index >= this.queue.size) {
						return;
					}
					this.decide_file.begin(
						this.queue.get(this.file_index).approve_id, 1);
					return;
				}
				this.send_part.begin(1);
			});
			this.reject_btn = new Gtk.Button.with_label("Reject") {
				visible = false,
			};
			this.reject_btn.clicked.connect(() => {
				if (this.parts.size < 1) {
					if (this.queue.size < 1 || this.file_index >= this.queue.size) {
						return;
					}
					this.decide_file.begin(
						this.queue.get(this.file_index).approve_id, -1);
					return;
				}
				if (this.active < 0 || this.active >= this.parts.size) {
					for (var i = 0; i < this.parts.size; i++) {
						if (this.parts.get(i).accepted != 0) {
							continue;
						}
						this.active = i;
						this.send_part.begin(-1);
						return;
					}
					if (this.queue.size < 1 || this.file_index >= this.queue.size) {
						return;
					}
					this.decide_file.begin(
						this.queue.get(this.file_index).approve_id, -1);
					return;
				}
				this.send_part.begin(-1);
			});
			this.unapprove_btn = new Gtk.Button.with_label("Unapprove") {
				visible = false,
			};
			this.unapprove_btn.clicked.connect(() => {
				this.send_part.begin(0);
			});
			this.review_decision_box.append(this.accept_btn);
			this.review_decision_box.append(this.reject_btn);
			this.review_decision_box.append(this.unapprove_btn);
			var overlay_spacer = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0) {
				hexpand = true,
			};
			this.review_overlay.append(this.feedback_btn);
			this.review_overlay.append(overlay_spacer);
			this.review_overlay.append(this.review_decision_box);
			this.add_swatch = new Gtk.Label("") {
				css_classes = { "oc-diff-add-band" },
				visible = false,
			};
			this.remove_swatch = new Gtk.Label("") {
				css_classes = { "oc-diff-remove-band" },
				visible = false,
			};
			this.add_active_swatch = new Gtk.Label("") {
				css_classes = { "oc-diff-add-active" },
				visible = false,
			};
			this.remove_active_swatch = new Gtk.Label("") {
				css_classes = { "oc-diff-remove-active" },
				visible = false,
			};
			this.accepted_swatch = new Gtk.Label("") {
				css_classes = { "oc-diff-accepted" },
				visible = false,
			};
			this.rejected_swatch = new Gtk.Label("") {
				css_classes = { "oc-diff-rejected" },
				visible = false,
			};
			this.append(this.add_swatch);
			this.append(this.remove_swatch);
			this.append(this.add_active_swatch);
			this.append(this.remove_active_swatch);
			this.append(this.accepted_swatch);
			this.append(this.rejected_swatch);
		}

		/**
		 * Programmable review-response menu (Feedback popover).
		 * Emits {@link review_response} only — does not accept/reject/revert.
		 *
		 * @param items quick-review actions supplied by the owner
		 */
		public void responses(Gee.ArrayList<ReviewResponse> items)
		{
			this.review_responses.clear();
			this.feedback_menu_items = {};
			for (var ri = 0; ri < items.size; ri++) {
				this.review_responses.add(items.get(ri));
			}
			var menu = new GLib.Menu();
			this.feedback_menu = menu;
			for (var ri = 0; ri < this.review_responses.size; ri++) {
				var resp_action = new GLib.SimpleAction("response-%u".printf(ri), null);
				resp_action.set_data<ReviewResponse>(
					"review-response", this.review_responses.get(ri));
				resp_action.set_enabled(this.review_responses.get(ri).is_bulk);
				resp_action.activate.connect(() => {
					var resp = resp_action.get_data<ReviewResponse>("review-response");
					if (resp.is_bulk) {
						this.review_response(resp, this.file_index, -1);
						((Gtk.Popover) this.feedback_menu_popover).popdown();
						return;
					}
					if (this.active < 0 || this.active >= this.hunks.size) {
						return;
					}
					if (this.hunks.get(this.active).decision != HunkDecision.PENDING) {
						return;
					}
					this.review_response(resp, this.file_index, this.active);
					this.next();
					((Gtk.Popover) this.feedback_menu_popover).popdown();
				});
				this.feedback_response_actions.add_action(resp_action);
				var resp_item = new GLib.MenuItem(
					this.review_responses.get(ri).label,
					"feedback-resp.response-%u".printf(ri));
				if (this.review_responses.get(ri).tooltip != "") {
					resp_item.set_attribute(
						"tooltip", "s", this.review_responses.get(ri).tooltip);
				}
				menu.append_item(resp_item);
				this.feedback_menu_items += resp_item;
			}
			this.feedback_btn.insert_action_group("feedback-resp", this.feedback_response_actions);
			this.feedback_menu_popover = new Gtk.PopoverMenu.from_model(menu);
			this.feedback_menu_popover.set_parent(this.feedback_btn);
			((Gtk.Popover) this.feedback_menu_popover).autohide = false;
			((Gtk.Popover) this.feedback_menu_popover).set_position(Gtk.PositionType.TOP);
#if !ANDROID
			var feedback_popover_motion = new Gtk.EventControllerMotion();
			feedback_popover_motion.enter.connect(() => {
				if (this.feedback_popover_hide_id != 0) {
					GLib.Source.remove(this.feedback_popover_hide_id);
					this.feedback_popover_hide_id = 0;
				}
			});
			feedback_popover_motion.leave.connect(() => {
				if (this.feedback_popover_hide_id != 0) {
					GLib.Source.remove(this.feedback_popover_hide_id);
				}
				this.feedback_popover_hide_id = GLib.Timeout.add(750, () => {
					((Gtk.Popover) this.feedback_menu_popover).popdown();
					this.feedback_popover_hide_id = 0;
					return false;
				});
			});
			(this.feedback_menu_popover as Gtk.Widget).add_controller(feedback_popover_motion);
#endif
			this.feedback_btn.visible = this.review_responses.size > 0;
		}

		/**
		 * Old Differ path. The client is dropping Differ; new callers
		 * use {@link update_diff} with {@link OLLMfiles.FileDiffPart}.
		 *
		 * @param differ current diff (patches only — ReviewBar does not apply hunks)
		 * @param file_index optional footer file index (-1 = keep current)
		 */
		public void update_diff_old(
			OLLMfiles.Diff.Differ differ,
			int file_index = -1)
		{
			this.parts.clear();
			this.file_index = file_index >= 0 ? file_index : this.file_index;
			this.hunks.clear();
			differ.diff();
			var bi = 0;
			var bulk_decision = HunkDecision.PENDING;
			if (this.file_index < this.file_bulk.length) {
				bulk_decision = this.file_bulk[this.file_index];
			}
			foreach (var patch in differ.patches) {
				var band = new HunkBand(patch) {
					band_index = bi,
				};
				if (bulk_decision != HunkDecision.PENDING) {
					band.decision = bulk_decision;
				}
				this.hunks.add(band);
				bi++;
			}
			this.file_nav.visible = this.live_queue ? this.file_count > 0 : this.file_count > 1;
			this.file_prev.visible = this.file_count > 1;
			this.file_next.visible = this.file_count > 1;
			if (this.file_nav.visible) {
				this.file_nav_btn.label = "File %d of %d".printf(
					this.file_index + 1, this.file_count);
			}
			if (this.mock_inactive) {
				this.pending_label.visible = true;
				this.map_area.visible = false;
				this.map_scroll_left.visible = false;
				this.map_scroll_right.visible = false;
				this.pending_label.label = "%d changes pending review".printf(
					this.file_count);
				this.accept_btn.visible = false;
				this.reject_btn.visible = false;
				this.feedback_btn.visible = false;
				this.unapprove_btn.visible = false;
				return;
			}
			this.pending_label.visible = false;
			this.map_area.visible = true;
			this.active = this.hunks.pending_after(-1);
			this.active = this.active < 0 && this.hunks.size > 0 ? 0 : this.active;
			if (this.active >= 0) {
				this.source_view.navigate_to_line(this.buffer_line(this.active), true);
			}
			var pending = this.active >= 0
				&& this.hunks.get(this.active).decision == HunkDecision.PENDING;
			this.accept_btn.visible = pending;
			this.reject_btn.visible = pending;
			this.feedback_btn.visible = this.review_responses.size > 0;
			this.unapprove_btn.visible = false;
			this.map_width = 0;
			GLib.Idle.add_once(() => {
				this.on_width();
			});
		}

		/**
		 * Paint hunk bands from ''FileHistory.parts''.
		 *
		 * Keeps ''parts'' so the hunk text stays on the client.
		 *
		 * @param parts diff items, remove and add text on each
		 * @param file_index file position in the pending list
		 */
		public void update_diff(
			Gee.ArrayList<OLLMfiles.FileDiffPart> parts,
			int file_index = -1)
		{
			this.place_kept = false;
			if (parts.size < 1) {
				this.parts = parts;
				this.hunks.clear();
				this.active = -1;
				this.visible = this.file_count > 0;
				this.file_nav.visible = this.file_count > 0;
				this.accept_btn.visible = this.file_count > 0;
				this.reject_btn.visible = this.file_count > 0;
				this.unapprove_btn.visible = false;
				if (this.source_view.current_file == null ||
					this.file_index >= this.queue.size ||
					this.source_view.current_file.path != this.queue.get(this.file_index).path) {
					this.accept_btn.visible = false;
					this.reject_btn.visible = false;
				}
				GLib.debug("review bar visible=%s files=%d parts=0 hunks=0",
					this.visible.to_string(), this.file_count);
				return;
			}
			var had_parts = this.parts.size > 0;
			var same_file = this.parts.size > 0 && parts.size > 0
				&& this.parts.get(0).file_history_id == parts.get(0).file_history_id;
			int64 keep_id = 0;
			if (this.active >= 0 && this.active < this.parts.size) {
				keep_id = this.parts.get(this.active).id;
			}
			this.parts = parts;
			this.file_index = file_index >= 0 ? file_index : this.file_index;
			this.hunks.clear();
			var bi = 0;
			var bulk_decision = HunkDecision.PENDING;
			if (this.file_index < this.file_bulk.length) {
				bulk_decision = this.file_bulk[this.file_index];
			}
			foreach (var part in this.parts) {
				var old_count = part.old_line_end < part.old_line_start
					? 0 : (part.old_line_end - part.old_line_start + 1);
				var new_count = part.new_line_end < part.new_line_start
					? 0 : (part.new_line_end - part.new_line_start + 1);
				var op = OLLMfiles.Diff.PatchOperation.REPLACE;
				if (old_count == 0) {
					op = OLLMfiles.Diff.PatchOperation.ADD;
				}
				if (old_count > 0 && new_count == 0) {
					op = OLLMfiles.Diff.PatchOperation.REMOVE;
				}
				var patch = new OLLMfiles.Diff.Patch(
					op, part.old_line_start, part.old_line_end,
					part.new_line_start, part.new_line_end,
					new string[0], new string[0]);
				var band = new HunkBand(patch) {
					band_index = bi,
				};
				switch (part.accepted) {
					case 1:
						band.decision = HunkDecision.ACCEPTED;
						break;

					case -1:
						band.decision = HunkDecision.REJECTED;
						break;

					default:
						break;
				}
				if (bulk_decision != HunkDecision.PENDING) {
					band.decision = bulk_decision;
				}
				this.hunks.add(band);
				bi++;
			}
			this.file_nav.visible = this.live_queue ? this.file_count > 0 : this.file_count > 1;
			this.file_prev.visible = this.file_count > 1;
			this.file_next.visible = this.file_count > 1;
			if (this.file_nav.visible &&
				this.source_view.current_file != null &&
				this.file_index < this.queue.size &&
				this.source_view.current_file.path == this.queue.get(this.file_index).path) {
				this.file_nav_btn.label = "File %d of %d".printf(
					this.file_index + 1, this.file_count);
			}
			if (this.mock_inactive) {
				this.pending_label.visible = true;
				this.map_area.visible = false;
				this.map_scroll_left.visible = false;
				this.map_scroll_right.visible = false;
				this.pending_label.label = "%d changes pending review".printf(
					this.file_count);
				this.accept_btn.visible = false;
				this.reject_btn.visible = false;
				this.feedback_btn.visible = false;
				this.unapprove_btn.visible = false;
				return;
			}
			this.pending_label.visible = false;
			this.map_area.visible = true;
			this.map_host.visible = true;
			if (same_file && keep_id != 0) {
				for (var i = 0; i < this.parts.size; i++) {
					if (this.parts.get(i).id != keep_id) {
						continue;
					}
					this.active = i;
					this.place_kept = true;
					break;
				}
			}
			if (!this.place_kept) {
				this.active = this.hunks.pending_after(-1);
				if (this.active < 0 && this.hunks.size > 0) {
					this.active = 0;
				}
			}
			var editor_is_bar = false;
			if (this.source_view.current_file != null) {
				if (this.file_index < this.queue.size
					&& this.source_view.current_file.path
						== this.queue.get(this.file_index).path) {
					editor_is_bar = true;
				}
				if (!editor_is_bar && this.parts.size > 0) {
					editor_is_bar = true;
				}
			}
			if (editor_is_bar && !this.place_kept && !had_parts && this.active >= 0) {
				this.source_view.navigate_to_line(this.buffer_line(this.active), true);
			}
			var pending = this.active >= 0
				&& this.hunks.get(this.active).decision == HunkDecision.PENDING;
			this.accept_btn.visible = pending && editor_is_bar;
			this.reject_btn.visible = pending && editor_is_bar;
			this.visible = this.file_count > 0 || this.hunks.size > 0;
			GLib.debug("review bar visible=%s files=%d parts=%d hunks=%d",
				this.visible.to_string(), this.file_count, this.parts.size, this.hunks.size);
			this.file_nav.visible = this.live_queue
				? this.file_count > 0
				: this.file_count > 1;
			this.feedback_btn.visible = this.review_responses.size > 0;
			this.unapprove_btn.visible = false;
			this.map_width = 0;
			GLib.Idle.add_once(() => {
				this.on_width();
			});
		}

		/**
		 * Editor line for hunk ''index''.
		 *
		 * Pending hunks insert removed lines before added lines, so
		 * earlier pending removals shift this hunk down. Decided hunks
		 * are plain new-file lines. The Differ path has no parts, so
		 * this returns that band's file line instead.
		 *
		 * @param index hunk position in {@link hunks}
		 * @return 0-based line for {@link SourceView.navigate_to_line}
		 */
		private int buffer_line(int index)
		{
			if (index >= this.parts.size) {
				return this.hunks.get(index).scroll_line;
			}
			var extra = 0;
			for (var n = 0; n < index; n++) {
				if (this.parts.get(n).accepted != 0) {
					continue;
				}
				if (this.parts.get(n).old_line_end < this.parts.get(n).old_line_start) {
					continue;
				}
				extra += this.parts.get(n).old_line_end - this.parts.get(n).old_line_start + 1;
			}
			var top = this.parts.get(index).new_line_start - 1 + extra;
			if (top < 0) {
				return 0;
			}
			return top;
		}

		private void on_width()
		{
			var w = this.map_area.get_allocated_width();
			if (w < 1) {
				w = this.map_host.get_allocated_width();
			}
			if (w < 1 || (w == this.map_width && this.map_width > 0)) {
				return;
			}
			if (this.mock_inactive || this.hunks.size < 1) {
				return;
			}
			this.map_width = w;
			var unit = (double) this.map_height;
			var cap = unit * 2.0;
			var capped = 0.0;
			foreach (var hunk in this.hunks) {
				var band = (double) int.max(1, hunk.line_count) * unit;
				hunk.map_width = band > cap ? cap : band;
				capped += hunk.map_width;
			}
			var gap_count = this.hunks.size > 1 ? this.hunks.size - 1 : 0;
			var pad_slots = gap_count + 2;
			var width = (double) w;
			var gap = unit;
			if (capped + (double) pad_slots * unit > width) {
				gap = unit * 0.5;
			}
			var needs_scroll = capped + (double) pad_slots * gap > width;
			this.map_scroll_mode = needs_scroll;
			this.map_gap_width = gap;
			this.map_scroll_left.visible = needs_scroll;
			this.map_scroll_right.visible = needs_scroll;
			if (!needs_scroll) {
				this.map_scroll_x = 0.0;
			}
			var pos = gap;
			foreach (var hunk in this.hunks) {
				if (hunk.band_index > 0) {
					pos += gap;
				}
				hunk.map_start = pos;
				pos += hunk.map_width;
			}
			if (!needs_scroll) {
				this.map_area.queue_draw();
				return;
			}
			this.map_content_width = pos + gap;
			var max_scroll = this.map_content_width - width;
			if (max_scroll < 0) {
				max_scroll = 0;
			}
			if (this.active >= 0 && this.active < this.hunks.size) {
				var ah = this.hunks.get(this.active);
				this.map_scroll_x = ah.map_start + ah.map_width * 0.5 - width * 0.5;
				if (this.map_scroll_x < 0) {
					this.map_scroll_x = 0;
				}
				if (this.map_scroll_x > max_scroll) {
					this.map_scroll_x = max_scroll;
				}
			}
			this.map_scroll_left.sensitive = this.map_scroll_x > 0.5;
			this.map_scroll_right.sensitive = this.map_scroll_x < max_scroll - 0.5;
			this.map_area.queue_draw();
		}

		private void draw_hunk_band(Cairo.Context cr, int w, int h)
		{
			if (w < 1 || h < 1) {
				return;
			}
			if (!this.mock_inactive && this.hunks.size > 0 && this.map_width != w) {
				this.on_width();
			}
			cr.save();
			cr.rectangle(0.0, 0.0, (double) w, (double) h);
			cr.clip();
			if (this.map_scroll_mode) {
				cr.translate(-this.map_scroll_x, 0.0);
			}
			if (this.map_gap_width > 0.0) {
				cr.set_source_rgb(1.0, 1.0, 1.0);
				cr.rectangle(0.0, 0.0, this.map_gap_width, (double) h);
				cr.fill();
				if (this.hunks.size > 0) {
					var last = this.hunks.get(this.hunks.size - 1);
					cr.rectangle(last.map_start + last.map_width, 0.0,
						this.map_gap_width, (double) h);
					cr.fill();
				}
			}
			foreach (var hunk in this.hunks) {
				if (hunk.band_index > 0 && this.map_gap_width > 0.0) {
					cr.set_source_rgb(1.0, 1.0, 1.0);
					cr.rectangle(hunk.map_start - this.map_gap_width, 0.0,
						this.map_gap_width, (double) h);
					cr.fill();
				}
				var bw = (int) hunk.map_width;
				var index = hunk.band_index;
				if (bw < 1 || index < 0 || index >= this.hunks.size) {
					continue;
				}
				cr.save();
				cr.translate(hunk.map_start, 0.0);
				if (hunk.decision == HunkDecision.ACCEPTED) {
					var accepted = this.accepted_swatch.get_color();
					cr.set_source_rgba(accepted.red, accepted.green, accepted.blue, 1.0);
					cr.rectangle(0.0, 0.0, (double) bw, (double) h);
					cr.fill();
					if (index == this.active) {
						cr.set_source_rgb(0.0, 0.0, 0.0);
						cr.set_line_width(2.0);
						cr.rectangle(1.0, 1.0, (double) bw - 2.0, (double) h - 2.0);
						cr.stroke();
					}
					cr.restore();
					continue;
				}
				if (hunk.decision == HunkDecision.REJECTED) {
					var rejected = this.rejected_swatch.get_color();
					cr.set_source_rgba(rejected.red, rejected.green, rejected.blue, 1.0);
					cr.rectangle(0.0, 0.0, (double) bw, (double) h);
					cr.fill();
					if (index == this.active) {
						cr.set_source_rgb(0.0, 0.0, 0.0);
						cr.set_line_width(2.0);
						cr.rectangle(1.0, 1.0, (double) bw - 2.0, (double) h - 2.0);
						cr.stroke();
					}
					cr.restore();
					continue;
				}
				var add_wash = this.add_swatch.get_color();
				var remove_wash = this.remove_swatch.get_color();
				if (index == this.active) {
					add_wash = this.add_active_swatch.get_color();
					remove_wash = this.remove_active_swatch.get_color();
				}
				switch (hunk.operation) {
					case OLLMfiles.Diff.PatchOperation.ADD:
						cr.set_source_rgba(add_wash.red, add_wash.green, add_wash.blue, 1.0);
						cr.rectangle(0.0, 0.0, (double) bw, (double) h);
						cr.fill();
						break;

					case OLLMfiles.Diff.PatchOperation.REMOVE:
						cr.set_source_rgba(remove_wash.red, remove_wash.green, remove_wash.blue, 1.0);
						cr.rectangle(0.0, 0.0, (double) bw, (double) h);
						cr.fill();
						break;

					default:
						cr.set_source_rgba(remove_wash.red, remove_wash.green, remove_wash.blue, 1.0);
						cr.rectangle(0.0, 0.0, (double) bw * 0.5, (double) h);
						cr.fill();
						cr.set_source_rgba(add_wash.red, add_wash.green, add_wash.blue, 1.0);
						cr.rectangle((double) bw * 0.5, 0.0, (double) bw * 0.5, (double) h);
						cr.fill();
						break;
				}
				if (index == this.active) {
					cr.set_source_rgb(0.0, 0.0, 0.0);
					cr.set_line_width(2.0);
					cr.rectangle(1.0, 1.0, (double) bw - 2.0, (double) h - 2.0);
					cr.stroke();
				}
				cr.restore();
			}
			cr.restore();
		}

		private void next()
		{
			this.active = this.hunks.pending_after(this.active);
			if (this.source_view.current_file == null ||
				this.file_index >= this.queue.size ||
				this.source_view.current_file.path != this.queue.get(this.file_index).path) {
				return;
			}
			if (this.active >= 0) {
				this.source_view.navigate_to_line(this.buffer_line(this.active), true);
			}
			var pending = this.active >= 0;
			this.accept_btn.visible = pending;
			this.reject_btn.visible = pending;
			this.unapprove_btn.visible = false;
			if (!this.map_scroll_mode || this.active < 0) {
				this.map_area.queue_draw();
				return;
			}
			var ah = this.hunks.get(this.active);
			var vw = (double) this.map_area.get_allocated_width();
			var max_scroll = this.map_content_width - vw;
			if (max_scroll < 0) {
				max_scroll = 0;
			}
			this.map_scroll_x = ah.map_start + ah.map_width * 0.5 - vw * 0.5;
			if (this.map_scroll_x < 0) {
				this.map_scroll_x = 0;
			}
			if (this.map_scroll_x > max_scroll) {
				this.map_scroll_x = max_scroll;
			}
			this.map_scroll_left.sensitive = this.map_scroll_x > 0.5;
			this.map_scroll_right.sensitive = this.map_scroll_x < max_scroll - 0.5;
			this.map_area.queue_draw();
		}

		private void on_map_clicked(double x)
		{
			if (this.mock_inactive || this.hunks.size < 1) {
				return;
			}
			var map_x = this.map_scroll_mode ? x + this.map_scroll_x : x;
			var i = this.hunks.index_at(map_x);
			if (i < 0) {
				this.active = -1;
				this.accept_btn.visible = false;
				this.reject_btn.visible = false;
				this.unapprove_btn.visible = false;
				this.map_area.queue_draw();
				return;
			}
			var rejected_file = this.source_view.current_file != null &&
				this.source_view.current_file.delete_id > 0 && this.queue.size == 0;
			if (this.active == i && !rejected_file) {
				return;
			}
			this.active = i;
			if (this.source_view.current_file == null ||
				(!rejected_file && (this.file_index >= this.queue.size ||
					this.source_view.current_file.path != this.queue.get(this.file_index).path))) {
				this.file_index_changed(this.file_index);
				this.map_area.queue_draw();
				return;
			}
			this.source_view.navigate_to_line(this.buffer_line(i), true);
			switch (this.hunks.get(i).decision) {
				case HunkDecision.PENDING:
					this.accept_btn.visible = true;
					this.reject_btn.visible = true;
					this.unapprove_btn.visible = false;
					break;

				default:
					this.accept_btn.visible = false;
					this.reject_btn.visible = false;
					this.unapprove_btn.visible = true;
					break;
			}
			if (this.map_scroll_mode) {
				var ah = this.hunks.get(i);
				var vw = (double) this.map_area.get_allocated_width();
				var max_scroll = this.map_content_width - vw;
				if (max_scroll < 0) {
					max_scroll = 0;
				}
				this.map_scroll_x = ah.map_start + ah.map_width * 0.5 - vw * 0.5;
				if (this.map_scroll_x < 0) {
					this.map_scroll_x = 0;
				}
				if (this.map_scroll_x > max_scroll) {
					this.map_scroll_x = max_scroll;
				}
				this.map_scroll_left.sensitive = this.map_scroll_x > 0.5;
				this.map_scroll_right.sensitive = this.map_scroll_x < max_scroll - 0.5;
			}
			this.map_area.queue_draw();
		}

		private void run_decision_deferred()
		{
			this.decision_hold = false;
#if !ANDROID
			if (this.source_view.current_file != null
				&& this.source_view.current_file.delete_id == 0) {
				this.source_view.source_view.editable = true;
			}
#endif
			if (this.decision_refresh_pending) {
				this.decision_refresh_pending = false;
				this.source_view.manager.review_files.refresh.begin();
			}
			if (this.decision_staged_file != null) {
				var staged = this.decision_staged_file;
				this.decision_staged_file = null;
				this.source_view.apply_staged_edits.begin(staged);
			}
			if (this.pending_part_actions.size > 0) {
				var deferred_action = this.pending_part_actions.get(0);
				this.pending_part_actions.remove_at(0);
				this.send_part.begin(deferred_action);
				return;
			}
			if (this.pending_file_history_id == 0) {
				return;
			}
			var deferred_id = this.pending_file_history_id;
			var deferred_file_action = this.pending_file_action;
			this.pending_file_history_id = 0;
			this.decide_file.begin(deferred_id, deferred_file_action);
		}

		/**
		 * ''FileDiffPart.apply'' for the active hunk, then the next pending band.
		 *
		 * {@link paint_span} updates that hunk in the open buffer.
		 * It does not reread the file.
		 *
		 * @param action 1 accept, -1 reject, 0 reset
		 */
		private async void send_part(int action)
		{
			if (this.active < 0 || this.active >= this.parts.size) {
				return;
			}
			if (action != 0 && this.parts.get(this.active).accepted != 0) {
				return;
			}
			if (action == 0 && this.parts.get(this.active).accepted == 0) {
				return;
			}
			if (this.decision_hold) {
				this.pending_part_actions.add(action);
				return;
			}
			var part_index = this.active;
			var before = this.parts.get(part_index);
			var file = this.source_view.current_file;
			if (file != null && file.pending_update) {
				before.accepted = action;
				switch (action) {
					case 1:
						this.hunks.get(part_index).decision = HunkDecision.ACCEPTED;
						break;
					case -1:
						this.hunks.get(part_index).decision = HunkDecision.REJECTED;
						break;
					default:
						this.hunks.get(part_index).decision = HunkDecision.PENDING;
						break;
				}
				if (action != 0) {
					this.next();
				}
				this.map_area.queue_draw();
				return;
			}
			this.decision_hold = true;
#if !ANDROID
			this.source_view.source_view.editable = false;
#endif
			OLLMrpc.Response response;
			try {
				response = yield this.source_view.manager.rpc.call(new OLLMrpc.Request() {
					method = "FileDiffPart.apply",
					args = OLLMrpc.args("xi", before.id, action)
				});
			} catch (GLib.Error e) {
				GLib.warning("Failed to apply diff item: %s", e.message);
				this.run_decision_deferred();
				return;
			}
			if (response.error != null
				|| part_index >= this.parts.size || part_index >= this.hunks.size) {
				if (response.error != null) {
					GLib.warning("Failed to apply diff item: %s", response.error.message);
				}
				this.run_decision_deferred();
				return;
			}
			this.parts.set(part_index,
				(OLLMfiles.FileDiffPart) response.retval.get_object());
			switch (action) {
				case 1:
					this.hunks.get(part_index).decision = HunkDecision.ACCEPTED;
					break;

				case -1:
					this.hunks.get(part_index).decision = HunkDecision.REJECTED;
					break;

				default:
					this.hunks.get(part_index).decision = HunkDecision.PENDING;
					break;
			}
			if (action == 0) {
				this.accept_btn.visible = true;
				this.reject_btn.visible = true;
				this.unapprove_btn.visible = false;
				this.map_area.queue_draw();
			}
			if (action != 0) {
				this.next();
			}
			var delete_id = int64.parse(response.msg);
			if (file != null && file == this.source_view.current_file) {
				if (delete_id > 0) {
					file.delete_id = delete_id;
					yield this.source_view.manager.review_files.refresh();
					this.run_decision_deferred();
					return;
				}
				this.paint_span(file, before, part_index, action);
				if (file.delete_id > 0 && action == 0) {
					file.delete_id = 0;
					yield this.source_view.manager.review_files.refresh();
					this.run_decision_deferred();
					return;
				}
			}
			var chunk_open = false;
			foreach (var part in this.parts) {
				if (part.accepted == 0) {
					chunk_open = true;
					break;
				}
			}
			if (!chunk_open) {
				yield this.source_view.manager.review_files.refresh();
			}
			this.run_decision_deferred();
		}

		/**
		 * Write one decided hunk into the open buffer.
		 *
		 * Returns when file is null. Accept drops the red preview
		 * and the highlight on the lines that stay. Reject writes
		 * ''hunk_remove''. Unapprove puts the red and green preview
		 * back.
		 *
		 * @param file open file, or null when nothing is current
		 * @param before hunk as it was before the apply reply
		 * @param part_index position in {@link parts}
		 * @param action 1 accept, -1 reject, 0 reset
		 */
		private void paint_span(
			OLLMfiles.File? file,
			OLLMfiles.FileDiffPart before,
			int part_index,
			int action)
		{
			if (file == null) {
				return;
			}
			if (file != this.source_view.current_file) {
				return;
			}
			var add_count = before.new_line_end < before.new_line_start
				? 0 : (before.new_line_end - before.new_line_start + 1);
			var remove_count = before.old_line_end < before.old_line_start
				? 0 : (before.old_line_end - before.old_line_start + 1);
			var extra = 0;
			for (var n = 0; n < part_index; n++) {
				if (this.parts.get(n).accepted != 0) {
					continue;
				}
				if (this.parts.get(n).old_line_end < this.parts.get(n).old_line_start) {
					continue;
				}
				extra += this.parts.get(n).old_line_end - this.parts.get(n).old_line_start + 1;
			}
			var top = before.new_line_start - 1 + extra;
			if (top < 0) {
				top = 0;
			}
			var buffer = file.buffer as GtkSource.Buffer;
			var add_tag = buffer.tag_table.lookup("diff-add");
			var remove_tag = buffer.tag_table.lookup("diff-remove");
			if (action == 1 && remove_count > 0) {
				Gtk.TextIter start_iter;
				Gtk.TextIter end_iter;
				buffer.get_iter_at_line(out start_iter, top);
				if (!buffer.get_iter_at_line(out end_iter, top + remove_count)) {
					buffer.get_end_iter(out end_iter);
				}
				buffer.delete(ref start_iter, ref end_iter);
			}
			if (action == 1 && add_count > 0) {
				Gtk.TextIter start_iter;
				Gtk.TextIter end_iter;
				buffer.get_iter_at_line(out start_iter, top);
				if (!buffer.get_iter_at_line(out end_iter, top + add_count)) {
					buffer.get_end_iter(out end_iter);
				}
				buffer.remove_tag(add_tag, start_iter, end_iter);
				buffer.remove_tag(remove_tag, start_iter, end_iter);
				buffer.remove_source_marks(start_iter, end_iter, "diff-add");
				buffer.remove_source_marks(start_iter, end_iter, "diff-remove");
			}
			if (action == -1) {
				Gtk.TextIter start_iter;
				Gtk.TextIter end_iter;
				var painted = remove_count + add_count;
				buffer.get_iter_at_line(out start_iter, top);
				end_iter = start_iter;
				var at_end = start_iter.is_end();
				if (painted > 0 && buffer.get_iter_at_line(out end_iter, top + painted)) {
					at_end = false;
				}
				if (painted > 0 && at_end) {
					buffer.get_end_iter(out end_iter);
				}
				if (painted > 0) {
					buffer.delete(ref start_iter, ref end_iter);
				}
				if (before.hunk_remove != "") {
					var replacement = before.hunk_remove;
					if (!at_end) {
						replacement = before.hunk_remove + "\n";
					}
					buffer.insert(ref start_iter, replacement, -1);
				}
			}
			if (action == 0 && before.accepted == -1) {
				Gtk.TextIter start_iter;
				Gtk.TextIter end_iter;
				buffer.get_iter_at_line(out start_iter, top);
				end_iter = start_iter;
				var at_end = start_iter.is_end();
				if (remove_count > 0 && buffer.get_iter_at_line(out end_iter, top + remove_count)) {
					at_end = false;
				}
				if (remove_count > 0 && at_end) {
					buffer.get_end_iter(out end_iter);
				}
				if (remove_count > 0) {
					buffer.delete(ref start_iter, ref end_iter);
				}
				var preview = before.hunk_remove == "" ? before.hunk_add
					: (before.hunk_add == "" ? before.hunk_remove
						: before.hunk_remove + "\n" + before.hunk_add);
				if (preview != "" && !at_end) {
					preview = preview + "\n";
				}
				if (preview != "") {
					buffer.insert(ref start_iter, preview, -1);
				}
			}
			if (action == 0 && before.accepted == 1 && remove_count > 0) {
				Gtk.TextIter start_iter;
				var at_end = !buffer.get_iter_at_line(out start_iter, top);
				if (at_end) {
					buffer.get_end_iter(out start_iter);
				}
				var replacement = before.hunk_remove;
				if (!at_end) {
					replacement = before.hunk_remove + "\n";
				}
				buffer.insert(ref start_iter, replacement, -1);
			}
			if (action == 0 && before.accepted != 0 && remove_count > 0) {
				Gtk.TextIter tag_start;
				Gtk.TextIter tag_end;
				buffer.get_iter_at_line(out tag_start, top);
				if (!buffer.get_iter_at_line(out tag_end, top + remove_count)) {
					buffer.get_end_iter(out tag_end);
				}
				buffer.apply_tag(remove_tag, tag_start, tag_end);
				for (var line = top; line < top + remove_count; line++) {
					Gtk.TextIter mark_at;
					if (!buffer.get_iter_at_line(out mark_at, line)) {
						continue;
					}
					buffer.create_source_mark(null, "diff-remove", mark_at);
				}
			}
			if (action == 0 && before.accepted != 0 && add_count > 0) {
				Gtk.TextIter tag_start;
				Gtk.TextIter tag_end;
				buffer.get_iter_at_line(out tag_start, top + remove_count);
				if (!buffer.get_iter_at_line(out tag_end, top + remove_count + add_count)) {
					buffer.get_end_iter(out tag_end);
				}
				buffer.apply_tag(add_tag, tag_start, tag_end);
				for (var line = top + remove_count; line < top + remove_count + add_count; line++) {
					Gtk.TextIter mark_at;
					if (!buffer.get_iter_at_line(out mark_at, line)) {
						continue;
					}
					buffer.create_source_mark(null, "diff-add", mark_at);
				}
			}
			buffer.set_modified(false);
		}

		/**
		 * ''FileHistory.decide'' for one pending row.
		 *
		 * When that row is the open file, the source buffer deletes
		 * each hunk's line range and inserts the hunk text, from
		 * the bottom upward, before the next paint. The reply's
		 * shifted line numbers are not used for that edit.
		 *
		 * @param history_id file_history.id
		 * @param action 1 accept, -1 reject, 0 reset
		 */
		private async void decide_file(int64 history_id, int action)
		{
			if (this.decision_hold) {
				this.pending_file_history_id = history_id;
				this.pending_file_action = action;
				return;
			}
			var file = this.source_view.current_file;
			if (file != null && file.pending_update) {
				for (var i = 0; i < this.parts.size; i++) {
					if (action != 0 && this.parts.get(i).accepted != 0) {
						continue;
					}
					this.parts.get(i).accepted = action;
					if (i >= this.hunks.size) {
						continue;
					}
					this.hunks.get(i).decision = action == 1 ? HunkDecision.ACCEPTED
						: (action == -1 ? HunkDecision.REJECTED : HunkDecision.PENDING);
				}
				this.map_area.queue_draw();
				return;
			}
			this.decision_hold = true;
#if !ANDROID
			this.source_view.source_view.editable = false;
#endif
			OLLMrpc.Response response;
			try {
				response = yield this.source_view.manager.rpc.call(new OLLMrpc.Request() {
					method = "FileHistory.decide",
					args = OLLMrpc.args("xi", history_id, action)
				});
			} catch (GLib.Error e) {
				GLib.warning("Failed to decide file: %s", e.message);
				this.run_decision_deferred();
				return;
			}
			if (response.error != null
				|| file == null || this.queue.size < 1
				|| this.file_index >= this.queue.size
				|| this.queue.get(this.file_index).approve_id != history_id) {
				if (response.error != null) {
					GLib.warning("Failed to decide file: %s", response.error.message);
				}
				this.run_decision_deferred();
				return;
			}
			var delete_id = int64.parse(response.msg);
			if (delete_id > 0 || file != this.source_view.current_file) {
				if (delete_id > 0 && file == this.source_view.current_file) {
					this.update_diff(
						(Gee.ArrayList<OLLMfiles.FileDiffPart>) response.retval.get_object(),
						this.file_index);
					file.delete_id = delete_id;
				}
				yield this.source_view.manager.review_files.refresh();
				this.run_decision_deferred();
				return;
			}
			var ordered = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
			ordered.add_all(this.parts);
			ordered.sort((a, b) => {
				return b.new_line_start - a.new_line_start;
			});
			foreach (var before in ordered) {
				if (!((action == 0 && before.accepted == -1) || (action == -1 && before.accepted == 0))) {
					continue;
				}
				var add_count = before.new_line_end < before.new_line_start
					? 0 : (before.new_line_end - before.new_line_start + 1);
				var remove_count = before.old_line_end < before.old_line_start
					? 0 : (before.old_line_end - before.old_line_start + 1);
				var span = before.accepted == -1 ? remove_count : add_count;
				var want = action == -1 ? before.hunk_remove : before.hunk_add;
				var buffer = file.buffer as Gtk.TextBuffer;
				Gtk.TextIter start_iter;
				Gtk.TextIter end_iter;
				buffer.get_iter_at_line(out start_iter, before.new_line_start - 1);
				end_iter = start_iter;
				var at_end = start_iter.is_end();
				if (span > 0 && buffer.get_iter_at_line(
					out end_iter, before.new_line_start - 1 + span)) {
					at_end = false;
				}
				if (span > 0 && at_end) {
					buffer.get_end_iter(out end_iter);
				}
				buffer.delete(ref start_iter, ref end_iter);
				if (want != "") {
					var replacement = want;
					if (!at_end) {
						replacement = want + "\n";
					}
					buffer.insert(ref start_iter, replacement, -1);
				}
			}
			yield this.source_view.show_pending_diff(file);
			yield this.source_view.manager.review_files.refresh();
			this.run_decision_deferred();
		}

		/**
		 * Roll the open file back to its latest review snapshot.
		 *
		 * The agent snapshot wins when it is set. A file whose
		 * hunks are all rejected is saved from that text and
		 * shown as a new pending review. Any other file is
		 * reset on the snapshot history, then the snapshot's
		 * non-zero decisions are sent again.
		 */
		private async void undo_file()
		{
			if (this.source_view.current_file == null) {
				return;
			}
			var snap = this.source_view.current_file.review_open;
			if (this.source_view.current_file.review_agent != null) {
				snap = this.source_view.current_file.review_agent;
			}
			if (snap == null) {
				return;
			}
			((Gtk.Popover) this.bulk_menu_popover).popdown();
			var rejected_file = this.parts.size > 0;
			for (var i = 0; i < this.parts.size; i++) {
				if (this.parts.get(i).accepted == -1) {
					continue;
				}
				rejected_file = false;
				break;
			}
			if (rejected_file &&
				this.source_view.current_file.buffer.contents() != snap.buffer.contents()) {
				try {
					yield this.source_view.current_file.rpc_write(
						snap.buffer.contents(), "f", "", 0, false);
				} catch (GLib.Error e) {
					GLib.warning("Failed to restore review text: %s", e.message);
					return;
				}
				yield this.source_view.manager.review_files.refresh();
				yield this.source_view.show_pending_diff(this.source_view.current_file);
				return;
			}
			if (snap.staged_parts.size < 1) {
				return;
			}
			var history_id = snap.staged_parts.get(0).file_history_id;
			if (history_id == 0) {
				return;
			}
			OLLMrpc.Response response;
			try {
				response = yield this.source_view.manager.rpc.call(new OLLMrpc.Request() {
					method = "FileHistory.decide",
					args = OLLMrpc.args("xi", history_id, 0)
				});
			} catch (GLib.Error e) {
				GLib.warning("Failed to restore review: %s", e.message);
				return;
			}
			if (response.error != null) {
				GLib.warning("Failed to restore review: %s", response.error.message);
				return;
			}
			for (var i = 0; i < snap.staged_parts.size; i++) {
				var decided = snap.staged_parts.get(i);
				if (decided.accepted == 0) {
					continue;
				}
				try {
					yield this.source_view.manager.rpc.call(new OLLMrpc.Request() {
						method = "FileDiffPart.apply",
						args = OLLMrpc.args("xi", decided.id, decided.accepted)
					});
				} catch (GLib.Error e) {
					GLib.warning("Failed to restore a hunk decision: %s", e.message);
				}
			}
			yield this.source_view.manager.review_files.refresh();
			yield this.source_view.show_pending_diff(this.source_view.current_file);
		}

		/**
		 * Decide each file queued when the hold began.
		 *
		 * One ''FileHistory.decide'' at a time. A failed path is
		 * toasted and left queued. The bar closes when every path
		 * succeeds. Queue paints wait until the set finishes.
		 *
		 * @param action 1 accept, -1 reject
		 */
		private async void bulk(int action)
		{
			if (this.bulk_hold || this.queue.size < 1) {
				return;
			}
			var rows = new Gee.ArrayList<OLLMfiles.FileWithHistory>();
			rows.add_all(this.queue);
			this.bulk_hold = true;
			((Gtk.Popover) this.bulk_menu_popover).popdown();
			var failed = false;
			for (var i = 0; i < rows.size; i++) {
				OLLMrpc.Response response;
				try {
					response = yield this.source_view.manager.rpc.call(new OLLMrpc.Request() {
						method = "FileHistory.decide",
						args = OLLMrpc.args("xi", rows.get(i).approve_id, action)
					});
				} catch (GLib.Error e) {
					failed = true;
					GLib.warning("Failed to decide file: %s", e.message);
					this.source_view.manager.notification(new OLLMrpc.Notification() {
						method = "Toast.show",
						message = rows.get(i).path
					});
					continue;
				}
				if (response.error == null) {
					continue;
				}
				failed = true;
				GLib.warning("Failed to decide file: %s", response.error.message);
				this.source_view.manager.notification(new OLLMrpc.Notification() {
					method = "Toast.show",
					message = rows.get(i).path
				});
			}
			this.bulk_hold = false;
			if (!failed) {
				this.parts.clear();
				this.hunks.clear();
				this.visible = false;
				this.accept_btn.visible = false;
				this.reject_btn.visible = false;
			}
			yield this.source_view.manager.review_files.refresh();
		}

		/**
		 * Replace the footer file list from the live pending queue.
		 *
		 * Basename order, then full path. The queue stores the
		 * ``FileWithHistory`` rows passed in. ``current_file`` is the
		 * open editor file, or null when none is open. The open row
		 * gets a select icon when it is in that list. No pending /
		 * partial / decided glyphs.
		 *
		 * @param pending pending rows (copied, then sorted)
		 * @param current_file open editor file, or null
		 */
		public void sync_pending(
			Gee.ArrayList<OLLMfiles.FileWithHistory> pending,
			OLLMfiles.File? current_file)
		{
			this.live_queue = true;
			var rows = new Gee.ArrayList<OLLMfiles.FileWithHistory>();
			rows.add_all(pending);
			rows.sort((a, b) => {
				var cmp = a.path_basename.collate(b.path_basename);
				if (cmp != 0) {
					return cmp;
				}
				return a.path.collate(b.path);
			});
			var on_list = false;
			this.file_index = 0;
			if (current_file != null) {
				for (var i = 0; i < rows.size; i++) {
					if (rows.get(i).path != current_file.path) {
						continue;
					}
					on_list = true;
					this.file_index = i;
				}
			}
			this.queue = rows;
			this.file_count = this.queue.size;
			this.file_bulk = new HunkDecision[int.max(1, this.file_count)];
			this.file_prev.visible = this.file_count > 1 && on_list;
			this.file_next.visible = this.file_count > 1 && on_list;
			this.file_nav.hexpand = false;
			this.file_nav_btn.hexpand = false;
			this.file_nav.halign = Gtk.Align.START;
			this.map_host.visible = on_list;
			this.bulk_btn.visible = on_list;
			if (this.file_count < 1) {
				var keep_bar = current_file != null && this.parts.size > 0;
				if (keep_bar) {
					foreach (var part in this.parts) {
						if (part.accepted == 0) {
							keep_bar = false;
							break;
						}
					}
				}
				if (keep_bar) {
					this.visible = true;
					this.file_nav.visible = false;
					this.map_host.visible = true;
					this.map_area.visible = true;
					this.accept_btn.visible = false;
					this.reject_btn.visible = false;
					this.pending_label.visible = false;
					return;
				}
				this.visible = false;
				this.file_nav.visible = false;
				this.accept_btn.visible = false;
				this.reject_btn.visible = false;
				this.pending_label.visible = false;
				this.map_area.visible = false;
				return;
			}
			this.visible = true;
			this.file_nav.visible = true;
			GLib.debug("review queue files=%d visible=%s",
				this.file_count, this.visible.to_string());
			if (on_list) {
				this.file_nav_btn.label = "File %d of %d".printf(
					this.file_index + 1, this.file_count);
				this.file_nav_btn.remove_css_class("oc-review-cta");
				this.accept_btn.visible = true;
				this.reject_btn.visible = true;
				this.pending_label.visible = false;
				this.map_area.visible = true;
			}
			if (!on_list) {
				this.file_index = 0;
				this.file_nav_btn.label = "changes need reviewing";
				this.file_nav_btn.add_css_class("oc-review-cta");
				this.accept_btn.visible = false;
				this.reject_btn.visible = false;
				this.pending_label.visible = false;
				this.map_area.visible = false;
				this.map_scroll_left.visible = false;
				this.map_scroll_right.visible = false;
			}
			if (this.file_count > 1) {
				this.file_prev.tooltip_text = this.queue.get(
					(this.file_index - 1 + this.file_count) % this.file_count).path_basename;
				this.file_next.tooltip_text = this.queue.get(
					(this.file_index + 1) % this.file_count).path_basename;
			}
			if (on_list) {
				this.map_area.visible = true;
			}
			this.file_list = new Gtk.ListBox() {
				selection_mode = Gtk.SelectionMode.NONE,
				activate_on_single_click = true,
				css_classes = { "oc-review-file-list" },
			};
			var project = this.source_view.manager.active_project;
			for (var fi = 0; fi < this.queue.size; fi++) {
				var rel = this.queue.get(fi).path;
				if (project != null && rel.has_prefix(project.path)) {
					rel = rel.substring(project.path.length);
					if (rel.has_prefix("/")) {
						rel = rel.substring(1);
					}
				}
				var row = this.queue.get(fi);
				var row_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6) {
					hexpand = true,
				};
				switch (row.last_change_type) {
					case "added":
						row_box.append(new Gtk.Image.from_icon_name("list-add-symbolic"));
						break;

					case "deleted":
						row_box.append(new Gtk.Image.from_icon_name("user-trash-symbolic"));
						break;

					case "modified":
						row_box.append(new Gtk.Image.from_icon_name("document-edit-symbolic"));
						break;

					default:
						break;
				}
				var name = new Gtk.Label(row.path_basename) {
					xalign = 0.0f,
					hexpand = true,
					tooltip_text = rel,
				};
				if (on_list && fi == this.file_index) {
					name.add_css_class("oc-review-file-current");
				}
				row_box.append(name);
				this.file_list.append(row_box);
			}
			this.file_list.row_activated.connect((line) => {
				var pick = line.get_index();
				if (pick < 0 || pick >= this.queue.size) {
					this.file_menu_popover.popdown();
					return;
				}
				var open_path = "";
				if (this.source_view.current_file != null) {
					open_path = this.source_view.current_file.path;
				}
				if (open_path == this.queue.get(pick).path) {
					this.file_menu_popover.popdown();
					return;
				}
				this.file_index = pick;
				this.file_nav_btn.label = "File %d of %d".printf(
					pick + 1, this.file_count);
				this.file_nav_btn.remove_css_class("oc-review-cta");
				if (this.queue.size > 1) {
					this.file_prev.tooltip_text = this.queue.get(
						(this.file_index - 1 + this.file_count) % this.file_count).path_basename;
					this.file_next.tooltip_text = this.queue.get(
						(this.file_index + 1) % this.file_count).path_basename;
				}
				if (this.queue.size < 2 && this.file_labels.length > 1) {
					this.file_prev.tooltip_text = this.file_labels[
						(this.file_index - 1 + this.file_count) % this.file_count];
					this.file_next.tooltip_text = this.file_labels[
						(this.file_index + 1) % this.file_count];
				}
				this.file_index_changed(pick);
				this.file_menu_popover.popdown();
			});
			this.file_menu_popover.child = this.file_list;
		}
	}
}
