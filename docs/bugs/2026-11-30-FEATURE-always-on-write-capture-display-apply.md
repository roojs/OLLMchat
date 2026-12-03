# Always-on `<<write>>` — chat preview, capture, apply, permissions

**Status:** ✔️

## User decisions required

- 💩 **Where capture lives** — later phase, not inside the chat preview. Preview does not call [`Request`](../../liboctools/EditMode/Request.vala), [`Stream`](../../liboctools/EditMode/Stream.vala), or [`Tool`](../../liboctools/EditMode/Tool.vala). Earlier recommendation still stands for that later phase: no new capture class (user 2026-11-30).
- 💩 **Apply timing** — when capture exists: apply on **`<</write>>` close** vs hold the file write until allow. The permission **prompt** is not part of this choice (see **Permissions**).
- 💩 **Legacy `write` / `edit_mode` tools** — whether the tool schema stays registered for old agents. Not part of the GTK preview phase. Fence `process_chunk` stays until a capture phase removes it.
- 💩 **Invalid action markdown** — [`2026-12-01-FEATURE-action-block-invalid-markdown.md`](2026-12-01-FEATURE-action-block-invalid-markdown.md): optional; preview can ship on the happy path first.

## User reported

- 🔷 Split Phase 1 parser work into its own archived bug; **Phase 2 + Phase 3** get a fresh tracker with **proposed code** before implementation.
- 🔷 Phase 2 is **not** capture-only — show `<<write>>` in chat as a **code frame + `SourceView`**, streaming body with **green / red** like the code editor (`diff-add` / `diff-remove` in [`ChangeView`](../../liboccoder/ChangeView.vala)).
- 🔷 **SEARCH/REPLACE** sections: removed lines **red**, added lines **green**; **parser** emits marker lines as events so **both** GTK preview and **`Stream`** see hunks (not duplicated regex in renderer + tool).
- 🔷 Edit capture should be **always on** — today [`Stream.process_chunk`](../../liboctools/EditMode/Stream.vala) bails when `request.tool.active` is false; replace with a path that does **not** require `write` / `edit_mode` activation.
- 🔷 **Store** completed blocks; **apply on close** when allowed; **hold** when permission or project state blocks apply.
- 🔷 **Two consumers of the same parser stream** — **preview** sees markers + body chunks; **`ActionBlock.changes`** is built in the **parser** (`Markdown.Change`); **`Stream`** reads it on **`on_action(false, block)`** only.
- 🔷 Permission runs as soon as a permission-required entry is detected.
- 🔷 It does not wait until the assistant message is completed.
- 🔷 `on_message_completed` is the wrong place for that prompt.
- 🔷 Chat preview and the edit tool are separate.
- 🔷 Do the GTK preview first.
- 🔷 Replaced lines use the code editor’s red background. Added lines use the green background.
- 🔷 Unchanged context before the hunk and after it stays white.
- 🔷 After the GTK preview is implemented, run it through the test markdown renderer and check that display.

## Success scenario

- Assistant streams `<<write file="…">>…<</write>>` without a prior `write` / `edit_mode` tool turn.
- Chat shows a **frame + SourceView** for each block; SEARCH body lines use **remove** colouring; REPLACE body lines use **add** colouring (same tones as editor diff tags).
- On **`<</write>>`**, client parses whole-file or Aider hunks → `FileChange`(s); **in-project** paths apply through existing diff-review / RPC (no new UX).
- **Outside-project** paths: **one allow/reject WRITE question per block**, as soon as that entry is detected; reject drops that block; allow then applies. Not at message end.
- Harness corpus from [`tests/data/always-on-edit-brace-poc/runs/`](../../tests/data/always-on-edit-brace-poc/runs/) applies to temp files with same diffs as today’s fence path (offline test before live agent).

## Current behavior

- **Parser (in tree)** — [`done/2026-12-01-CLOSED-action-block-key-value-attributes.md`](done/2026-12-01-CLOSED-action-block-key-value-attributes.md)
  - [`RenderBase`](../../libocmarkdown/RenderBase.vala) — `on_action(is_start, ActionBlock)`, `on_action_marker(is_start, ActionKind)`, `on_action_body(text)`.
  - [`ActionBlock`](../../libocmarkdown/ActionBlock.vala) — `tag`, `attrs`, `segment_body`, `changes`; marker ends append [`Change`](../../libocmarkdown/Change.vala).
  - [`Parser.do_block`](../../libocmarkdown/Parser.vala) — `ACTION_BLOCK` calls `on_action`.
  - [`DummyRenderer`](../../libocmarkdown/DummyRenderer.vala) traces those callbacks.
- **Chat UI (✔️ Phase 2 preview)**
  - [`MarkdownGtk.Render`](../../libocmarkdowngtk/Render.vala) — `on_action` / `on_action_marker` / `on_action_body` for `write` blocks.
  - [`RenderSourceView`](../../libocmarkdowngtk/RenderSourceView.vala) — `action_preview` frame with `diff-add` / `diff-remove` tags.
  - Capture / apply still not wired.
- **Capture / apply (legacy fence path still live)**
  - [`EditMode.Stream.process_chunk`](../../liboctools/EditMode/Stream.vala) line-scans markdown fences.
  - Gated on `request.tool.active`.
  - [`Request.on_stream_chunk`](../../liboctools/EditMode/Request.vala) and fence finalize in [`on_message_completed`](../../liboctools/EditMode/Request.vala) are still the live path.
  - No `Tool.actions`, `activate_action`, `open_stream`, or `close_action`.
- **Diff colours (editor only)**
  - [`OLLMcoder.ChangeView`](../../liboccoder/ChangeView.vala) registers `diff-add` (green paragraph bg) and `diff-remove` (red paragraph bg) on `GtkSource.Buffer`.

## Permissions

Capture phase only. The GTK preview does not ask for permission and does not write files.

- **When** — as soon as a permission-required entry is detected, while that block is still streaming.
- **Inside active project** — no WRITE chat prompt; apply via existing diff-review / RPC.
- **Outside active project** — one `ChatPermission.Operation.WRITE` per outside `<<write>>` block; allow/reject only; reject drops that block only.
- **Several blocks per turn** — in-project silent each; outside prompts per outside block, each when that block is detected.
- **After always-on stable** — remove `write` / `edit_mode` activation tools (later, not part of the preview).

## Codebase observed behavior

- [`libollmchatgtk/ChatView`](../../libollmchatgtk/ChatView.vala) — `renderer.add(chunk)` feeds markdown; sets `renderer.is_streaming` before `add()` for assistant rounds.
- [`liboctools/EditMode/Request`](../../liboctools/EditMode/Request.vala) — `build_perm_question()` for outside writes; `stream_handler.finalize_and_handle_response` applies queue on tool completion.
- [`libollmchat/Tool/BaseTool`](../../libollmchat/Tool/BaseTool.vala) — `active` config default **true**; per-request `tool.active` still used by fence `Stream`.

## Debugging

### Current debug output

- Parser trace: [`tests/markdown/repro-action-write-block.md`](../../tests/markdown/repro-action-write-block.md) via `oc-markdown-test`.
- Display check (after Phase 2 lands): [`tests/markdown/repro-action-write-context.md`](../../tests/markdown/repro-action-write-context.md) via `oc-test-gtkmd`.
- Model shape: [`tests/data/always-on-edit-brace-poc/runs/`](../../tests/data/always-on-edit-brace-poc/runs/).

### Debug code added (remove when complete)

None.

## Proposed fix

**Depends on:** [`done/2026-11-30-CLOSED-always-on-write-stream-phase1-parser.md`](done/2026-11-30-CLOSED-always-on-write-stream-phase1-parser.md); markdown attrs + markers: [`done/2026-12-01-CLOSED-action-block-key-value-attributes.md`](done/2026-12-01-CLOSED-action-block-key-value-attributes.md).

**Verify proposed Vala** ([`docs/guide-to-writing-plans.md` Verify proposed Vala](../../docs/guide-to-writing-plans.md#verify-proposed-vala-code)): router slugs read for these fences — `temporary-variables`, `this-prefix`, `method-names-new-methods`, `building-strings-in-loops`, `docblocks`, `gobject-construct-blocks`, `brace-placement`, `try-catch-scope`, `reducing-nesting`, `switch-case`, `glib-namespace-prefix`.

**Method names (hard):** Phase 2 adds no new methods. Overrides are the existing `on_action`, `on_action_marker`, and `on_action_body`. `preview_kind` is a property.

**Product model (decided)**

- **GTK preview and edit capture are separate.** Preview does not construct a `Request`, touch `Stream`, or register a tool.
- **Next work is the chat frame only** — `<<write>>` renders as a code frame + `SourceView`, with SEARCH lines red and REPLACE lines green.
- **Permission, when capture exists,** runs as soon as a permission-required entry is detected during the stream.
- **Always-on `<<write>>` remains the intended capture path** for a later phase — no prior `write` / `edit_mode` tool turn. Registry name **`actions`** stays the earlier name for that phase ([💩 Where capture lives](#user-decisions-required)).

### ✔️ Streaming contract — parser callbacks (preview is next; capture is later)

**🔷 User model (2026-12-01)** — one ordered callback stream from the parser. Preview and capture are two consumers. They are not wired to each other.

Parser column is **✔️** in [`libocmarkdown`](../../libocmarkdown/). The preview column is **Phase 2** (GTK only). The capture column is a later phase and is not called from `Render`.

| Step | Parser callback | Preview (`Render` / `RenderSourceView`) | Capture (later, not GTK) |
|------|-----------------|----------------------------------------|------------------|
| 1 | ✔️ `on_action(true, ActionBlock)` | Open frame from `block.tag` / `block.attrs` | Read `block.attrs` when that phase exists |
| 2 | ✔️ `on_action_marker(true, SEARCH)` | **Change mode → remove** | Parser only |
| 3 | ✔️ `on_action_body` × N | Append in remove colour | ✔️ Parser fills **`ActionBlock.segment_body`** |
| 4 | ✔️ `on_action_marker(false, SEARCH)` (+ divider on the same line) | **Change mode → add** | ✔️ Parser **`changes.add(Change(SEARCH, …))`** then **`DIVIDER`** |
| 5 | ✔️ `on_action_body` × N | Append in add colour | ✔️ Parser only (`segment_body`) |
| 6 | ✔️ **`on_action_marker(false, REPLACE)`** | Hunk done (preview neutral) | ✔️ Parser **`changes.add(Change(REPLACE, …))`** |
| 7 | ✔️ Repeat 2–6 | Multiple hunks | ✔️ More rows on **`block.changes`** |
| 8 | ✔️ `on_action(false, ActionBlock)` | Close frame | Later phase reads **`block.changes`** |

- ✔️ Hooks — **`on_action(is_start, ActionBlock)`**, **`on_action_marker(is_start, kind)`**, **`on_action_body(text)`** on [`RenderBase`](../../libocmarkdown/RenderBase.vala). [`MarkdownGtk.Render`](../../libocmarkdowngtk/Render.vala) already subclasses that type. No `ChatView` tool wiring.
- ✔️ **`Markdown.Change`** + **`ActionBlock.changes`** — owned in [`libocmarkdown`](../../libocmarkdown/). Preview does not read `changes`.
- **Colour rules for the preview** — same tags as [`ChangeView`](../../liboccoder/ChangeView.vala): `diff-remove` red, `diff-add` green. No tag means the normal source-view background.
  - Body before the first `<<<<<<< SEARCH` stays uncoloured. That is the leading context.
  - `on_action_marker(true, SEARCH)` → the old lines (the ones being replaced) are red.
  - `on_action_marker(false, SEARCH)` → the added lines are green. The divider events on that same line do not change the colour.
  - `on_action_marker(false, REPLACE)` → body after `>>>>>>> REPLACE` is uncoloured. That is the trailing context.
  - A whole-file body with no markers stays uncoloured.
  - Lines repeated inside both the SEARCH segment and the add segment are still fully red on the old side and fully green on the add side. The preview does not compare the two sides line by line.

**Phase 2 architecture**

| Existing type | In tree | Role |
| ------------- | ------ | ---- |
| [`ActionBlock`](../../libocmarkdown/ActionBlock.vala) / [`Change`](../../libocmarkdown/Change.vala) | ✔️ | Parser state. Preview reads `tag` and `attrs` only. |
| [`RenderBase`](../../libocmarkdown/RenderBase.vala) | ✔️ | Callbacks above. |
| [`Render`](../../libocmarkdowngtk/Render.vala) | | Open and close one action frame. Set `preview_kind` from markers. Append body text. |
| [`RenderSourceView`](../../libocmarkdowngtk/RenderSourceView.vala) | | Same frame as a code block, plus `diff-add` / `diff-remove` while `preview_kind` is set. |

---

### ✔️ Phase 2 — GTK preview

**Goal**

- Streamed **SourceView** frame for each `<<write>>` block.
- SEARCH body red, REPLACE body green, same tones as [`ChangeView`](../../liboccoder/ChangeView.vala).
- No file writes, no permission prompt, no `EditMode` types.

**Pass**

- An assistant message that contains `<<write file="…">>` shows a frame titled with that path while the body streams.
- Old lines under `<<<<<<< SEARCH` are red (`diff-remove`). Added lines under `=======` are green (`diff-add`).
- Lines before `<<<<<<< SEARCH` and lines after `>>>>>>> REPLACE` have no diff colour.
- A whole-file block (no markers) shows the body with no diff colour.
- Closing `<</write>>` ends the frame the same way a code fence ends.
- After the code is in the tree, check that window with [`oc-test-gtkmd`](../../examples/oc-test-gtkmd.vala) on [`tests/markdown/repro-action-write-context.md`](../../tests/markdown/repro-action-write-context.md):

```text
build/examples/oc-test-gtkmd --stream 0 tests/markdown/repro-action-write-context.md
```

- [`oc-markdown-test`](../../examples/oc-markdown-test.vala) prints the callback trace only. It does not show red, green, or white.

#### 1. `libocmarkdowngtk/Render.vala` — action frame, no edit tool

**Why:** Chat already feeds this renderer. `on_action*` are empty on the base class, so a `<<write>>` block is invisible today.

**Where:** field next to `childview`. Overrides after `on_code_text`.

**Depends on:** ✔️ parser callbacks.

##### Add

Field on `Render`, directly after `childview`.

```vala
		private RenderSourceView? action_view = null;
```

##### Add

Overrides after `on_code_text`. Display only.

```vala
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
			this.action_view = new RenderSourceView(
				this,
				info,
				this.is_streaming,
				true);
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
```

#### 2. `libocmarkdowngtk/RenderSourceView.vala` — diff colours on the action frame

**Why:** Reuse the code-block frame. Paint body text with the same `diff-add` / `diff-remove` colours as [`ChangeView`](../../liboccoder/ChangeView.vala). The buffer is created in `body_widgets`, so the tags are created there, not in the constructor.

**Where:** fields next to `has_content`; constructor signature and the line after `this.renderer = renderer`; `body_widgets` after `implicit_trailing_newline = false`; `add_code_text` insert.

**Depends on:** #### 1.

##### Add

Fields next to `has_content`.

```vala
		private bool action_preview = false;
		public Markdown.ActionKind? preview_kind { get; set; default = null; }
		private Gtk.TextTag? diff_add_tag = null;
		private Gtk.TextTag? diff_remove_tag = null;
```

##### Remove

Constructor signature. Existing call sites keep the three-argument form via the default on the new parameter.

```vala
		public RenderSourceView(Render renderer, string language_id, bool is_streaming)
```

##### Replace with

Same constructor, plus `action_preview`.

```vala
		public RenderSourceView(
			Render renderer,
			string language_id,
			bool is_streaming,
			bool action_preview = false)
```

##### Add

First line of the constructor body, after `this.renderer = renderer`.

```vala
			this.action_preview = action_preview;
```

##### Add

In `body_widgets`, immediately after `this.source_buffer.implicit_trailing_newline = false`.

```vala
			if (this.action_preview) {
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
			}
```

##### Remove

In `add_code_text`, the untagged insert after `get_end_iter`.

```vala
			Gtk.TextIter end_iter;
			this.source_buffer.get_end_iter(out end_iter);
			this.source_buffer.insert(ref end_iter, text, -1);
```

##### Replace with

Same insert, then paint that range when `preview_kind` is SEARCH or REPLACE.

```vala
			Gtk.TextIter end_iter;
			this.source_buffer.get_end_iter(out end_iter);
			var start_off = end_iter.get_offset();
			this.source_buffer.insert(ref end_iter, text, -1);
			if (this.action_preview && this.preview_kind == Markdown.ActionKind.SEARCH) {
				Gtk.TextIter tag_start;
				this.source_buffer.get_iter_at_offset(out tag_start, start_off);
				this.source_buffer.apply_tag(this.diff_remove_tag, tag_start, end_iter);
			}
			if (this.action_preview && this.preview_kind == Markdown.ActionKind.REPLACE) {
				Gtk.TextIter tag_start;
				this.source_buffer.get_iter_at_offset(out tag_start, start_off);
				this.source_buffer.apply_tag(this.diff_add_tag, tag_start, end_iter);
			}
```

---

### Later — capture, apply, permissions

Not part of Phase 2. No fences until that phase is written on its own.

- Preview stays ignorant of `EditMode`.
- 🚫 Permission in [`Request.on_message_completed`](../../liboctools/EditMode/Request.vala). The prompt runs when a permission-required entry is detected.
- 🚫 Registering `add_stream_monitor` so turn-end can ask permission. Stream-monitor chunk capture is the legacy fence path, not the preview.
- 🚫 `Render.edit_tool` / `ChatView` wiring the edit tool into the markdown renderer.
- Legacy fence path (`on_stream_chunk`, `process_chunk`) stays until the capture phase removes it.
- Inside project: apply with the existing diff-review / RPC path.
- Outside project: one allow/reject WRITE question per block, at detection time.
- Tool retirement and invalid-markdown policy stay in **User decisions required**.

## LLM

- ℹ️ **2026-11-30** — Split from [`done/2026-11-30-CLOSED-always-on-write-stream-phase1-parser.md`](done/2026-11-30-CLOSED-always-on-write-stream-phase1-parser.md); Phase 1 archived ✅.
- ℹ️ Phase 2 scope expanded per user: **SourceView + diff colours**, not silent capture only.
- ℹ️ Preview colours align with [`OLLMcoder.ChangeView`](../../liboccoder/ChangeView.vala) `diff-add` / `diff-remove` RGBA values.
- ℹ️ Design report: [`done/2026-11-28-CLOSED-edit-mode-tool-activation-plan-not-viable.md`](done/2026-11-28-CLOSED-edit-mode-tool-activation-plan-not-viable.md).
- ℹ️ **2026-11-30** — User: **no new capture class**; extend `Stream` + `Request` + `Tool` registry; proposal fences revised to match `activate_request` / `on_stream_chunk` / coding standards (no static factories, no gratuitous helpers).
- ℹ️ **2026-11-30** — Proposals add **Remove/Replace** for legacy stream-monitor + fence handlers (`on_stream_chunk`, `process_chunk`, `add_stream_monitor`, etc.).
- ℹ️ **2026-11-30** — Markdown attrs split to [`done/2026-12-01-CLOSED-action-block-key-value-attributes.md`](done/2026-12-01-CLOSED-action-block-key-value-attributes.md); capture doc stays EditMode/GTK only.
- ℹ️ **2026-11-30** — `actions` keyed by `request_id`; permission **flow** not dialogue; Aider markers via parser marker start/end.
- 🔷 **2026-12-01** — Tool apply from **`ActionBlock.changes`** (`Markdown.Change` in parser); EditMode only maps to **`FileChange`** on block close.
- ✔️ **2026-12-03** — Tree check against this file.
  - Parser contract ✔️ in [`libocmarkdown`](../../libocmarkdown/): `on_action`, `on_action_marker`, `on_action_body`, `ActionBlock.tag` / `attrs` / `segment_body` / `changes`, `Change`.
  - Phase 2 #### 1–6 not in tree: no `open_stream`, `on_action` on `Request`, `Tool.actions` / `activate_action`, `close_action`, GTK `on_action*` overrides, or `ChatView` `edit_tool` wiring.
  - Legacy fence path still live: `Request.on_stream_chunk`, `defer_stream_monitor`, `Stream.process_chunk`.
  - Phase 3 not started.
- 🚫 **2026-12-03** — Withdrawn: GTK `Render` calling `Request` / `Tool.activate_action`, and permission waiting on `on_message_completed` via `add_stream_monitor`. Prompt as soon as a permission-required entry is detected. Preview and the edit tool are separate. GTK preview is Phase 2.
- ℹ️ **2026-12-03** — Display check after Phase 2 lands is `build/examples/oc-test-gtkmd --stream 0 tests/markdown/repro-action-write-context.md`. Leading `unchanged head` and trailing `unchanged tail` stay uncoloured. `old line` is red. `new line` is green. `oc-markdown-test` is the callback trace only.
- ✔️ **2026-12-03** — Phase 2 GTK preview landed in [`Render.vala`](../../libocmarkdowngtk/Render.vala) and [`RenderSourceView.vala`](../../libocmarkdowngtk/RenderSourceView.vala). `Render.add()` / `clear()` treat `action_view` like `childview`. Built `oc-test-gtkmd` OK.
- ✔️ **2026-12-03** — `oc-test-gtkmd --stream 0` assert: **reverted** `text_start_pos = chunk_pos` / `chunk_pos = chunk.length` workaround. **Root fix** — mid-line action chunks used [`check_action_newline`](../../libocmarkdown/BlockMap.vala) (plain body) instead of [`ActionBlock.check_line`](../../libocmarkdown/ActionBlock.vala) (HOLD/marker FSM); [`Parser.add`](../../libocmarkdown/Parser.vala) now calls `check_line` when `blockmap.action_block != null` and `!at_line_start`.
- ℹ️ User verify: `build/examples/oc-test-gtkmd --stream 0 tests/markdown/repro-action-write-context.md`.
