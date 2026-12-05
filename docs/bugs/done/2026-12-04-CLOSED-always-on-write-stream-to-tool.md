# Always-on `<<write>>` — stream completed blocks to the edit tool

**Status:** ✅

## User decisions required

None.

## User reported

- 🔷 Diff rendering is done. Close that. The last piece is streaming `<<write>>` to the tool, and that gets its own bug.
- 🔷 Edit capture should be **always on**. Today the edit stream bails unless `write` / `edit_mode` is active.
- 🔷 **Store** completed blocks. **Apply on close** when allowed. **Hold** when permission or project state blocks apply.
- 🔷 Preview and the edit tool are two consumers of the same parser stream. They are not wired to each other.
- 🔷 The tool reads [`ActionBlock.changes`](../../../libocmarkdown/ActionBlock.vala) on **`on_action(false, block)`** only.
- 🔷 Permission runs as soon as a permission-required entry is detected. It does not wait until the assistant message is completed.
- 🔷 `on_message_completed` is the wrong place for that prompt.
- 🔷 No new capture class. Extend [`Stream`](../../../liboctools/EditMode/Stream.vala), [`Request`](../../../liboctools/EditMode/Request.vala), and [`Tool`](../../../liboctools/EditMode/Tool.vala).
- 🔷 The missing piece is permissions. Apply timing is already the close signal.
- 🔷 When the write block is found, that signal fires and the stream applies. Do not hold the write for a later answer.
- 🔷 Remove the `edit_mode` schema. It does not work.
- 🔷 Deprecate `write` as well. The model sends a big body inside the tool call, and that is not a usable edit.
- 🔷 Show the code with a placeholder for permissions.
- 🔷 First step: reject every change outside the project.
- 🔷 The permission prompt for those paths is the step after that.
- 🔷 Do not add GTK signals. The callbacks already there are enough.
- 🔷 Do not ignore a bad action block. Store the error and give it to the model when the turn finishes.
- 🔷 One `FileChange` is built with the block’s changes array. `apply_changes` on that object walks the array and applies it.
- 🔷 That walk is not a `switch`. Skip a row that is neither SEARCH nor REPLACE. Handle SEARCH and continue. The rest of the loop body is the REPLACE path.

## Success scenario

- An assistant message can contain `<<write file="…">>…<</write>>` with no prior `write` or `edit_mode` tool turn.
- On block close there is one `FileChange` for that block, built with `ActionBlock.changes`.
- `FileChange.apply_changes` walks that array and applies the hunks.
- A body with no markers is a whole-file write on that same object.
- In-project paths apply through the existing diff-review / RPC path, at block close.
- Outside-project paths are not written. No prompt in this phase.
- Each rejected or failed block is a stored error.
- When the assistant turn finishes, those errors (and the applied rows) are sent to the model.
- A turn with no `<<write>>` block does not send that reply.
- `edit_mode` and `write` are not offered to the model.
- The chat preview does not call `Request`, `Stream`, or `Tool`.

## Current behavior

- **What you said**
  - Rendering of the diff frame is acceptable.
  - Streaming those blocks into the edit tool is still open.
  - Permissions are the gap.
  - Apply as soon as the write block is found.
  - Drop edits outside the project until the permission prompt exists.
  - Do not add signals on the GTK renderer.
  - A bad action block is stored and told to the model when the turn finishes, not ignored.
  - `edit_mode` goes away.
  - The tool-call `write` (body inside the call) is deprecated.
- **Observable**
  - Chat paints the `<<write>>` frame while the assistant streams.
  - The edit tool does not see that block unless `edit_mode` or `write` was activated first.
  - Activated capture still looks for markdown fences, not `<<write>>`.

## Codebase observed behavior

- [`MarkdownGtk.Render`](../../../libocmarkdowngtk/Render.vala) overrides `on_action`, `on_action_marker`, and `on_action_body` for display only.
- [`ChatView`](../../../libollmchatgtk/ChatView.vala) feeds assistant text with `renderer.add`. That parser is not the edit tool’s parser.
- [`Parser.do_block`](../../../libocmarkdown/Parser.vala) calls `on_action(is_start, action_block)` for `ACTION_BLOCK`. Nothing in `liboctools` overrides that callback.
- [`ActionBlock.changes`](../../../libocmarkdown/ActionBlock.vala) is a list of [`Change`](../../../libocmarkdown/Change.vala) (`kind` + `body`), filled on marker ends.
- [`EditMode.Stream.process_chunk`](../../../liboctools/EditMode/Stream.vala) returns immediately when `request.tool.active` is false, then line-scans fences:

```vala
if (!this.request.tool.active) {
    return;
}
```

- [`EditMode.Request.on_stream_chunk`](../../../liboctools/EditMode/Request.vala) forwards raw assistant chunks to `process_chunk`. The monitor is registered from `activate_request` after the tool runs.
- [`EditMode.Request.on_message_completed`](../../../liboctools/EditMode/Request.vala) removes the monitor and finalizes the fence queue.
- [`Request.reply_with_errors`](../../../liboctools/EditMode/Request.vala) sends the stored summary back to the model via `chat.send_append` after the turn’s `response.done`.
- Fence failures are already `FileChange.with_error` rows on [`Stream.changes`](../../../liboctools/EditMode/Stream.vala). [`send_response`](../../../liboctools/EditMode/Stream.vala) turns those rows into the text `reply_with_errors` sends.
- [`ActionBlock.has_error`](../../../libocmarkdown/ActionBlock.vala) is set when the block ends without `<</tag>>`. Nothing reads it today.
- [`EditMode.Tool`](../../../liboctools/EditMode/Tool.vala) name is `edit_mode`. [`Write`](../../../liboctools/EditMode/Write.vala) name is `write`. Neither reads `ActionBlock`.
- [`Render.action_block` close](../../../libocmarkdowngtk/Render.vala) calls `action_view.end_code_block()`.
- [`RenderSourceView.end_code_block`](../../../libocmarkdowngtk/RenderSourceView.vala) emits `code_block_ended(content, language)`.
- Nothing connects to `code_block_ended`.
- That signal’s arguments are the buffer text and a language string (`vala src/Foo.vala`). They are not `ActionBlock.changes`.
- [`Registry.fill_tools`](../../../liboctools/Registry.vala) registers both `edit_mode` and `write`. [`Chat.serialize_property`](../../../libollmchat/Call/Chat.vala) skips a tool when `active` is false.
- A SEARCH row currently includes the lines before `<<<<<<< SEARCH`, because [`ActionBlock.check_line`](../../../libocmarkdown/ActionBlock.vala) does not clear `segment_body` when that marker starts.

## Debugging

### Current debug output

None yet.

### Debug code added (remove when complete)

None.

## Proposed fix

**Verify proposed Vala:** `temporary-variables`, `this-prefix`, `reducing-nesting`, `switch-case`, `brace-placement`, `line-length-breaking`, `glib-namespace-prefix`, `gee-hashmap-access`, `method-names-new-methods`, `signal-handlers-construct`, `docblocks`, `defensive-code-null-checks`.

**Method names (this proposal names them):** `apply_changes` on [`FileChange`](../../../libocfiles/FileChange.vala). `apply_action` on [`EditMode.Tool`](../../../liboctools/EditMode/Tool.vala). `Stream.with_tool` constructs the always-on parser. No other new methods. No new GTK signal.

- Close is the existing [`on_action(false, block)`](../../../libocmarkdown/RenderBase.vala).
- Chunks are the existing [`History.Manager.stream_chunk`](../../../libollmchat/History/Manager.vala).
- The model hears the result from the existing [`reply_with_errors`](../../../liboctools/EditMode/Request.vala), when `response.done` arrives on that same chunk signal.
- A failure appends [`FileChange.with_error`](../../../libocfiles/FileChange.vala) to [`Stream.changes`](../../../liboctools/EditMode/Stream.vala). It does not return with no row.
- Outside the project: one error row, no write. The WRITE prompt replaces that row later.
- [`Render`](../../../libocmarkdowngtk/Render.vala) does not mention `EditMode`.
- `edit_mode` stays registered so the app has a `project_manager`, with `active` forced false after config load.
- `write` ([`EditMode.Write`](../../../liboctools/EditMode/Write.vala)) is not registered.
- [`write_file`](../../../liboctools/WriteFile/Tool.vala) stays. Task skills still call it.
- Fence `process_chunk` stays in the file. The always-on parser does not call it.

### Phase 1 — existing callbacks, in-project apply, errors at turn end

#### 1. `libocmarkdown/ActionBlock.vala` — SEARCH row is only the old lines

**Why:** `segment_body` still holds the lines above `<<<<<<< SEARCH` when the SEARCH row is stored. A locate-and-replace of that row would delete the leading context.

**Where:** `check_line`, the `line[0] == '<'` branch.

##### Add

First line of that branch, before `on_action_marker`.

```vala
				this.segment_body = "";
```

#### 2. `libocmarkdown/Parser.vala` — `start` drops a leftover action block

**Why:** The always-on parser calls `start()` at the beginning of the next turn. Today that leaves `blockmap.action_block` set.

**Where:** end of `Parser.start`.

##### Add

```vala
			this.blockmap.action_block = null;
```

#### 3. `liboctools/EditMode/Stream.vala` — parser, not a GTK signal

**Why:** `on_action(false, block)` is already the close callback. `Stream` becomes the tool’s renderer and records a row for a block that cannot be applied.

**Where:** class base. New constructor. Override next to `process_chunk`.

##### Remove

```vala
	public class Stream : GLib.Object
```

##### Replace with

```vala
	public class Stream : Markdown.RenderBase
```

##### Add

Field next to `request`.

```vala
		private bool watch_actions = false;
		private Tool apply_tool;
		public int applying { get; set; default = 0; }
		public bool turn_done { get; set; default = false; }
```

`turn_response` is assigned before `reply_with_errors`. The fence constructor does not read it.

##### Add

Constructor beside the existing `Stream(Request, File)`.

```vala
		public Stream.with_tool(Tool tool, Request request)
		{
			this.watch_actions = true;
			this.apply_tool = tool;
			this.request = request;
		}
```

The existing constructor sets `apply_tool` from `request.tool` and leaves `watch_actions` false, so fence streams do not apply action blocks.

##### Add

```vala
		public override void on_action(bool is_start, Markdown.ActionBlock block)
		{
			if (!this.watch_actions || is_start) {
				return;
			}
			if (block.has_error) {
				this.changes.add(new OLLMfiles.FileChange.with_error(
					null, "<<" + block.tag + ">> ended without <</" + block.tag + ">>."));
				return;
			}
			this.apply_tool.apply_action.begin(block, this);
		}
```

`is_start` returns with no row. The block is still open. A problem is recorded only when the block ends.

#### 4. `libocfiles/FileChange.vala` — `apply_changes` walks the array

**Why:** The tool does not pair SEARCH and REPLACE. It copies each markdown row into a {@link FileChangePart} (`kind` integer, `body` string) and calls `apply_changes`. That method owns the loop. `libocfiles` does not depend on `libocmarkdown`.

**Where:** `parts` next to `replacement`. Method after `apply_change`. Row type is `libocfiles/FileChangePart.vala`.

##### Add

Property:

```vala
		public Gee.ArrayList<FileChangePart> parts {
			get; private set; default = new Gee.ArrayList<FileChangePart>();
		}
```

##### Add

Constructor beside `with_error`.

```vala
		public FileChange.with_changes(File file, Gee.ArrayList<FileChangePart> parts)
		{
			Object(file: file);
			this.parts = parts;
		}
```

##### Add

```vala
		/**
		 * Apply every row in ''parts''.
		 *
		 * An empty list writes ''replacement'' as the whole file.
		 * SEARCH then REPLACE is one hunk. A bad row sets
		 * ''result'' and ''has_error'' and does not throw.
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
				yield this.apply_change(true);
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
			}
			if (have_search) {
				this.result = "SEARCH without REPLACE.";
				this.has_error = true;
				this.completed = true;
				return;
			}
			this.result = "applied";
			this.completed = true;
		}
```

#### 5. `liboctools/EditMode/Tool.vala` — `apply_action`

**Why:** In-project blocks still apply on close. The tool builds one `FileChange` and calls `apply_changes`. It does not walk the hunks. A failure is that object’s `result`, stored on the capture stream for the end-of-turn reply.

**Where:** after `change_done`.

##### Add

```vala
		/**
		 * Apply one closed ''<<write>>'' block.
		 *
		 * In-project paths write immediately. Every other outcome
		 * is a ''FileChange.with_error'' on ''capture.changes''.
		 * The WRITE permission prompt replaces the outside-project
		 * error later.
		 *
		 * @param block Closed action block from the tool parser
		 * @param capture Always-on stream that stores the rows
		 */
		public async void apply_action(Markdown.ActionBlock block, Stream capture)
		{
			if (block.tag != "write") {
				capture.changes.add(new OLLMfiles.FileChange.with_error(
					null, "Unsupported action <<" + block.tag + ">>."));
				return;
			}
			if (!block.attrs.has_key("file")) {
				capture.changes.add(new OLLMfiles.FileChange.with_error(
					null, "<<write>> is missing file=."));
				return;
			}
			if (this.project_manager == null || this.project_manager.active_project == null) {
				capture.changes.add(new OLLMfiles.FileChange.with_error(
					null, "No active project for <<write>>."));
				return;
			}
			var path = block.attrs.get("file");
			if (!GLib.Path.is_absolute(path)) {
				path = GLib.Path.build_filename(
					this.project_manager.active_project.path, path);
			}
			var dir_path = GLib.Path.get_dirname(path);
			var in_project = this.project_manager.file_cache.has_key(path);
			if (!in_project &&
				(dir_path == this.project_manager.active_project.path ||
				dir_path.has_prefix(this.project_manager.active_project.path + "/"))) {
				in_project = true;
			}
			// Permission placeholder. Later: one WRITE question, then apply or drop.
			if (!in_project) {
				capture.changes.add(new OLLMfiles.FileChange.with_error(
					null, "Rejected " + path + " (outside the project)."));
				return;
			}
			capture.applying += 1;
			var file = yield this.project_manager.active_project.fetch_file(path);
			if (file == null) {
				file = new OLLMfiles.File.new_fake(this.project_manager, path);
			}
			var parts = new Gee.ArrayList<OLLMfiles.FileChangePart>();
			foreach (var row in block.changes) {
				parts.add(new OLLMfiles.FileChangePart((int) row.kind, row.body));
			}
			var edit = new OLLMfiles.FileChange.with_changes(file, parts);
			if (block.changes.size == 0) {
				edit.replacement = block.segment_body;
			}
			yield edit.apply_changes();
			capture.changes.add(edit);
			if (edit.result != "applied") {
				capture.applying -= 1;
				return;
			}
			file.is_need_approval = true;
			file.last_change_type = file.id > 0 ? "modified" : "added";
			yield file.rpc_write();
			if (file.last_change_type == "added" && file.id <= 0) {
				yield file.to_real();
			}
			yield this.project_manager.review_files.refresh();
			this.change_done(path, edit);
			capture.applying -= 1;
		}
```

#### 6. `liboctools/EditMode/Request.vala` — `stream_chunk` on request construction

**Why:** No GTK signal. `manager.stream_chunk` is already emitted for each assistant chunk, including the chunk with `response.done`. The connect lives on the always-on request, not in tool registration. Errors already stored on `capture.changes` go out through `send_response` → `reply_with_errors`. A turn with an empty `changes` list does not message the model.

**Where:** `Request.with_manager`. `fill_tools` only constructs that request after registering the inactive tool. `send_response` changes from `private` to `internal` so this call compiles.

##### Add

```vala
		public Request.with_manager(OLLMchat.History.Manager manager, Tool tool)
		{
			this.tool = tool;
			tool.capture = new Stream.with_tool(tool, this);
			manager.stream_chunk.connect((text, is_thinking, response) => {
				if (is_thinking) {
					return;
				}
				tool.capture.parser.add(text, response.done);
				if (!response.done) {
					return;
				}
				tool.capture.parser.flush();
				tool.capture.turn_done = true;
				this.agent = manager.session.agent;
				this.chat_response = response;
				this.message_completed = true;
				if (tool.capture.applying > 0) {
					return;
				}
				if (tool.capture.changes.size == 0) {
					tool.capture.parser.start();
					tool.capture.turn_done = false;
					this.message_completed = false;
					return;
				}
				tool.capture.send_response();
				tool.capture.changes.clear();
				tool.capture.parser.start();
				tool.capture.turn_done = false;
				this.message_completed = false;
			});
		}
```

`fill_tools` constructs the listener and does not register the tool:

```vala
			new EditMode.Request.with_manager(manager, edit_tool);
```

`apply_action` increments `capture.applying` before the first `yield` and decrements it before returning. When the decrement hits 0 and `turn_done` is set, it runs the same `send_response` / clear / `parser.start` sequence. Sync errors (`has_error`, bad tag, missing `file`, outside project) are already on `changes` before that wait.

##### Add

On `Tool`, field next to `active_requests`:

```vala
		public Stream capture { get; set; }
```

#### 7. Remove the old `edit_mode` and `write` tools

**Why:** Fence edit mode is not an edit path. The always-on `<<write>>` block is the editor. The `EditMode.Tool` object stays only so `apply_action` has a `project_manager`. It is not registered, so the model is not offered that schema and config cannot turn it back on. [`EditMode.Write`](../../../liboctools/EditMode/Write.vala) is deleted.

##### Remove

[`liboctools/Registry.vala`](../../../liboctools/Registry.vala) `fill_tools` registration of `EditMode.Tool` and `EditMode.Write`. Config registration for `EditMode.Tool` goes with them.

##### Replace with

```vala
			var edit_tool = new EditMode.Tool(project_manager);
			new EditMode.Request.with_manager(manager, edit_tool);
```

##### Remove

[`ollmapp/android/OllmchatWindow.vala`](../../../ollmapp/android/OllmchatWindow.vala), the block that registers `EditMode.Write` or an inactive `edit_mode` tool.

##### Add

In that same spot, the listener only:

```vala
			var edit_tool = new OLLMtools.EditMode.Tool(this.project_manager);
			new OLLMtools.EditMode.Request.with_manager(this.history_manager, edit_tool);
```

### Later — permission prompt

Not this phase. No fences.

- Replace the outside-project `FileChange.with_error` with one allow/reject WRITE question per block.
- Reject stays an error row for the end-of-turn reply.
- Allow then uses the same `FileChange` path as an in-project block.

## LLM

- ℹ️ **2026-12-04** — Split from the closed preview [`done/2026-11-30-CLOSED-always-on-write-gtk-preview.md`](2026-11-30-CLOSED-always-on-write-gtk-preview.md). User confirmed the diff frame and asked for this bug.
- ℹ️ Parser contract: [`done/2026-11-30-CLOSED-always-on-write-stream-phase1-parser.md`](2026-11-30-CLOSED-always-on-write-stream-phase1-parser.md), [`done/2026-12-01-CLOSED-action-block-key-value-attributes.md`](2026-12-01-CLOSED-action-block-key-value-attributes.md).
- ℹ️ **2026-11-30** — User: no new capture class.
- 🚫 GTK `Render` calling `Request` / `Tool`. Preview and the tool stay separate.
- 🚫 Permission prompt waiting on `on_message_completed`. The prompt is later. The error text still goes out at turn end.
- 🚫 **2026-12-04** — New GTK signal `action_block_ended`. Close is `on_action(false)`. Chunks are `stream_chunk`.
- ℹ️ Harness shape: [`tests/data/always-on-edit-brace-poc/runs/`](../../../tests/data/always-on-edit-brace-poc/runs/).
- ℹ️ **2026-12-04** — User: apply on close. Outside the project, reject for now. `edit_mode` off the model. Tool-call `write` deprecated. `write_file` stays for skills.
- ℹ️ **2026-12-04** — User: do not ignore a bad action block. Store the error and send it with `reply_with_errors` when `response.done`.
- ℹ️ **2026-12-04** — User: one `FileChange` is constructed with `ActionBlock.changes`. `FileChange.apply_changes` walks that array. The tool does not.
- ℹ️ **2026-12-04** — User: no `switch` in that walk. Skip non SEARCH/REPLACE, handle SEARCH and continue, REPLACE stays at the loop body’s top level.
- ✅ **2026-12-05** — User confirmed the write path works. Archived.
