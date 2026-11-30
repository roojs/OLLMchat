# Action block opener — key/value attribute map (markdown)

**Status:** ⏳

## User decisions required

- 💩 **Interim stub (signature only)** — approve landing **Phase 1** below: `on_action_block` takes `Gee.HashMap<string,string>`, **always empty map** until Phase 2 parses; log when opener had non-empty attr text (see **Proposed fix → Phase 1**).
- 💩 **Full parse** — approve **Phase 2** (`check_action_attrs` position + regex + test 9 trace) before product Vala beyond the stub.
- 💩 **Hunk marker events** — approve **Phase 3** before capture GTK/Stream rely on `on_action_marker` ([`2026-11-30-FEATURE-always-on-write-capture-display-apply.md`](2026-11-30-FEATURE-always-on-write-capture-display-apply.md)).

## User reported

- 🔷 Phase 2 capture doc assumed markdown passes a **key/value attribute map**; Phase 1 only passes a raw attr **string** on [`on_action_block`](../../libocmarkdown/RenderBase.vala).
- 🔷 Split markdown work into its own bug; **do not** bundle full parser changes inside the capture bug.
- 🔷 Until full parse is approved: change **signature** only, pass **empty** map, **log** that attrs are unimplemented (pointer to this file).
- 🔷 Aider header lines (`<<<<<<< SEARCH`, `=======`, `>>>>>>> REPLACE`) must be **parser events** so renderer and EditMode both react — not duplicated sniffing in GTK + Stream.
- 🔷 **Hold-off on suspicious line starts** — at line start inside the block, `HOLD_*` while a marker spelling can still match; **no** `ACTION_CONTENT` until mismatch (pump pending) or newline (commit marker/content).
- 🔷 **Attr tail** — **state machine**, not a second pass over the full tail: accept **short string tokens** as the opener line streams (same incremental idea as [`add_html`](../../libocmarkdown/Parser.vala), never “collect whole line then loop again”).
- 🔷 **Body markers** — separate **line/state machine** for `<<<<<<< SEARCH` / `=======` / `>>>>>>> REPLACE`: token feed at line start, hold quiet only while the FSM can still match; on mismatch **pump buffered tokens as body** (`ACTION_CONTENT`) and clear candidate state (no full-line re-scan).

## Success scenario

- `<<write file="lib/Foo.vala">>` → `on_action_block(true, "write", map)` with `map["file"] == "lib/Foo.vala"`.
- [`tests/markdown/repro-action-write-block.md`](../../tests/markdown/repro-action-write-block.md) trace lists `ACTION_MARKER` for the three Aider lines; `<schema …>` lines stay `ACTION_CONTENT` only.
- Streaming repro: split before `SEARCH` newline → `action_state == HOLD` (no pass) until `\n`, then regex commit.
- Interim stub does not crash renderers; [`DummyRenderer`](../../libocmarkdown/DummyRenderer.vala) trace shows empty map + log when attr text was non-empty.

## Current behavior

- **Phase 1 (shipped)**
  - [`BlockMap.peek`](../../libocmarkdown/BlockMap.vala) splits opener → tag + tail string in `lang_out`.
  - [`RenderBase.on_action_block`](../../libocmarkdown/RenderBase.vala) third arg is `string attributes` (tail verbatim).
  - Body lines inside `<<write>>` → `on_action_content` only (markers are plain text chunks).

## Codebase observed behavior

- [`libocmarkdown/Parser.vala`](../../libocmarkdown/Parser.vala) — `ACTION_BLOCK` / `ACTION_CONTENT` only; no marker format type.
- Downstream: [`2026-11-30-FEATURE-always-on-write-capture-display-apply.md`](2026-11-30-FEATURE-always-on-write-capture-display-apply.md) — `on_action_marker`, line-aware `add_action_text`.

## Debugging

### Current debug output

- [`tests/markdown/repro-action-write-block.md`](../../tests/markdown/repro-action-write-block.md) — `meson test -C build test-markdown-parser` test 9.

### Debug code added (remove when complete)

None.

## Proposed fix

**Blocks:** capture bug is **blocked on this file** — land Phases 1→3 here before [`2026-11-30-FEATURE-always-on-write-capture-display-apply.md`](2026-11-30-FEATURE-always-on-write-capture-display-apply.md).

**Verify proposed Vala:** [`docs/coding-standards-router.md`](../../docs/coding-standards-router.md) — `gee-hashmap-access`, `property-initialization`, `switch-case`, `method-names-new-methods`, `debug-warning-statements`. **Required:** **`ActionState` + `action_state`** decide **pass vs hold** in every `check_action_*`. **No per-char loops** — position/`has_prefix` validates *whether* the state may advance; **`GLib.Regex`** only commits attrs/markers when the state says pull (same style as [`FormatMap`](../../libocmarkdown/FormatMap.vala)).

**Naming (match [`BlockMap`](../../libocmarkdown/BlockMap.vala)):** only **`check_action_attrs`**, **`check_action_line`**. **`action_tag`** + **`action_attrs`** on `BlockMap` (Phase 2 **rename** shipped `action_open` → `action_tag` — no “open/close” pair). No `feed_*` / `pump_*` / `reset_*`.

**Architecture — `ActionState` is the pass gate**

Every `check_action_*` **starts with `switch (this.action_state)`** (or equivalent) to decide: wait (`-1` / return `true` quiet), **pass** (`ACTION_CONTENT` / callbacks), or **pull** (regex fills `action_attrs` or picks `on_action_marker`). Position/`has_prefix` checks run **inside** transitions — they do not replace the state machine.

| State | When | Pass upstream? | Next check |
|-------|------|----------------|------------|
| `OPENER_WAIT` | `<<` line incomplete (`peek`, partial payload) | **No** (peek `-1`) | Position: `>>`, newline, quote balance → `OPENER_PULL` or stay |
| `OPENER_PULL` | Opener line complete enough | **No** (still in peek) | Regex → `action_attrs`; then block `handle()` → `BODY` |
| `BODY` | Line start, normal body | **Yes** — `ACTION_CONTENT` unless first char triggers hold | Position: `<`/`=`/`>` at line start → `HOLD` |
| `HOLD` | Candidate marker line (partial or full to `\n`) | **No** until commit | Position: pending still prefix of a marker spelling? else **pass** pending → `BODY`. At `\n`: regex → marker or body → `BODY` |

**Terms**

| Word | Meaning |
|------|--------|
| **Opener** | Whole-line `<<write …>>`; **`action_tag`** + **`action_attrs`** after `OPENER_PULL`. |
| **Body** | Inside the block → **`ACTION_CONTENT`**. |
| **Token** | Short new suffix on each `peek` / `check_action_line` call (delta only — no re-scan from zero). |

- **Mid-line** unchanged: `check_action_newline`. Closer: `peek_action_end` before `check_action_line`.

---

### Phase 1 — Interim API (signature + empty map + log) ⏳ user-approved stub only

**Goal:** Match future API without parsing; no silent wrong data.

**Pass:** Test 9 still passes after trace text update; non-empty opener tail logs once per block open.

#### 1. `libocmarkdown/RenderBase.vala` — signature

##### Replace

```vala
		public virtual void on_action_block(
			bool is_start,
			string action,
			Gee.HashMap<string, string> attrs)
```

##### Remove

```vala
		public virtual void on_action_block(bool is_start, string action, string attributes)
```

#### 2. `libocmarkdown/Parser.vala` — pass empty map from `do_block`

**Why:** `on_node` only carries strings; `Gee.HashMap` goes through `on_action_block` directly (same pattern we keep for Phase 2).

**Where:** `do_block` — `case FormatType.ACTION_BLOCK:`.

##### Replace

```vala
				case FormatType.ACTION_BLOCK:
					var attrs = new Gee.HashMap<string, string>();
					if (is_start && lang != "") {
						GLib.warning(
							"Action block attrs not parsed yet — see docs/bugs/"
							+ "2026-11-30-FEATURE-action-block-key-value-attributes.md (tail=%s)",
							lang);
					}
					this.renderer.on_action_block(is_start, this.current_action, attrs);
					break;
```

##### Remove

```vala
				case FormatType.ACTION_BLOCK:
					this.renderer.on_node(FormatType.ACTION_BLOCK, is_start, this.current_action, lang);
					break;
```

##### `RenderBase.on_node` — drop `ACTION_BLOCK` case

Handlers only via `on_action_block` override / direct call from `do_block`.

#### 3. `libocmarkdown/DummyRenderer.vala` — trace empty map

##### Replace `on_action_block`

```vala
		public override void on_action_block(
			bool is_start,
			string action,
			Gee.HashMap<string, string> attrs)
		{
			print_indent();
			stdout.printf(
				"%s ACTION_BLOCK action=%s attrs=%zu keys (interim empty)\n",
				is_start ? "START" : "END",
				action,
				attrs.size);
		}
```

#### 4. Other `on_action_block` overrides

- [`libocmarkdown/PangoRender.vala`](../../libocmarkdown/PangoRender.vala), [`HtmlRender.vala`](../../libocmarkdown/HtmlRender.vala), [`libocmarkdowngtk/Render.vala`](../../libocmarkdowngtk/Render.vala) — update signature; stub until capture wires EditMode.

#### 5. `tests/markdown/repro-action-write-block-expected-trace.txt`

##### Replace trace line

```text
START ACTION_BLOCK action=write attrs=0 keys (interim empty)
```

---

### Phase 2 — Opener attrs (state machine + position + regex) ⏳ awaiting approval

**Goal:** Fill **`action_attrs`** while the `<<…>>` line streams. **`action_state`** drives pass/wait; **position** gates transitions `OPENER_WAIT` → `OPENER_PULL`; **regex** only in `OPENER_PULL`.

**Pass:** Trace shows `attrs=1 keys file=lib/Foo.vala`; remove interim `GLib.warning`.

**Named methods:** `check_action_attrs` on [`BlockMap`](../../libocmarkdown/BlockMap.vala). Static regex field (lazy init), same pattern as [`FormatMap`](../../libocmarkdown/FormatMap.vala) `inline_link_regex`.

#### 1. `libocmarkdown/BlockMap.vala` — fields

```vala
		private enum ActionState {
			OPENER_WAIT,
			OPENER_PULL,
			BODY,
			HOLD,
		}

		/** Key/value attrs from the current `<<action …>>` opener (Phase 2). */
		public Gee.HashMap<string, string> action_attrs {
			get;
			private set;
			default = new Gee.HashMap<string, string>();
		}

		ActionState action_state { get; set; default = ActionState.OPENER_WAIT; }
		private static GLib.Regex? action_attr_regex = null;
```

##### Rename (Phase 2)

```vala
		/** Tag from `<<tag …>>` (e.g. write). Was `action_open`. */
		public string action_tag { get; private set; }
```

Remove `action_open`; update peek/`handle()`/`reset` paths to `action_tag`.

#### 2. `check_action_attrs`

**Contract:** Called from `peek()` with **cumulative `payload`** (new suffix each call). Returns **`-1`** = stay in / enter **`OPENER_WAIT`** (peek `return -1`, **no upstream**); **`0`** = left **`OPENER_PULL`** with `action_tag` / `action_attrs` filled.

**State machine (required):**

```vala
		public int check_action_attrs(string payload, bool line_complete)
		{
			switch (this.action_state) {
				case ActionState.OPENER_WAIT:
					if (!line_complete) {
						return -1;
					}
					var sp = payload.index_of_char(' ');
					var tail = sp < 0 ? "" : payload.substring(sp).strip();
					// Position: unfinished quoted attr — stay OPENER_WAIT (count `"` odd).
					if (tail != "" && (tail.split("\"").length % 2) == 0) {
						return -1;
					}
					this.action_state = ActionState.OPENER_PULL;
					break;
				case ActionState.OPENER_PULL:
					break;
				default:
					return 0;
			}
			this.action_attrs = new Gee.HashMap<string, string>();
			var tag_sp = payload.index_of_char(' ');
			if (tag_sp < 0) {
				this.action_tag = payload;
				return 0;
			}
			this.action_tag = payload.substring(0, tag_sp);
			var attr_tail = payload.substring(tag_sp).strip();
			if (attr_tail == "") {
				return 0;
			}
			if (action_attr_regex == null) {
				action_attr_regex = new GLib.Regex(
					"""(\w+)\s*=\s*"([^"]*)"""");
			}
			GLib.MatchInfo? mi = null;
			if (!action_attr_regex.match_all(attr_tail, 0, out mi)) {
				return 0;
			}
			while (mi.matches()) {
				this.action_attrs[mi.fetch(1)] = mi.fetch(2);
				mi.next();
			}
			return 0;
		}
```

**Position** (inside `OPENER_WAIT` only): `line_complete` = `stripped.has_suffix(">>")` && (`line_end != -1` || `is_end_of_chunks`); odd `"` count in attr tail → stay `OPENER_WAIT`, `-1`.

##### Wire in `peek()` — `FormatType.ACTION_BLOCK`

Replace tag/`lang_out` split; after building `payload` from `stripped`:

```vala
				var line_complete = stripped.has_suffix(">>")
					&& (line_end != -1 || is_end_of_chunks);
				if (this.check_action_attrs(payload, line_complete) == -1) {
					return -1;
				}
				lang_out = "";
```

On new `<<` line (inline): `action_state = OPENER_WAIT`, `action_attrs = new …`, `action_tag = ""`.

##### `handle()` — open / close

```vala
					this.action_state = ActionState.BODY;
					this.body_pending = "";
					this.parser.current_action = this.action_tag;
```

On `<</action>>`: clear attrs/tag/body_pending; `action_state = OPENER_WAIT`.

#### 2. `libocmarkdown/Parser.vala` — populated map in `do_block`

##### Replace Phase 1 stub `do_block` case

```vala
				case FormatType.ACTION_BLOCK:
					var attrs = is_start
						? this.blockmap.action_attrs
						: new Gee.HashMap<string, string>();
					this.renderer.on_action_block(is_start, this.current_action, attrs);
					break;
```

Copy map on start only — end passes empty map (trace: `attrs=0 keys`).

#### 3. `libocmarkdown/DummyRenderer.vala` — trace keys (Phase 2)

##### Replace `on_action_block`

```vala
		public override void on_action_block(
			bool is_start,
			string action,
			Gee.HashMap<string, string> attrs)
		{
			print_indent();
			if (attrs.size == 0) {
				stdout.printf(
					"%s ACTION_BLOCK action=%s attrs=0 keys\n",
					is_start ? "START" : "END",
					action);
				return;
			}
			foreach (var entry in attrs) {
				stdout.printf(
					"%s ACTION_BLOCK action=%s attrs=%zu keys %s=%s\n",
					is_start ? "START" : "END",
					action,
					attrs.size,
					entry.key,
					entry.value);
			}
		}
```

#### 4. Tests

##### Replace trace opener line

```text
START ACTION_BLOCK action=write attrs=1 keys file=lib/Foo.vala
```

##### Replace end line

```text
END ACTION_BLOCK action=write attrs=0 keys
```

---

### Phase 3 — Body lines + Aider markers ⏳ awaiting approval

**Goal:** `<<<<<<< SEARCH`, `=======`, `>>>>>>> REPLACE` via **`on_action_marker`**. **`action_state`** (`BODY` / `HOLD`) decides **pass vs quiet**; position `has_prefix` against the three marker spellings validates **stay in `HOLD` vs pass**; at `\n`, **regex** commits marker vs `ACTION_CONTENT`.

**Pass:** [`repro-action-write-block-expected-trace.txt`](../../tests/markdown/repro-action-write-block-expected-trace.txt) lists three `ACTION_MARKER` lines; `<schema id="x">` / `y` stay `ACTION_CONTENT`.

**Named methods:** `on_action_marker` ([`RenderBase`](../../libocmarkdown/RenderBase.vala)); **`check_action_line`** on [`BlockMap`](../../libocmarkdown/BlockMap.vala).

#### 1. `libocmarkdown/BlockMap.vala`

```vala
		string body_pending { get; set; default = ""; }
		private static GLib.Regex? action_marker_regex = null;
```

Lazy-init e.g. `^(<<<<<<< SEARCH|=======|>>>>>>> REPLACE)$`.

##### `check_action_line`

At **line start** (`handle_action_result`, `peek_result == 0`). **Lead with `action_state`** — same `chunk_pos` / `\n` rules as `check_action_newline`.

**Position helper (inline, no char loop):** `marker_maybe(string s)` → `s.strip()` is empty or is a **prefix** of one of `"<<<<<<< SEARCH"`, `"======="`, `">>>>>>> REPLACE"` (`marker.has_prefix(s)` OR `s` is only leading ws + one of those prefixes at start).

```vala
		public bool check_action_line(ref int chunk_pos, string chunk)
		{
			var rest = chunk.substring(chunk_pos, chunk.length - chunk_pos);
			switch (this.action_state) {
				case ActionState.BODY:
					if (!rest.contains("\n")) {
						var lead = rest.lstrip();
						if (lead.length > 0 && marker_maybe(lead)) {
							this.action_state = ActionState.HOLD;
							this.body_pending = rest;
							chunk_pos = chunk.length;
							this.parser.at_line_start = false;
							return true;
						}
						this.parser.renderer.on_node(
							FormatType.ACTION_CONTENT, false, rest, this.parser.current_action);
						chunk_pos = chunk.length;
						return true;
					}
					break;
				case ActionState.HOLD:
					if (!rest.contains("\n")) {
						this.body_pending += rest;
						if (!marker_maybe(this.body_pending)) {
							this.parser.renderer.on_node(
								FormatType.ACTION_CONTENT, false,
								this.body_pending, this.parser.current_action);
							this.body_pending = "";
							this.action_state = ActionState.BODY;
						}
						chunk_pos = chunk.length;
						this.parser.at_line_start = false;
						return true;
					}
					break;
				default:
					break;
			}
			var nl = rest.index_of_char('\n');
			var in_chunk = rest.substring(0, nl);
			var line = (this.body_pending != "")
				? (this.body_pending + in_chunk)
				: in_chunk;
			var stripped = line.strip();
			if (action_marker_regex == null) {
				action_marker_regex = new GLib.Regex(
					"^(<<<<<<< SEARCH|=======|>>>>>>> REPLACE)$");
			}
			if (this.action_state == ActionState.HOLD
					&& action_marker_regex.match(stripped)) {
				this.parser.renderer.on_action_marker(
					this.parser.current_action, stripped);
			} else {
				this.parser.renderer.on_node(
					FormatType.ACTION_CONTENT, false, line, this.parser.current_action);
			}
			this.body_pending = "";
			this.action_state = ActionState.BODY;
			chunk_pos += in_chunk.length;
			this.parser.at_line_start = false;
			return false;
		}
```

#### 2. `libocmarkdown/RenderBase.vala`

##### Add hook

```vala
		/**
		 * Whole-line Aider control inside an action block (write today).
		 *
		 * @param action Block tag (e.g. write)
		 * @param marker Marker line text without trailing newline
		 */
		public virtual void on_action_marker(string action, string marker) {}
```

##### Remove `ACTION_BLOCK` from `on_node`

(See Phase 1 — `do_block` calls `on_action_block` directly.)

#### 3. `handle_action_result` — wire body-line FSM

##### Replace `peek_result == 0` branch

```vala
			if (peek_result == 0) {
				return this.check_action_line(ref chunk_pos, chunk);
			}
```

#### 4. `libocmarkdown/DummyRenderer.vala`

##### Add

```vala
		public override void on_action_marker(string action, string marker)
		{
			print_indent();
			stdout.printf("ACTION_MARKER action=%s marker=\"%s\"\n", action, marker);
		}
```

#### 5. Tests — [`repro-action-write-block-expected-trace.txt`](../../tests/markdown/repro-action-write-block-expected-trace.txt)

##### Replace hunk lines in trace (keep newline `ACTION_CONTENT` pairs for body lines)

```text
=== CALLBACK TRACE ===
START ACTION_BLOCK action=write attrs=1 keys file=lib/Foo.vala
  ACTION_MARKER action=write marker="<<<<<<< SEARCH"
  ACTION_CONTENT action=write text="
"
  ACTION_CONTENT action=write text="<schema id="x">"
  ACTION_CONTENT action=write text="
"
  ACTION_MARKER action=write marker="======="
  ACTION_CONTENT action=write text="
"
  ACTION_CONTENT action=write text="<schema id="y">"
  ACTION_CONTENT action=write text="
"
  ACTION_MARKER action=write marker=">>>>>>> REPLACE"
  ACTION_CONTENT action=write text="
"
  END ACTION_BLOCK action=write attrs=0 keys
TEXT: ""
=== END TRACE ===
```

#### 6. Optional streaming test (manual / new case in `test-markdown-parser.sh`)

Feed opener + `<<<<<<< SE` in chunk 1, `ARCH\n` in chunk 2 → single `ACTION_MARKER` only after chunk 2 (no premature `ACTION_CONTENT` for partial line).

---

## LLM

- ℹ️ **2026-11-30** — Split from capture bug; interim stub explicit per user.
- ℹ️ **2026-11-30** — Phase 3: parser owns hunk markers; consumer [`2026-11-30-FEATURE-always-on-write-capture-display-apply.md`](2026-11-30-FEATURE-always-on-write-capture-display-apply.md).
- ℹ️ **2026-11-30** — `ActionState` pass gate restored; position + regex inside `check_action_attrs` / `check_action_line`. **Capture bug blocked here.**