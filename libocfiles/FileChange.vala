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

namespace OLLMfiles
{
	/**
	 * Operation type for file changes.
	 */
	public enum OperationType {
		REPLACE,  // Replace the range
		BEFORE,   // Insert before the range
		AFTER,    // Insert after the range
		DELETE    // Delete the range
	}
	
	/**
	 * Represents a single edit operation with range and replacement.
	 * 
	 * Line numbers are 1-based (inclusive start, exclusive end).
	 */
	public class FileChange : Object
	{
		/**
		 * The file this change applies to.
		 * 
		 * FIXME: Make file non-nullable later in the process.
		 * We leave it nullable for now so it builds at present.
		 */
		public File? file { get; construct; }
		
		/**
		 * Starting line number (1-based, inclusive).
		 */
		public int start { get; set; default = -1; }
		
		/**
		 * Ending line number (1-based, exclusive).
		 */
		public int end { get; set; default = -1; }
		
		/**
		 * Replacement text to insert at the specified range.
		 */
		public string replacement { get; set; default = ""; }

		/**
		 * Clean text to match. When {@link from_source} is set,
		 * {@link apply_changes} writes the result back here and
		 * does not publish to the buffer.
		 */
		public string source_text = "";

		/**
		 * True when {@link source_text} is the text to match,
		 * including when that text is empty.
		 */
		public bool from_source = false;

		/**
		 * Lines the hunk replaced, joined by the file's newline.
		 */
		public string removed = "";

		/**
		 * One entry per successful hunk from {@link apply_changes}.
		 */
		public Gee.ArrayList<FileChange> edits {
			get; set; default = new Gee.ArrayList<FileChange>();
		}

		/**
		 * Hunk rows for {@link apply_changes}.
		 *
		 * Empty means ''replacement'' is the whole file.
		 */
		public Gee.ArrayList<FileChangePart> parts {
			get; private set; default = new Gee.ArrayList<FileChangePart>();
		}
		
		/**
		 * AST path for this change (empty string when using line numbers).
		 */
		public string ast_path { get; set; default = ""; }

		
		/**
		 * Whether to include preceding comments when resolving AST path.
		 */
		public bool include_comments { get; set; default = false; }
		
		/**
		 * Indicates whether AST path resolution and application result
		 * have been determined for this change.
		 */
		public bool completed { get; private set; default = false; }

		/**
		 * Indicates whether this change represents a parse/format error.
		 */
		public bool has_error { get; private set; default = false; }
		
		/**
		 * Operation type for this change.
		 */
		public OperationType operation_type { get; set; default = OperationType.REPLACE; }
		
		/**
		 * Result message for this change.
		 * 
		 * ""          = not yet determined
		 * "applied"   = applied successfully
		 * other text  = error message (format errors, AST errors, etc.)
		 */
		public string result { get; set; default = ""; }
		
		/**
		 * Constructor.
		 * 
		 * @param file The file this change applies to (nullable)
		 */
		public FileChange(File? file = null)
		{
			Object(file: file);
		}
		
		/**
		 * Secondary constructor for creating a FileChange with an error state.
		 * 
		 * @param file The file this change applies to (nullable)
		 * @param error_message The error message to store in result
		 */
		public FileChange.with_error(File? file, string error_message)
		{
			Object(file: file);
			this.result = error_message;
			this.completed = true;
			this.has_error = true;
		}

		/**
		 * One edit whose hunks are {@link FileChangePart} rows.
		 *
		 * @param file File the rows apply to
		 * @param parts Copied hunk rows, old text then replacement
		 */
		public FileChange.with_changes(File file, Gee.ArrayList<FileChangePart> parts)
		{
			Object(file: file);
			this.parts = parts;
		}
		
		/**
		 * Normalize indentation of replacement text based on base indentation.
		 * 
		 * Removes minimum leading whitespace from all lines, then prepends base_indent.
		 * 
		 * @param base_indent The base indentation string to prepend to each line
		 */
		public void normalize_indentation(string base_indent)
		{
			if (this.replacement.length == 0) {
				return;
			}
			
			var lines = this.replacement.split("\n");
			
			// Find minimum leading whitespace
			int min_indent = int.MAX;
			foreach (var line in lines) {
				if (line.strip().length == 0) {
					continue;
				}
				// Use chug to find prefix length
				var prefix_length = line.length - line.chug().length;
				if (prefix_length < min_indent) {
					min_indent = prefix_length;
				}
			}
			
			string[] ret = {};
			
			foreach (var line in lines) {
				ret += base_indent + (
					(min_indent == int.MAX || line.strip().length == 0) ? "" :
						line.substring(min_indent));
			}
			
			this.replacement = string.joinv("\n", ret);
		}

		
		/**
		 * Returns a human-readable description of this change.
		 * 
		 * Uses AST path when available, otherwise falls back to line range.
		 */
		public string get_description()
		{
			if (this.ast_path != "") {
				return "ast-path:" + this.ast_path;
			}
		
			if (this.has_error) {
				return "code block";
			}
				
			return "lines " + this.start.to_string() + "-" + this.end.to_string();
		}

		/**
		 * Returns the UI label for this change.
		 */
		public string get_ui_label()
		{
			return "ast-path: " + this.ast_path;
		}

		
		/**
		 * Resolve AST path to line range.
		 * 
		 * Only resolves AST paths for files in the active project.
		 * Uses this.file.manager to get ProjectManager and resolve the AST path.
		 * 
		 * On success: Sets this.start and this.end, adjusts based on operation_type,
		 * sets this.result = "applied", and marks this.completed = true.
		 * 
		 * On failure: Sets this.result to an error message, sets has_error = true,
		 * and marks this.completed = true.
		 */
		public async void resolve_ast_path()
		{
			if (this.ast_path == "") {
				return;
			}
			
			if (this.file == null) {
				this.result = "No file available for AST path resolution";
				this.completed = true;
				this.has_error = true;
				return;
			}
			
			if (this.file.id <= 0) {
				this.result = "AST path resolution requires file to be in active project";
				this.completed = true;
				this.has_error = true;
				return;
			}
			
			int start, end, comment_start;
			try {
				if (!yield this.file.ast_lookup(
					this.ast_path, out start, out end, out comment_start
				)) {
					this.result = "AST path not found: " + this.ast_path;
					this.completed = true;
					this.has_error = true;
					return;
				}
			} catch (GLib.Error e) {
				GLib.warning("Error resolving AST path '%s': %s", this.ast_path, e.message);
				this.result = "Error resolving AST path: " + e.message;
				this.completed = true;
				this.has_error = true;
				return;
			}
			
			this.start = this.include_comments ? comment_start : start;
			this.end = end;
			
			switch (this.operation_type) {
				case OperationType.BEFORE:
					this.end = this.start;
					break;
				case OperationType.AFTER:
					this.start = this.end;
					break;
				case OperationType.DELETE:
					if (this.replacement.strip() != "") {
						this.replacement = "";
					}
					break;
				case OperationType.REPLACE:
					break;
			}
			this.completed = true;
		}
		
		/**
		 * Apply this change to the file buffer.
		 * 
		 * This method handles buffer creation, loading, and applying the edit.
		 * Does NOT throw errors - sets result and completed on success or failure.
		 * 
		 * @param write_complete_file Whether to write the complete file (replacement content)
		 */
		public async void apply_change(bool write_complete_file)
		{
			if (this.completed) {
				return;
			}
			// File is already set as a property of FileChange
			// Project manager is available via file.manager
			this.file.manager.buffer_provider.create_buffer(this.file);
			
			/* New file + full replacement: there is nothing to read from disk; write creates it.
			 * Use FileUtils.test(EXISTS), not IS_REGULAR: directories are not regular files but exist — we
			 * must not treat them as "create new file" (overwrite=false only applies when a file exists). */
			if (write_complete_file
				&& !GLib.FileUtils.test(this.file.path, GLib.FileTest.EXISTS)) {
				try {
					yield this.file.buffer.write(this.replacement);
				} catch (GLib.Error e) {
					this.result = "Error writing file: " + e.message;
					this.completed = true;
					return;
				}
				this.result = "applied";
				this.completed = true;
				return;
			}
			
			// Ensure buffer is loaded
			if (!this.file.buffer.is_loaded) {
				try {
					yield this.file.buffer.read_async();
				} catch (GLib.Error e) {
					this.result = "Error loading buffer: " + e.message;
					this.completed = true;
					return;
				}
			}
			// TODO: When modes are added to the tool, in AST mode we should not reload the file
			// - The file is already in memory since we had to run the tree on it to start with
			// - AST path resolution requires the file to be parsed, so buffer should already be loaded
			// - This check can be optimized for AST mode to skip the reload
			
			// Handle complete file write
			if (write_complete_file) {
				try {
					yield this.file.buffer.write(this.replacement);
				} catch (GLib.Error e) {
					this.result = "Error writing file: " + e.message;
					this.completed = true;
					return;
				}
				this.result = "applied";
				this.completed = true;
				return;
			}
			
			// Apply single edit using apply_edit (singular)
			// apply_edit() throws errors - catch and set result/completed
			try {
				yield this.file.buffer.apply_edit(this);
			} catch (GLib.Error e) {
				this.result = "Error applying edit: " + e.message;
				this.completed = true;
				return;
			}
			this.result = "applied";
			this.completed = true;
		}

		private string hunk_indent(GLib.Regex hunk_trim, string[] lines)
		{
			var min_width = int.MAX;
			var indent = "";
			foreach (var line in lines) {
				var text = string.joinv("", hunk_trim.split(line));
				if (text == "") {
					continue;
				}
				var width = line.length - (line.has_suffix("\r") ? 1 : 0) - text.length;
				if (width < min_width) {
					min_width = width;
					indent = line.substring(0, width);
				}
			}
			return indent;
		}

		/**
		 * Apply every row in ''parts'' to a working copy.
		 *
		 * An empty list writes ''replacement'' as the whole file.
		 * Kind 0 then kind 2 is one hunk. A bad row sets ''result''
		 * and ''has_error'' without publishing edits to the buffer.
		 */
		public async void apply_changes()
		{
			if (this.file == null) {
				this.result = "No file for apply_changes.";
				this.has_error = true;
				this.completed = true;
				return;
			}
			this.file.manager.buffer_provider.create_buffer(this.file);
			if (this.parts.size == 0) {
				var existing_file = GLib.FileUtils.test(
					this.file.path, GLib.FileTest.EXISTS);
				if (!existing_file && this.from_source && this.source_text.strip() != "") {
					existing_file = true;
				}
				if (!existing_file && !this.from_source) {
					if (!this.file.buffer.is_loaded) {
						try {
							yield this.file.buffer.read_async();
						} catch (GLib.Error e) {
							// not on disk yet — whole-file create is still allowed
						}
					}
					if (this.file.buffer.is_loaded &&
						this.file.buffer.get_text().strip() != "") {
						existing_file = true;
					}
				}
				if (existing_file) {
					this.result = $@"Rejected: '{this.file.path}' already exists, but this <<write>> block had no SEARCH/REPLACE hunks.

You sent only raw file body text. On an existing path that would replace the whole file and drop any lines not included in your message. The buffer and disk were not changed.

To edit part of an existing file, put one or more hunks inside <<write>> like this:

<<<<<<< SEARCH
whole lines copied from the current file (must match; add surrounding lines if SEARCH matches more than once)
=======
replacement lines
>>>>>>> REPLACE

Use another SEARCH/REPLACE pair in the same block for further edits. Whole-file body with no SEARCH markers is only for creating a new file that does not exist yet.";
					this.has_error = true;
					this.completed = true;
					return;
				}
				if (this.from_source) {
					this.source_text = this.replacement;
					this.result = "applied";
					this.completed = true;
					return;
				}
				this.file.buffer.replace_text(this.replacement);
				this.result = "applied";
				this.completed = true;
				return;
			}
			if (!this.file.buffer.is_loaded) {
				try {
					yield this.file.buffer.read_async();
				} catch (GLib.Error e) {
					this.result = "Error loading buffer: " + e.message;
					this.has_error = true;
					this.completed = true;
					return;
				}
			}
			var contents = this.from_source ? this.source_text : this.file.buffer.get_text();
			var edits = new Gee.ArrayList<FileChange>();
			var hunk_trim = /^[ \t]+|\r\z/;
			var search_body = "";
			var have_search = false;
			foreach (var row in this.parts) {
				if (row.kind != 0 && row.kind != 2) {
					continue;
				}
				if (row.kind == 0) {
					search_body = row.body;
					have_search = true;
					continue;
				}
				if (!have_search) {
					this.result = "REPLACE without SEARCH.";
					this.has_error = true;
					this.completed = true;
					return;
				}
				have_search = false;
				var wanted = search_body.split("\n");
				if (search_body.has_suffix("\n")) {
					wanted = wanted[0:wanted.length - 1];
				}
				var nonblank = false;
				for (var i = 0; i < wanted.length; i++) {
					wanted[i] = string.joinv("", hunk_trim.split(wanted[i]));
					nonblank = nonblank || wanted[i] != "";
				}
				if (!nonblank) {
					this.result = "SEARCH must contain a nonblank line.";
					this.has_error = true;
					this.completed = true;
					return;
				}

				var lines = contents.split("\n");
				var ends_with_lf = contents.has_suffix("\n");
				var line_count = lines.length - (ends_with_lf ? 1 : 0);
				var byte_offset = 0;
				var match_offset = 0;
				var match_line = 0;
				var count = 0;
				for (var first = 0; first + wanted.length <= line_count; first++) {
					var same = true;
					for (var i = 0; i < wanted.length; i++) {
						if (string.joinv("", hunk_trim.split(lines[first + i])) != wanted[i]) {
							same = false;
							break;
						}
					}
					if (same) {
						match_offset = byte_offset;
						match_line = first;
						count++;
					}
					byte_offset += lines[first].length + 1;
				}
				if (count != 1) {
					this.result = count == 0 ? "SEARCH matched 0 times." :
						"SEARCH matched " + count.to_string() + " ranges in " + this.file.path +
						". Add surrounding lines to SEARCH to make it unique.";
					this.has_error = true;
					this.completed = true;
					return;
				}

				var after = match_line + wanted.length;
				var matched = lines[match_line:after];
				var end_offset = match_offset;
				foreach (var line in matched) {
					end_offset = int.min(contents.length, end_offset + line.length + 1);
				}
				var terminated = after < line_count || ends_with_lf;
				var crlf = matched[0].has_suffix("\r");
				if (wanted.length == 1 && !terminated && match_line > 0) {
					crlf = lines[match_line - 1].has_suffix("\r");
				}
				var newline = crlf ? "\r\n" : "\n";
				var replacement_lines = row.body.split("\n");
				if (row.body.has_suffix("\n")) {
					replacement_lines = replacement_lines[0:replacement_lines.length - 1];
				}
				var base_indent = this.hunk_indent(hunk_trim, matched);
				var dedent = this.hunk_indent(hunk_trim, replacement_lines).length;
				for (var i = 0; i < replacement_lines.length; i++) {
					var line = replacement_lines[i];
					if (string.joinv("", hunk_trim.split(line)) == "") {
						replacement_lines[i] = "";
						continue;
					}
					var line_length = line.length - (line.has_suffix("\r") ? 1 : 0);
					replacement_lines[i] = base_indent + line.substring(dedent, line_length - dedent);
				}
				this.start = match_line + 1;
				this.end = after + 1;
				this.replacement = string.joinv(newline, replacement_lines) +
					(terminated && replacement_lines.length > 0 ? newline : "");
				if (contents.substring(match_offset, end_offset - match_offset) != this.replacement) {
					edits.add(new FileChange(this.file) {
						start = this.start,
						end = this.end,
						replacement = this.replacement,
						removed = string.joinv(newline, matched)
					});
				}
				contents = contents.substring(0, match_offset) + this.replacement +
					contents.substring(end_offset);
			}
			if (have_search) {
				this.result = "SEARCH without REPLACE.";
				this.has_error = true;
				this.completed = true;
				return;
			}
			if (this.from_source) {
				this.source_text = contents;
				this.edits = edits;
				this.result = "applied";
				this.completed = true;
				return;
			}
			this.file.buffer.apply_ranges(edits, contents);
			this.result = "applied";
			this.completed = true;
		}
		
		/**
		 * Add a linebreak to the replacement text.
		 * 
		 * @param is_closing Whether this is a closing linebreak (when closing code block)
		 */
		public void add_linebreak(bool is_closing)
		{
			if (!is_closing) {
				this.replacement += "\n";
				return;
			}
			
			// Remove trailing ``` markers from replacement
			var offset = this.replacement.has_suffix("```\n") ? 4 : (
				this.replacement.has_suffix("```") ? 3 : 0);
			if (offset > 0) {
				this.replacement = this.replacement.substring(
					0,
					this.replacement.length - offset
				);
			}
			
			// Empty replacement means delete
			if (this.replacement.strip() == "") {
				this.operation_type = OperationType.DELETE;
			}
			// Adjust line range for insert/delete based on operation_type.
			if (this.ast_path != "") {
				// AST path: let FileChange.resolve_ast_path() handle ranges
				if (this.file != null) {
					this.resolve_ast_path.begin();
				}
				return;
			}
		}
	}
}

