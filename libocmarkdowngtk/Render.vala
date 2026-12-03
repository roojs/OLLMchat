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

namespace MarkdownGtk
{
	/**
	 * Renders markdown content to a Gtk.TextBuffer using a
	 * state-based renderer.
	 * 
	 * Processes markdown blocks and spans, converting them to
	 * Pango markup and inserting them into the specified TextBuffer range.
	 * 
	 * ## Entry Points
	 * 
	 * The Render class provides three public methods for processing content:
	 * 
	 * - {@link add}: Adds text to be parsed and rendered incrementally. Use this
	 * for streaming content where you receive chunks over time.
	 * 
	 * - {@link add_start}: Starts a new chunk of content. This resets the parser's internal state and
	 * should be called when beginning a new content block. You should call {@link flush} before calling this if you've been
	 * adding content with {@link add}.
	 * 
	 * - {@link flush}: Finalizes the current chunk. Call this before starting a new chunk with {@link add_start} 
	 * to ensure all pending content is processed.
	 * 
	 * HTML tags embedded in the markdown content are automatically parsed and
	 * handled. The parser recognizes HTML tags and creates states for them. You
	 * only need to provide opening HTML tags in your content. The renderer
	 * automatically handles closing tags when the corresponding state is closed
	 * or when flush is called.
	 */
	public class Render : Markdown.RenderBase
	{
		public TopState? top_state { get; internal set; default = null; }
		public State? current_state { get; internal set; default = null; }
		
		// Link input: Gtk.GestureClick + EventControllerMotion live on {@link MarkdownGtk.RenderBox};
		// {@link MarkdownGtk.Render} connects to {@link MarkdownGtk.RenderBox}'s link signals.
		public MarkdownGtk.RenderBox box { get; set; }
		public Gtk.TextView? current_textview { get; internal set; default = null; }
		public Gtk.TextBuffer? current_buffer { get; internal set; default = null; }
		
		// Configuration
		public bool scroll_to_end { get; set; default = true; }
		/** Set by the app after construction, before add() for each assistant feed; read at on_code_block. */
		public bool is_streaming { get; set; }
		
		// Default state to restore when new textviews are created (e.g., after code blocks)
		public State? default_state { get; set; default = null; }
		
		// Code block handlers (kept in array to prevent going out of scope)
		private Gee.ArrayList<RenderSourceView> source_view_handlers = new Gee.ArrayList<RenderSourceView>();
		/** Current code block (child frame); public so ChatView can hold a reference after on_code_block(true, lang). */
		public RenderSourceView? childview { get; set; default = null; }
		private RenderSourceView? action_view = null;
		/** Open shell frame. Null after the fence ends. The widget stays in the box. */
		public RenderToolOutput? tool_view { get; set; default = null; }
		
		// Indent levels: actual space_skip values we've seen (on_ul/on_ol), in ascending order
		private Gee.ArrayList<int> indent_levels = new Gee.ArrayList<int>();
		// List stack: same length as indent_levels; 0 = unordered, >0 = ordered (counter)
		private Gee.ArrayList<int> list_stack = new Gee.ArrayList<int>();
		
		// Track the current indentation level for the next on_li call
		private uint current_list_indentation = 0;
		
		// Table: current table when inside on_table(true)..on_table(false)
		internal Table? current_table { get; private set; default = null; }
		/** Label shown while BlockMap waits for 3 table lines mid-stream. */
		private Gtk.Label? table_pending_label = null;
		/** Oscillating ellipsis phase for pending table (1..10 dots, bounce). */
		private int table_pending_phase = 0;
		private Gtk.TextView? last_link_view = null;
		private string last_tooltip_markup = "";
		/** Emitted when the user activates a link. Connect to open URL or handle app-specific navigation. */
		public signal void link_clicked(string href, string title);
		// Signal emitted when code block ends (delegates to source_view_handler)
		public signal void code_block_ended(string content, string language);
		
		// Signal emitted when code block content is updated (for scrolling)
		public signal void code_block_content_updated();
		/** Emitted when user clicks "Start new chat with this" on a user-sent frame. Connect to start a new chat with the given text. */
		public signal void start_new_chat_requested(string text);
		/**
		 * Stop was clicked on the open shell frame.
		 *
		 * @param request_id key in ''monitored_requests'' for that frame
		 */
		public signal void stop_clicked(int request_id);

		/**
		 * Creates a renderer that appends content to the given box.
		 *
		 * @param box markdown row target; {@link MarkdownGtk.RenderBox.appender} is used for each row
		 */
		public Render(MarkdownGtk.RenderBox box)
		{
			base();
			this.box = box;
			this.box.on_link_click_released.connect(this.on_link_click_released);
			this.box.on_link_motion.connect(this.on_link_motion);
			this.box.on_link_leave.connect(this.on_link_leave);
		}

		public void disconnect_box()
		{
			this.box.on_link_click_released.disconnect(this.on_link_click_released);
			this.box.on_link_motion.disconnect(this.on_link_motion);
			this.box.on_link_leave.disconnect(this.on_link_leave);
		}

		public void on_link_click_released(double x, double y)
		{
			Gtk.TextView? view;
			var tag = this.tag_at_iter(x, y, out view);
			if (tag == null) {
				return;
			}
			var href = tag.get_data<string>("href") ?? "";
			var title = tag.get_data<string>("title") ?? "";
			this.link_clicked(href, title);
		}

		public void on_link_motion(double x, double y)
		{
			Gtk.TextView? view;
			var tag = this.tag_at_iter(x, y, out view);
			if (view == null) {
				if (this.last_link_view != null) {
					this.last_link_view.tooltip_markup = null;
					this.last_link_view.set_cursor(null);
					this.last_link_view = null;
					this.last_tooltip_markup = "";
				}
				return;
			}
			if (tag != null) {
				this.last_link_view = view;
				var href = tag.get_data<string>("href") ?? "";
				var title = tag.get_data<string>("title") ?? "";
				var markup =
					(title != "" ? "<b>" + GLib.Markup.escape_text(title, -1) + "</b>\n" : "") +
					GLib.Markup.escape_text(href, -1);
				if (markup == this.last_tooltip_markup) {
					return;
				}
				this.last_link_view.tooltip_markup = markup;
				this.last_tooltip_markup = markup;
				var cursor = new Gdk.Cursor.from_name("pointer", null);
				if (cursor != null) {
					this.last_link_view.set_cursor(cursor);
				}
				return;
			}
			if (this.last_link_view != null) {
				this.last_link_view.tooltip_markup = null;
				this.last_link_view.set_cursor(null);
				this.last_link_view = null;
				this.last_tooltip_markup = "";
			}
		}

		public void on_link_leave()
		{
			if (this.last_link_view != null) {
				this.last_link_view.tooltip_markup = null;
				this.last_link_view.set_cursor(null);
				this.last_link_view = null;
				this.last_tooltip_markup = "";
			}
		}

		/** Returns the link tag at (x, y) in box coordinates, or null. Sets out_view to the TextView at (x, y) when over one. */
		private Gtk.TextTag? tag_at_iter(double x, double y, out Gtk.TextView? out_view)
		{
			out_view = null;
			var tv = this.box.pick((float) x, (float) y, Gtk.PickFlags.DEFAULT) as Gtk.TextView;
			if (tv == null) {
				return null;
			}
			out_view = tv;
			Graphene.Point pt = { (float) x, (float) y };
			Graphene.Point out_pt;
			this.box.compute_point(tv, pt, out out_pt);
			int buf_x = (int) out_pt.x;
			int buf_y = (int) out_pt.y;
			Gtk.TextIter iter;
			if (!tv.get_iter_at_location(out iter, buf_x, buf_y)) {
				return null;
			}
			var tags = iter.get_tags();
			if (tags == null || tags.length() < 1) {
				return null;
			}
			for (int i = (int) tags.length() - 1; i >= 0; i--) {
				var href = tags.nth_data(i).get_data<string>("href");
				if (href != null) {
					return tags.nth_data(i);
				}
			}
			return null;
		}
		
		/**
		 * Creates a new TextView and initializes TopState.
		 * 
		 * This is a helper method used by start() and when code blocks end.
		 * It does NOT reset the parser state (unlike start() which calls base.start()).
		 */
		private void create_textview()
		{
			// Create new TextView (tight margins so no extra padding below text)
			this.current_textview = new Gtk.TextView() {
				editable = false,
				cursor_visible = false,
				wrap_mode = Gtk.WrapMode.WORD,
				hexpand = true,
				vexpand = false,
				top_margin = 0,
				bottom_margin = 0,
				margin_top = 0,
				margin_bottom = 0
			};
			this.current_textview.add_css_class("oc-markdown-text");

			// Get the buffer from the TextView
			this.current_buffer = this.current_textview.buffer;
			
			// Add TextView to box at bottom
			this.box.appender(this.current_textview);
			
			// Create TopState now that buffer is ready (will initialize tag/marks)
			this.top_state = new TopState(this);
			this.current_state = this.top_state;
			
			// Initialize TopState's tag and marks now that buffer is ready
			this.top_state.initialize();
			
			// If default_state is set, apply its style to the new top_state
			if (this.default_state != null && this.top_state != null) {
				// Create a new state under top_state and copy the default style
				var new_state = this.top_state.add_state();
				this.default_state.copy_style_to(new_state);
			}
		}

		/**
		 * Removes a markdown TextView from this.box when its buffer has no visible
		 * text: either zero characters or only whitespace (e.g. newlines between
		 * fences). No-op if tv is null.
		 *
		 * @param tv the TextView to remove when empty
		 */
		private void remove_empty(Gtk.TextView? tv)
		{
			if (tv == null) {
				return;
			}
			Gtk.TextBuffer buf = tv.buffer;
			if (buf.get_char_count() == 0) {
				this.box.remove(tv);
				return;
			}
			Gtk.TextIter start_i;
			Gtk.TextIter end_i;
			buf.get_start_iter(out start_i);
			buf.get_end_iter(out end_i);
			if (buf.get_text(start_i, end_i, false).strip() == "") {
				this.box.remove(tv);
			}
		}
		
		/**
		 * Starts/initializes the renderer for a new block.
		 * 
		 * Creates the TextView and initializes TopState.
		 * Must be called before add() for each new block.
		 * 
		 * If a TextView already exists, ends the current block first.
		 */
		public void start()
		{
			// End the current block first (safe to call even if already null)
			this.end_block();
			
			// Clear list stack and indent levels (keep in sync)
			this.indent_levels.clear();
			this.list_stack.clear();
			this.current_list_indentation = 0;
			
			// Initialize parser state
			base.start();
			
			// Create new TextView and TopState
			this.create_textview();
		}
		
		/**
		 * Ends the current block.
		 * 
		 * Clears the current TextView and TopState, preparing for a new block.
		 * Call start() separately when you want to start a new block.
		 */
		public void end_block()
		{
			if (this.top_state != null) {
				this.top_state.delete_marks_recursive();
			}

			// Clear current TextView and buffer
			this.current_textview = null;
			this.current_buffer = null;

			// Clear TopState - will be recreated in start() when buffer is ready
			this.top_state = null;
			this.current_state = null;
		}
		
		/**
		 * Clears all state, including sourceviews.
		 * 
		 * Resets the renderer to a clean state, clearing all sourceview handlers.
		 */
		public void clear()
		{
			this.on_table_pending(false);
			// Clear current sourceview handler
			this.childview = null;
			this.action_view = null;
			this.tool_view = null;
			
			// Clear all sourceview handlers
			this.source_view_handlers.clear();
			
			// Clear current block state
			this.end_block();
		}
		
		/**
		 * Override add() to check that TextView is created (programming error if not).
		 * 
		 * Note: current_textview may be null when a code block is active,
		 * which is valid - code block text goes to the sourceview instead.
		 */
		public override void add(string text)
		{
			// Check that TextView is created OR a code block is active
			// (code blocks use sourceview instead of textview)
			if (this.current_textview == null && this.childview == null &&
					this.action_view == null) {
				GLib.error("Render.add() called before start() - TextView not initialized. Call start() before adding text.");
			}
			
			// Call parent add() to process the text
			base.add(text);
		}
		
		// Callback methods for parser
		
		/**
		 * Callback for header blocks.
		 * 
		 * @param level Header level (1-6)
		 */
		public override void on_h(bool is_start, uint level)
		{
			if (!is_start) {
				this.current_state.close_state(true);
				/* Same half-line gap as list start / between items (~10px feel). */
				var gap = this.current_state.add_state();
				gap.style.scale = 0.5;
				gap.add_text(" \n");
				gap.close_state();
				return;
			}
			
			var h_state = this.current_state.add_state();
			h_state.style.weight = Pango.Weight.BOLD;
			switch (level) {
				case 1:
					h_state.style.scale = Pango.Scale.XX_LARGE;
					break;
				case 2:
					h_state.style.scale = Pango.Scale.X_LARGE;
					break;
				case 3:
					h_state.style.scale = Pango.Scale.LARGE;
					break;
				default:
					// Level 4-6 just use bold, no size change
					break;
			}
		}
		
		/**
		 * Resets all list numbers above the specified level to 0.
		 * 
		 * Actually, we don't want to reset parent list counters when nesting,
		 * as that would break continuation when returning to parent level.
		 * This method is kept for potential future use but currently does nothing.
		 * 
		 * @param level The indentation level (1-based) - resets levels above this
		 */
		private void reset_lists_above_level(uint level)
		{
			// Don't reset parent levels - we want to preserve their counters
			// so that when we return to a parent level, numbering continues correctly
			// (e.g., 1, 2, nested items, 3 should continue from 2, not reset to 1)
		}
		
		/**
		 * Closes lists deeper than the given indent (removes levels with indent > level).
		 *
		 * @param level space_skip (raw spaces) – keep only levels with indent <= level
		 */
		private void close_lists_to_level(uint level)
		{
			int l = (int)level;
			while (this.indent_levels.size > 0 && this.indent_levels.get(this.indent_levels.size - 1) > l) {
				this.indent_levels.remove_at(this.indent_levels.size - 1);
				this.list_stack.remove_at(this.list_stack.size - 1);
			}
		}
		
		/**
		 * Finds or inserts an indent level and returns its depth index (0-based).
		 */
		private int ensure_indent_level(int indentation)
		{
			int i = 0;
			while (i < this.indent_levels.size && this.indent_levels.get(i) < indentation) {
				i++;
			}
			if (i < this.indent_levels.size && this.indent_levels.get(i) == indentation) {
				return i;
			}
			this.indent_levels.insert(i, indentation);
			this.list_stack.insert(i, 0);
			return i;
		}
		
		public override void on_list(bool is_start)
		{
			if (!is_start) {
				this.current_state.close_state();
				this.current_state.add_text("\n");
				return;
			}
			/* Padding above first bullet — same half-line gap as below headers. */
			var gap = this.current_state.add_state();
			gap.style.scale = 0.5;
			gap.add_text(" \n");
			gap.close_state();
		}

		public override void on_li(bool is_start, int list_number = 0, uint space_skip = 0, int task_checked = -1)
		{
			if (!is_start) {
				this.current_state.close_state(true);
				this.current_state.add_text("\n");
				// Half blank line (pixels_below_lines did not show; full \n\n was too heavy)
				var gap = this.current_state.add_state();
				gap.style.scale = 0.5;
				gap.add_text(" \n");
				gap.close_state();
				return;
			}

			this.close_lists_to_level(space_skip);
			int depth_index = this.ensure_indent_level((int)space_skip);
			this.list_stack.set(depth_index, list_number == 0 ? 0 : list_number);
			this.current_list_indentation = space_skip;

			this.current_state.add_text(string.nfill(depth_index + 1, '\t'));
			if (list_number == 0) {
				var bullet_state = this.current_state.add_state();
				bullet_state.style.foreground = "#3584E4";
				bullet_state.add_text("●");
				bullet_state.close_state();
			} else {
				string number_marker = list_number.to_string() + ".";
				var bold_state = this.current_state.add_state();
				bold_state.style.weight = Pango.Weight.BOLD;
				bold_state.style.foreground = "#3584E4";
				bold_state.add_text(number_marker);
				bold_state.close_state();
			}
			this.current_state.add_text("  ");
			this.current_state.add_state();
		}
		
		public override void on_task_list(bool is_start, bool is_checked)
		{
			if (!is_start) {
				return;
			}
			
			// Create a new state for the task marker with formatting
			var task_state = this.current_state.add_state();
			task_state.style.weight = Pango.Weight.BOLD;
			task_state.style.family = "monospace";
			
			// Task list item - add checkbox marker
			// Use ✅ (U+2705) for checked, [_] for unchecked
		 
			this.current_state.add_text(is_checked ? "✅" : "⬜");
			
			// Close the formatting state
			this.current_state.close_state();
		}
		
		/**
		 * Callback for code blocks.
		 * 
		 * @param lang The language identifier (may be null)
		 * @param fence_char The fence character used
		 */
		public override void on_code(bool is_start, string lang, char fence_char)
		{
			if (!is_start) {
				this.current_state.close_state(true);
				return;
			}
			
			this.current_state.add_state();
		}
		
		/**
		 * Callback for paragraph blocks.
		 */
		public override void on_p(bool is_start)
		{
			if (!is_start) {
				this.current_state.close_state(true);
				return;
			}
			
			this.current_state.add_state();
		}
		
		/**
		 * Callback for blockquote blocks.
		 */
		public override void on_quote(bool is_start, uint level)
		{
			if (!is_start) {
				// End of blockquote line - add newline
			//  //	this.current_state.add_text("\n");
				return;
			}
			
			// For each level, create a state with light orange background
			// Add 3 spaces to that state, close it, then add 2 spaces to current state
			for (uint i = 0; i < level; i++) {
				var bg_state = this.current_state.add_state();
				bg_state.style.background = "#FFE5CC";
				bg_state.add_text(string.nfill(3, ' '));
				bg_state.close_state();
				this.current_state.add_text(string.nfill(2, ' '));
			}
		}
			
		/**
		* Callback for horizontal rule blocks.
		*/
		public override void on_hr()
		{
			// End the current block to finalize any pending text
			this.end_block();
			
			// Create a proper separator widget instead of text
			var separator = new Gtk.Separator(Gtk.Orientation.HORIZONTAL) {
				margin_top = 6,
				margin_bottom = 6,
				hexpand = true
			};
			
			// Add separator to the box
			this.box.appender(separator);
			
			// Create a new textview for future text (similar to code block handling)
			// Don't call start() as that would reset the parser state
			this.create_textview();
		}
		
		public override void on_table(bool is_start)
		{
			if (is_start) {
				this.on_table_pending(false);
				/* Drop trailing spacer/parser newlines so the previous TextView does not
				 * reserve an empty last line; table margin_top supplies the half-line gap. */
				Gtk.TextIter end_i;
				this.current_buffer.get_end_iter(out end_i);
				var cut = end_i;
				while (cut.backward_char()) {
					var c = cut.get_char();
					if (c != ' ' && c != '\n' && c != '\r' && c != '\t') {
						cut.forward_char();
						break;
					}
				}
				if (cut.compare(end_i) < 0) {
					this.current_buffer.delete(ref cut, ref end_i);
				}
				this.remove_empty(this.current_textview);
				this.current_table = new Table(this);
				return;
			}
			this.clear();
			this.current_table = null;
			// Create new textview for content after the table (like on_hr / code block)
			this.create_textview();
		}

		public override void on_table_pending(bool is_pending)
		{
			if (!is_pending) {
				if (this.table_pending_label != null) {
					this.box.remove(this.table_pending_label);
					this.table_pending_label = null;
				}
				this.table_pending_phase = 0;
				return;
			}
			if (!this.is_streaming) {
				return;
			}
			if (this.table_pending_label == null) {
				this.table_pending_label = new Gtk.Label("") {
					xalign = 0,
					wrap = false,
					hexpand = true,
					ellipsize = Pango.EllipsizeMode.NONE,
					width_chars = 45
				};
				this.table_pending_label.add_css_class("dim-label");
				this.box.appender(this.table_pending_label);
			}
			// 10→1→10; pad to 10 chars so width stays fixed (avoids GTK “…” ellipsis jitter)
			var bounce = new int[] { 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 2, 3, 4, 5, 6, 7, 8, 9 };
			var n = bounce[this.table_pending_phase % bounce.length];
			this.table_pending_phase++;
			this.table_pending_label.label = "A table being created " + string.nfill(n, '.') + string.nfill(10 - n, ' ');
		}

		public override void on_table_row(bool is_start)
		{
			if (this.current_table == null) {
				return;
			}
			this.current_table.on_row(is_start);
		}

		public override void on_table_hcell(bool is_start, int align)
		{
			if (this.current_table == null) {
				return;
			}
			this.current_table.on_hcell(is_start, align);
		}

		public override void on_table_cell(bool is_start, int align)
		{
			if (this.current_table == null) {
				return;
			}
			this.current_table.on_cell(is_start, align);
		}
		
		/**
		 * Callback for link spans. Renders link text with shared style and stores href/title on a per-link tag.
		 *
		 * @param is_start True for open, false for close
		 * @param href URL or reference label
		 * @param title Link title (may be empty)
		 * @param is_reference True if href is a reference label
		 */
		public override void on_a(bool is_start, string href, string title, bool is_reference)
		{
			if (!is_start) {
				this.current_state.close_state();
				return;
			}
			/* One tag per link: appearance + href/title on the same Gtk.TextTag.
			 * Previously: shared "link" tag + inner style-N with href — add_text only applied
			 * the inner tag, so "link" never sat on the text (plain look, tag_at_iter failed). */
			var buf = this.current_buffer;
			var link_tag = buf.create_tag("link-%u".printf(State.tag_counter++), null);
			link_tag.foreground = "blue";
			link_tag.underline = Pango.Underline.SINGLE;
			link_tag.set_data<string>("href", href);
			link_tag.set_data<string>("title", title);
			this.current_state.add_state(link_tag);
		}
		
		/**
		 * Callback for image spans.
		 * 
		 * @param src The image source URL
		 * @param title The image title (may be null)
		 */
		public override void on_img(string src, string title)
		{
			// Images not fully supported - just add placeholder
			this.current_state.add_text("[IMG:");
		}
		
		/**
		 * Callback for emphasis/italic spans.
		 */
		public override void on_em(bool is_start)
		{
			if (!is_start) {
				this.current_state.close_state();
				return;
			}
			
			var em_state = this.current_state.add_state();
			em_state.style.style = Pango.Style.ITALIC;
		}
		
		/**
		 * Callback for strong/bold spans.
		 */
		public override void on_strong(bool is_start)
		{
			if (!is_start) {
				this.current_state.close_state();
				return;
			}
			
			var strong_state = this.current_state.add_state();
			strong_state.style.weight = Pango.Weight.BOLD;
		}
		
		/**
		 * Callback for underline spans.
		 */
		public override void on_u(bool is_start)
		{
			if (!is_start) {
				this.current_state.close_state();
				return;
			}
			
			this.current_state.add_state();
		}
		
		/**
		 * Callback for strikethrough spans.
		 */
		public override void on_del(bool is_start)
		{
			if (!is_start) {
				this.current_state.close_state();
				return;
			}
			
			var del_state = this.current_state.add_state();
			del_state.style.strikethrough = true;
			del_state.style.strikethrough_set = true;
		}
		
		/**
		 * Callback for inline code spans.
		 */
		public override void on_code_span(bool is_start)
		{
			if (!is_start) {
				this.current_state.close_state();
				return;
			}
			
			var code_state = this.current_state.add_state();
			code_state.style.family = "monospace";
		}
		
		/**
		 * Generic callback for unmapped block/span types.
		 * 
		 * @param tag_name The tag name
		 */
		public override void on_other(bool is_start, string tag_name)
		{
			if (!is_start) {
				this.current_state.close_state();
				return;
			}
			
			this.current_state.add_state();
		}
		
		/**
		 * Callback for normal text content.
		 * 
		 * @param text The text content
		 */
		public override void on_text(string text)
		{
			this.current_state.add_text(text);
		}
		
		/**
		 * Callback for line breaks (hard breaks).
		 */
		public override void on_br()
		{
			this.current_state.add_text("\n");
		}
		
		/**
		 * Callback for soft line breaks.
		 * Inserts a space (or newline in code blocks).
		 */
		public override void on_softbr()
		{
			// For now, just add a space (code block handling can be added later if needed)
			this.current_state.add_text(" ");
		}
		
		/**
		 * Callback for HTML entities.
		 * The entity is already decoded, so just add as text.
		 * 
		 * @param text The decoded entity text
		 */
		public override void on_entity(string text)
		{
			this.current_state.add_text(text);
		}
		
		/**
		 * Callback for HTML tags.
		 * Parser sends the tag name and attributes, we create a new state,
		 * and parser will call on_html(false, ...) for the close tag.
		 * 
		 * @param tag The HTML tag name (e.g., "div", "span")
		 * @param attributes The HTML tag attributes (e.g., "class='test'")
		 */
		public override void on_html(bool is_start, string tag, string attributes)
		{
			if (!is_start) {
				this.current_state.close_state();
				return;
			}
			this.current_state.add_state();
			
		}
		
		// Code block callbacks
		public override void on_code_block(bool is_start, string lang)
		{
			if (!is_start) {
				if (this.tool_view != null) {
					this.tool_view.close();
					this.tool_view = null;
					return;
				}
				if (this.childview != null) {
					this.childview.end_code_block();
					this.childview = null;
				}
				
				// Textview and states were already created when code block started,
				// so they're ready for text that comes after the code block
				return;
			}
			
			// Code block started - clear old textview/buffer/states
			// Streaming: before appending the frame + create_textview(), drop at most
			// three whitespace-only Gtk.TextViews walking get_prev_sibling from current,
			// then the current placeholder if whitespace-only. Do not remove views after the frame.
			// During the code block, all text goes to sourceview, not textview
			if (this.top_state != null) {
				this.top_state.delete_marks_recursive();
			}

			if (this.current_textview != null) {
				Gtk.Widget? prev_w = this.current_textview.get_prev_sibling();
				this.remove_empty(prev_w as Gtk.TextView);
				prev_w = prev_w == null ? null : prev_w.get_prev_sibling();
				this.remove_empty(prev_w as Gtk.TextView);
				prev_w = prev_w == null ? null : prev_w.get_prev_sibling();
				this.remove_empty(prev_w as Gtk.TextView);
				this.remove_empty(this.current_textview);
			}
			this.current_textview = null;
			this.current_buffer = null;
			this.top_state = null;
			this.current_state = null;

			// Create new source_view_handler for the code block FIRST
			// (so it appears before the textview that will be created after)
			var token = lang.split(".")[0];
			if (token == "bash") {
				this.tool_view = new RenderToolOutput(this, lang, this.is_streaming);
			} else {
				this.childview = new RenderSourceView(this, lang, this.is_streaming);
				this.source_view_handlers.add(this.childview);
			}

			// Create new textview and states immediately (ready for text after code block)
			// This will be added to the box AFTER the sourceview, which is correct
			this.create_textview();
		}
		
		public override void on_code_text(string text)
		{
			if (this.tool_view != null) {
				this.tool_view.output(text);
				return;
			}
			if (this.childview != null) {
				this.childview.add_code_text(text);
			}
		}

		public override void on_action(bool is_start, Markdown.ActionBlock block)
		{
			if (block.tag != "write") {
				return;
			}
			if (!is_start) {
				if (this.action_view == null) {
					return;
				}
				this.action_view.end_code_block();
				this.action_view = null;
				return;
			}
			if (this.top_state != null) {
				this.top_state.delete_marks_recursive();
			}
			if (this.current_textview != null) {
				Gtk.Widget? prev_w = this.current_textview.get_prev_sibling();
				this.remove_empty(prev_w as Gtk.TextView);
				prev_w = prev_w == null ? null : prev_w.get_prev_sibling();
				this.remove_empty(prev_w as Gtk.TextView);
				prev_w = prev_w == null ? null : prev_w.get_prev_sibling();
				this.remove_empty(prev_w as Gtk.TextView);
				this.remove_empty(this.current_textview);
			}
			this.current_textview = null;
			this.current_buffer = null;
			this.top_state = null;
			this.current_state = null;
			var file_path = "";
			if (block.attrs.has_key("file")) {
				file_path = block.attrs.get("file");
			}
			var lang = "plain";
			if (file_path != "") {
				var file_base = GLib.Path.get_basename(file_path);
				var dot = file_base.last_index_of(".");
				if (dot >= 0 && dot + 1 < file_base.length) {
					lang = file_base.substring(dot + 1);
				}
			}
			var info = lang;
			if (file_path != "") {
				info = lang + " " + file_path;
			}
			this.action_view = new RenderSourceView(this, info, this.is_streaming, true);
			this.source_view_handlers.add(this.action_view);
			this.create_textview();
		}

		public override void on_action_marker(bool is_start, Markdown.ActionKind kind)
		{
			if (this.action_view == null) {
				return;
			}
			switch (kind) {
				case Markdown.ActionKind.SEARCH:
					if (is_start) {
						this.action_view.preview_kind = Markdown.ActionKind.SEARCH;
						return;
					}
					this.action_view.preview_kind = Markdown.ActionKind.REPLACE;
					return;

				case Markdown.ActionKind.REPLACE:
					if (is_start) {
						return;
					}
					this.action_view.preview_kind = null;
					return;

				default:
					return;
			}
		}

		public override void on_action_body(string text)
		{
			if (this.action_view == null) {
				return;
			}
			this.action_view.add_code_text(text);
		}
	}
}
