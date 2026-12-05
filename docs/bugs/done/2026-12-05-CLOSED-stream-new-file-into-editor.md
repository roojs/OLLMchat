# Open a new file in the editor while `<<write>>` is still streaming

**Status:** ✅

### User decisions required

- None. Proposed fix approved and applied 2026-12-05.

### User reported

- 🔷 The write path is successful. Close the write features.
- 🔷 The only outstanding piece is a tool trigger on the write opener.
- 🔷 This is a new bug.
- 🔷 If the opener is the write tag and the file name is a new file, the chat window stays the same.
- 🔷 As soon as the body data starts, write it to the file.
- 🔷 As soon as the first write has landed, notify the UI that this file is being written.
- 🔷 The UI opens that file.
- 🔷 The rest of the body shows up in the open file as it is created.
- 🔷 Use one state for that stream. Do not add a pile of booleans.
- 🔷 Follow the coding standards, especially the indentation.
- 🔷 On the closer, handle the not-start path first and return. That is the simpler path.
- 🔷 The body is sent to the file server. After it has been written, what opens the editor: a local client signal, or a separate notification the server sends to the UI?
- 🔷 The duplicate cases in `push_stream` should be merged, and the next state chosen with a ternary.
- 🔷 The reply still has two switches. One is inside the snap check. That check should not wrap a switch.
- 🔷 That shape says a switch is the wrong tool for this. The cases are a grid, not separate steps.
- 🔷 Use two enums. Closed and busy cannot both be set, so they are states.
- 🔷 The enums are phase and state.
- 🔷 These fields are internal to `Stream`, so they do not need a `stream_` prefix.
- 🔷 Remove the single-use temporaries. They make the proposal harder to read.
- 🔷 Make `push_stream` async and fire it off. Do not put `begin` callbacks inside it.

### Success scenario

- The chat write frame is unchanged.
- An existing file still applies on `<</write>>`, the same as today.
- A path that is not already a file, inside the project, starts writing on the first body text after `<<write file="…">>`.
- That first successful `rpc_write` reply emits a local `file_writing` signal with the file.
- The editor opens that file once.
- Later body text is appended in the open editor and written to the same file.
- Closing the block does not write the whole body a second time.

### Current behavior

- What you said: a new file should start landing as soon as the write opener and the first body text arrive, and the editor should open onto that stream. The chat stays as it is.
- Tool calls: none. This is the write block, not a tool call.
- Observable product outcome: the file is created only when `<</write>>` closes, inside [`EditMode.Tool.apply_action`](../../../liboctools/EditMode/Tool.vala). Nothing opens the editor while the block is still streaming.

### Codebase observed behavior

- [`EditMode.Stream.on_action`](../../../liboctools/EditMode/Stream.vala) returns immediately when `is_start` is true. Apply runs only on the closer.

```vala
if (!this.watch_actions || is_start) {
    return;
}
```

- [`EditMode.Request.with_manager`](../../../liboctools/EditMode/Request.vala) feeds assistant chunks to `tool.capture.parser`. That parser is not the chat renderer.
- [`ChatView`](../../../libollmchatgtk/ChatView.vala) feeds the same assistant text to its own renderer. The chat frame does not need a change.
- [`Tool.apply_action`](../../../liboctools/EditMode/Tool.vala) loads the path, and uses `File.new_fake` when `fetch_file` returns null. A body with no SEARCH/REPLACE rows is `edit.replacement`. It then calls `rpc_write` and, for a new file, `to_real`.
- [`File.rpc_write`](../../../libocfiles/File.vala) sends `buffer.get_text()` when the content argument is empty.
- [`File.rpc_write`](../../../libocfiles/File.vala) is a request. The client waits on that call. The daemon replies `ok` after the bytes are on disk. That reply is how the stream knows the write finished. It is not a UI signal.
- Daemon [`File.write`](../../../ollmfilesd/File.vala) for a new path calls `to_real` before `realize`. `to_real` broadcasts `event.project.invalidate_cache` with the project path, then `realize` writes the bytes, then the RPC replies `ok`. A later modify broadcasts the same method after `realize`. The message is the project path, not the file path.
- Client [`ProjectManager.notification`](../../../libocfiles/ProjectManager.vala) only re-emits what the RPC connection received. [`OllmfilesdApplication`](../../../ollmfilesd/Application.vala) is what broadcasts the daemon signal. Emitting `notification` on the client does not go to the server, and the server never sends `event.file.writing`.
- [`SourceView`](../../../liboccoder/SourceView.vala) listens to that signal for `event.project.invalidate_cache`. It refreshes the review list and reloads the file already open when the buffer is not locally modified. It does not open a different file.
- [`SourceView.open_file`](../../../liboccoder/SourceView.vala) is what shows a file. If `buffer.is_loaded` is false it reads the file from disk.
- [`ProjectManager.activate_file`](../../../libocfiles/ProjectManager.vala) emits `active_file_changed`. [`CoderView`](../../../liboccoder/CoderView.vala) does not open the editor from that signal.
- Local UI signals on the client manager are `active_file_changed` and `file_metadata_changed`. Those are not RPC notifications.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

### Phase 1 — Write a new file as the body arrives ✔️

- Why
  - The opener is already `on_action(true)`.
  - Body text is already `on_action_body`.
  - A missing `fetch_file` result is the same new-file test `apply_action` uses.
  - An existing file stays on the close path.
- Where: [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `on_action`, plus `on_action_body`. Chat renderers stay untouched.
- Depends on: none.

#### Add

On `Stream`, next to `watch_actions`. Two enums. `Phase` is where the new-file stream is. `State` is open, writing, or closed, and only one of those is set. `path` and `held` are the path and the body so far. `new_file` is nullable for the same reason as `fence_file`: there is no file until `fetch_file` says the path is new. It is not named `file` because `Stream` already has that property for the fence.

- `OFF` — not a new-file stream. Close uses `apply_action`.
- `CHECK` — `fetch_file` is in flight. Body text waits in `held`.
- `HOLD` — the path is new and the UI has not been told.
- `LIVE` — the UI has been told.
- `OPEN` — the block is open and no `rpc_write` is running.
- `BUSY` — an `rpc_write` is running.
- `CLOSED` — the block has ended. A close while `BUSY` replaces `BUSY`. It does not set both.

```vala
	private enum Phase {
		OFF,
		CHECK,
		HOLD,
		LIVE
	}

	private enum State {
		OPEN,
		BUSY,
		CLOSED
	}

	private Phase phase = Phase.OFF;
	private State state = State.OPEN;
	private string path = "";
	private string held = "";
	private OLLMfiles.File? new_file = null;
```

#### Remove

```vala
		public override void on_action(bool is_start, Markdown.ActionBlock block)
		{
			if (!this.watch_actions || is_start) {
				return;
			}
```

#### Replace with

```vala
		public override void on_action(bool is_start, Markdown.ActionBlock block)
		{
			if (!this.watch_actions) {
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
			this.path = "";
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
			this.path = path;
			this.phase = Phase.CHECK;
			this.apply_tool.project_manager.active_project.fetch_file.begin(path, (obj, res) => {
				if (this.path != path) {
					return;
				}
				if (this.apply_tool.project_manager.active_project.fetch_file.end(res) != null) {
					this.phase = Phase.OFF;
					this.path = "";
					if (this.state == State.CLOSED) {
						this.apply_tool.apply_action.begin(block, this);
					}
					return;
				}
				this.new_file = new OLLMfiles.File.new_fake(
					this.apply_tool.project_manager, path);
				this.apply_tool.project_manager.buffer_provider.create_buffer(this.new_file);
				this.phase = Phase.HOLD;
				if (this.held.length > 0) {
					this.push_stream.begin();
				}
			});
		}
```

- `!is_start` is the close path. It returns. The opener stays at the method indent.
- `OFF` is the close path that already exists: `has_error`, then `apply_action`.
- Any other phase sets `State.CLOSED` and returns. Those bytes are already going to the file, so close does not call `apply_action`.
- A close during `CHECK` waits for `fetch_file`. A row uses `apply_action`. A null row is a new file and uses `push_stream`.
- A close during `HOLD` with text still held fires `push_stream.begin()`. A close while `BUSY` sets `CLOSED` and waits for that write to finish.
- `push_stream` is the one writer. `on_action_body` and the `fetch_file` callback both fire it. Neither waits.
- The `yield` that catches up, while the phase is still `HOLD`, yields `to_real`, emits `file_writing`, and sets `LIVE`. A later write does not emit it again.

#### Add

`Stream.on_action_body`, after `on_action`. Append body text for the armed new file.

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

#### Add

`Stream.push_stream`, after `on_action_body`. Async, same shape as `File.rpc_write`. Callers fire `push_stream.begin()` and do not wait. Inside, `yield` the write and `yield` `to_real`. No `begin` callback in this method.

```vala
		private async void push_stream()
		{
			if (this.phase != Phase.HOLD && this.phase != Phase.LIVE) {
				return;
			}
			if (this.state == State.BUSY || this.new_file == null) {
				return;
			}
			if (this.new_file.buffer == null) {
				return;
			}
			var snap = this.held;
			var was_closed = this.state == State.CLOSED;
			this.state = State.BUSY;
			this.new_file.buffer.is_loaded = true;
			if (this.new_file.buffer.get_class().find_property("text") != null) {
				this.new_file.buffer.set("text", snap);
			}
			try {
				yield this.new_file.rpc_write(snap);
			} catch (GLib.Error e) {
				if (this.state == State.BUSY) {
					this.state = was_closed ? State.CLOSED : State.OPEN;
				}
				return;
			}
			if (this.state == State.BUSY) {
				this.state = was_closed ? State.CLOSED : State.OPEN;
			}
			if (this.held != snap) {
				yield this.push_stream();
				return;
			}
			if (this.phase != Phase.HOLD) {
				return;
			}
			this.phase = Phase.LIVE;
			try {
				yield this.new_file.to_real();
			} catch (GLib.Error e) {
				return;
			}
			this.apply_tool.project_manager.file_writing(this.new_file);
		}
```

- Callers fire it. The parser does not wait on the write.
- `yield this.new_file.rpc_write()` is the daemon reply. There is no `begin` callback.
- No switch. `phase` stays put while the write is running. `state` is `BUSY` for that write, then `OPEN` or `CLOSED`.
- A close during the `yield` has already set `CLOSED`, so the resume leaves it there.
- Extra text keeps the phase on `HOLD`. The resume that catches up still sees `HOLD`, then `yield` `to_real`, then `file_writing`.
- More text after this write `yield`s `push_stream` again. That call is already inside the async method.

- A buffer that has a `text` property shows that text in the editor. `liboctools` does not depend on GtkSource. The server does not push the body to the UI.
- `buffer.is_loaded = true` so `open_file` does not `read()` and replace that text.
- `yield rpc_write()` is the daemon reply. That is the write finishing.
- The first reply calls client `to_real` (`File.register`). The daemon already indexed the file inside `rpc_write`. Register copies that row onto this object and keeps the buffer.
- Then `file_writing` runs. That is a local signal. It is not `ProjectManager.notification`.

### Phase 2 — Editor opens on the local signal ✔️

- Why
  - The server notification is `event.project.invalidate_cache` with the project path.
  - For a new file that broadcast happens inside daemon `to_real`, before the bytes are written.
  - `SourceView` uses it to refresh the review list. It does not open a file.
  - `open_file` is local. It needs the same `File` whose buffer already holds the text.
- Where
  - [`libocfiles/ProjectManager.vala`](../../../libocfiles/ProjectManager.vala), next to `file_metadata_changed`.
  - [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) constructor, its own connect, not inside the `notification` handler.
- Depends on: Phase 1.

#### Add

On the client `ProjectManager`. Listeners are in-process. Nothing is sent to the daemon.

```vala
		/**
		 * Edit stream wrote a new file. The buffer already holds
		 * the text. Local only. Not an RPC notification.
		 *
		 * @param file file to open
		 */
		public signal void file_writing(File file);
```

#### Add

In the `SourceView` constructor, after the `notification` connect. The same object is already current on a later emit, so the open runs once. Later `gtk_buffer.text` updates show in that buffer.

```vala
				this.manager.file_writing.connect((file) => {
					if (this.current_file == file) {
						return;
					}
					this.open_file.begin(file);
				});
```

### LLM

- ℹ️ **2026-12-05** — User confirmed the write path. Archived [`done/2026-12-04-CLOSED-always-on-write-stream-to-tool.md`](2026-12-04-CLOSED-always-on-write-stream-to-tool.md), [`done/2026-12-04-CLOSED-write-instructions-in-system-header.md`](2026-12-04-CLOSED-write-instructions-in-system-header.md), and [`done/2026-12-05-CLOSED-write-slash-closer.md`](2026-12-05-CLOSED-write-slash-closer.md).
- ℹ️ Left open: [`2026-12-01-FEATURE-action-block-invalid-markdown.md`](../2026-12-01-FEATURE-action-block-invalid-markdown.md). That one is invalid action-block shapes, not this write path.
- 🚫 Do not stream an existing file. `fetch_file` returning a row means apply on close.
- 🚫 Do not change the chat renderer. It already shows the write block.
- ℹ️ The plan names `push_stream`. That is the one writer. Callers fire `push_stream.begin()`. The method itself yields `rpc_write` and `to_real`.
- 🚫 **2026-12-05** — User rejected `stream_checked`, `stream_new`, `stream_busy`, and `stream_told`. One `StreamState` instead.
- 🚫 **2026-12-05** — Do not emit `ProjectManager.notification` from the client. That signal is the server broadcast. There is no `event.file.writing`.
- ℹ️ **2026-12-05** — User asked for the closer first (`!is_start`, then return) and for the coding-standards indent. `case` labels match [`BlockMap.vala`](../../../libocmarkdown/BlockMap.vala).
- 🚫 **2026-12-05** — The nine-value `StreamState` was a grid. A switch on that grid is the wrong tool. Two enums instead: `Phase` (`OFF` / `CHECK` / `HOLD` / `LIVE`) and `State` (`OPEN` / `BUSY` / `CLOSED`). Closed and busy are exclusive states, not two flags.
- ℹ️ **2026-12-05** — Fields are private to `Stream`, so no `stream_` prefix. The new-file field is `new_file` because `file` is already the fence property.
- 🚫 **2026-12-05** — No single-use temps. `writing`, `loaded`, and `first` were inlined. `snap` and `was_closed` stay: each freezes a value that the write then changes.
- ℹ️ **2026-12-05** — User said the snap-wrapped switch showed a switch was the wrong tool. The resume is straight-line: more text yields `push_stream` again, the first caught-up resume emits `file_writing`.
- ℹ️ **2026-12-05** — User asked to make `push_stream` async and fire it from the sync callers, instead of `begin` callbacks inside it.
- ℹ️ The editor opens from local `file_writing` after the `rpc_write` reply. The server's `event.project.invalidate_cache` still refreshes the review list on its own.
- ✔️ **2026-12-05** — Applied Phase 1 and Phase 2. `liboctools` does not depend on GtkSource. `rpc_write` gets the snap string. A buffer `text` property is set only when that property exists.
- ℹ️ Archived at the user’s request to preserve the applied proposal. The [remaining streaming issue](../2026-12-05-ISSUE-write-stream-waits-until-close.md) is open separately; archiving does not verify the streaming behavior.
