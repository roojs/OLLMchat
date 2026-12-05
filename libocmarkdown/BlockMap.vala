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

namespace Markdown
{
	/**
	 * Marker map for block-level markers (headings, HR, lists, fenced code, blockquote, etc.).
	 * Used by the parser for handle_block_result().
	 */
	public class BlockMap : MarkerMap
	{
		private static Gee.HashMap<string, FormatType> mp;

		private ListMap listmap = new ListMap();
		private Parser parser;

		/** The whole matched string that opened the fenced block (e.g. "```" or "   ```"). Set by peek() when matching fenced code. */
		public string fence_open { get; private set; }

		/** Tag name from the last whole-line `<<…>>` opener peek (e.g. `write`). */
		public string action_open { get; private set; }

		public ActionBlock? action_block { get; internal set; }

		public int blockquote_depth { get; set; default = 0; }

		private static void init()
		{
			if (mp != null) {
				return;
			}
			mp = new Gee.HashMap<string, FormatType>();

			// Headings: # Heading 1 to ###### Heading 6
			mp["#"] = FormatType.HEADING_1;
			mp["##"] = FormatType.HEADING_2;
			mp["###"] = FormatType.HEADING_3;
			mp["####"] = FormatType.HEADING_4;
			mp["#####"] = FormatType.HEADING_5;
			mp["######"] = FormatType.HEADING_6;

			// Horizontal Rules: ---, ***, ___
			mp["--"] = FormatType.INVALID;
			mp["---"] = FormatType.HORIZONTAL_RULE;
			mp["**"] = FormatType.INVALID;
			mp["***"] = FormatType.HORIZONTAL_RULE;
			mp["__"] = FormatType.INVALID;
			mp["___"] = FormatType.HORIZONTAL_RULE;

			// Unordered Lists: - item, * item, + item; task list: - [ ] , - [x] , - [X]
			mp["-"] = FormatType.INVALID;
			mp["- "] = FormatType.UNORDERED_LIST;
			// INVALID prefixes so progressive match reaches "- [ ] " / "- [x] " / "- [X] "
			mp["- ["] = FormatType.INVALID;
			mp["- [ "] = FormatType.INVALID;
			mp["- [ ]"] = FormatType.INVALID;
			mp["- [ ] "] = FormatType.TASK_LIST;
			mp["- [x"] = FormatType.INVALID;
			mp["- [x]"] = FormatType.INVALID;
			mp["- [x] "] = FormatType.TASK_LIST_DONE;
			mp["- [X"] = FormatType.INVALID;
			mp["- [X]"] = FormatType.INVALID;
			mp["- [X] "] = FormatType.TASK_LIST_DONE;
			mp["*"] = FormatType.INVALID;
			mp["* "] = FormatType.UNORDERED_LIST;
			mp["+"] = FormatType.INVALID;
			mp["+ "] = FormatType.UNORDERED_LIST;
			//mp[" -"] = FormatType.INVALID;
			//mp[" - "] = FormatType.UNORDERED_LIST;
			//mp[" *"] = FormatType.INVALID;
			//mp[" * "] = FormatType.UNORDERED_LIST;
			//mp[" +"] = FormatType.INVALID;
			//mp[" + "] = FormatType.UNORDERED_LIST;

			mp["•"] = FormatType.INVALID;
			//mp[" •"] = FormatType.INVALID;
			mp["• "] = FormatType.INVALID;
			//mp[" • "] = FormatType.INVALID;

			// Ordered Lists: 1. item, 2. item, etc.
			mp["1"] = FormatType.INVALID;
			mp["1."] = FormatType.INVALID;
			mp["1. "] = FormatType.ORDERED_LIST;
			mp["11"] = FormatType.INVALID;
			mp["11."] = FormatType.INVALID;
			mp["11. "] = FormatType.ORDERED_LIST;
			//mp[" 1"] = FormatType.INVALID;
			//mp[" 1."] = FormatType.INVALID;
			//mp[" 1. "] = FormatType.ORDERED_LIST;
			//mp[" 11"] = FormatType.INVALID;
			//mp[" 11."] = FormatType.INVALID;
			//mp[" 11. "] = FormatType.ORDERED_LIST;

			// Fenced Code: ``` or ~~~ with optional language; indented case handled by skipping leading spaces before eat
			mp["`"] = FormatType.INVALID;
			mp["``"] = FormatType.INVALID;
			mp["```"] = FormatType.FENCE_QUOTE_3;
			mp["````"] = FormatType.FENCE_QUOTE_4;
			mp["`````"] = FormatType.FENCE_QUOTE_5;
			mp["~"] = FormatType.INVALID;
			mp["~~"] = FormatType.INVALID;
			mp["~~~"] = FormatType.FENCE_TILD_3;
			mp["~~~~"] = FormatType.FENCE_TILD_4;
			mp["~~~~~"] = FormatType.FENCE_TILD_5;

			// Blockquotes: > quote text (up to 6 levels deep). ">" alone (no space) = empty blockquote line.
			mp[">"] = FormatType.BLOCKQUOTE;
			mp["> "] = FormatType.BLOCKQUOTE;
			mp["> >"] = FormatType.INVALID;
			mp["> > "] = FormatType.BLOCKQUOTE;
			mp["> > >"] = FormatType.INVALID;
			mp["> > > "] = FormatType.BLOCKQUOTE;
			mp["> > > >"] = FormatType.INVALID;
			mp["> > > > "] = FormatType.BLOCKQUOTE;
			mp["> > > > >"] = FormatType.INVALID;
			mp["> > > > > "] = FormatType.BLOCKQUOTE;
			mp["> > > > > >"] = FormatType.INVALID;
			mp["> > > > > > "] = FormatType.BLOCKQUOTE;

			// Action tag opener (whole-line <<payload>> validated in peek() — not used inside ACTION_BLOCK body)
			mp["<"] = FormatType.INVALID;
			mp["<<"] = FormatType.ACTION_BLOCK;

			// Table: | at line start (validated in peek() with 3-line rule)
			mp["|"] = FormatType.TABLE;
		}

		public BlockMap(Parser parser)
		{
			BlockMap.init();
			base(BlockMap.mp);
			this.parser = parser;
		}

		/**
		 * Block-level peek: skips leading spaces then base.eat(); on no match with indent in list, delegates to listmap. Handles fenced code (newline/lang), table, etc.
		 * @param last_line_block Used when delegating to listmap (only after ORDERED_LIST or UNORDERED_LIST).
		 */
		public int peek(
			string chunk,
			int chunk_pos,
			bool is_end_of_chunks,
			FormatType last_line_block,
			out string lang_out,
			out FormatType matched_block,
			out int byte_length,
			out int space_skip
		) {
			lang_out = "";
			matched_block = FormatType.NONE;
			byte_length = 0;
			space_skip = 0;
			this.fence_open = "";
			this.action_open = "";
			this.action_block = null;

			// Line at chunk_pos (to next \n or end); used for pre-eat and space_skip
			var line_end = chunk.index_of_char('\n', chunk_pos);
			var line_len = (line_end == -1) ? (int) chunk.length - chunk_pos : line_end - chunk_pos;
			var line = chunk_pos < chunk.length ? chunk.substring(chunk_pos, line_len) : "";

			// Pre eat: if line is only whitespace we need more or have no block
			if (line.length > 0 && line.strip() == "") {
				if (line_end != -1 || is_end_of_chunks || line.length > 8) {
					return 0;
				}
				return -1;
			}

			var stripped = line.strip();
			space_skip = (stripped.length > 0) ? line.index_of(stripped) : 0;

			int result = base.eat(
				chunk,
				chunk_pos + space_skip,
				is_end_of_chunks,
				out matched_block,
				out byte_length);

			if (result == -1) {
				return -1;
			}
			if (result == 0) {
				// No block matched; if leading indent and inside a list, let listmap interpret
				if (
					space_skip > 0
					&& (
						last_line_block == FormatType.ORDERED_LIST || 
						last_line_block == FormatType.UNORDERED_LIST)
				) {
					var list_result = this.listmap.peek(
						chunk,
						chunk_pos,
						is_end_of_chunks,
						out matched_block,
						out byte_length);
					return list_result;
				}
				return 0;
			}

			// Match: byte_length from eat is relative to (chunk_pos + space_skip); revert and add space_skip so chunk_pos is unchanged
			byte_length = space_skip + byte_length;

			// ATX heading: any content until EOL; wait only when no content yet (incomplete line)
			if (matched_block >= FormatType.HEADING_1 && matched_block <= FormatType.HEADING_6) {
				var rest_start = chunk_pos + byte_length;
				var rest_len = (line_end != -1) ? line_end - rest_start : (int)chunk.length - rest_start;
				var rest = rest_len > 0 ? chunk.substring(rest_start, rest_len) : "";
				var heading_stripped = rest.strip();
				if (heading_stripped.length == 0) {
					if (is_end_of_chunks || line_end != -1) {
						return 0;
					}
					return -1;
				}
				var lead_skip = rest.index_of(heading_stripped);
				if (lead_skip > 0) {
					byte_length += lead_skip;
				}
			}

			// Fenced code: only 0 or 3 spaces allowed before fence
			if (
				matched_block.is_fence_kind()
				&& space_skip != 0
				&& space_skip != 3
			) {
				return 0;
			}

			// Fenced code: need newline and optional language; store whole match for matching closing fence
			if (matched_block.is_fence_kind()) {
				this.fence_open = chunk.substring(chunk_pos, byte_length);
				if (!chunk.contains("\n")) {
					return -1;
				}
				var newline_pos = chunk.index_of_char('\n', chunk_pos);
				if (newline_pos == -1) {
					return -1;
				}
				var fence_end_pos = chunk_pos + byte_length;
				var newline_char = chunk.get_char(newline_pos);
				var newline_byte_len = newline_char.to_string().length;
				byte_length = newline_pos + newline_byte_len - chunk_pos;
				if (fence_end_pos > newline_pos) {
					return newline_pos - chunk_pos + 1;
				}
				// Pass unstripped so consumer can detect leading space (" description" vs "language description")
				lang_out = chunk.substring(fence_end_pos, newline_pos - fence_end_pos);
				return newline_pos - chunk_pos + 1;
			}

			if (matched_block == FormatType.ACTION_BLOCK) {
				if (line.has_prefix("<<") && !line.has_suffix(">>")) {
					if (line_end == -1 && !is_end_of_chunks) {
						return -1;
					}
					return 0;
				}
				if (!line.has_prefix("<<") || !line.has_suffix(">>")) {
					return 0;
				}
				var payload = line.substring(2, line.length - 4);
				if (payload.length == 0 || payload.has_prefix("/")) {
					return 0;
				}
				if (this.action_block == null) {
					this.action_block = new ActionBlock(this.parser);
				}
				var line_complete = line.has_suffix(">>")
					&& (line_end != -1 || is_end_of_chunks);
				var attr_peek = this.action_block.check_attrs(
					payload, line_complete);
				if (attr_peek < 0) {
					if (line_end == -1 && !is_end_of_chunks) {
						return -1;
					}
				}
				if (attr_peek == 0) {
					return 0;
				}
				if (attr_peek != 1) {
					return 0;
				}
				lang_out = "";
				if (line_end == -1 && !is_end_of_chunks) {
					return -1;
				}
				if (line_end != -1) {
					var nl_char = chunk.get_char(line_end);
					byte_length = line_len + nl_char.to_string().length;
				} else {
					byte_length = line_len;
				}
				return 1;
			}

			// TABLE: need 3 full lines (header, separator, first body row); verify progressively
			if (matched_block == FormatType.TABLE) {
				var rest = chunk.substring(chunk_pos);
				var lines = rest.split("\n");
				// Wait for first \n so we have a complete line 1 before checking
				if (lines.length < 2) {
					if (is_end_of_chunks) {
						this.parser.renderer.on_table_pending(false);
						return 0;
					}
					this.parser.renderer.on_table_pending(true);
					return -1;
				}
				// Line 1 must start and end with | (trim for generosity)
				if (!lines[0].strip().has_prefix("|") || !lines[0].strip().has_suffix("|")) {
					this.parser.renderer.on_table_pending(false);
					return 0;
				}
				// If we have the second line and it doesn't start with |, reject
				if (lines[1].strip() != "" && !lines[1].strip().has_prefix("|")) {
					this.parser.renderer.on_table_pending(false);
					return 0;
				}
				if (lines.length < 3) {
					if (is_end_of_chunks) {
						this.parser.renderer.on_table_pending(false);
						return 0;
					}
					this.parser.renderer.on_table_pending(true);
					return -1;
				}
				// Then validate separator (only space, |, -, :)
				try {
					if (!(new GLib.Regex("^[- |:]*$").match(lines[1].strip()))) {
						this.parser.renderer.on_table_pending(false);
						return 0;
					}
				} catch (GLib.RegexError e) {
					this.parser.renderer.on_table_pending(false);
					return 0;
				}
				// Third line: not empty and must start with |
				if (lines[2].strip() != "" && !lines[2].strip().has_prefix("|")) {
					this.parser.renderer.on_table_pending(false);
					return 0;
				}
				// Wait for third newline so we have 3 complete lines
				if (lines.length < 4) {
					if (is_end_of_chunks) {
						this.parser.renderer.on_table_pending(false);
						return 0;
					}
					this.parser.renderer.on_table_pending(true);
					return -1;
				}
				// Line 3 must end with |
				if (!lines[2].strip().has_suffix("|")) {
					this.parser.renderer.on_table_pending(false);
					return 0;
				}
				// byte_length = 3 lines including newlines (support multi-byte newline)
				var nl_byte_len = rest.length > lines[0].length
					? rest.get_char(lines[0].length).to_string().length
					: 1;
				byte_length = lines[0].length + nl_byte_len
					+ lines[1].length + nl_byte_len
					+ lines[2].length + nl_byte_len;
				return 1;
			}

			// Horizontal rule (***, ---, ___): next char must be whitespace or newline; else treat as inline (e.g. ***Bold***)
			if (matched_block == FormatType.HORIZONTAL_RULE) {
				if (is_end_of_chunks) {
					return result;
				}
				var seq_pos = chunk_pos + byte_length;
				if (seq_pos >= chunk.length) {
					return -1;
				}
				var next_char = chunk.get_char(seq_pos);
				if (next_char != '\n' && !next_char.isspace()) {
					return 0;
				}
			}

			return result;
		}

		/**
		 * Handles block peek result. Caller calls peek() then this.
		 * Updates chunk_pos when a block is consumed.
		 * @return true (need more characters; parser.leftover_chunk set), false (to keep processing the rest of the chunk)
		 */
		public bool handle_block_result(
			int block_match,
			string block_lang,
			FormatType matched_block,
			int byte_length,
			int space_skip,
			ref int chunk_pos,
			string chunk,
			int saved_chunk_pos,
			bool is_end_of_chunks
		) {
			if (block_match == -1) {
				this.parser.leftover_chunk = chunk.substring(saved_chunk_pos, chunk.length - saved_chunk_pos);
				return true;
			}
			// End list when we see a non-list line (or no block). Do not end when next line is a list item (including task).
			// Do not end when at list item content start (first char after marker); block_match == 0 there is normal.
			var in_list = (this.parser.current_block == FormatType.ORDERED_LIST
					|| this.parser.current_block == FormatType.UNORDERED_LIST);
			var next_line_is_list = (matched_block == FormatType.ORDERED_LIST
					|| matched_block == FormatType.UNORDERED_LIST
					|| matched_block == FormatType.TASK_LIST
					|| matched_block == FormatType.TASK_LIST_DONE);
			if (in_list && !this.parser.at_list_start && (block_match == 0 
				|| (block_match > 0 && !next_line_is_list))) {
				this.parser.renderer.on_li(false);
				this.parser.do_block(false, FormatType.LIST_BLOCK);
				this.parser.last_line_block = this.parser.current_block;
				this.parser.current_block = FormatType.NONE;
			}
			if (block_match == 0) {
				// No block detected - start a paragraph (caller sets at_line_start when falling through)
				if (this.parser.current_block == FormatType.NONE) {
					this.parser.current_block = FormatType.PARAGRAPH;
					this.parser.do_block(true, FormatType.PARAGRAPH);
				}
				return false;
			}
			var seq_pos = chunk_pos + byte_length;
			switch (matched_block) {
				case FormatType.HORIZONTAL_RULE:
					var newline_pos = chunk.index_of_char('\n', seq_pos);
					var rest = newline_pos != -1
						? chunk.substring(seq_pos, newline_pos - seq_pos)
						: chunk.substring(seq_pos, chunk.length - seq_pos);
					if (rest.strip() != "") {
						if (this.parser.current_block == FormatType.NONE) {
							this.parser.current_block = FormatType.PARAGRAPH;
							this.parser.do_block(true, FormatType.PARAGRAPH);
						}
						this.parser.at_line_start = false;
						return false;
					}
					if (newline_pos == -1 && !is_end_of_chunks) {
						this.parser.leftover_chunk = chunk.substring(saved_chunk_pos, chunk.length - saved_chunk_pos);
						return true;
					}
					this.parser.do_block(true, matched_block);
					if (newline_pos != -1) {
						var newline_char = chunk.get_char(newline_pos);
						this.parser.at_line_start = true;
						chunk_pos = newline_pos + newline_char.to_string().length;
					} else {
						this.parser.at_line_start = true;
						chunk_pos = (int) chunk.length;
					}
					return false;

				case FormatType.FENCE_QUOTE_3:
				case FormatType.FENCE_QUOTE_4:
				case FormatType.FENCE_QUOTE_5:
				case FormatType.FENCE_TILD_3:
				case FormatType.FENCE_TILD_4:
				case FormatType.FENCE_TILD_5:
					this.parser.current_block = matched_block;
					var fence_indent = (space_skip == 3) ? "   " : "";
					this.parser.do_block(true, matched_block, block_lang, fence_indent);
					this.parser.at_line_start = true;
					chunk_pos = seq_pos;
					return false;

				case FormatType.BLOCKQUOTE:
					if (this.parser.current_block != FormatType.NONE) {
						this.parser.at_line_start = false;
						return false;
					}
					this.parser.current_block = matched_block;
					var marker_string = chunk.substring(chunk_pos, byte_length);
					this.parser.do_block(true, matched_block, marker_string);
					chunk_pos = seq_pos;
					return false;

				case FormatType.ORDERED_LIST:
				case FormatType.UNORDERED_LIST:
				case FormatType.TASK_LIST:
				case FormatType.TASK_LIST_DONE:
					var list_marker = chunk.substring(chunk_pos, byte_length);
					var is_task = (matched_block == FormatType.TASK_LIST 
						|| matched_block == FormatType.TASK_LIST_DONE);
					var task_checked = is_task ? (matched_block == FormatType.TASK_LIST_DONE ? 1 : 0) : -1;
					var list_number = (matched_block == FormatType.ORDERED_LIST)
						? int.parse(list_marker.replace(".", "").strip()) : 0;

					// If we're already in a list (either type), do not end or start list block - only item transition.
					if (this.parser.current_block == FormatType.ORDERED_LIST
						|| this.parser.current_block == FormatType.UNORDERED_LIST) {
						this.parser.renderer.on_li(false);
						this.parser.renderer.on_li(true, list_number, space_skip, task_checked);
						this.parser.current_block = (matched_block == FormatType.ORDERED_LIST)
							? FormatType.ORDERED_LIST : FormatType.UNORDERED_LIST;
						this.parser.at_line_start = true;  // content start = line start for emphasis
						this.parser.at_list_start = true;
						chunk_pos = seq_pos;
						return false;
					}
					this.parser.current_block = (matched_block == FormatType.ORDERED_LIST)
						? FormatType.ORDERED_LIST : FormatType.UNORDERED_LIST;
					this.parser.do_block(true, FormatType.LIST_BLOCK);
					this.parser.renderer.on_li(true, list_number, space_skip, task_checked);
					this.parser.at_line_start = true;  // content start = line start for emphasis
					this.parser.at_list_start = true;
					chunk_pos = seq_pos;
					return false;

				case FormatType.TABLE:
					this.parser.current_block = FormatType.TABLE;
					this.parser.table_state = new TableState(this.parser);
					var consumed_block = chunk.substring(chunk_pos, byte_length);
					var lines = consumed_block.split("\n");
					this.parser.table_state.feed_line(lines[0]);
					this.parser.table_state.feed_line(lines[1]);
					this.parser.table_state.feed_line(lines[2]);
					this.parser.at_line_start = true;
					chunk_pos = seq_pos;
					return false;

				case FormatType.ACTION_BLOCK:
					if (this.parser.current_block == FormatType.ACTION_BLOCK) {
						return false;
					}
					if (this.action_block == null) {
						return false;
					}
					this.parser.current_action = this.action_block.tag;
					this.parser.current_block = FormatType.ACTION_BLOCK;
					this.parser.do_block(true, FormatType.ACTION_BLOCK, block_lang);
					this.parser.at_line_start = true;
					chunk_pos = seq_pos;
					return false;

				default:
					this.parser.current_block = matched_block;
					this.parser.do_block(true, matched_block, block_lang);
					this.parser.at_line_start = false;
					chunk_pos = seq_pos;
					return false;
			}
		}

		/**
		 * When in an action block and not at line start: collect body text up to next newline (or all remaining).
		 * @param chunk_pos Updated to position after consumed text (at newline if found)
		 * @param chunk The current chunk
		 * @return true (flushed and need to return from add), false to continue loop
		 */
		public bool check_action_newline(ref int chunk_pos, string chunk)
		{
			var remaining = chunk.substring(chunk_pos, chunk.length - chunk_pos);
			if (!remaining.contains("\n")) {
				this.parser.renderer.on_action_body(remaining);
				if (this.action_block != null) {
					this.action_block.segment_body += remaining;
				}
				return true;
			}
			var newline_pos = chunk.index_of_char('\n', chunk_pos);
			var action_text = chunk.substring(chunk_pos, newline_pos - chunk_pos);
			this.parser.renderer.on_action_body(action_text);
			if (this.action_block != null) {
				this.action_block.segment_body += action_text;
			}
			chunk_pos = newline_pos;
			return false;
		}

		/**
		 * Checks if the current line closes the open action tag.
		 *
		 * Accepted prefixes are << and </<. Accepted suffixes are >> and >.
		 * The text between them must be / plus the open tag.
		 * A prefix with no suffix yet waits when the line is not finished.
		 *
		 * @param chunk The text chunk
		 * @param chunk_pos Start of the line to check
		 * @param expected_action Tag name from the opener (e.g. write)
		 * @param is_end_of_chunks If true, end of stream indicator
		 * @return -1 need more data, 0 not a closer, >0 bytes consumed through newline if match
		 */
		public int peek_action_end(
			string chunk,
			ref int chunk_pos,
			string expected_action,
			bool is_end_of_chunks)
		{
			if (chunk_pos >= chunk.length) {
				return 0;
			}
			var line_end = chunk.index_of_char('\n', chunk_pos);
			var line_len = (line_end == -1)
				? (int) chunk.length - chunk_pos
				: line_end - chunk_pos;
			var line = chunk.substring(chunk_pos, line_len);
			var prefix_len = line.has_prefix("<<") ? 2 : 0;
			if (prefix_len == 0 && line.has_prefix("</<")) {
				prefix_len = 3;
			}
			var suffix_len = line.has_suffix(">>") ? 2 : 0;
			if (suffix_len == 0 && line.has_suffix(">")) {
				suffix_len = 1;
			}
			if (prefix_len > 0 && suffix_len == 0) {
				if (line_end == -1 && !is_end_of_chunks) {
					return -1;
				}
				return 0;
			}
			if (prefix_len == 0 || suffix_len == 0) {
				return 0;
			}
			var payload = line.substring(prefix_len, line.length - prefix_len - suffix_len);
			if (!payload.has_prefix("/")) {
				return 0;
			}
			var closer_action = payload.substring(1);
			if (closer_action != expected_action) {
				return 0;
			}
			if (line_end == -1) {
				if (is_end_of_chunks) {
					return line_len;
				}
				return -1;
			}
			var nl_char = chunk.get_char(line_end);
			return line_len + nl_char.to_string().length;
		}

		/**
		 * Handles peek_action_end result. Caller calls peek_action_end() then this.
		 * @param peek_result Result from peek_action_end (-1, 0, or >0)
		 * @param chunk_pos Updated when consuming input
		 * @param chunk The current chunk
		 * @return true if need more input or flushed body; false to keep processing
		 */
		public bool handle_action_result(int peek_result, ref int chunk_pos, string chunk, bool is_end_of_chunks)
		{
			if (peek_result == -1) {
				this.parser.leftover_chunk = chunk.substring(chunk_pos, chunk.length - chunk_pos);
				return true;
			}
			if (peek_result == 0) {
				if (this.action_block == null) {
					return this.check_action_newline(ref chunk_pos, chunk);
				}
				if (this.parser.at_line_start && !is_end_of_chunks) {
					var line_end = chunk.index_of_char('\n', chunk_pos);
					if (line_end == -1) {
						this.parser.leftover_chunk = chunk.substring(
							chunk_pos, chunk.length - chunk_pos);
						return true;
					}
				}
				return this.action_block.check_line(ref chunk_pos, chunk, is_end_of_chunks);
			}
			chunk_pos += peek_result;
			this.parser.do_block(false, FormatType.ACTION_BLOCK);
			this.parser.last_line_block = FormatType.ACTION_BLOCK;
			this.parser.current_block = FormatType.NONE;
			this.parser.current_action = "";
			this.action_block = null;
			this.parser.at_line_start = true;
			return false;
		}

		/**
		 * Checks if we're at a closing fenced code fence. Uses fence_open so the closing
		 * line must start with the same whole match that opened the block (e.g. three backticks with optional leading spaces)
		 *
		 * @param chunk The text chunk
		 * @param chunk_pos The position to check; may be advanced by 3 when indented closing line (fence_open has "   " prefix and line starts with "   ")
		 * @param fence_type The type of fence we're looking for (FENCE_QUOTE_* or FENCE_TILD_*)
		 * @param is_end_of_chunks If true, end of stream indicator
		 * @return -1 if need more data, 0 if not a match, >0 byte length consumed (through newline) if match
		 */
		public int peekFencedEnd(
			string chunk,
			ref int chunk_pos,
			FormatType fence_type,
			bool is_end_of_chunks)
		{
			if (chunk_pos >= chunk.length) {
				return 0;
			}

			if (chunk_pos + this.fence_open.length > chunk.length) {
				if (is_end_of_chunks) {
					return 0;
				}
				return -1;
			}

			var at_marker = chunk.substring(chunk_pos, this.fence_open.length);
			if (at_marker != this.fence_open) {
				if (this.fence_open.has_prefix("   ") && at_marker.has_prefix("   ")) {
					chunk_pos += 3;
				}
				return 0;
			}

			var pos = chunk_pos + this.fence_open.length;
			if (pos >= chunk.length) {
				if (is_end_of_chunks) {
					return this.fence_open.length;
				}
				return -1;
			}

			var newline_pos = chunk.index_of_char('\n', pos);
			if (newline_pos == pos) {
				var nl_char = chunk.get_char(newline_pos);
				return this.fence_open.length + nl_char.to_string().length;
			}

			if (newline_pos != -1) {
				var between = chunk.substring(pos, newline_pos - pos);
				if (between.strip().length == 0) {
					var nl_char = chunk.get_char(newline_pos);
					return newline_pos - chunk_pos + nl_char.to_string().length;
				}
				return 0;
			}

			var remaining = chunk.substring(pos);
			if (remaining.strip().length == 0) {
				if (is_end_of_chunks) {
					return (int) chunk.length - chunk_pos;
				}
				return -1;
			}

			return 0;
		}

		/**
		 * When in fenced code block and not at line start: collect code text up to next newline (or all remaining).
		 * @param chunk_pos Updated to position after consumed code text (at newline if found)
		 * @param chunk The current chunk
		 * @return true (flushed and need to return from add), false to continue loop
		 */
		public bool check_fenced_newline(ref int chunk_pos, string chunk)
		{
			var remaining = chunk.substring(chunk_pos, chunk.length - chunk_pos);
			if (!remaining.contains("\n")) {
				this.parser.renderer.on_node(FormatType.CODE_TEXT, false, remaining);
				return true;
			}
			var newline_pos = chunk.index_of_char('\n', chunk_pos);
			var code_text = chunk.substring(chunk_pos, newline_pos - chunk_pos);
			this.parser.renderer.on_node(FormatType.CODE_TEXT, false, code_text);
			chunk_pos = newline_pos;
			return false;
		}

		/**
		 * Handles fenced-code closing fence result. Caller calls peekFencedEnd() then this.
		 * Updates chunk_pos when consuming input.
		 * @param fence_result Result from peekFencedEnd (-1 need more, 0 not fence, >0 bytes consumed)
		 * @param chunk_pos Updated to position after consumed input
		 * @param chunk The current chunk
		 * @return true (need more characters or flushed text; parser.leftover_chunk may be set), false to keep processing the rest of the chunk
		 */
		public bool handle_fence_result(int fence_result, ref int chunk_pos, string chunk)
		{
			if (fence_result == -1) {
				this.parser.leftover_chunk = chunk.substring(chunk_pos, chunk.length - chunk_pos);
				return true;
			}
			if (fence_result == 0) {
				var remaining = chunk.substring(chunk_pos, chunk.length - chunk_pos);
				if (!remaining.contains("\n")) {
					this.parser.renderer.on_node(FormatType.CODE_TEXT, false, remaining);
					return true;
				}
				var newline_pos = chunk.index_of_char('\n', chunk_pos);
				var code_text = chunk.substring(chunk_pos, newline_pos - chunk_pos);
				this.parser.renderer.on_node(FormatType.CODE_TEXT, false, code_text);
				chunk_pos = newline_pos;
				this.parser.at_line_start = false;
				return false;
			}
			// fence_result > 0: found closing fence - end the block (fence_result is byte length consumed)
			chunk_pos += fence_result;
			this.parser.do_block(false, this.parser.current_block);
			this.parser.last_line_block = this.parser.current_block;
			this.parser.current_block = FormatType.NONE;
			this.parser.is_literal = "";
			this.parser.at_line_start = true;
			return false;
		}
	}
}
