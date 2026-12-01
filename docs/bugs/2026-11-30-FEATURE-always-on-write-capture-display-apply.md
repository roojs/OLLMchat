# Always-on `<<write>>` — chat preview, capture, apply, permissions

**Status:** ⏳

## User decisions required

- 💩 **Where capture lives** — **(Recommended)** always-on default: [`Render.on_action_*`](../../libocmarkdown/RenderBase.vala) → [`Request.on_action_*`](../../liboctools/EditMode/Request.vala) **(replaces** deleted `on_stream_chunk`) → [`Stream`](../../liboctools/EditMode/Stream.vala); [`Tool.activate_action`](../../liboctools/EditMode/Tool.vala) + `Tool.actions` **(replaces** monitor + `process_chunk` path). **No new capture class** (user 2026-11-30).
- 💩 **Apply timing** — per **`<</write>>` close** (apply or queue as soon as block completes) vs **assistant turn end** only vs **both** (preview streams per block; apply batches at turn end). Proposal below: **finalize hunks on block close**; **RPC apply** when permitted immediately else **hold in queue** until allow; turn end drains leftover queue.
- 💩 **Legacy `write` / `edit_mode` tools** — Phase 2–3 **removes** stream-monitor + fence capture either way; choice is whether the **tool schema/UI shell** stays registered for old agents ([💩](#user-decisions-required) — not whether `process_chunk` stays).
- 💩 **Invalid action markdown** — [`2026-12-01-FEATURE-action-block-invalid-markdown.md`](2026-12-01-FEATURE-action-block-invalid-markdown.md): optional; capture can ship on happy path first.
- 💩 **Permission flow** — Phase 3 wiring TBD (not a separate “dialogue” UX); uses existing [`build_perm_question`](../../liboctools/EditMode/Request.vala) + [`ChatPermission.Provider`](../../libollmchat/ChatPermission/Provider.vala).

## User reported

- 🔷 Split Phase 1 parser work into its own archived bug; **Phase 2 + Phase 3** get a fresh tracker with **proposed code** before implementation.
- 🔷 Phase 2 is **not** capture-only — show `<<write>>` in chat as a **code frame + `SourceView`**, streaming body with **green / red** like the code editor (`diff-add` / `diff-remove` in [`ChangeView`](../../liboccoder/ChangeView.vala)).
- 🔷 **SEARCH/REPLACE** sections: removed lines **red**, added lines **green**; **parser** emits marker lines as events so **both** GTK preview and **`Stream`** see hunks (not duplicated regex in renderer + tool).
- 🔷 Edit capture should be **always on** — today [`Stream.process_chunk`](../../liboctools/EditMode/Stream.vala) bails when `request.tool.active` is false; replace with a path that does **not** require `write` / `edit_mode` activation.
- 🔷 **Store** completed blocks; **apply on close** when allowed; **hold** when permission or project state blocks apply.
- 🔷 **Two consumers of the same parser stream** — **preview** sees markers + body chunks; **`ActionBlock.changes`** is built in the **parser** (`Markdown.Change`); **`Stream`** reads it on **`on_action(false, block)`** only.

## Success scenario

- Assistant streams `<<write file="…">>…<</write>>` without a prior `write` / `edit_mode` tool turn.
- Chat shows a **frame + SourceView** for each block; SEARCH body lines use **remove** colouring; REPLACE body lines use **add** colouring (same tones as editor diff tags).
- On **`<</write>>`**, client parses whole-file or Aider hunks → `FileChange`(s); **in-project** paths apply through existing diff-review / RPC (no new UX).
- **Outside-project** paths: **one allow/reject WRITE question per block**; reject drops block; allow then applies (Phase 3).
- Harness corpus from [`tests/data/always-on-edit-brace-poc/runs/`](../../tests/data/always-on-edit-brace-poc/runs/) applies to temp files with same diffs as today’s fence path (offline test before live agent).

## Current behavior

- **Parser (Phase 1 — done)**
  - [`libocmarkdown`](../../libocmarkdown/) emits `on_action_block` / `on_action_content` for `<<write>>` ([`done/2026-11-30-CLOSED-always-on-write-stream-phase1-parser.md`](done/2026-11-30-CLOSED-always-on-write-stream-phase1-parser.md)).
- **Chat UI**
  - [`MarkdownGtk.Render`](../../libocmarkdowngtk/Render.vala) implements `on_code_block` / `on_code_text` only — **`on_action_block` / `on_action_content` are empty** on the base class; no frame.
  - [`RenderSourceView.add_code_text`](../../libocmarkdowngtk/RenderSourceView.vala) appends plain text with syntax highlighting only — **no diff tags**.
- **Capture / apply (old — to remove in Phase 2–3)**
  - [`EditMode.Stream.process_chunk`](../../liboctools/EditMode/Stream.vala) line-scans **markdown fences**; gated on [`Request.tool.active`](../../liboctools/EditMode/Stream.vala).
  - [`Request.on_stream_chunk`](../../liboctools/EditMode/Request.vala) + fence finalize in [`on_message_completed`](../../liboctools/EditMode/Request.vala) — **replaced** by parser `on_action_*` + **turn-end** `on_message_completed` (Phase 3 permission).
- **Diff colours (editor — reuse for preview)**
  - [`OLLMcoder.ChangeView`](../../liboccoder/ChangeView.vala) registers `diff-add` (green paragraph bg) and `diff-remove` (red paragraph bg) on `GtkSource.Buffer`.

## Permissions

Same product rules as Phase 1 doc (authoritative here for Phase 3 implementation).

- **Inside active project** — no WRITE chat prompt; apply via existing diff-review / RPC.
- **Outside active project** — one `ChatPermission.Operation.WRITE` per outside `<<write>>` block; allow/reject only; reject drops that block only.
- **Several blocks per turn** — in-project silent each; outside prompts per outside block.
- **After always-on stable** — remove `write` / `edit_mode` activation tools (later phase, not blocking 2–3).

## Codebase observed behavior

- [`libollmchatgtk/ChatView`](../../libollmchatgtk/ChatView.vala) — `renderer.add(chunk)` feeds markdown; sets `renderer.is_streaming` before `add()` for assistant rounds.
- [`liboctools/EditMode/Request`](../../liboctools/EditMode/Request.vala) — `build_perm_question()` for outside writes; `stream_handler.finalize_and_handle_response` applies queue on tool completion.
- [`libollmchat/Tool/BaseTool`](../../libollmchat/Tool/BaseTool.vala) — `active` config default **true**; per-request `tool.active` still used by fence `Stream`.

## Debugging

### Current debug output

- Parser: [`tests/markdown/repro-action-write-block.md`](../../tests/markdown/repro-action-write-block.md).
- Model shape: [`tests/data/always-on-edit-brace-poc/runs/`](../../tests/data/always-on-edit-brace-poc/runs/).

### Debug code added (remove when complete)

None.

## Proposed fix

**Depends on:** [`done/2026-11-30-CLOSED-always-on-write-stream-phase1-parser.md`](done/2026-11-30-CLOSED-always-on-write-stream-phase1-parser.md); markdown attrs + markers: [`done/2026-12-01-CLOSED-action-block-key-value-attributes.md`](done/2026-12-01-CLOSED-action-block-key-value-attributes.md).

**Verify proposed Vala** ([`docs/guide-to-writing-plans.md` Verify proposed Vala](../../docs/guide-to-writing-plans.md#verify-proposed-vala-code)): router slugs read for these fences — `temporary-variables`, `this-prefix`, `method-names-new-methods`, `building-strings-in-loops`, `docblocks`, `gobject-construct-blocks`, `brace-placement`, `try-catch-scope`, `reducing-nesting`, `switch-case`, `glib-namespace-prefix`.

**Method names (hard):** ≤2 words where possible; **no `handle_*`** (`method-names-new-methods`); only methods **named in ### sections** below. **No static factories**. **GObject:** `new Request (tool: this, file_path: path, …)` — standard named-property construction (`gobject-construct-blocks`). In **async**, forbid only brace initializers `new Type () { … }` and **method calls inside** `Object (…)` / initializer values; plain literals and references in `Object (…)` are fine.

**Product model (decided)**

- **Always-on `<<write>>` is the default edit capture path** — every assistant markdown feed; no prior `write` / `edit_mode` tool turn.
- Registry name is **`actions`** (not `action_write_requests`). **Legacy** fence + tool activation is temporary only ([💩 Legacy tools](#user-decisions-required)).

### Streaming contract — preview vs tool

**🔷 User model (2026-12-01)** — one ordered callback stream from the parser; **Render** and **Stream** both subscribe; **Tool**/`Request` apply only on **finished hunks**.

| Step | Parser callback | Preview (`Render` / `RenderSourceView`) | `Stream` capture |
|------|-----------------|----------------------------------------|------------------|
| 1 | `on_action(true, ActionBlock)` | Open frame from `block.tag` / `block.attrs` | Renderer only (optional `open_action` from attrs) |
| 2 | `on_action_marker(true, SEARCH)` | **Change mode → remove** | Renderer only |
| 3 | `on_action_body` × N | Append in remove colour | Parser only — also fills **`ActionBlock.segment_body`** |
| 4 | `on_action_marker(false, SEARCH)` (+ divider ends on same line) | **Change mode → add** | Parser **`changes.add(Change(SEARCH, …))`** |
| 5 | `on_action_body` × N | Append in add colour | Parser only |
| 6 | **`on_action_marker(false, REPLACE)`** | Hunk done (preview neutral) | Parser **`changes.add(Change(REPLACE, …))`** |
| 7 | Repeat 2–6 | Multiple hunks | More rows on **`block.changes`** |
| 8 | `on_action(false, ActionBlock)` | Close frame | **`close_action(block)`** — walk **`block.changes`** → `FileChange` / queue |

- ℹ️ Hooks — **`on_action(is_start, ActionBlock)`**, **`on_action_marker(is_start, kind)`**, **`on_action_body(text)`** (no redundant action string).
- 🔷 **Tool / `Stream`** — **`on_action(false, block)`** only for apply: read **`block.changes`** + **`block.attrs`**. Ignore **`on_action_body`** / **`on_action_marker`** for capture (preview via **`Render`**).
- 🔷 **GTK** — uses **`on_action(true, …)`**, marker **starts**, and **`on_action_body`** for streaming preview.
- 🔷 **`Markdown.Change`** + **`ActionBlock.changes`** — owned in [`libocmarkdown`](../../libocmarkdown/) (attrs bug Phase 2 **#### 2**). **No** capture type in EditMode.

**Architecture**

| Existing type | Role for always-on `<<write>>` |
| ------------- | ------------------------------ |
| [`Request`](../../liboctools/EditMode/Request.vala) | **Remove** `on_stream_chunk`, fence finalize in `on_message_completed`, `defer_stream_monitor`; **replace** `on_message_completed` (Phase 3 permission placeholder); **add** `open_stream`, `on_action_*`. Monitor via `activate_action` only (turn-end, not chunk capture). |
| [`Stream`](../../liboctools/EditMode/Stream.vala) | **`close_action(block)`** maps **`block.changes`** → `FileChange`; preview via **`add_action_text`** only. |
| [`ActionBlock`](../../libocmarkdown/ActionBlock.vala) / [`Change`](../../libocmarkdown/Change.vala) | Parser builds **`changes`** (see attrs bug). |
| [`libocmarkdown`](../../libocmarkdown/) | attrs bug Phase 3 — **`on_action_marker`**, **`on_action_body`**. |
| [`Tool`](../../liboctools/EditMode/Tool.vala) | `actions` property (`request_id` → `Request`); **one new Request per `<<write>>` opener** (multiple blocks per turn, same path allowed). |
| [`Render`](../../libocmarkdowngtk/Render.vala) | `on_action_marker` → preview phase; `on_action_body` → UI + EditMode. |
| [`ChatView`](../../libollmchatgtk/ChatView.vala) | Wire `edit_tool` / `edit_agent`; `clear_actions` on turn end. |

**Always-on (no tool activation)**

- **Remove** agent stream-monitor edit capture (`add_stream_monitor`, `on_stream_chunk`, fence `process_chunk`) — see **Retire old stream handlers** below.
- **Replace** with parser → `Render.on_action_*` → `Request.on_action_*` → `Stream.open_action` / `add_action_text` / `close_action`.

---

### Retire old stream handlers (Phase 2–3 — remove / replace)

Design that is **going away** ([`done/2026-11-28-CLOSED-edit-mode-tool-activation-plan-not-viable.md`](done/2026-11-28-CLOSED-edit-mode-tool-activation-plan-not-viable.md)): tool activates edit mode → LLM streams **markdown fences** in the assistant message → [`Agent.Base.add_stream_monitor`](../../libollmchat/Agent/Base.vala) → [`Request.on_stream_chunk`](../../liboctools/EditMode/Request.vala) → [`Stream.process_chunk`](../../liboctools/EditMode/Stream.vala) (`tool.active` gate) → turn end [`on_message_completed`](../../liboctools/EditMode/Request.vala) / [`finalize_and_handle_response`](../../liboctools/EditMode/Stream.vala).

| Old (remove) | New (replace) |
| ------------- | ---------------- |
| `execute_request()` inline file + `Stream` setup | `yield open_stream()`; tool UI / LLM instruction tail stays only while `write` tool still registered ([💩](#user-decisions-required)) |
| `add_stream_monitor` from legacy `execute_request` (chunk capture) | *(delete)* — parser feeds body, not `stream_chunk` |
| `add_stream_monitor` for action `Request` | **Replace** — register in `activate_action` after `open_stream` (turn-end `on_message_completed` only) |
| `Request.on_stream_chunk` → `process_chunk` | *(delete)* — `Request.on_action_body` → `add_action_text` |
| `on_message_completed` fence finalize (`process_complete_content`, `finalize_and_handle_response`) | *(delete)* — **replace** with Phase 3 permission + drain held applies (see below) |
| `Stream.process_chunk` / fence ``` line scanner | *(delete)* — `try_parse_action` on `close_action` |
| `Stream.process_complete_content` non-stream fallback | *(delete)* — always-on is streaming parser chunks |
| `Request.defer_stream_monitor` | *(delete)* with stream monitor |
| `Tool.activate_request` + `active_requests` for capture | `Tool.actions` + `activate_action` for capture ([💩](#user-decisions-required) may keep tool **registration** without monitor path) |

Proposals use **`##### Remove`** / **`##### Replace`** under each file (same pattern as Phase 1 bug). **Land order:** wire `actions` + remove legacy handlers in one PR so half-old/half-new capture cannot run.

---

### Phase 2 — GTK preview + capture + apply

**Goal**

- Streamed **SourceView** frame for `write` actions; red/green preview; complete blocks → `FileChange` queue; apply when possible else hold until permission / turn end.

**Pass**

- In-app stream of phase-4 harness excerpt shows coloured hunks and updates project file after close (in-project).
- Unit/offline: feed repro through parser → `ActionBlock.changes` count/kinds + `Stream.close_action(block)` → `FileChange` count **after** attrs bug Phase 2 **`attrs.get("file")`**.

#### 1. `liboctools/EditMode/Request.vala` — remove monitor path; `on_action_*` → `stream_handler`

**Why:** Retire stream-monitor capture; same delegate shape as deleted `on_stream_chunk`.

**Where:** delete overrides listed in **Remove**; add methods where noted.

**Depends on:** [`done/2026-12-01-CLOSED-action-block-key-value-attributes.md`](done/2026-12-01-CLOSED-action-block-key-value-attributes.md) (`on_action` / `on_action_marker` / `on_action_body` + `ActionBlock.changes`).

**Named methods:** `open_stream`, `on_action`, `on_action_body`, `on_action_marker`; **replace** `on_message_completed` (keep override).

##### Remove

- Entire `defer_stream_monitor` override (legacy `execute_request` ordering only).
- Entire `on_stream_chunk` override (was only `stream_handler.process_chunk`).
- **From `on_message_completed` only:** `process_complete_content`, `add_linebreak` tail finalize, `finalize_and_handle_response`, fence-era debug paths — **not** the override itself.
- In `reply_with_errors`: `remove_stream_monitor` when no monitor registered (actions still unregister on completion).

```vala
		public override bool defer_stream_monitor {
			get { return true; }
		}

		public override void on_stream_chunk(string new_text, bool is_thinking, OLLMchat.Response.Chat response)
		{
			this.stream_handler.process_chunk(new_text, is_thinking);
		}
```

##### Replace (`on_message_completed` — turn-end hook; Phase 3 permission flow placeholder)

[`Agent.Base.add_stream_monitor`](../../libollmchat/Agent/Base.vala) still connects `message_completed` → this method for action `Request`s registered in `activate_action`. **No** fence finalize.

```vala
		public override void on_message_completed(OLLMchat.Response.Chat response)
		{
			if (!response.done) {
				return;
			}
			if (this.agent == null || this.stream_handler == null) {
				return;
			}
			var edit_tool = (Tool) this.tool;
			if (!edit_tool.actions.has_key(this.request_id)) {
				return;
			}
			this.message_completed = true;
			this.chat_response = response;
			// Phase 3 placeholder — permission flow (build_perm_question + provider) + drain held applies:
			// if (this.build_perm_question()) {
			//     var permission_provider = this.agent.get_permission_provider();
			//     if (!(yield permission_provider.request(this))) {
			//         this.agent.remove_stream_monitor(this.request_id);
			//         return;
			//     }
			// }
			// yield stream_handler.drain_action_queue(); // land: inline queue resume (no new helper)
			this.agent.remove_stream_monitor(this.request_id);
		}
```

**Land time:** implement commented block (Phase 3); keep permission logic here **and/or** align with `process_next_change` gate in Phase 3 ### 1.

##### Replace (`execute_request` — drop duplicate stream setup + stream monitor; keep tool return text only if [💩](#user-decisions-required) keeps registration)

**Remove** lines that create `Stream`, buffer, and register monitor (~`fetch_file` through `add_stream_monitor`). **Replace** with:

```vala
			yield this.open_stream();
			// … existing to_summary / UI message / llm_message / activate_request only if legacy tool still offered …
```

**Remove** from `execute_request`:

```vala
			if (project_manager.active_project != null) {
				this.file = yield project_manager.active_project.fetch_file(
					this.normalized_path
				);
			}
			if (this.file == null) {
				this.file = new OLLMfiles.File.new_fake(project_manager, this.normalized_path);
			}
			this.stream_handler = new Stream(this, this.file);
			this.file.manager.buffer_provider.create_buffer(this.file);
			this.creating_file = (yield this.file.exists()) != GLib.FileType.REGULAR;
			if (this.creating_file) {
				yield this.file.buffer.clear();
			} else if (!(yield this.file.read())) {
				throw new GLib.IOError.FAILED(
					"Failed to read file: " + this.normalized_path);
			}
```

```vala
			this.agent.add_stream_monitor(this.request_id, this);
```

##### Add (`open_stream` — file + buffer + `Stream`; moved out of `execute_request`)

```vala
		internal async void open_stream() throws GLib.Error
		{
			if (this.file_path == "") {
				throw new GLib.IOError.INVALID_ARGUMENT("file_path is required");
			}
			this.normalized_path = this.normalize_file_path(this.file_path);
			var project_manager = ((Tool) this.tool).project_manager;
			if (project_manager == null) {
				throw new GLib.IOError.FAILED("ProjectManager is not available");
			}
			if (project_manager.active_project != null) {
				this.file = yield project_manager.active_project.fetch_file(this.normalized_path);
			}
			if (this.file == null) {
				this.file = new OLLMfiles.File.new_fake(project_manager, this.normalized_path);
			}
			this.stream_handler = new Stream(this, this.file);
			this.file.manager.buffer_provider.create_buffer(this.file);
			this.creating_file = (yield this.file.exists()) != GLib.FileType.REGULAR;
			if (this.creating_file) {
				yield this.file.buffer.clear();
			} else if (!(yield this.file.read())) {
				throw new GLib.IOError.FAILED(
					"Failed to read file: " + this.normalized_path);
			}
		}
```

##### Add

```vala
		public void on_action_body(string text)
		{
			if (this.stream_handler == null) {
				return;
			}
			this.stream_handler.add_action_text(text);
		}

		public void on_action_marker(
			bool is_start,
			Markdown.ActionKind kind)
		{
			// Capture ignores markers — parser already recorded `block.changes`.
		}

		public void on_action(
			bool is_start,
			Markdown.ActionBlock block)
		{
			if (block.tag != "write" || this.stream_handler == null) {
				return;
			}
			if (is_start) {
				// Renderer opens UI; Stream file from block.attrs when wired.
				return;
			}
			this.stream_handler.close_action.begin(block);
		}
```

#### 2. `liboctools/EditMode/Tool.vala` — `actions` + `activate_action`

**Why:** Capture registry off `active_requests` / stream-monitored tool turns.

**Where:** fields after `active_requests`; methods before `activate_request`.

**Depends on:** ### 1, attrs bug Phase 1 interim.

**Named methods:** `activate_action`, `clear_actions`.

##### Remove (with stream-monitor retirement)

- In `activate_request`: `remove_stream_monitor` on superseded requests (no monitors left).
- `execute_request` → `activate_request(this)` + `active_requests` **for edit capture** — **remove** when tool is display-only; always-on capture uses `actions` only.

##### Add

```vala
		/**
		 * One EditMode Request per <<write>> block this assistant turn (value).
		 * Key is Request.request_id — same file may have several blocks per turn.
		 */
		internal Gee.HashMap<int, Request> actions {
			get; private set; default = new Gee.HashMap<int, Request>();
		}

		public async Request activate_action (
			string action,
			Gee.HashMap<string, string> attrs,
			OLLMchat.Agent.Interface agent)
		throws GLib.Error
		{
			if (action != "write") {
				throw new GLib.IOError.INVALID_ARGUMENT(
					"unsupported action: " + action);
			}
			if (!attrs.has_key("file") || attrs.get("file") == "") {
				throw new GLib.IOError.INVALID_ARGUMENT("file attribute is required");
			}
			var file_path = attrs.get("file");
			var req = new Request (
				tool: this,
				agent: agent,
				file_path: file_path,
				edit_mode: "complete_file"
			);
			req.normalized_path = req.normalize_file_path(file_path);
			yield req.open_stream();
			req.agent.add_stream_monitor(req.request_id, req);
			this.actions[req.request_id] = req;
			return req;
		}

		public void clear_actions()
		{
			this.actions.clear();
		}
```

(No `add_stream_monitor`, no fence activation UI — parser/renderer drive capture.)

#### 3. `liboctools/EditMode/Stream.vala` — fence removal; preview text; `close_action(block)`

**Why:** Apply reads **`Markdown.Change`** rows from **`ActionBlock.changes`** — parser owns capture; **`Stream`** only maps to **`FileChange`**.

**Where:** remove methods in **Remove**; add fields/methods below.

**Depends on:** ### 1, attrs bug Phase 2 **`ActionBlock.changes`**.

**Named methods:** `open_action`, `add_action_text`, `close_action`, `try_parse_action` (private).

##### Remove

- `process_chunk` (entire method — `tool.active` gate and chunk splitting).
- `process_complete_content` (non-stream fallback for monitored requests).
- Fence-only plumbing that exists only for ``` capture: keep `try_parse_code_block_opener`, `add_linebreak` ``` branches, and related `current_line` fence state **only if** [💩](#user-decisions-required) keeps dual-run; **otherwise delete** those paths and rely on `try_parse_action` only (preferred).

```vala
		public void process_chunk(string new_text, bool is_thinking)
		{
			if (is_thinking || new_text.length == 0) {
				return;
			}
			if (!this.request.tool.active) {
				return;
			}
			// … split on \n → add_text / add_linebreak …
		}

		public void process_complete_content(string content)
		{
			// …
		}
```

##### Replace (`finalize_and_handle_response`)

**Remove** `finalize_and_handle_response` from action `on_message_completed`. **Replace:** apply from `close_action`; turn-end permission from **replaced** `Request.on_message_completed` (Phase 3). Shrink or delete `finalize_and_handle_response` when fence path is gone.

##### Add

```vala
		private bool action_open = false;

		public void open_action()
		{
			this.action_open = true;
		}

		public void add_action_text(string text)
		{
			if (!this.action_open) {
				return;
			}
			// Land: optional preview buffer only — not used for apply.
		}

		public async void close_action(Markdown.ActionBlock block)
		{
			if (!this.action_open) {
				return;
			}
			this.action_open = false;
			if (block.changes.is_empty) {
				return;
			}
			if (!this.try_parse_action(block.changes)) {
				return;
			}
			foreach (var change in this.changes) {
				if (!change.completed && change.ast_path != "") {
					this.pending_changes.offer(change);
				}
			}
			if (!this.processing_change && this.pending_changes.size > 0) {
				this.process_next_change.begin();
			}
			yield this.apply_line_based_changes();
			if (!this.processing_change && this.pending_changes.size == 0) {
				this.request.message_completed = true;
			}
		}
```

##### Add (`try_parse_action` — private; parallels `try_parse_code_block_opener`)

```vala
		private bool try_parse_action(
			Gee.ArrayList<Markdown.Change> action_changes)
		{
			// Land: walk parser `action_changes` → `FileChange` on `this.file`
			return this.changes.size > 0 || this.pending_changes.size > 0;
		}
```

**Land:** **`DIVIDER`** rows usually have empty **`body`**; pair SEARCH+REPLACE rows per hunk when building apply.

#### 4. `libocmarkdowngtk/Render.vala` — forward tag + attrs map to EditMode

**Why:** Forward **tag + attrs map** from markdown callback (populated after attrs bug Phase 2).

**Where:** fields near `is_streaming`; overrides after `on_code_text`.

**Depends on:** ### 2, ### 3, [`done/2026-12-01-CLOSED-action-block-key-value-attributes.md`](done/2026-12-01-CLOSED-action-block-key-value-attributes.md).

##### Add

```vala
		public OLLMtools.EditMode.Tool? edit_tool { get; set; }
		public OLLMchat.Agent.Interface? edit_agent { get; set; }
		private OLLMtools.EditMode.Request? action_request = null;
		private RenderSourceView? action_childview = null;

		public override void on_action_block(
			bool is_start,
			string action,
			Gee.HashMap<string, string> attrs)
		{
			if (this.edit_tool == null || this.edit_agent == null) {
				return;
			}
			if (!is_start) {
				if (this.action_childview != null) {
					this.action_childview.end_code_block();
					this.action_childview = null;
				}
				this.action_request?.on_action_block(false, action, attrs);
				this.action_request = null;
				return;
			}
			if (action != "write" || !attrs.has_key("file") || attrs.get("file") == "") {
				return;
			}
			var lang = "plain";
			var file_base = GLib.Path.get_basename(attrs.get("file"));
			var dot = file_base.last_index_of(".");
			if (dot >= 0) {
				lang = file_base.substring(dot + 1);
			}
			// Land: deferred async — yield edit_tool.activate_action(action, attrs, edit_agent)
			this.action_childview = new RenderSourceView(
				this,
				lang,
				this.is_streaming,
				true);
			this.source_view_handlers.add(this.action_childview);
			this.create_textview();
			// assign this.action_request; then action_request.on_action_block(true, action, attrs);
		}

		public override void on_action(
			bool is_start,
			Markdown.ActionBlock block)
		{
			if (block.tag != "write") {
				return;
			}
			if (is_start) {
				// Land: frame + SourceView from block.attrs (see activate_action).
				this.action_request?.on_action(true, block);
				return;
			}
			this.action_request?.on_action(false, block);
		}

		public override void on_action_marker(
			bool is_start,
			Markdown.ActionKind kind)
		{
			if (this.action_childview == null) {
				return;
			}
			this.action_request?.on_action_marker(is_start, kind);
			// Land: preview diff tag when is_start (SEARCH/REPLACE segment).
		}

		public override void on_action_body(string text)
		{
			if (this.action_childview == null) {
				return;
			}
			this.action_request?.on_action_body(text);
			this.action_childview.add_code_text(text);
		}
```

**Contract:** **`activate_action(action, attrs, agent)`** — new `Request` per opener; hunk boundaries via **`on_action_marker(is_start, …)`**.

#### 5. `libocmarkdowngtk/RenderSourceView.vala` — diff preview via constructor + markers

**Why:** Match [`ChangeView`](../../liboccoder/ChangeView.vala) colours; **parser** owns marker detection.

**Where:** constructor + `add_code_text` (body only); preview phase set from **`Render.on_action_marker`** (`is_start == true`).

**Depends on:** ### 4, attrs bug Phase 3.

**Named API:** extend constructor; field **`preview_tag`** set from `Render.on_action_marker` before `add_code_text`.

##### Replace constructor

```vala
		public RenderSourceView(
			Render renderer,
			string language_id,
			bool is_streaming,
			bool action_preview = false)
```

##### Add (fields; diff tags created in constructor body when `action_preview`)

```vala
		private bool action_preview = false;
		private Gtk.TextTag? diff_add_tag;
		private Gtk.TextTag? diff_remove_tag;
		private int action_kind = 0;
```

##### Add (end of constructor body when `action_preview`)

```vala
			this.action_preview = action_preview;
			if (!action_preview) {
				return;
			}
			this.diff_add_tag = new Gtk.TextTag("diff-add") {
				paragraph_background_rgba = Gdk.RGBA() {
					red = 0.75f, green = 0.95f, blue = 0.75f, alpha = 1.0f
				}
			};
			this.diff_remove_tag = new Gtk.TextTag("diff-remove") {
				paragraph_background_rgba = Gdk.RGBA() {
					red = 0.95f, green = 0.75f, blue = 0.75f, alpha = 1.0f
				}
			};
			this.source_buffer.tag_table.add(this.diff_add_tag);
			this.source_buffer.tag_table.add(this.diff_remove_tag);
```

##### Replace (remove SEARCH/REPLACE sniffing from `add_code_text`)

- **Remove** marker detection in `RenderSourceView` — parent passes current diff tag after `on_action_marker(true, …)`.
- **Add** field `Gtk.TextTag? preview_tag` set by `Render` on marker; `add_code_text` applies `this.preview_tag` when `action_preview`.

#### 6. `libollmchatgtk/ChatView.vala` — wire `edit_tool` + turn cleanup

**Why:** Always-on for every assistant markdown feed; `actions` on `EditMode.Tool`.

**Where:** `initialize_assistant_message` / turn finalize.

**Depends on:** ### 2, ### 4.

##### Add

```vala
		// Before renderer.add() for assistant round:
		this.renderer.edit_tool = this.get_edit_mode_tool();
		this.renderer.edit_agent = this.agent;

		// On turn end / finalize_assistant_message:
		this.renderer.edit_tool?.clear_actions();
		this.renderer.edit_tool = null;
		this.renderer.edit_agent = null;
```

---

### Phase 3 — Permissions on always-on `<<write>>`

**Goal**

- Outside-project WRITE prompt per block/turn using [`Request.build_perm_question()`](../../liboctools/EditMode/Request.vala).
- **Turn-end:** [`Request.on_message_completed`](../../liboctools/EditMode/Request.vala) runs existing **permission flow** (`build_perm_question` + [`ChatPermission.Provider`](../../libollmchat/ChatPermission/Provider.vala)) and drains held applies (placeholder in Phase 2 ### 1).

**Pass**

- Outside-project block: no bytes written until user allows; in-project: no prompt.
- Assistant turn `response.done` → `on_message_completed` fires for action requests still in `Tool.actions`.

#### 1. `liboctools/EditMode/Request.vala` — implement `on_message_completed` placeholder

**Why:** [`Agent.Base`](../../libollmchat/Agent/Base.vala) only delivers turn-end via `add_stream_monitor` → `on_message_completed`.

**Where:** replace commented stub in Phase 2 ### 1 `on_message_completed` fence.

**Depends on:** Phase 2 `activate_action` registers monitor.

##### Replace (uncomment / implement stub)

- `build_perm_question()` → `permission_provider.request(this)` when outside project.
- Resume `stream_handler` queue for changes held when permission was pending (inline in override).

#### 2. `liboctools/EditMode/Stream.vala` — permission before `apply_change`

**Why:** Reuse [`Request.build_perm_question()`](../../liboctools/EditMode/Request.vala) and [`RequestBase.execute`](../../libollmchat/Tool/RequestBase.vala) provider flow — **inline in `process_next_change`**, no new methods.

**Where:** `process_next_change` — before `yield change.apply_change`.

**Depends on:** Phase 2 ### 3 (`Stream`), Phase 3 ### 1 (may consolidate permission into `on_message_completed` only — land one path).

##### Add

```vala
			var edit_tool = (Tool) this.request.tool;
			if (
				edit_tool.actions.has_key(this.request.request_id)
				&& this.request.build_perm_question()
			) {
				var permission_provider = this.request.agent.get_permission_provider();
				if (!(yield permission_provider.request(this.request))) {
					this.pending_changes.offer(change);
					this.processing_change = false;
					return;
				}
			}
```

---

### Later (after Phase 2–3 stable)

- Delete `write` / `edit_mode` tool registration and remaining `execute_request` LLM fence instructions (`INSTRUCTIONS_WRITE_STREAMING`, `CODE_BLOCK_REQUIREMENT_*`).
- Delete `Stream.try_parse_code_block_opener` and ``` fence state if dual-run ended.
- GTK optional chrome (distinct frame title vs fence).
- Document model round-trip for `ACTION_BLOCK` in [`libocmarkdown/document/Render.vala`](../../libocmarkdown/document/Render.vala).
- Phase 8 XML harness from archived design report.

## LLM

- ℹ️ **2026-11-30** — Split from [`done/2026-11-30-CLOSED-always-on-write-stream-phase1-parser.md`](done/2026-11-30-CLOSED-always-on-write-stream-phase1-parser.md); Phase 1 archived ✅.
- ℹ️ Phase 2 scope expanded per user: **SourceView + diff colours**, not silent capture only.
- ℹ️ Preview colours align with [`OLLMcoder.ChangeView`](../../liboccoder/ChangeView.vala) `diff-add` / `diff-remove` RGBA values.
- ℹ️ Design report: [`done/2026-11-28-CLOSED-edit-mode-tool-activation-plan-not-viable.md`](done/2026-11-28-CLOSED-edit-mode-tool-activation-plan-not-viable.md).
- ℹ️ **2026-11-30** — User: **no new capture class**; extend `Stream` + `Request` + `Tool` registry; proposal fences revised to match `activate_request` / `on_stream_chunk` / coding standards (no static factories, no gratuitous helpers).
- ℹ️ **2026-11-30** — Proposals add **Remove/Replace** for legacy stream-monitor + fence handlers (`on_stream_chunk`, `process_chunk`, `add_stream_monitor`, etc.).
- ℹ️ **2026-11-30** — Markdown attrs split to [`done/2026-12-01-CLOSED-action-block-key-value-attributes.md`](done/2026-12-01-CLOSED-action-block-key-value-attributes.md); capture doc stays EditMode/GTK only.
- ℹ️ **2026-11-30** — `actions` keyed by `request_id`; permission **flow** not dialogue; Aider markers via parser marker start/end (attrs bug Phase 3).
- 🔷 **2026-12-01** — Tool apply from **`ActionBlock.changes`** (`Markdown.Change` in parser); EditMode only maps to **`FileChange`** on block close.
- ℹ️ Proposals only — **await approval** before product Vala land (stop point **B**).