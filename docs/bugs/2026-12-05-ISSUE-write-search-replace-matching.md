# `<<write>>` SEARCH/REPLACE can miss or misidentify matching blocks
**Status:** ⏳

### User decisions required

None.

### User reported

- 🔷 “We should be giving it to the file server to do the changes. Or should it? Well, first of all it needs to have the file opened, fair enough, it can do that. Then I guess it does it in the buffer, but what rules are we applying?”
- 🔷 “A lot of the time the indentation is wrong on the search and replace and we need to find the matching. […] Is it assuming the lines match identically and that's the only time it matches? Because that will never work.”
- 🔷 “If there are indentation differences, it doesn't matter. If there are multiple matches within a single file, we will say to the LLM: you need to put some context because there are multiple matches. We don't want it preferring one over the other.”
- 🔷 “We can apply them to the buffers and save them after the end of the LLM process. […] It needs to be able to save them as a set before the next turn of the LLM.”
- 🔷 “Nothing should ever read from the local file system. It should always go through the file daemon.”

### Success scenario

- **Match a reindented block**
  - Leading indentation differences do not disqualify a `SEARCH` match.
  - The replacement fits the file's indentation without flattening nested lines.
- **Do not guess which block to edit**
  - A missing match produces a clear error.
  - Two matching ranges in one file are ambiguous even if one has exactly the model's indentation.
  - The model is told to include surrounding lines that make the search unique.
  - A failed hunk does not leave partial changes in that file's buffer or on disk.
- **Save at the response boundary**
  - One model response can stage edits to several existing files without opening their tabs.
  - The next model request waits for the save results for that response's set of files.
- **Read through the daemon**
  - An existing file that is not present on the client can be loaded and searched, in both the editor and the headless client.

### Current behavior

- No application session or model output was supplied for this report.
- A focused GtkSource probe reproduced the multiline indentation miss and the same-line duplicate shown below.
- The applied matcher now uses whole lines and ignores leading spaces and tabs. A failed hunk leaves the buffer unchanged. Successful blocks still save individually.

### Codebase observed behavior before the matching fix

- **When and where the edit runs** — [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) sends the existing-file block to `Tool.apply_action` on `<</write>>`.
  - [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala) fetches the file and passes the parsed `SEARCH` and `REPLACE` rows to `FileChange.apply_changes`.
  - [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala) ensures the file has a buffer and loads it only if needed. It does not need to open a visible editor tab.
  - Before the daemon-read change, [`liboccoder/GtkSourceFileBuffer.vala`](../../liboccoder/GtkSourceFileBuffer.vala) loaded the client path directly. [`libocfiles/FileBuffer.vala`](../../libocfiles/FileBuffer.vala) now routes both providers through `File.read`.
- **What the tool can access** — [`libocfiles/Folder.vala`](../../libocfiles/Folder.vala) returns the cached `File` on a cache hit.
  - [`liboccoder/BufferProvider.vala`](../../liboccoder/BufferProvider.vala) reuses the `GtkSourceFileBuffer` already attached to that `File`.
  - [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) attaches that buffer to the editor on open. The write handler can therefore access unsaved text that is already in it.
  - [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) also inserts old, red lines into the editor buffer when painting pending review. Raw buffer text is not always file text.
  - [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) filters red lines in its editor save path. Staging must not hand raw review text to the matcher or trigger an editor save of staged changes.
- **What `SEARCH` matches in the editor** — [`liboccoder/GtkSourceFileBuffer.vala`](../../liboccoder/GtkSourceFileBuffer.vala) searches for a case-sensitive substring.
  - It strips whitespace at the outside of the `SEARCH` text and collapses whitespace around some line breaks in that text.
  - It does not remove a common indent from both the search and the candidate lines. Ordinary indentation on inner lines can still prevent a match.
  - Matches are keyed by starting line, so two occurrences starting on the same line count as one result.
  - [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala) rejects zero or multiple result keys and turns a single result into a range of whole lines.
- **What `REPLACE` does** — [`liboccoder/GtkSourceFileBuffer.vala`](../../liboccoder/GtkSourceFileBuffer.vala) replaces the whole matched line range, even if the search matched only part of a line.
  - [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala) removes the minimum leading whitespace from nonblank replacement lines and adds the first matched line's indent.
  - [`libocmarkdown/Parser.vala`](../../libocmarkdown/Parser.vala) still appends the newline after a hunk marker to `segment_body` when `skip_body_nl` is set. This enters the next hunk body as a spurious leading blank line.
- **What gets changed on failure** — [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala) edits the live buffer one hunk at a time.
  - [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala) skips the final write if a later hunk fails. Earlier in-memory edits are not rolled back.
- **When saves finish relative to chat** — [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala) saves each closed block separately.
  - [`liboctools/EditMode/Request.vala`](../../liboctools/EditMode/Request.vala) waits for the counted edits before its own summary, then schedules a separate model request on idle.
  - [`libollmchat/Call/ChatBase.vala`](../../libollmchat/Call/ChatBase.vala) can run tool calls and continue the model conversation without awaiting that stream listener.
  - [`liboccoder/AgentPi/PendingMessage.vala`](../../liboccoder/AgentPi/PendingMessage.vala) can also send queued messages after the current call returns. Finishing the stream callback is not a shared save barrier.
- **What the file server receives** — [`libocfiles/File.vala`](../../libocfiles/File.vala) sends the full resulting buffer via `File.rpc_write`, not the hunks or the version they matched.
  - [`ollmfilesd/File.vala`](../../ollmfilesd/File.vala) records review history and saves the supplied text one path at a time. It does not run the search or apply the replacement.

### Debugging

#### Current debug output

- **Remote-only write-stream regression** — the stub daemon has the text, but neither client provider asks for it before applying the hunk.

  ```text
  remote: no daemon read
  remote-headless: no daemon read
  ```

- **Matching regression before applying the approved fix** — the exact-indentation candidate and the reindented candidate did not produce the required ambiguity in either client.

  ```text
  remote: an exact-indentation match must not win
  remote-headless: an exact-indentation match must not win
  ```

- **Replacement probe after routing reads through the daemon** — the GTK hunk added whitespace at the replacement boundaries and the headless hunk produced corrupted bytes. The loading regression tests the read, match lookup and whole-file save paths separately from the streamed hunk's whitespace behavior.

  ```text
  remote: wrong saved text:     before\n    \n    new\n        after\n
  remote-headless: wrong saved text: N\250\027\037\006\n\221C\223e\367a...
  ```

- **Focused GtkSource probe, 2026-12-05** — used the editor's search settings and search-text normalization for these examples, then counted distinct starting-line keys as the editor does.

  ```text
  File:   "    if ready:\n        start()\n"
  SEARCH: "if ready:\n        start()\n" → 1 occurrence, 1 result key
  SEARCH: "if ready:\n    start()\n"     → 0 occurrences, 0 result keys

  File:   "flag + flag\n"
  SEARCH: "flag\n"                       → 2 occurrences, 1 result key
  ```

#### Debug code added

None. The probe ran outside the application without editing product code or project files.

### Proposed fix

- Behavior proposal for review. The model continuation and save path still need a concrete implementation proposal.

#### ✔️ Daemon-only buffer reads

- Replace client `FileBuffer.read_async` with a shared implementation using the existing `File.read` RPC. Remove the local file `read_async_real` and the GTK and dummy `read_async` overrides.
- Add `FileBuffer.replace_text` so the RPC reply can populate either buffer without going through edit indentation normalization. Also use it for whole-file `<<write>>` blocks so their existing RPC saves the text without first writing locally.
- Make the dummy buffer's text, line and search methods operate on loaded memory only. Do not query local paths in `File.new_fake`.

#### Replace with

In [`libocfiles/FileBuffer.vala`](../../libocfiles/FileBuffer.vala), replace the abstract `read_async` declaration and the local-disk `read_async_real` with the shared RPC-backed read and in-memory update contract.

```vala
		public async string read_async() throws GLib.Error
		{
			if (this.is_modified) {
				return this.get_text();
			}
			if (!(yield this.file.read())) {
				throw new GLib.IOError.FAILED("Could not read " + this.file.path);
			}
			return this.get_text();
		}

		/**
		 * Replace the loaded buffer text without reading or writing a file.
		 *
		 * @param contents exact text to place in the buffer
		 */
		public abstract void replace_text(string contents);
```

#### Replace with

In [`libocfiles/File.vala`](../../libocfiles/File.vala), replace the clear-and-apply-edit body of `read` after buffer creation. Decode the reply and keep the original indentation when storing it.

```vala
			var contents = response.msg_encode == 1
				? (string) GLib.Base64.decode(response.msg)
				: response.msg;
			this.buffer.replace_text(contents);
			this.buffer.is_modified = false;
			this.buffer.last_read_timestamp = GLib.get_monotonic_time();
			return true;
```

#### Replace with

In [`libocfiles/DummyFileBuffer.vala`](../../libocfiles/DummyFileBuffer.vala), replace the `GLib.Array` splice at the end of `apply_edit`. Its data pointer cannot safely outlive the local array; own the resulting strings before allowing the daemon save.

```vala
			var edited = new Gee.ArrayList<string>();
			edited.add_all_array(lines_before);
			edited.add_all_array(replacement_lines);
			edited.add_all_array(lines_after);
			this.lines = edited.to_array();
```

#### ✔️ Matching and indentation

- **Count all matching ranges using one rule**
  - Compare consecutive complete lines, ignoring leading spaces and tabs on each line. Keep case and the rest of each line significant.
  - Count exact-indentation and different-indentation ranges together. Do not select one if there is another.
  - On multiple matches, include the path and match count in the model's result. Ask it to add surrounding lines to `SEARCH` and retry.
- **Replacement**
  - Reuse the existing minimum-indent approach for the new path. Use the literal indent of the least-indented nonblank line in the matched range as the base.
  - Preserve relative indentation without guessing a tab width. Leave blank replacement lines empty.
  - Preserve the line ending of the first matched line and whether the range ends with a line break. Do not rewrite text outside the range.
- **Scope**
  - Apply to `<<write>>` hunks only. Do not change editor indent detection, the generic buffer `locate` API, or legacy line-number and AST edits.
  - Match and splice a local text copy. Publish it to the supplied buffer only after every hunk in the block succeeds.
  - Phase below still owns the clean source snapshot for review-mode files and the turn-level save. A successful block is not yet a turn-level transaction.

##### `libocmarkdown/Parser.vala` — `handle_line_break`: discard the marker newline

- **Why:** The newline after `SEARCH`, `=======`, or `REPLACE` is syntax. The newline after a real body line is content.
- **Where:** In the `ACTION_BLOCK` branch, immediately after clearing `skip_body_nl`.

#### Remove

```vala
					this.blockmap.action_block.segment_body += "\n";
```

##### `libocfiles/FileChange.vala` — `apply_changes`: match and edit a working copy

- **Why:** `locate` matches substrings and returns different results across buffer implementations. A whole-line search on text gives both clients identical behavior.
- **Where:** Keep the existing buffer load, whole-file path, and hunk row loop. Replace only the matching and writeback inside the hunk path.
- **Depends on:** The parser change above. The body then contains only model lines, with one trailing separator for the last emitted body line.

#### Add

Immediately before `var search_body = "";` in `apply_changes`, get the working text and compile the leading-indent expression.

```vala
			var contents = this.file.buffer.get_text();
			var leading_indent = /^[ \t]+/;
```

#### Remove

```vala
				var matches = this.file.buffer.locate(search_body, true, true);
				if (matches.size != 1) {
					this.result = "SEARCH matched " + matches.size.to_string() + " times.";
					this.has_error = true;
					this.completed = true;
					return;
				}
				var keys_arr = matches.keys.to_array();
				var match_block = matches.get(keys_arr[0]);
				var line_parts = match_block.split("\n");
				this.start = keys_arr[0] + 1;
				this.end = this.start + line_parts.length;
				if (line_parts.length > 0 && line_parts[line_parts.length - 1] == "") {
					this.end = this.end - 1;
				}
				this.replacement = row.body;
				try {
					yield this.file.buffer.apply_edit(this);
				} catch (GLib.Error e) {
					this.result = "Error applying edit: " + e.message;
					this.has_error = true;
					this.completed = true;
					return;
				}
```

#### Replace with

At the same position, scan every possible starting line, then splice the replacement into the working text only for a unique match.

```vala
				var wanted = search_body.split("\n");
				if (search_body.has_suffix("\n")) {
					wanted = wanted[0:wanted.length - 1];
				}
				var nonblank = false;
				for (var i = 0; i < wanted.length; i++) {
					wanted[i] = this.hunk_text(leading_indent, wanted[i]);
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
						if (this.hunk_text(leading_indent, lines[first + i]) != wanted[i]) {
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
				var base_indent = this.hunk_indent(leading_indent, matched);
				var dedent = this.hunk_indent(leading_indent, replacement_lines).length;
				for (var i = 0; i < replacement_lines.length; i++) {
					var line = replacement_lines[i];
					if (this.hunk_text(leading_indent, line) == "") {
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
				contents = contents.substring(0, match_offset) + this.replacement +
					contents.substring(end_offset);
```

#### Add

In the final success path of `apply_changes`, after validation of `have_search` and before setting `result` to `"applied"`, publish the working text once.

```vala
			this.file.buffer.replace_text(contents);
```

#### Add

Immediately before `apply_changes` and its docblock, add `hunk_text` and `hunk_indent`. Matching and rebasing then agree on which whitespace counts as indentation. Leave `normalize_indentation` unchanged for the legacy callers.

```vala
		private string hunk_text(GLib.Regex leading_indent, string line)
		{
			var text = line.has_suffix("\r") ? line.substring(0, line.length - 1) : line;
			if (text == "") {
				return "";
			}
			var pieces = leading_indent.split(text);
			return pieces[pieces.length - 1];
		}

		private string hunk_indent(GLib.Regex leading_indent, string[] lines)
		{
			var min_width = int.MAX;
			var indent = "";
			foreach (var line in lines) {
				var text = this.hunk_text(leading_indent, line);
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
```

##### `liboctools/EditMode/Tool.vala` — `system_message`: explain the matching rule

#### Remove

```text
- SEARCH must match the file once.
```

#### Replace with

In the write instructions, describe the whole-line rule and tell the model how to resolve ambiguity.

```text
- SEARCH must match one range of whole lines. Leading spaces and tabs are ignored.
- If SEARCH matches more than one range, include enough surrounding lines to make it unique.
```

##### Tests — `tests/review-flow-test.vala`: exercise the real parser and both buffer providers

- **Why:** An exact-indentation candidate and a reindented candidate must be equally eligible. A failed later hunk must not publish the earlier edit.
- **Where:** In `write_stream`, use the existing `remote` and `remote-headless` cases and the simulated daemon's text and write count.

#### Add

Immediately before the existing `tool.capture.parser.start();` that introduces the final whole-file write, test ambiguity after an earlier valid hunk. Then retry with unique context, including a later hunk that searches the staged text, a deletion, and a replacement at EOF. The fixture also distinguishes case, whole-line text, and trailing spaces.

```vala
				var decoys = "\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n";
				var source = "    before\r\n    old\r\n        inside\r\n    after\r\n\r\n" +
					decoys + "\told\n\t\tinside";
				this.bodies.set(path, source);
				file.buffer.replace_text(source);
				tool.capture.parser.start();
				tool.capture.parser.add("<<write file=\"sample.txt\">>\n" +
					"<<<<<<< SEARCH\nbefore\n=======\nstaged\n>>>>>>> REPLACE\n" +
					"<<<<<<< SEARCH\n    old\n        inside\n=======\nnew\n>>>>>>> REPLACE\n" +
					"<</write>>\n", true);
				tool.capture.parser.flush();
				yield this.wait_until(() => tool.capture.changes.size == 2 && tool.capture.applying == 0);
				this.check(command_line, tool.capture.changes.size == 2 &&
					tool.capture.changes.get(1).result.contains("SEARCH matched 2 ranges in " + path) &&
					tool.capture.changes.get(1).result.contains("Add surrounding lines"),
					path_case + ": an exact-indentation match must not win");
				this.check(command_line, this.writes == 0 && file.buffer.get_text() == source &&
					this.bodies.get(path) == source, path_case + ": a failed later hunk published changes");

				tool.capture.parser.start();
				tool.capture.parser.add("<<write file=\"sample.txt\">>\n" +
					"<<<<<<< SEARCH\nbefore\nold\ninside\n=======\nbefore\nnew\n\n    nested\n" +
					">>>>>>> REPLACE\n" +
					"<<<<<<< SEARCH\nnew\n=======\nupdated  \n>>>>>>> REPLACE\n" +
					"<<<<<<< SEARCH\nafter\n=======\n>>>>>>> REPLACE\n" +
					"<<<<<<< SEARCH\nold\ninside\n=======\nlast\n  child\n>>>>>>> REPLACE\n" +
					"<</write>>\n", true);
				tool.capture.parser.flush();
				yield this.wait_until(() => this.writes == 1 && tool.capture.applying == 0);
				var expected = "    before\r\n    updated  \r\n\r\n        nested\r\n\r\n" +
					decoys + "\tlast\n\t  child";
				this.check(command_line, this.writes == 1 && this.bodies.get(path) == expected &&
					file.buffer.get_text() == expected, path_case + ": wrong contextual replacement");
```

#### Remove

```vala
				yield this.wait_until(() => this.writes == 1 && tool.capture.applying == 0);
				this.check(command_line, this.writes == 1, path_case + ": edit did not save to daemon");
```

#### Replace with

After adding the tests above, update the checkpoints for the final whole-file write only. It is now the second successful save.

```vala
				yield this.wait_until(() => this.writes == 2 && tool.capture.applying == 0);
				this.check(command_line, this.writes == 2, path_case + ": edit did not save to daemon");
```

#### Stage and save at the response boundary

- **Stage one client working copy per existing file**
  - Use clean file text, not the rendered review diff. Load unopened files through the daemon when needed.
  - Apply hunks and repeated blocks for the same path in response order. Later hunks see previous staged changes for that path.
  - Keep staging separate from the live editor so a failed hunk cannot leak a partial edit or trigger the editor's save path.
- **Recommended treatment of unsaved or stale files**
  - Report a conflict for a dirty editor buffer instead of silently saving or discarding the user's edits.
  - Make the save conditional on the daemon's source version still matching the staged base. The current write RPC does not provide that check.
- **Finish the response once**
  - Wait for all closed blocks to finish staging, then save each successful file's final text once through the daemon. Keep review history on the daemon.
  - Wait for all write outcomes before running tool calls that may read the changed files or sending the next model request. Feed path-specific results into that same continuation.
  - Treat the set as a turn-level batch. The current per-file writes do not support all-or-nothing persistence across files. The proposed behavior is to save independent successful files and report failures by path.

### LLM

- ℹ️ Vala review: `docblocks`, `string-interpolation`, `null-coalescing`, `temporary-variables`, `brace-placement`, `property-initialization`, `gobject-construct-blocks`, `this-prefix`, `reducing-nesting`, `glib-namespace-prefix`, `file-info-try-catch`, `try-catch-scope`, `switch-case`, `avoiding-nullable-types`, `defensive-code-null-checks`, `line-length-breaking`, `debug-warning-statements`, `gee-hashmap-access`, `gee-arraylist-access`, `building-strings-in-loops`, `character-looping`, `string-array-operations`, `arraylist-for-strings`, `method-names-new-methods`, `agent-compliance-gate`.
- ✔️ All 10 targeted tests passed (review flow, write stream, stacked review, and Markdown). The remote-only GTK and headless cases verify daemon loading and saving, ambiguity with the path and match count, no partial edits on failure, contextual retries, CRLF and unterminated EOF preservation, and an empty replacement that deletes the matched line. Valadoc built.
- ℹ️ Scope: existing-file hunks in [approval/review flow §2.3](../approval-review-flow.md#2-agent-editing-flow). This report does not change the new-file streaming flow.
- ℹ️ [`liboctools/WriteFile/Request.vala`](../../liboctools/WriteFile/Request.vala) and other callers of the generic buffer `locate` are unchanged.
- 💩 For response-level staging, verify red review-only lines, an unsaved or stale source, and repeated blocks for one path.
- 💩 Verify delayed and failed writes for several paths, with a tool call and a queued next model turn that must both wait for the results.
