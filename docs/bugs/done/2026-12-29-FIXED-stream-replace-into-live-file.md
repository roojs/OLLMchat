# Existing-file `<<write>>` waits until the block closes instead of streaming REPLACE into the live file

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 We originally designed the streaming write as only on new files.
- 🔷 There is no reason it should not work on live files.
- 🔷 After REPLACE is found, stream the replacement into the live content if the file is open.
- 🔷 Open the file based on the same rules as open before.
- 🔷 Extract one helper method from `push_stream`, probably `push_edit`.
- 🔷 There is some insane nesting in that code that needs to return early.
- 🔷 Stream REPLACE by appending as content arrives. Do not mass-replace the live file on each chunk.

### Success scenario

- A SEARCH/REPLACE `<<write>>` on an existing file matches SEARCH when the `=======` divider arrives.
- After that unique match, the SEARCH range leaves the live buffer.
- Each later REPLACE chunk is appended at that point before `<</write>>`.
- A later REPLACE chunk does not rewrite the rest of the live file.
- If that path is already the open file, the replacement streams into that same buffer.
- If no file is open, `file_writing` opens the written path, same as a new-file stream.
- If another file is open, the editor stays on that file.
- A SEARCH that matches zero times or more than once does not change the live buffer.
- Existing-file disk save still happens once at the end of the chat response.
- New-file streaming still writes and opens before `<</write>>`.

### Current behavior

- What you said
  - We originally designed the streaming write as only on new files.
  - There is no reason it should not work on live files.
  - After REPLACE is found, stream the replacement into the live content if the file is open.
  - Open the file based on the same rules as open before.
- Tool calls
  - None in this request. This report records the current write-stream split, not a new session repro.
- Observable product outcome
  - A new-file `<<write>>` writes body text to disk and the editor before `<</write>>`.
  - An existing-file SEARCH/REPLACE `<<write>>` leaves the live buffer unchanged until the block closes.
  - After close, the working copy is staged. The open editor updates only when that path is already the active file.
  - Disk for an existing file is saved once when the chat response ends.

### Codebase observed behavior

- [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `on_action` starts a new-file stream only when `File.exists` reports the path missing.
  - If the path exists, it sets `phase` to `OFF`, clears `new_file`, and waits for the closer.
  - The closer then calls `apply_tool.apply_action`.

```178:194:liboctools/EditMode/Stream.vala
				if (!missing) {
					file.writing_live = false;
					this.phase = Phase.OFF;
					this.new_file = null;
					if (this.state == State.CLOSED) {
						this.apply_tool.apply_action.begin(block, this);
					}
					return;
				}
```

- [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `on_action_body` appends body text and calls `push_stream` only while `phase` is not `OFF`.
  - An existing-file body therefore never reaches `push_stream`.
- [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) does not override `on_action_marker`.
  - SEARCH, divider, and REPLACE markers are ignored by the always-on stream until the block closes.
- [`libocmarkdown/ActionBlock.vala`](../../../libocmarkdown/ActionBlock.vala) already emits those markers while the body streams.
  - SEARCH ends on the `=======` line.
  - REPLACE body lines arrive after that divider and before `>>>>>>> REPLACE`.
  - The REPLACE row is added to `block.changes` only when `>>>>>>> REPLACE` arrives.

```238:250:libocmarkdown/ActionBlock.vala
				renderer.on_action_marker(true, ActionKind.SEARCH);
			} else if (line[0] == '>') {
				renderer.on_action_marker(true, ActionKind.REPLACE);
				renderer.on_action_marker(false, ActionKind.REPLACE);
				this.changes.add(new Change(ActionKind.REPLACE, this.segment_body));
				this.segment_body = "";
			} else {
				renderer.on_action_marker(false, ActionKind.SEARCH);
				this.changes.add(new Change(ActionKind.SEARCH, this.segment_body));
```

- [`liboctools/EditMode/Tool.vala`](../../../liboctools/EditMode/Tool.vala) `apply_action` loads the file, matches SEARCH/REPLACE against the staged working copy, then stages the result.
  - It updates the live buffer only when `project_manager.active_file == file`.
  - That comparison is object identity, so the stream must use the cached `fetch_file` instance.
  - It then emits `file_staged`. It does not emit `file_writing`.

```212:227:liboctools/EditMode/Tool.vala
			if (this.project_manager.active_file == file) {
				file.pending_update = true;
				if (file.staged_before == "") {
					file.staged_before = before;
				}
				if (edit.edits.size == 0) {
					file.staged_edits.clear();
					file.buffer.replace_text(edit.source_text);
				}
				if (edit.edits.size > 0) {
					file.buffer.apply_ranges(edit.edits, edit.source_text);
				}
				foreach (var hunk in edit.edits) {
					file.staged_edits.add(hunk);
				}
				this.project_manager.file_staged(file);
			}
```

- [`libocfiles/FileChange.vala`](../../../libocfiles/FileChange.vala) `apply_changes` matches SEARCH only after a SEARCH row is followed by a REPLACE row.
  - A unique match records the range and reindents REPLACE from the matched lines.
  - Zero matches or several matches set `result` and leave the buffer unchanged.
  - An empty REPLACE body is a valid delete once the REPLACE row exists.
- [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `file_writing` opens the written file only when `current_file` is null.

```215:220:liboccoder/SourceView.vala
				this.manager.file_writing.connect((file) => {
					if (this.current_file != null) {
						return;
					}
					this.open_file.begin(file);
				});
```

- [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `file_staged` paints staged hunks only when `current_file` is already that file.
- [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) invalidate skips `file.read()` while `writing_live` is true.
- [`libocfiles/File.vala`](../../../libocfiles/File.vala) `writing_live` is documented as new-file streaming only.
- [`docs/specifications/file-02-agent-editing-flow.md`](../../specifications/file-02-agent-editing-flow.md) **2.2** streams a new file to disk and the editor.
- The same spec **2.3** keeps existing-file SEARCH/REPLACE on a working copy until the response ends.
  - It currently applies a closed block to the open buffer only after that block finishes.
  - It forbids saving an existing file when each write block closes.
- [`tests/review-flow-test.vala`](../../../tests/review-flow-test.vala) `write_stream` case `existing` still sends a body-only block and asserts zero writes before the closer.
- [`ollmapp/android/tools/EditMode/Stream.vala`](../../../ollmapp/android/tools/EditMode/Stream.vala) is a symlink to the desktop stream.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

- Root cause
  - Existing-file `on_action` drops the stream as soon as `exists` reports the path present.
  - SEARCH/REPLACE is applied only in close-time `apply_action`.
- Why this change
  - The parser already finishes SEARCH at `=======` and then streams REPLACE body text.
  - `apply_changes` can match that SEARCH once, using the SEARCH body as a temporary REPLACE so the live text stays unchanged while `start` and `end` are recorded.
  - After that match, the SEARCH range is removed once. Later REPLACE chunks are appended at that point.
  - `liboctools` has no GTK dependency, so append goes through a new `FileBuffer.insert_text`.
  - Existing-file disk must stay unsaved until response-end `flush`.
  - Close-time `apply_action` must not match SEARCH again after the live buffer already holds the replacement.
  - When REPLACE ends, `apply_changes` runs once against the pre-hunk text so reindent and staged hunks match a closed block.
- Open rules stay the current `file_writing` rule: open only when `current_file` is null.

### ✅ Phase 1 — stream REPLACE on an existing file after SEARCH matches

- Where
  - [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala)
  - [`liboctools/EditMode/Tool.vala`](../../../liboctools/EditMode/Tool.vala)
  - [`libocfiles/File.vala`](../../../libocfiles/File.vala)
  - [`libocfiles/FileBuffer.vala`](../../../libocfiles/FileBuffer.vala)
  - [`liboccoder/GtkSourceFileBuffer.vala`](../../../liboccoder/GtkSourceFileBuffer.vala)
  - [`libocfiles/DummyFileBuffer.vala`](../../../libocfiles/DummyFileBuffer.vala)
- Depends on
  - None.

#### Remove — [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `Phase` enum

```vala
		private enum Phase {
			OFF,
			CHECK,
			HOLD,
			LIVE
		}
```

#### Replace with — [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `Phase` enum

```vala
		private enum Phase {
			OFF,
			CHECK,
			HOLD,
			LIVE,
			EDIT
		}
```

#### Add — [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) fields immediately after `private OLLMfiles.File? new_file = null;`

Hold the live existing-file write state used by `on_action`, `on_action_marker`, and `push_stream`.

```vala
		private Markdown.ActionBlock live_block;
		public bool streamed = false;
		private bool in_replace = false;
		private bool opened_live = false;
		private string search_text = "";
		private string block_before = "";
		private string hunk_before = "";
		private bool matched = false;
		private int insert_at = 0;
		private int search_len = 0;
		private int pushed = 0;
```

#### Remove — [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `on_action`

```vala
		public override void on_action(bool is_start, Markdown.ActionBlock block)
		{
			if (!this.watch_actions) {
				return;
			}
			if (!this.apply_tool.active) {
				return;
			}
			if (!is_start) {
				if (this.phase != Phase.OFF) {
					if (this.state == State.BUSY || this.phase == Phase.CHECK) {
						this.state = State.CLOSED;
						return;
					}
					this.state = State.CLOSED;
					if (this.phase == Phase.HOLD && this.held.length > 0) {
						this.push_stream.begin();
					} else if (this.new_file != null) {
						this.new_file.writing_live = false;
					}
					return;
				}
				if (block.has_error) {
					this.changes.add(new OLLMfiles.FileChange.with_error(
						null, "<<" + block.tag + ">> ended without <</" + block.tag + ">>."));
					return;
				}
				this.apply_tool.apply_action.begin(block, this);
				return;
			}
			this.phase = Phase.OFF;
			this.state = State.OPEN;
			this.held = "";
			this.new_file = null;
			if (block.tag != "write" || !block.attrs.has_key("file")) {
				return;
			}
			if (this.apply_tool.project_manager == null ||
				this.apply_tool.project_manager.active_project == null) {
				return;
			}
			var path = block.attrs.get("file");
			if (!GLib.Path.is_absolute(path)) {
				path = GLib.Path.build_filename(
					this.apply_tool.project_manager.active_project.path, path);
			}
			var dir_path = GLib.Path.get_dirname(path);
			if (dir_path != this.apply_tool.project_manager.active_project.path &&
				!dir_path.has_prefix(
					this.apply_tool.project_manager.active_project.path + "/")) {
				return;
			}
			var file = new OLLMfiles.File.new_fake(this.apply_tool.project_manager, path);
			this.new_file = file;
			this.phase = Phase.CHECK;
			file.exists.begin((obj, res) => {
				if (this.new_file != file) {
					return;
				}
				var missing = false;
				try {
					missing = file.exists.end(res) == GLib.FileType.UNKNOWN;
				} catch (GLib.Error e) {
					GLib.warning("Could not check whether %s exists: %s", file.path, e.message);
				}
				if (!missing) {
					file.writing_live = false;
					this.phase = Phase.OFF;
					this.new_file = null;
					if (this.state == State.CLOSED) {
						this.apply_tool.apply_action.begin(block, this);
					}
					return;
				}
				this.apply_tool.project_manager.buffer_provider.create_buffer(file);
				file.writing_live = true;
				this.phase = Phase.HOLD;
				if (this.held.length > 0) {
					this.push_stream.begin();
				}
			});
		}
```

#### Replace with — [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `on_action`

Keep the new-file arm. When `exists` reports the path present, stay on `EDIT` and start `push_stream`. Reset the live-edit fields on the opener.

```vala
		public override void on_action(bool is_start, Markdown.ActionBlock block)
		{
			if (!this.watch_actions) {
				return;
			}
			if (!this.apply_tool.active) {
				return;
			}
			if (!is_start && this.phase == Phase.OFF) {
				if (block.has_error) {
					this.changes.add(new OLLMfiles.FileChange.with_error(
						null, "<<" + block.tag + ">> ended without <</" + block.tag + ">>."));
					return;
				}
				this.apply_tool.apply_action.begin(block, this);
				return;
			}
			if (!is_start) {
				if (this.state == State.BUSY || this.phase == Phase.CHECK) {
					this.state = State.CLOSED;
					this.live_block = block;
					return;
				}
				this.state = State.CLOSED;
				this.live_block = block;
				if (this.phase == Phase.HOLD && this.held.length > 0) {
					this.push_stream.begin();
					return;
				}
				if (this.phase == Phase.EDIT) {
					this.push_stream.begin();
					return;
				}
				if (this.new_file != null) {
					this.new_file.writing_live = false;
				}
				return;
			}
			this.phase = Phase.OFF;
			this.state = State.OPEN;
			this.held = "";
			this.new_file = null;
			this.streamed = false;
			this.in_replace = false;
			this.opened_live = false;
			this.search_text = "";
			this.block_before = "";
			this.hunk_before = "";
			this.matched = false;
			this.insert_at = 0;
			this.search_len = 0;
			this.pushed = 0;
			this.live_block = block;
			if (block.tag != "write" || !block.attrs.has_key("file")) {
				return;
			}
			if (this.apply_tool.project_manager == null ||
				this.apply_tool.project_manager.active_project == null) {
				return;
			}
			var path = block.attrs.get("file");
			if (!GLib.Path.is_absolute(path)) {
				path = GLib.Path.build_filename(
					this.apply_tool.project_manager.active_project.path, path);
			}
			var dir_path = GLib.Path.get_dirname(path);
			if (dir_path != this.apply_tool.project_manager.active_project.path &&
				!dir_path.has_prefix(
					this.apply_tool.project_manager.active_project.path + "/")) {
				return;
			}
			var file = new OLLMfiles.File.new_fake(this.apply_tool.project_manager, path);
			this.new_file = file;
			this.phase = Phase.CHECK;
			file.exists.begin((obj, res) => {
				if (this.new_file != file) {
					return;
				}
				var missing = false;
				try {
					missing = file.exists.end(res) == GLib.FileType.UNKNOWN;
				} catch (GLib.Error e) {
					GLib.warning("Could not check whether %s exists: %s", file.path, e.message);
				}
				if (!missing) {
					this.phase = Phase.EDIT;
					file.writing_live = true;
					if (this.state == State.CLOSED) {
						this.apply_tool.apply_action.begin(this.live_block, this);
						file.writing_live = false;
						return;
					}
					this.push_stream.begin();
					return;
				}
				this.apply_tool.project_manager.buffer_provider.create_buffer(file);
				file.writing_live = true;
				this.phase = Phase.HOLD;
				if (this.held.length > 0) {
					this.push_stream.begin();
				}
			});
		}
```

#### Remove — [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `on_action_body`

```vala
		public override void on_action_body(string text)
		{
			if (text.length == 0) {
				return;
			}
			if (this.phase == Phase.OFF || this.state == State.CLOSED) {
				return;
			}
			this.held += text;
			if (this.phase == Phase.CHECK || this.state == State.BUSY) {
				return;
			}
			this.push_stream.begin();
		}
```

#### Replace with — [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `on_action_body`

Existing-file SEARCH body stays in `held` until the divider. REPLACE body also goes to `held`, then `push_stream` appends only the new bytes.

```vala
		public override void on_action_body(string text)
		{
			if (text.length == 0) {
				return;
			}
			if (this.phase == Phase.OFF || this.state == State.CLOSED) {
				return;
			}
			this.held += text;
			if (this.phase == Phase.CHECK || this.state == State.BUSY) {
				return;
			}
			if (this.phase == Phase.EDIT && !this.in_replace) {
				return;
			}
			this.push_stream.begin();
		}
```

#### Add — [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `on_action_marker` immediately after `on_action_body`

Divider ends SEARCH and starts REPLACE. REPLACE end lets `push_stream` keep that hunk.

```vala
		/**
		 * Hunk marker on an existing-file write.
		 * SEARCH end starts REPLACE streaming. REPLACE end keeps that hunk.
		 *
		 * @param is_start true at marker start
		 * @param kind SEARCH, divider, or REPLACE
		 */
		public override void on_action_marker(bool is_start, Markdown.ActionKind kind)
		{
			if (!this.watch_actions || !this.apply_tool.active) {
				return;
			}
			if (this.phase != Phase.EDIT && this.phase != Phase.CHECK) {
				return;
			}
			if (kind == Markdown.ActionKind.SEARCH && is_start) {
				this.held = "";
				this.search_text = "";
				this.in_replace = false;
				return;
			}
			if (kind == Markdown.ActionKind.DIVIDER && !is_start) {
				this.search_text = this.held;
				this.held = "";
				this.in_replace = true;
				this.push_stream.begin();
				return;
			}
			if (kind != Markdown.ActionKind.REPLACE || is_start) {
				return;
			}
			this.in_replace = false;
			this.push_stream.begin();
		}
```

#### Remove — [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `push_stream`

```vala
		private async void push_stream()
		{
			if (this.phase != Phase.HOLD && this.phase != Phase.LIVE) {
				return;
			}
			var file = this.new_file;
			if (this.state == State.BUSY || file == null) {
				return;
			}
			if (file.buffer == null) {
				return;
			}
			var snap = this.held;
			var was_closed = this.state == State.CLOSED;
			this.state = State.BUSY;
			file.buffer.is_loaded = true;
			if (file.buffer.get_class().find_property("text") != null) {
				file.buffer.set("text", snap);
			}
			try {
				yield file.rpc_write(snap);
			} catch (GLib.Error e) {
				if (this.new_file == file && this.state == State.BUSY) {
					this.state = was_closed ? State.CLOSED : State.OPEN;
				}
				file.writing_live = false;
				return;
			}
			if (this.new_file != file) {
				return;
			}
			if (this.phase == Phase.HOLD) {
				this.phase = Phase.LIVE;
				var registered = false;
				try {
					yield file.to_real();
					registered = true;
				} catch (GLib.Error e) {
					GLib.warning("Could not register %s after writing it: %s", file.path, e.message);
				}
				if (this.new_file != file) {
					return;
				}
				if (registered) {
					this.apply_tool.project_manager.file_writing(file);
				}
			}
			if (this.state == State.BUSY) {
				this.state = was_closed ? State.CLOSED : State.OPEN;
			}
			if (this.held != snap) {
				yield this.push_stream();
			}
			if (file.writing_live && this.held == snap && this.state == State.CLOSED) {
				file.writing_live = false;
			}
		}
```

#### Replace with — [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `push_stream`

Keep the new-file write path. On `EDIT`, hand off to `push_edit`.

```vala
		private async void push_stream()
		{
			if (this.phase == Phase.EDIT) {
				yield this.push_edit();
				return;
			}
			if (this.phase != Phase.HOLD && this.phase != Phase.LIVE) {
				return;
			}
			var file = this.new_file;
			if (this.state == State.BUSY || file == null) {
				return;
			}
			if (file.buffer == null) {
				return;
			}
			var snap = this.held;
			var was_closed = this.state == State.CLOSED;
			this.state = State.BUSY;
			file.buffer.is_loaded = true;
			if (file.buffer.get_class().find_property("text") != null) {
				file.buffer.set("text", snap);
			}
			try {
				yield file.rpc_write(snap);
			} catch (GLib.Error e) {
				if (this.new_file == file && this.state == State.BUSY) {
					this.state = was_closed ? State.CLOSED : State.OPEN;
				}
				file.writing_live = false;
				return;
			}
			if (this.new_file != file) {
				return;
			}
			if (this.phase == Phase.HOLD) {
				this.phase = Phase.LIVE;
				var registered = false;
				try {
					yield file.to_real();
					registered = true;
				} catch (GLib.Error e) {
					GLib.warning("Could not register %s after writing it: %s", file.path, e.message);
				}
				if (this.new_file != file) {
					return;
				}
				if (registered) {
					this.apply_tool.project_manager.file_writing(file);
				}
			}
			if (this.state == State.BUSY) {
				this.state = was_closed ? State.CLOSED : State.OPEN;
			}
			if (this.held != snap) {
				yield this.push_stream();
			}
			if (file.writing_live && this.held == snap && this.state == State.CLOSED) {
				file.writing_live = false;
			}
		}
```

#### Add — [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `push_edit` immediately after `push_stream`

Fetch the cached file, match SEARCH once, remove that range, then append only the new REPLACE bytes. When REPLACE ends, run `apply_changes` once for reindent. Do not `rpc_write`. Do not `replace_text` or `apply_ranges` the growing REPLACE on each chunk.

```vala
		/**
		 * Stream REPLACE into an existing file after SEARCH matches.
		 *
		 * Callers fire this through {@link push_stream}. Disk stays unsaved until
		 * response-end {@link flush}.
		 */
		private async void push_edit()
		{
			var file = this.new_file;
			if (this.state == State.BUSY || file == null) {
				return;
			}
			var snap = this.held;
			var was_closed = this.state == State.CLOSED;
			this.state = State.BUSY;
			if (this.block_before == "" || this.new_file.id <= 0) {
				OLLMfiles.File? loaded = null;
				try {
					loaded = yield this.apply_tool.project_manager.active_project.fetch_file(file.path);
				} catch (GLib.Error e) {
					GLib.warning("Could not load %s for live write: %s", file.path, e.message);
				}
				if (loaded != null) {
					file.writing_live = false;
					this.new_file = loaded;
					file = loaded;
					file.writing_live = true;
				}
				if (file.buffer == null || !file.buffer.is_loaded) {
					this.apply_tool.project_manager.buffer_provider.create_buffer(file);
					try {
						yield file.buffer.read_async();
					} catch (GLib.Error e) {
						GLib.warning("Could not read %s for live write: %s", file.path, e.message);
					}
				}
				if (this.staged.has_key(file.path)) {
					this.block_before = this.staged.get(file.path);
				}
				if (!this.staged.has_key(file.path) && file.buffer != null && file.buffer.is_loaded) {
					this.block_before = file.buffer.contents();
				}
			}
			if (this.search_text == "" || this.block_before == "") {
				this.state = was_closed ? State.CLOSED : State.OPEN;
				if (this.held != snap && this.in_replace) {
					yield this.push_edit();
					return;
				}
				if (this.state != State.CLOSED || this.new_file == null) {
					return;
				}
				this.new_file.writing_live = false;
				this.apply_tool.apply_action.begin(this.live_block, this);
				return;
			}
			var paint = this.apply_tool.project_manager.active_file == file ||
				this.apply_tool.project_manager.active_file == null;
			if (!this.matched) {
				var match_parts = new Gee.ArrayList<OLLMfiles.FileChangePart>();
				match_parts.add(new OLLMfiles.FileChangePart(0, this.search_text));
				match_parts.add(new OLLMfiles.FileChangePart(1, ""));
				match_parts.add(new OLLMfiles.FileChangePart(2, this.search_text));
				var match = new OLLMfiles.FileChange.with_changes(file, match_parts);
				match.from_source = true;
				match.source_text = this.block_before;
				yield match.apply_changes();
				if (match.result != "applied") {
					this.state = was_closed ? State.CLOSED : State.OPEN;
					if (this.held != snap && this.in_replace) {
						yield this.push_edit();
						return;
					}
					if (this.state != State.CLOSED || this.new_file == null) {
						return;
					}
					this.new_file.writing_live = false;
					this.apply_tool.apply_action.begin(this.live_block, this);
					return;
				}
				this.hunk_before = this.block_before;
				var lines = this.hunk_before.split("\n");
				var match_line = match.start - 1;
				var after = match.end - 1;
				var byte_offset = 0;
				for (var i = 0; i < match_line; i++) {
					byte_offset += lines[i].length + 1;
				}
				this.insert_at = byte_offset;
				var end_offset = byte_offset;
				for (var i = match_line; i < after; i++) {
					end_offset = int.min(this.hunk_before.length, end_offset + lines[i].length + 1);
				}
				this.search_len = end_offset - this.insert_at;
				this.block_before = this.hunk_before.substring(0, this.insert_at) +
					this.hunk_before.substring(this.insert_at + this.search_len);
				this.matched = true;
				this.pushed = 0;
				this.streamed = true;
				if (!this.baseline.has_key(file.path)) {
					this.baseline.set(file.path, this.hunk_before);
				}
				this.staged.set(file.path, this.block_before);
				if (paint) {
					file.pending_update = true;
					if (file.staged_before == "") {
						file.staged_before = this.baseline.get(file.path);
					}
					var gone = new Gee.ArrayList<OLLMfiles.FileChange>();
					gone.add(new OLLMfiles.FileChange(file) {
						start = match.start,
						end = match.end,
						replacement = ""
					});
					file.buffer.apply_ranges(gone, this.block_before);
				}
				if (!this.opened_live) {
					this.opened_live = true;
					this.apply_tool.project_manager.file_writing(file);
				}
			}
			if (snap.length > this.pushed) {
				var delta = snap.substring(this.pushed);
				if (paint) {
					file.buffer.insert_text(this.insert_at + this.pushed, delta);
				}
				this.pushed = snap.length;
				this.staged.set(file.path, this.block_before.substring(0, this.insert_at) + snap +
					this.block_before.substring(this.insert_at));
			}
			if (this.in_replace && !was_closed) {
				this.state = State.OPEN;
				if (this.held != snap) {
					yield this.push_edit();
				}
				return;
			}
			var parts = new Gee.ArrayList<OLLMfiles.FileChangePart>();
			parts.add(new OLLMfiles.FileChangePart(0, this.search_text));
			parts.add(new OLLMfiles.FileChangePart(1, ""));
			parts.add(new OLLMfiles.FileChangePart(2, snap));
			var edit = new OLLMfiles.FileChange.with_changes(file, parts);
			edit.from_source = true;
			edit.source_text = this.hunk_before;
			yield edit.apply_changes();
			if (edit.result != "applied") {
				this.state = was_closed ? State.CLOSED : State.OPEN;
				if (this.state != State.CLOSED || this.new_file == null) {
					return;
				}
				this.new_file.writing_live = false;
				this.apply_tool.apply_action.begin(this.live_block, this);
				return;
			}
			this.staged.set(file.path, edit.source_text);
			if (paint && edit.replacement != snap) {
				var raw_count = 0;
				if (snap != "") {
					raw_count = snap.split("\n").length - (snap.has_suffix("\n") ? 1 : 0);
				}
				var fix = new Gee.ArrayList<OLLMfiles.FileChange>();
				fix.add(new OLLMfiles.FileChange(file) {
					start = edit.start,
					end = edit.start + raw_count,
					replacement = edit.replacement
				});
				file.buffer.apply_ranges(fix, edit.source_text);
			}
			this.block_before = edit.source_text;
			this.search_text = "";
			this.held = "";
			this.hunk_before = "";
			this.matched = false;
			this.insert_at = 0;
			this.search_len = 0;
			this.pushed = 0;
			this.in_replace = false;
			this.state = was_closed ? State.CLOSED : State.OPEN;
			if (this.state != State.CLOSED || this.new_file == null) {
				return;
			}
			this.new_file.writing_live = false;
			this.apply_tool.apply_action.begin(this.live_block, this);
		}
```

#### Add — [`libocfiles/FileBuffer.vala`](../../../libocfiles/FileBuffer.vala) `insert_text` immediately after `apply_ranges`

`liboctools` cannot call GTK insert. Append streamed REPLACE bytes through the buffer interface.

```vala
		/**
		 * Insert text at a byte offset in {@link contents}.
		 *
		 * Used while REPLACE streams into an existing file. Does not
		 * replace the rest of the buffer.
		 *
		 * @param offset byte offset in {@link contents}
		 * @param text bytes to insert
		 */
		public abstract void insert_text(int offset, string text);
```

#### Add — [`liboccoder/GtkSourceFileBuffer.vala`](../../../liboccoder/GtkSourceFileBuffer.vala) `insert_text` immediately after `apply_ranges`

```vala
		/**
		 * {@inheritDoc}
		 */
		public void insert_text(int offset, string text)
		{
			var prefix = this.contents().substring(0, offset);
			Gtk.TextIter iter;
			this.get_iter_at_offset(out iter, prefix.char_count());
			this.insert(ref iter, text, -1);
		}
```

#### Add — [`libocfiles/DummyFileBuffer.vala`](../../../libocfiles/DummyFileBuffer.vala) `insert_text` immediately after `apply_ranges`

```vala
		/**
		 * {@inheritDoc}
		 */
		public void insert_text(int offset, string text)
		{
			var kept = this.get_text();
			this.replace_text(kept.substring(0, offset) + text + kept.substring(offset));
		}
```

#### Add — [`liboctools/EditMode/Tool.vala`](../../../liboctools/EditMode/Tool.vala) `apply_action` immediately after the `file == null` fake-file block and before `var parts`

If the live stream already applied this block, record success, paint review on the open file, and skip a second SEARCH match.

```vala
			if (capture.streamed) {
				var streamed_edit = new OLLMfiles.FileChange(file);
				streamed_edit.result = "applied";
				capture.changes.add(streamed_edit);
				if (this.project_manager.active_file == file) {
					file.pending_update = true;
					this.project_manager.file_staged(file);
				}
				this.change_done(path, streamed_edit);
				if (capture.request != null && capture.request.agent != null) {
					capture.request.agent.pause(false);
				}
				capture.applying -= 1;
				capture.streamed = false;
				if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
					capture.flush.begin();
				}
				return;
			}
```

#### Remove — [`libocfiles/File.vala`](../../../libocfiles/File.vala) `writing_live` docblock

```vala
		/**
		 * Always-on ''<<write>>'' is streaming a new file into
		 * this path. Local only. While true, the editor must not
		 * ''read()'' over the live buffer on invalidate.
		 */
		public bool writing_live = false;
```

#### Replace with — [`libocfiles/File.vala`](../../../libocfiles/File.vala) `writing_live` docblock

```vala
		/**
		 * Always-on ''<<write>>'' is streaming into this path.
		 * Local only. While true, the editor must not
		 * ''read()'' over the live buffer on invalidate.
		 */
		public bool writing_live = false;
```

### ✅ Phase 2 — existing-file write-stream test

- Where
  - [`tests/review-flow-test.vala`](../../../tests/review-flow-test.vala) `write_stream` case `existing`
- Depends on
  - Phase 1

#### Remove — [`tests/review-flow-test.vala`](../../../tests/review-flow-test.vala) `write_stream` existing seed

```vala
			if (path_case == "existing") {
				GLib.FileUtils.set_contents(path, "old\n");
			}
```

#### Replace with — [`tests/review-flow-test.vala`](../../../tests/review-flow-test.vala) `write_stream` existing seed

```vala
			if (path_case == "existing") {
				GLib.FileUtils.set_contents(path, "old\n");
				this.bodies.set(path, "old\n");
			}
```

#### Remove — [`tests/review-flow-test.vala`](../../../tests/review-flow-test.vala) `write_stream` existing close-time checks

```vala
				if (path_case == "existing") {
					yield this.settle();
					this.check(command_line, this.writes == 0 && notifications == 0,
						"existing file wrote or signaled before close");
					tool.capture.parser.add("second\n<</write>>\n", true);
					tool.capture.parser.flush();
					yield this.wait_until(() => this.writes > 0 && tool.capture.applying == 0);
					this.check(command_line, this.writes == 1 && notifications == 0,
						"existing file did not write exactly once on close");
					var saved = "";
					GLib.FileUtils.get_contents(path, out saved);
					this.check(command_line, saved == "first\nsecond\n", "existing file has wrong final bytes");
					return;
				}
```

#### Replace with — [`tests/review-flow-test.vala`](../../../tests/review-flow-test.vala) `write_stream` existing SEARCH/REPLACE stream checks

Stream REPLACE in two chunks before the closer. Assert the first chunk is appended, the second chunk is appended after it, disk is still the old text, and `file_writing` opened the file because no file was open.

```vala
				if (path_case == "existing") {
					tool.capture.parser.add("<<<<<<< SEARCH\nold\n=======\n", true);
					tool.capture.parser.flush();
					yield this.settle();
					this.check(command_line, this.writes == 0, "existing file wrote before REPLACE");
					tool.capture.parser.add("ne");
					yield this.wait_until(() => opened > 0 || notifications > 0);
					this.check(command_line, this.writes == 0 && notifications == 1 && opened == 1,
						"existing file did not stream REPLACE into the editor");
					this.check(command_line, this.editor.source_view.buffer.text.contains("ne") &&
						!this.editor.source_view.buffer.text.contains("old"),
						"existing file editor did not append the first REPLACE chunk");
					tool.capture.parser.add("w\n");
					yield this.wait_until(() => this.editor.source_view.buffer.text.contains("new"));
					this.check(command_line, this.editor.source_view.buffer.text.contains("new"),
						"existing file editor did not append the second REPLACE chunk");
					var disk_now = "";
					GLib.FileUtils.get_contents(path, out disk_now);
					this.check(command_line, disk_now == "old\n", "existing file saved before response end");
					tool.capture.parser.add(">>>>>>> REPLACE\n<</write>>\n", true);
					tool.capture.parser.flush();
					yield this.wait_until(() => tool.capture.applying == 0 && tool.capture.changes.size > 0);
					this.check(command_line, this.writes == 0 && notifications == 1,
						"existing file wrote or reopened on close");
					tool.capture.turn_done = true;
					tool.capture.flush.begin();
					yield this.wait_until(() => this.writes > 0);
					this.check(command_line, this.writes == 1, "existing file did not write once at flush");
					var saved = "";
					GLib.FileUtils.get_contents(path, out saved);
					this.check(command_line, saved == "new\n", "existing file has wrong final bytes");
					return;
				}
```

### ✅ Phase 3 — spec 2.3 live REPLACE

- Where
  - [`docs/specifications/file-02-agent-editing-flow.md`](../../specifications/file-02-agent-editing-flow.md) **Open editor while staging**
- Depends on
  - Phase 1

#### Remove — [`docs/specifications/file-02-agent-editing-flow.md`](../../specifications/file-02-agent-editing-flow.md) **2.3** open-editor bullets

```markdown
- 🔷 **Open editor while staging**
  - If the path is the currently open file, apply each successful closed block to the open buffer as that block finishes, so the user can see the edit while the response continues.
  - That visible update is still a local buffer change. It is not yet a file-server save or a review-history entry.
  - Mark the open file as pending an update for this chat response. The editor can show add and remove blocks from the staged text even though the server does not have that history yet.
```

#### Replace with — [`docs/specifications/file-02-agent-editing-flow.md`](../../specifications/file-02-agent-editing-flow.md) **2.3** open-editor bullets

```markdown
- 🔷 **Open editor while staging**
  - After `SEARCH` matches one range, remove that range and append later `REPLACE` text as it arrives.
  - If that path is already open, append those bytes into the same buffer.
  - If no file is open, open the written path with the same `file_writing` rule as a new-file stream.
  - If another file is open, stay on that file.
  - That visible update is still a local buffer change. It is not yet a file-server save or a review-history entry.
  - Mark the open file as pending an update for this chat response. The editor can show add and remove blocks from the staged text even though the server does not have that history yet.
```

### LLM

- ℹ️ User asked to create a bug for streaming REPLACE into live existing files. Kind is FEATURE: this extends write streaming beyond the original new-file design.
- ℹ️ “Live sites” in the request is recorded as live files / the open editor buffer.
- ℹ️ “After REPLACE is found” is the `=======` divider: SEARCH is complete, REPLACE body starts.
- ℹ️ “Open it based on the same rules as open before” is the current new-file `file_writing` open path in [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala): open only when `current_file` is null.
- ℹ️ Spec **4.1** also keeps the current file open when a new edit arrives. The live `file_writing` handler already follows that stay-put rule.
- ℹ️ `apply_action` compares `active_file == file` by identity, so Phase 1 `fetch_file`s the cached instance before `file_writing`.
- ℹ️ Close-time `apply_action` must skip SEARCH after a streamed block. The SEARCH text is already gone from the working copy.
- ℹ️ Existing-file streaming sets `writing_live` so invalidate cannot reload old disk over the live buffer. Disk stays old until `flush`.
- ℹ️ The current `existing` write-stream case is a body-only block. Body-only on an existing path is rejected, so Phase 2 rewrites that case to SEARCH/REPLACE.
- ℹ️ Android `Stream.vala` is a symlink to [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala).
- ℹ️ Related open reports: [`docs/bugs/2026-12-28-ISSUE-write-review-paints-extra-blank-lines.md`](../2026-12-28-ISSUE-write-review-paints-extra-blank-lines.md), [`docs/bugs/2026-12-25-ISSUE-write-glues-red-review-line.md`](../2026-12-25-ISSUE-write-glues-red-review-line.md).
- 🚫 Do not stream REPLACE before SEARCH has a unique match.
- 🚫 Do not `rpc_write` an existing file on each REPLACE chunk.
- 🚫 Do not `replace_text` or `apply_ranges` the growing REPLACE body on each chunk.
- ℹ️ User named `push_edit` as the one helper to extract from `push_stream`.
- ℹ️ User said streamed REPLACE must append as content arrives, not mass-replace the live file.
- ℹ️ `insert_text` is the buffer append used by `push_edit`. `liboctools` has no GTK dependency, so Stream cannot call `Gtk.TextBuffer.insert`.
- ℹ️ SEARCH is matched once with the SEARCH body as a temporary REPLACE, so `start` and `end` are known without treating an empty in-progress REPLACE as a finished delete.
- ℹ️ Empty REPLACE is not applied at the divider. `apply_changes` on an empty REPLACE body currently writes a newline rather than a pure delete.
- ℹ️ When REPLACE ends, `apply_changes` runs once against the pre-hunk text so reindent matches a closed block. That one hunk update is after streaming, not on each chunk.
- ℹ️ `push_edit` now returns early when SEARCH is not ready, when `apply_changes` fails, and after catch-up or close.
- ℹ️ Closer and marker dispatch are early returns, not `switch`. `push_edit` returns while REPLACE is still open instead of wrapping the hunk-complete path.
- ✔️ User approved apply. Phase 1–3 were already in the tree; verified with `ninja -C build` and `./build/tests/test-review-flow write_stream existing` plus `fresh` (exit 0).
- ✅ User confirmed done; report archived to `docs/bugs/done/2026-12-29-FIXED-stream-replace-into-live-file.md`.
