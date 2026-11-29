# Always-on `<<write>>` stream parser and apply

**Status:** ⏳

## User decisions required

None.

## User reported

- 🔷 Tool-gated fence streaming is abandoned; **always-on `<<write>>`** with **SEARCH/REPLACE** inside is the product shape.
- 🔷 Archive the viability investigation; open a **one-time implementation** track in the app.
- 🔷 Implementation order:
  - streaming markdown: a line **`<<{any text}>>`** (then newline), like a heading or fence — built-in **`FormatType`**, not per-tag enums;
  - **capture** hunks while the assistant message streams;
  - **permissions** (inside vs outside project, same rules as today).

## Success scenario

- Any agent with a project applies file edits from assistant text **without** requiring a **`write`** / **`edit_mode`** activation turn first (shared [`EditMode`](../../liboctools/EditMode/Request.vala) path — Pi **`write`**, skills **`edit_mode`**, same stream capture).
- Models can emit `<<write file="path">>…<</write>>` (whole file or Aider **SEARCH/REPLACE** hunks); client captures and applies per **Permissions** below.
- After always-on ships: **`write`** and **`edit_mode`** activation tools **removed** (tool-gated fence path never worked).
- Harness cases in [`tests/run-always-on-edit-phase-*.sh`](../../tests/run-always-on-edit-phase-4.sh) remain the regression oracle for model output shape; product parser regression is [`tests/markdown/repro-action-write-block.md`](../../tests/markdown/repro-action-write-block.md) (test 9 in [`test-markdown-parser.sh`](../../tests/test-markdown-parser.sh)).

## Current behavior

- **Product parser (`libocmarkdown`, Phase 1 done)**
  - Whole-line `<<payload>>` / `<</tag>>` → `FormatType.ACTION_BLOCK` (open/close → `on_action_block`).
  - In-block body → `ACTION_CONTENT` → `on_action_content` (chunk streaming like `CODE_TEXT`; closer only at line start).
  - Regression: [`tests/markdown/repro-action-write-block.md`](../../tests/markdown/repro-action-write-block.md); `meson test -C build test-markdown-parser` (9 tests).
- **EditMode capture (Phase 2 — not done)**
  - `write` / `edit_mode` still activates [`EditMode.Request`](../../liboctools/EditMode/Request.vala); [`Stream.vala`](../../liboctools/EditMode/Stream.vala) parses **markdown fence** lines only (`process_chunk` → `try_parse_code_block_opener`).
  - No path for raw `<<write>>` in `Stream`; bails unless `request.tool.active`.
- **Chat markdown UI (Phase 2+ / optional GTK)**
  - [`libocmarkdowngtk/Render.vala`](../../libocmarkdowngtk/Render.vala) — no `on_action_block` frame yet; edit capture not wired to parser callbacks.
  - Lone inline `<` still `FormatType.HTML` outside action blocks; body lines inside `<<write>>` skip inline HTML (fixture `<schema>`).
- **CLI harness**
  - [`tests/run-always-on-edit-brace-poc.sh`](../../tests/run-always-on-edit-brace-poc.sh) + phases 1–7 — model compliance probe (separate from parser unit tests).

## Permissions

Authoritative for always-on `<<write>>` apply (same product rules as today’s EditMode writes; new trigger only).

- **Inside active project**
  - Path is in the project file cache **or** under the project directory (including new files) → **no** chat permission prompt ([`Request.build_perm_question()`](../../liboctools/EditMode/Request.vala)).
  - Captured blocks apply through the normal diff-review / RPC apply path without a WRITE question.
- **Outside active project**
  - Each captured `<<write file="…">>` that resolves outside the project → **one** `ChatPermission.Operation.WRITE` prompt for that normalized path ([`ChatPermission/Provider.vala`](../../libollmchat/ChatPermission/Provider.vala)).
  - UI: **allow** or **reject** only — no “remember for session”, no path allow-list, no always-allow checkbox.
  - **Reject** — that block is dropped; file on disk unchanged.
  - **Allow** — user agreed; block joins the existing apply queue (same as a permitted tool-gated write today).
  - User must agree **before** bytes are written (no unguarded outside apply).
- **Several `<<write>>` blocks in one assistant turn**
  - **In-project** blocks — still no prompt each.
  - **Outside-project** blocks — **one allow/reject per outside `<<write>>`** (each block’s `file="…"` gets its own WRITE question when outside the project; reject on one block does not apply the others).
  - Mix of in-project and outside blocks in one message is allowed; only outside paths prompt.
- **Run / execute**
  - Unrelated to `<<write>>` parsing but same permission spirit: [`RunCommand.Request.build_perm_question()`](../../liboctools/RunCommand/Request.vala) — user must agree before commands run (sandbox, root, network, extra write roots, etc.).
- **After always-on ships**
  - Remove **`write`** and **`edit_mode`** edit-activation tools from agent tool registries; they are replaced by always-on tag capture.

## Codebase observed behavior

- [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) — line state machine, `FileChange` queue, RPC apply.
- [`liboctools/EditMode/Request.vala`](../../liboctools/EditMode/Request.vala) — permissions, tool result instructions (fence shape).
- [`libollmchat/Agent/Base.vala`](../../libollmchat/Agent/Base.vala) — tools receive streaming chunks (EditMode hook point).
- [`libocmarkdown/RenderBase.vala`](../../libocmarkdown/RenderBase.vala) — fences, HTML, and **`on_action_block` / `on_action_content`** (Phase 1).

## Debugging

### Current debug output

- Harness captures: [`tests/data/always-on-edit-brace-poc/runs/`](../../tests/data/always-on-edit-brace-poc/runs/).

### Debug code added (remove when complete)

None.

## Proposed fix

**Spec reference (frozen)**

- Authoritative syntax, examples, harness phases: [CLOSED design report](done/2026-11-28-CLOSED-edit-mode-tool-activation-plan-not-viable.md) → **Recorded syntax**, **Testing phases**.
- System prompt fixture: [`system-search-replace.md`](../../tests/data/always-on-edit-brace-poc/system-search-replace.md).

**Permissions** — see **Permissions** section above (not the archived design report).

---

### ✔️ Phase 1 — Streaming markdown triggers (`<<{any text}>>` lines)

**Goal**

- Treat a **whole line** `<<{any text}>>` followed by newline like a **heading or fence** — one built-in block delimiter in the markdown parser; surface open/close to capture/UI.

**Lexical shape (decided)**

- Line must be only (optional leading ws) + `<<` + **payload text** + `>>` + line end — same “line owns the construct” model as `# heading` / ` ```lang `.
- Examples:
  - `<<write file="lib/Foo.vala">>` — parser splits payload → tag `write`, attributes `file="lib/Foo.vala"` (same spirit as [`on_html`](../../libocmarkdown/RenderBase.vala) `tag` + `attributes` string).
  - `<</write>>` — payload `/write` → closer tag `write`, no attributes.
- **Not** HTML: lexer recognizes the **full line** before single-angle `FormatType.HTML` runs on inline `<`.

**Approach (decided)**

- Fenced-code precedent end-to-end: `current_block == ACTION_BLOCK`, body via `ACTION_CONTENT` through `on_node` (like `CODE_TEXT`), open/close via `do_block` / `on_node(ACTION_BLOCK)` → `on_action_block` (like `on_code_block`). No `BlockMap` → renderer shortcuts. Phase 2 wires [`EditMode.Stream`](../../liboctools/EditMode/Stream.vala).

**Pass**

- Harness excerpt in [`runs/last-run-phase-4-*.txt`](../../tests/data/always-on-edit-brace-poc/runs/) → `on_action_block(true, "write", 'file="lib/Foo.vala"')` → repeated `on_action_content("write", chunk)` → `on_action_block(false, "write", "")`; `<schema>` only inside `on_action_content`, not `FormatType.HTML`.

**Phase 1 code proposals**

Follow **`docs/guide-to-writing-plans.md`**. Proposed Vala must pass **`docs/coding-standards.md`** ([`guide-to-writing-plans.md` Verify proposed Vala](guide-to-writing-plans.md#verify-proposed-vala-code)): `var` on locals, `this.` on instance members, in-tree call spacing (no space before `(`), docblocks on new public `BlockMap` methods; closer API names mirror fence (`peek_action_end` / `handle_action_result` like `peekFencedEnd` / `handle_fence_result`); see `method-names-new-methods` (≤3 name parts). **Naming:** `action_*` only (`ACTION_BLOCK`, `action_open`, `on_action_block`, `on_action_content`, …) — no `angle_*` in API or filenames.

**How blocks enter the parser today** — [`BlockMap.init()`](../../libocmarkdown/BlockMap.vala) registers line-start prefixes in `mp` → [`MarkerMap.eat()`](../../libocmarkdown/MarkerMap.vala) finds a match → [`BlockMap.peek()`](../../libocmarkdown/BlockMap.vala) post-validates (fence newline + language, table 3-line rule, heading text, …) → [`handle_block_result()`](../../libocmarkdown/BlockMap.vala) sets `current_block` and calls [`do_block`](../../libocmarkdown/Parser.vala) (mode change). Body text uses a second `FormatType` (`CODE_TEXT`) until the block end peek fires.

**Two phases (same as fenced code):**

- **Outside** `ACTION_BLOCK` — at line start only, `BlockMap` runs `eat` / `peek` / `handle_block_result`. Register **`<<` in `mp`** for that path; post-check requires a whole-line `<<payload>>` opener (a bare `<<<<<<< SEARCH` line fails because it is not `<<…>>`).
- **Inside** `ACTION_BLOCK` — [`Parser.add`](../../libocmarkdown/Parser.vala) takes the dedicated branch (`### 12`): **no** block-level `peek` / `eat` on each body line. Lines (including `<<<<<<< SEARCH`) stream as **`ACTION_CONTENT`** until **`peek_action_end`** sees a whole-line `<</action>>`. The marker map is not used for body text.

### 1. `libocmarkdown/Parser.vala` — `FormatType` values

**Why:** Block kind (`ACTION_BLOCK`, like fence kinds) plus body chunks (`ACTION_CONTENT`, like `CODE_TEXT`).

**Where:** `public enum FormatType` — between `CODE_TEXT` and `SOFTBR`.

**Depends on:** none.

#### Remove

```vala
		CODE_TEXT,
		SOFTBR,
```

#### Replace with

```vala
		CODE_TEXT,
		ACTION_BLOCK,
		ACTION_CONTENT,
		SOFTBR,
```

### 2. `libocmarkdown/Parser.vala` — `is_block()` — `ACTION_BLOCK`

**Why:** Document / block model treat an open action region like other blocks.

**Where:** `FormatType.is_block()` — `switch` body before `default:`.

**Depends on:** ### 1.

#### Add

```vala
				case FormatType.ACTION_BLOCK:
					return true;
```

### 3. `libocmarkdown/Parser.vala` — `current_action`

**Why:** Tag name for `do_block` / `on_node` close and for `ACTION_CONTENT` `s2` (while `current_block == ACTION_BLOCK`).

**Where:** `Parser` class — field block after `current_block`.

**Depends on:** ### 1.

#### Add

```vala
		public string current_action { get; set; default = ""; }
```

### 4. `libocmarkdown/Parser.vala` — `start()` reset `current_action`

**Why:** New parse must not inherit a prior action name.

**Where:** `start()` — after `this.current_block = FormatType.NONE;`.

**Depends on:** ### 3.

#### Replace with

```vala
			this.current_block = FormatType.NONE;
			this.current_action = "";
			this.at_line_start = true;
```

#### Remove

```vala
			this.current_block = FormatType.NONE;
			this.at_line_start = true;
```

### 5. `libocmarkdown/Parser.vala` — `do_block()` — `ACTION_BLOCK`

**Why:** Open/close go through the same pipeline as fences (`do_block` → `on_node`).

**Where:** `do_block()` — `switch (block_type)` before `case FormatType.NONE:`.

**Depends on:** ### 3.

#### Add

```vala
				case FormatType.ACTION_BLOCK:
					this.renderer.on_node(FormatType.ACTION_BLOCK, is_start, this.current_action, lang);
					break;
```

### 6. `libocmarkdown/BlockMap.vala` — `init()` — `<<` marker entries

**Why:** Openers at line start use the same `mp` + `eat()` path as `` ` `` / ` ``` ` (INVALID + delimiter key). Only needed **before** mode is on; body lines never consult `mp` again.

**Where:** `BlockMap.init()` — before the table `mp["|"]` entry.

**Depends on:** ### 1.

#### Add

```vala
			// Action tag opener (whole-line <<payload>> validated in peek() — not used inside ACTION_BLOCK body)
			mp["<"] = FormatType.INVALID;
			mp["<<"] = FormatType.ACTION_BLOCK;
```

### 7. `libocmarkdown/BlockMap.vala` — `action_open` (opener tag name)

**Why:** `peek()` stashes opener metadata for `handle_block_result()` — same role as `fence_open` + `lang_out` on fenced code.

**Where:** `BlockMap` — field after `fence_open`.

**Depends on:** none.

#### Add

```vala
		/** Tag name from the last whole-line `<<…>>` opener peek (e.g. `write`). */
		public string action_open { get; private set; }
```

### 8. `libocmarkdown/BlockMap.vala` — `peek()` — post-`eat()` opener (like fences)

**Why:** `eat()` only marks the `<<` prefix; fences use the same two-step match (` ``` ` + newline/lang). Here the whole stripped line must be `<<payload>>` with opener payload (not `/…`).

**Where:** `peek()` — reset `action_open` with `fence_open`; new block after `matched_block.is_fence_kind()` post-processing, before `matched_block == FormatType.TABLE`.

**Depends on:** ### 6, ### 7.

#### Add

```vala
			this.action_open = "";
```

#### Add

```vala
			if (matched_block == FormatType.ACTION_BLOCK) {
				if (!stripped.has_prefix("<<") || !stripped.has_suffix(">>")) {
					return 0;
				}
				var payload = stripped.substring(2, stripped.length - 4).strip();
				if (payload.length == 0 || payload.has_prefix("/")) {
					return 0;
				}
				var sp = payload.index_of_char(' ');
				if (sp < 0) {
					this.action_open = payload;
					lang_out = "";
				} else {
					this.action_open = payload.substring(0, sp);
					lang_out = payload.substring(sp).strip();
				}
				if (line_end == -1 && !is_end_of_chunks) {
					return -1;
				}
				byte_length = line_len + (
					line_end != -1
						? chunk.get_char(line_end).to_string().length
						: 0
				);
				return 1;
			}
```

### 9. `libocmarkdown/BlockMap.vala` — `handle_block_result()` — open `ACTION_BLOCK`

**Why:** `matched_block` from `eat` + post-check sets `current_block` through `do_block` (mode change), like fence open.

**Where:** `handle_block_result()` — `switch (matched_block)` — new `case` immediately before `default:`.

**Depends on:** ### 3, ### 5, ### 8.

#### Add

```vala
				case FormatType.ACTION_BLOCK:
					if (this.parser.current_block == FormatType.ACTION_BLOCK) {
						return false;
					}
					if (this.action_open.length == 0) {
						return false;
					}
					this.parser.current_action = this.action_open;
					this.parser.current_block = FormatType.ACTION_BLOCK;
					this.parser.do_block(true, FormatType.ACTION_BLOCK, block_lang);
					this.parser.at_line_start = true;
					chunk_pos = seq_pos;
					return false;
```

### 10. `libocmarkdown/BlockMap.vala` — `check_action_newline()` body chunks

**Why:** Inside the block, stream text until newline as `ACTION_CONTENT` (same role as `check_fenced_newline`).

**Where:** `BlockMap` — new method after `check_fenced_newline()`.

**Depends on:** ### 1, ### 3.

#### Add

```vala
		/**
		 * When in an action block and not at line start: collect content up to the next
		 * newline (or all remaining).
		 * @param chunk_pos Updated to position at newline when found
		 * @param chunk The current chunk
		 * @return true if flushed and caller should return from add; false to continue
		 */
		public bool check_action_newline(ref int chunk_pos, string chunk)
		{
			var remaining = chunk.substring(chunk_pos, chunk.length - chunk_pos);
			if (!remaining.contains("\n")) {
				this.parser.renderer.on_node(
					FormatType.ACTION_CONTENT, false, remaining, this.parser.current_action);
				return true;
			}
			var newline_pos = chunk.index_of_char('\n', chunk_pos);
			var slice = chunk.substring(chunk_pos, newline_pos - chunk_pos);
			this.parser.renderer.on_node(
				FormatType.ACTION_CONTENT, false, slice, this.parser.current_action);
			chunk_pos = newline_pos;
			return false;
		}
```

### 11. `libocmarkdown/BlockMap.vala` — `peek_action_end()` / `handle_action_result()` (fence: `peekFencedEnd` / `handle_fence_result`)

**Why:** End of block — same contract as opener whole-line `<<payload>>`, with closer payload `/action` (mirror `peekFencedEnd` storing `fence_open`).

**Where:** `BlockMap` — new methods before `peekFencedEnd()`.

**Depends on:** ### 3, ### 5, ### 10.

#### Add

```vala
		/**
		 * Checks if the current line is a whole-line `<</action>>` closer for the open tag.
		 * @param chunk The text chunk
		 * @param chunk_pos Start of the line to check
		 * @param expected_action Tag name from the opener (e.g. `write`)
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
			var stripped_line = line.strip();
			if (!stripped_line.has_prefix("<<") || !stripped_line.has_suffix(">>")) {
				return 0;
			}
			var payload = stripped_line.substring(2, stripped_line.length - 4).strip();
			if (!payload.has_prefix("/")) {
				return 0;
			}
			var closer_action = payload.substring(1).strip();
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
		public bool handle_action_result(int peek_result, ref int chunk_pos, string chunk)
		{
			if (peek_result == -1) {
				this.parser.leftover_chunk = chunk.substring(chunk_pos, chunk.length - chunk_pos);
				return true;
			}
			if (peek_result == 0) {
				return this.check_action_newline(ref chunk_pos, chunk);
			}
			chunk_pos += peek_result;
			this.parser.do_block(false, FormatType.ACTION_BLOCK);
			this.parser.last_line_block = FormatType.ACTION_BLOCK;
			this.parser.current_block = FormatType.NONE;
			this.parser.current_action = "";
			this.parser.at_line_start = true;
			return false;
		}
```

### 12. `libocmarkdown/Parser.vala` — `add()` — `ACTION_BLOCK` branch

**Why:** Mode on — do not call `blockmap.peek()` / `eat` per body line; stream raw lines (`ACTION_CONTENT`) and only at line start call `peek_action_end` for `<</action>>` (same layout as `is_fence_kind()` + `peekFencedEnd`).

**Where:** `add()` — immediately after the `is_fence_kind()` block (before the `FormatType.TABLE` branch).

**Depends on:** ### 1, ### 10, ### 11.

#### Add

```vala
				if (this.current_block == FormatType.ACTION_BLOCK) {
					if (!this.at_line_start) {
						if (this.blockmap.check_action_newline(ref chunk_pos, chunk)) {
							assert(str == "" && text_start_pos == chunk_pos);
							return;
						}
						if (chunk_pos != saved_chunk_pos) {
							text_start_pos = chunk_pos;
						}
						continue;
					}
					var peek_tag_pos = chunk_pos;
					var peek_result = this.blockmap.peek_action_end(
						chunk, ref chunk_pos, this.current_action, is_end_of_chunks);
					if (chunk_pos != peek_tag_pos) {
						text_start_pos = chunk_pos;
					}
					if (this.blockmap.handle_action_result(peek_result, ref chunk_pos, chunk)) {
						assert(str == "" && text_start_pos == chunk_pos);
						return;
					}
					if (chunk_pos != saved_chunk_pos) {
						text_start_pos = chunk_pos;
					}
					continue;
				}
```

### 13. `libocmarkdown/Parser.vala` — `handle_line_break()` — `ACTION_BLOCK`

**Why:** Newlines inside the block are `ACTION_CONTENT`, not `TEXT` (like fence → `CODE_TEXT`).

**Where:** `handle_line_break()` — immediately after the `is_fence_kind()` branch.

**Depends on:** ### 1.

#### Add

```vala
			if (this.current_block == FormatType.ACTION_BLOCK) {
				this.renderer.on_node(
					FormatType.ACTION_CONTENT, false, "\n", this.current_action);
				this.at_line_start = true;
				chunk_pos += 1;
				text_start_pos = chunk_pos;
				return;
			}
```

### 14. `libocmarkdown/RenderBase.vala` — `on_node()` + virtual hooks

**Why:** All renderer entry points go through `on_node` (fence pattern).

**Where:** `on_node()` — after `CODE_TEXT` case; virtual declarations after `on_code_block`.

**Depends on:** ### 1.

#### Add

```vala
				case FormatType.ACTION_BLOCK:
					this.on_action_block(is_start, s1, s2);
					return;
				case FormatType.ACTION_CONTENT:
					this.on_action_content(s2, s1);
					return;
```

#### Add

```vala
		public virtual void on_action_block(bool is_start, string action, string attributes) {}
		public virtual void on_action_content(string action, string text) {}
```

### 15. `libocmarkdown/DummyRenderer.vala` — trace hooks

**Why:** Parser regression via existing markdown test harness.

**Where:** overrides after `on_code_text`.

**Depends on:** ### 14.

#### Add

```vala
		public override void on_action_block(bool is_start, string action, string attributes)
		{
			print_indent();
			stdout.printf(
				"%s ACTION_BLOCK action=%s attrs=%s\n",
				is_start ? "START" : "END",
				action,
				attributes);
		}

		public override void on_action_content(string action, string text)
		{
			print_indent();
			stdout.printf("ACTION_CONTENT action=%s text=%s\n", action, text);
		}
```

### 16. `tests/markdown/repro-action-write-block.md` — fixture

**Why:** Body contains `<schema>` to ensure it stays `ACTION_CONTENT`, not HTML.

**Where:** new file under `tests/markdown/`.

**Depends on:** ### 15.

#### Add

```markdown
<<write file="lib/Foo.vala">>
<<<<<<< SEARCH
<schema id="x">
=======
<schema id="y">
>>>>>>> REPLACE
<</write>>
```

Wire expected DummyRenderer lines in [`tests/test-markdown-parser.sh`](../../tests/test-markdown-parser.sh) when implementing.

**Out of scope Phase 1**

- [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) (Phase 2).
- [`libocmarkdowngtk/Render.vala`](../../libocmarkdowngtk/Render.vala) visual frame.
- [`libocmarkdown/document/Render.vala`](../../libocmarkdown/document/Render.vala) round-trip nodes (optional: treat `ACTION_CONTENT` like `CODE_TEXT` until a document model exists).
- [`PangoRender.vala`](../../libocmarkdown/PangoRender.vala) / [`HtmlRender.vala`](../../libocmarkdown/HtmlRender.vala) — empty `on_action_block`; `on_action_content` may call `on_code_text(text)` like monospace body until a frame exists.

**Phase 1 — sign-off (2026-11-29, user confirmed done)**

- **Applied in tree**
  - [`libocmarkdown/Parser.vala`](../../libocmarkdown/Parser.vala) — `ACTION_BLOCK`, `ACTION_CONTENT`, `current_action`, `add()` / `handle_line_break` / `do_block`.
  - [`libocmarkdown/BlockMap.vala`](../../libocmarkdown/BlockMap.vala) — `<<` opener, `action_open`, `peek_action_end`, `handle_action_result`, `check_action_newline`.
  - [`libocmarkdown/RenderBase.vala`](../../libocmarkdown/RenderBase.vala) — `on_action_block`, `on_action_content`.
  - [`libocmarkdown/DummyRenderer.vala`](../../libocmarkdown/DummyRenderer.vala) — trace hooks (`ACTION_CONTENT` uses quoted `text="…"` so `=======` dividers are not ambiguous in logs).
  - Tests — [`tests/markdown/repro-action-write-block.md`](../../tests/markdown/repro-action-write-block.md), expected trace, [`tests/test-markdown-parser.sh`](../../tests/test-markdown-parser.sh) test 9.
- **Body streaming (implemented)**
  - Emit **`ACTION_CONTENT` per chunk** when no `\n` in the remainder (wait for more input).
  - When `\n` is present, emit through that newline, then newline as content; **`at_line_start`** only then **`peek_action_end`** for `<</tag>>`.
  - Non-closer lines (e.g. `<<<<<<< SEARCH`, `=======`) stream immediately — no whole-block buffer until close.
- **Verify**
  - `meson test -C build test-markdown-parser` — 9/9 pass (including repro fixture).

---

### Phase 2 — Capture during streaming

**Goal**

- Buffer each completed `<<write>>` block; parse **whole-file body** or **SEARCH/REPLACE** hunks; enqueue `FileChange`(s) like fence capture; apply on turn end (reuse [`Stream`](../../liboctools/EditMode/Stream.vala) queue / RPC path where possible).

**Steps**

- Use **parsed `file` attribute** from Phase 1 callback (no second attribute parse on the raw line); map path → project `OLLMfiles.File`; reject malformed blocks with user-visible errors.
- **Always-on** — construct `Stream` (or successor) **without** tool activation; wire [`Agent.Base`](../../libollmchat/Agent/Base.vala) assistant stream chunks for every session that today can reach EditMode (not Pi-only).
- Parser apply on static corpus from harness `runs/` before live agent loop.

**Pass**

- Offline: apply phase 4–7 captures to temp files; diff matches ask.
- In-app: one assistant turn with `<<write>>` updates an in-project file with diff review unchanged from fence flow.

---

### Phase 3 — Permissions

**Goal**

- Wire each captured `<<write>>` through [`build_perm_question()`](../../liboctools/EditMode/Request.vala); **allow / reject** only for outside-project paths.

**Steps**

- One permission check per outside path / block (**Permissions** section — multiple `<<write>>`).
- Reject → block not applied; allow → join existing diff-review / apply queue.

**Pass**

- In-project: silent apply. Outside: no apply until user allows.

---

### Later (not Phase 1–3)

- XML-heavy file bodies in harness (phase 8 sketch in archived report).
- Remove **`write`** / **`edit_mode`** registration after always-on is stable.

## LLM

- ℹ️ **2026-11-29** — Scope: all edit-stream agents (not Pi-only); shared `liboctools/EditMode` + assistant markdown stream.
- ℹ️ Opened after user confirmed design; viability report → [`done/2026-11-28-CLOSED-edit-mode-tool-activation-plan-not-viable.md`](done/2026-11-28-CLOSED-edit-mode-tool-activation-plan-not-viable.md).
- ℹ️ **2026-11-29** — **Permissions** section added here (no archived permission pointer).
- ℹ️ **Phase 1** — `mp` / `eat` for openers only; in-mode body bypasses BlockMap markers (SEARCH hunks are plain `ACTION_CONTENT`).
- ℹ️ **Phase 1** — proposal fences aligned to `docs/coding-standards.md` + in-tree `libocmarkdown` style (2026-11-29).
- ℹ️ **Phase 1** — consistent `action_*` API names; dropped `angle_*` (`on_action_block` like `on_code_block`).
- ✔️ **2026-11-29** — **Phase 1 signed off** (user): land + `meson test -C build test-markdown-parser` 9/9; EditMode/GTK still Phase 2+.
- ℹ️ Harness: [`tests/data/always-on-edit-brace-poc/`](../../tests/data/always-on-edit-brace-poc/).