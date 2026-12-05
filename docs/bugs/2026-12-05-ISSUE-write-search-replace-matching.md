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

### Codebase observed behavior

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

#### Matching and indentation

- **Count all matching ranges using one rule**
  - Compare consecutive complete lines, ignoring leading spaces and tabs on each line. Keep case and the rest of each line significant.
  - Count exact-indentation and different-indentation ranges together. Do not select one if there is another.
  - On multiple matches, include the path and match count in the model's result. Ask it to add surrounding lines to `SEARCH` and retry.
- **Replacement**
  - Rebase the replacement onto the matched block's indentation.
  - Preserve the relative indentation of replacement lines.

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

- ℹ️ Vala review: `docblocks`, `string-interpolation`, `null-coalescing`, `temporary-variables`, `brace-placement`, `property-initialization`, `gobject-construct-blocks`, `this-prefix`, `reducing-nesting`, `glib-namespace-prefix`, `file-info-try-catch`, `try-catch-scope`, `switch-case`, `avoiding-nullable-types`, `defensive-code-null-checks`, `line-length-breaking`, `debug-warning-statements`, `gee-hashmap-access`, `gee-arraylist-access`, `string-array-operations`, `arraylist-for-strings`, `method-names-new-methods`, `agent-compliance-gate`.
- ✔️ Eight targeted tests passed, including remote-only GTK and headless buffer loading, lookup, and whole-file saving. The headless case also verifies an in-memory line replacement preserves the surrounding text.
- ℹ️ Scope: existing-file hunks in [approval/review flow §2.3](../approval-review-flow.md#2-agent-editing-flow). This report does not change the new-file streaming flow.
- ℹ️ The GtkSource probe is not an end-to-end `<<write>>` run. The later-hunk partial-buffer behavior was identified by reading the call path and still needs an app-level test.
- ℹ️ [`liboctools/WriteFile/Request.vala`](../../liboctools/WriteFile/Request.vala) also calls `locate` with trimmed, case-sensitive settings. [`libocfiles/DummyFileBuffer.vala`](../../libocfiles/DummyFileBuffer.vala) does not implement trimmed multiline matching. Check other callers before changing the shared API.
- 💩 Verify mixed tabs/spaces, nested replacement and blank lines, an exact-indentation match with a reindented duplicate, and an ambiguous search fixed by adding context.
- 💩 Investigate replacement boundaries in the action parser and GTK indentation normalization.
- 💩 Verify an unopened remote file, red review-only lines, an unsaved or stale source, repeated blocks for one path, and a later-hunk failure.
- 💩 Verify delayed and failed writes for several paths, with a tool call and a queued next model turn that must both wait for the results.
