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

namespace Markdown {
	/**
	 * Streaming state for one whole-line ''<<tag …>>'' block until
	 * ''<</tag>>''.
	 *
	 * Owns tag-line attribute parsing and body pass/hold for hunk markers.
	 */
	public class ActionBlock : Object {
		Parser parser;

		private enum State {
			ATTR_LINE_WAIT,
			TAG,
			ATTR_WS,
			ATTR_KEY,
			ATTR_EQ,
			ATTR_VAL,
			ATTR_DONE,
			BODY,
			HOLD,
		}

		public Gee.HashMap<string, string> attrs {
			get;
			private set;
			default = new Gee.HashMap<string, string>();
		}

		/** Tag from ''<<tag …>>'' (e.g. write). */
		public string tag { get; private set; default = ""; }

		/**
		 * Set before {@link RenderBase.on_action}(false) when the block ends without a
		 * matching ''<</tag>>'' line (e.g. stream EOS).
		 */
		public bool has_error { get; set; default = false; }

		State state { get; set; default = State.ATTR_LINE_WAIT; }
		string attr_key { get; set; default = ""; }
		string attr_val { get; set; default = ""; }
		unichar attr_quote { get; set; default = '\0'; }
		int attr_fed { get; set; default = 0; }

		string body_pending { get; set; default = ""; }
		public string segment_body { get; set; default = ""; }
		/** After a hunk marker line, omit one newline body callback (marker line not shown). */
		public bool skip_body_nl { get; set; default = false; }
		private static GLib.Regex? action_marker_regex = null;

		/** One row per marker end — tool input ({@link ActionKind} + body). */
		public Gee.ArrayList<Change> changes {
			get; private set; default = new Gee.ArrayList<Change>(); }

		/**
		 * @param parser Owning markdown parser (renderer callbacks)
		 */
		public ActionBlock(Parser parser) {
			this.parser = parser;
		}

		/**
		 * Feed the tag-line payload inside ''<<…>>''.
		 *
		 * @param payload Text inside the angle brackets (after ''<<'')
		 * @param line_complete True when ''>>'' and newline or EOS are present
		 * @return -1 need more; 1 tag line done ({@link State.BODY}); 0 reject
		 */
		public int check_attrs(string payload, bool line_complete) {
			if (!line_complete) {
				this.state = State.ATTR_LINE_WAIT;
				return -1;
			}
			if (payload.length <= this.attr_fed) {
				return -1;
			}
			var token = payload.substring(this.attr_fed, payload.length - this.attr_fed);
			this.attr_fed = payload.length;
			while (token != "") {
				switch (this.state) {
					case State.ATTR_LINE_WAIT:
					case State.TAG:
						var sp = token.index_of_char(' ');
						if (sp < 0) {
							this.tag += token;
							this.state = State.TAG;
							token = "";
							break;
						}
						this.tag += token.substring(0, sp);
						token = token.substring(sp);
						this.state = State.ATTR_WS;
						break;
					case State.ATTR_WS:
						token = token.strip();
						if (token == "") {
							break;
						}
						this.state = State.ATTR_KEY;
						this.attr_key = "";
						break;
					case State.ATTR_KEY:
						var eq = token.index_of_char('=');
						if (eq < 0) {
							this.attr_key += token;
							return -1;
						}
						this.attr_key += token.substring(0, eq);
						token = token.substring(eq + 1);
						this.state = State.ATTR_EQ;
						break;
					case State.ATTR_EQ:
						token = token.strip();
						if (token.length == 0) {
							return -1;
						}
						this.attr_quote = token.get_char(0);
						if (this.attr_quote != '"' && this.attr_quote != '\'') {
							this.state = State.BODY;
							return 1;
						}
						token = token.substring(1);
						this.state = State.ATTR_VAL;
						this.attr_val = "";
						break;
					case State.ATTR_VAL:
						var q = this.attr_quote.to_string();
						var end = token.index_of(q);
						if (end < 0) {
							this.attr_val += token;
							return -1;
						}
						this.attr_val += token.substring(0, end);
						this.attrs.set(this.attr_key, this.attr_val);
						this.attr_key = "";
						this.attr_val = "";
						token = token.substring(end + q.length);
						this.state = State.ATTR_WS;
						break;
					case State.ATTR_DONE:
						this.state = State.BODY;
						return 1;
					default:
						return -1;
				}
			}
			if (line_complete && this.state == State.TAG) {
				this.state = State.BODY;
				return 1;
			}
			if (line_complete && this.state == State.ATTR_WS) {
				this.state = State.BODY;
				return 1;
			}
			return -1;
		}

		/**
		 * Feed body bytes while {@link FormatType.ACTION_BLOCK} is open.
		 *
		 * @param chunk_pos Byte offset updated when input is consumed
		 * @param chunk Current parser chunk
		 * @return True if caller should return from {@link Parser.add}
		 */
		public bool check_line(ref int chunk_pos, string chunk, bool is_end_of_chunks = false)
		{
			var rest = chunk.substring(chunk_pos, chunk.length - chunk_pos);
			var renderer = this.parser.renderer;
			switch (this.state) {
				case State.BODY:
					if (rest.contains("\n")) {
						break;
					}
					if (!is_end_of_chunks
							&& (rest.has_prefix("<<<<") || rest.has_prefix("====") || rest.has_prefix(">>>>"))) {
						this.state = State.HOLD;
						this.body_pending = rest;
					} else {
						renderer.on_action_body(rest);
						this.segment_body += rest;
					}
					this.parser.at_line_start = false;
					return true;
				case State.HOLD:
					if (rest.contains("\n")) {
						break;
					}
					this.body_pending += rest;
					if (!is_end_of_chunks
							&& (this.body_pending.has_prefix("<<<<") || this.body_pending.has_prefix("====")
							|| this.body_pending.has_prefix(">>>>"))) {
						this.parser.at_line_start = false;
						return true;
					}
					renderer.on_action_body(this.body_pending);
					this.segment_body += this.body_pending;
					this.body_pending = "";
					this.state = State.BODY;
					this.parser.at_line_start = false;
					return true;
				default:
					break;
			}
			var nl = rest.index_of_char('\n');
			var in_chunk = rest.substring(0, nl);
			var line = (this.body_pending != "") ? (this.body_pending + in_chunk) : in_chunk;
			if (action_marker_regex == null) {
				action_marker_regex = new GLib.Regex("^(<<<<|====|>>>>).*$");
			}
			if (!action_marker_regex.match(line)) {
				renderer.on_action_body(line);
				this.segment_body += line;
				this.body_pending = "";
				this.state = State.BODY;
				chunk_pos += in_chunk.length;
				this.parser.at_line_start = false;
				return false;
			}
			if (line[0] == '<') {
				this.segment_body = "";
				renderer.on_action_marker(true, ActionKind.SEARCH);
			} else if (line[0] == '>') {
				renderer.on_action_marker(true, ActionKind.REPLACE);
				renderer.on_action_marker(false, ActionKind.REPLACE);
				this.changes.add(new Change(ActionKind.REPLACE, this.segment_body));
				this.segment_body = "";
			} else {
				renderer.on_action_marker(false, ActionKind.SEARCH);
				this.changes.add(new Change(ActionKind.SEARCH, this.segment_body));
				this.segment_body = "";
				renderer.on_action_marker(true, ActionKind.DIVIDER);
				renderer.on_action_marker(false, ActionKind.DIVIDER);
				this.changes.add(new Change(ActionKind.DIVIDER, this.segment_body));
				this.segment_body = "";
			}
			this.body_pending = "";
			this.state = State.BODY;
			this.skip_body_nl = true;
			chunk_pos += in_chunk.length;
			this.parser.at_line_start = false;
			return false;
		}
	}
}