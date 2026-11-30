# Action block — key/value attribute map (markdown)

**Status:** ⏳

## User decisions required

- 💩 **Interim stub (signature only)** — approve landing **Phase 1** below: `on_action_block` takes `Gee.HashMap<string,string>`, **always empty map** until Phase 2 parses; log when the `<<…>>` line had non-empty attr text (see **Proposed fix → Phase 1**).
- 💩 **Full parse** — approve **Phase 2** (attribute **`ActionState`** machine + `check_action_attrs` + test 9 trace) before product Vala beyond the stub.
- 💩 **Hunk marker events** — approve **Phase 3** before capture GTK/Stream rely on `on_action_marker` ([`2026-11-30-FEATURE-always-on-write-capture-display-apply.md`](2026-11-30-FEATURE-always-on-write-capture-display-apply.md)).

## User reported

- 🔷 Phase 2 capture doc assumed markdown passes a **key/value attribute map**; Phase 1 only passes a raw attr **string** on [`on_action_block`](../../libocmarkdown/RenderBase.vala).
- 🔷 Split markdown work into its own bug; **do not** bundle full parser changes inside the capture bug.
- 🔷 Until full parse is approved: change **signature** only, pass **empty** map, **log** that attrs are unimplemented (pointer to this file).
- 🔷 Aider header lines (`<<<<<<< SEARCH`, `=======`, `>>>>>>> REPLACE`) must be **parser events** so renderer and EditMode both react — not duplicated sniffing in GTK + Stream.
- 🔷 **Hold-off on suspicious line starts** — at line start inside the block, `HOLD_*` while a marker spelling can still match; **no** `ACTION_CONTENT` until mismatch (pump pending) or newline (commit marker/content).
- 🔷 **Attr tail** — **attribute state machine** on the `<<…>>` line: **short string tokens** (suffix deltas only); position gates per state; **regex** only to commit pairs when the state machine says pull — never “buffer whole line then loop chars again”.
- 🔷 **Body markers** — separate **line/state machine** for `<<<<<<< SEARCH` / `=======` / `>>>>>>> REPLACE`: token feed at line start, hold quiet only while the FSM can still match; on mismatch **pump buffered tokens as body** (`ACTION_CONTENT`) and clear candidate state (no full-line re-scan).

## Success scenario

- `<<write file="lib/Foo.vala">>` → `on_action_block(true, "write", map)` with `map["file"] == "lib/Foo.vala"`.
- [`tests/markdown/repro-action-write-block.md`](../../tests/markdown/repro-action-write-block.md) trace lists `ACTION_MARKER` for the three Aider lines; `<schema …>` lines stay `ACTION_CONTENT` only.
- Streaming repro: split before `SEARCH` newline → `action_state == HOLD` (no pass) until `\n`, then regex commit.
- Interim stub does not crash renderers; [`DummyRenderer`](../../libocmarkdown/DummyRenderer.vala) trace shows empty map + log when attr text was non-empty.

## Current behavior

- **Phase 1 (shipped)**
  - [`BlockMap.peek`](../../libocmarkdown/BlockMap.vala) splits the `<<…>>` line → tag + tail string in `lang_out`.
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

Every `check_action_*` **starts with `switch (this.action_state)`**. Attr states **never pass upstream** (peek stays `-1` until tag line done). Body states **`BODY`** pass / **`HOLD`** quiet. Position/`index_of`/`has_prefix` inside transitions; **regex** commits attrs or marker lines when state allows.

**Attribute states** (the `<<write file="…">>` line — token-fed, required)

| State | Pass upstream? | On each token / position |
|-------|----------------|-------------------------|
| `ATTR_LINE_WAIT` | No | Line missing `>>` or `\n` — stay |
| `TAG` | No | Build `action_tag` until ` ` or end of tag token |
| `ATTR_WS` | No | Skip WS; next non-ws → `ATTR_KEY` or line end → `ATTR_DONE` |
| `ATTR_KEY` | No | Accumulate key until `=` (position in token) |
| `ATTR_EQ` | No | Expect `"` or `'` → `ATTR_VAL` |
| `ATTR_VAL` | No | Accumulate until closing quote; store pair; → `ATTR_WS`. Mid-quote without close in token → stay |
| `ATTR_DONE` | No | Line complete: optional **regex** sweep tail for missed pairs; ready for `handle()` → `BODY` |

**Body states** (inside block)

| State | Pass upstream? | On each token |
|-------|----------------|---------------|
| `BODY` | Yes (unless entering hold) | Normal `ACTION_CONTENT` |
| `HOLD` | No | `marker_maybe`; at `\n` regex marker vs body → `BODY` |

**Terms**

| Word | Meaning |
|------|--------|
| **Tag line** | Whole-line `<<write …>>`; **`action_tag`** + **`action_attrs`**. |
| **Body** | Inside the block → **`ACTION_CONTENT`**. |
| **Token** | New suffix only (`payload.substring(attr_fed)` / chunk slice). |

- **Mid-line** unchanged: `check_action_newline`. Closer: `peek_action_end` before `check_action_line`.

---

### Phase 1 — Interim API (signature + empty map + log) ⏳ user-approved stub only

**Goal:** Match future API without parsing; no silent wrong data.

**Pass:** Test 9 still passes after trace text update; non-empty attr tail on the tag line logs once per block start.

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

### Phase 2 — Attribute state machine (tag line) ⏳ awaiting approval

**Goal:** Fill **`action_tag`** + **`action_attrs`** while the `<<…>>` **tag line** streams. **`check_action_attrs`** feeds **token** suffixes into the **attribute `ActionState` machine** (table above). **No char loops** — use `index_of` / `has_prefix` on each token. **Regex** only in **`ATTR_DONE`** (commit / catch-up), not instead of the machine.

**Pass:** Trace shows `attrs=1 keys file=lib/Foo.vala`; remove interim `GLib.warning`.

**Named methods:** `check_action_attrs` on [`BlockMap`](../../libocmarkdown/BlockMap.vala).

#### 1. `libocmarkdown/BlockMap.vala` — fields

```vala
		private enum ActionState {
			ATTR_LINE_WAIT,
			TAG,
			ATTR_WS,
			ATTR_KEY,
			ATTR_EQ,
			ATTR_VAL,
			ATTR_DONE,
			BODY,
			HOLD,
		}

		public Gee.HashMap<string, string> action_attrs {
			get;
			private set;
			default = new Gee.HashMap<string, string>();
		}

		/** Tag from `<<tag …>>` (e.g. write). Phase 2 rename from `action_open`. */
		public string action_tag { get; private set; }

		ActionState action_state { get; set; default = ActionState.ATTR_LINE_WAIT; }
		string attr_key { get; set; default = ""; }
		string attr_val { get; set; default = ""; }
		unichar attr_quote { get; set; default = '\0'; }
		/** Bytes of tag-line payload already fed through the attr state machine. */
		int attr_fed { get; set; default = 0; }
		private static GLib.Regex? action_attr_regex = null;
```

#### 2. `check_action_attrs`

**Contract:** `peek()` passes **only the new token** `payload.substring(attr_fed)` and updates `attr_fed`. Returns **`-1`** while `action_state` is attr-phase (no upstream). **`0`** when **`ATTR_DONE`** (tag line ready).

**Required:** `switch (this.action_state)` on each token — advance using **position** on the token (+ scratch `attr_key` / `attr_val` / `action_tag` where needed). Do **not** re-walk full payload from 0.

```vala
		public int check_action_attrs(string token, bool line_complete)
		{
			if (!line_complete) {
				this.action_state = ActionState.ATTR_LINE_WAIT;
				return -1;
			}
			switch (this.action_state) {
				case ActionState.ATTR_LINE_WAIT:
				case ActionState.TAG:
					var sp = token.index_of_char(' ');
					if (sp < 0) {
						this.action_tag += token;
						this.action_state = ActionState.TAG;
						return -1;
					}
					this.action_tag += token.substring(0, sp);
					token = token.substring(sp);
					this.action_state = ActionState.ATTR_WS;
					break;
				case ActionState.ATTR_WS:
					token = token.lstrip();
					if (token == "") {
						return -1;
					}
					this.action_state = ActionState.ATTR_KEY;
					this.attr_key = "";
					break;
				case ActionState.ATTR_KEY:
					var eq = token.index_of_char('=');
					if (eq < 0) {
						this.attr_key += token;
						return -1;
					}
					this.attr_key += token.substring(0, eq);
					token = token.substring(eq + 1);
					this.action_state = ActionState.ATTR_EQ;
					break;
				case ActionState.ATTR_EQ:
					token = token.lstrip();
					if (token.length == 0) {
						return -1;
					}
					this.attr_quote = token.get_char(0);
					if (this.attr_quote != '"' && this.attr_quote != '\'') {
						this.action_state = ActionState.ATTR_DONE;
						return this.commit_attr_tail_regex("");
					}
					token = token.substring(1);
					this.action_state = ActionState.ATTR_VAL;
					this.attr_val = "";
					break;
				case ActionState.ATTR_VAL:
					var q = this.attr_quote.to_string();
					var end = token.index_of(q);
					if (end < 0) {
						this.attr_val += token;
						return -1;
					}
					this.attr_val += token.substring(0, end);
					this.action_attrs[this.attr_key] = this.attr_val;
					this.attr_key = "";
					this.attr_val = "";
					token = token.substring(end + q.length);
					this.action_state = ActionState.ATTR_WS;
					break;
				case ActionState.ATTR_DONE:
					return 0;
				default:
					return 0;
			}
			if (token != "") {
				return this.check_action_attrs(token, line_complete);
			}
			return -1;
		}

		private int commit_attr_tail_regex(string tail)
		{
			if (action_attr_regex == null) {
				action_attr_regex = new GLib.Regex(
					"""(\w+)\s*=\s*"([^"]*)"""");
			}
			GLib.MatchInfo? mi = null;
			if (tail != "" && action_attr_regex.match_all(tail, 0, out mi)) {
				while (mi.matches()) {
					this.action_attrs[mi.fetch(1)] = mi.fetch(2);
					mi.next();
				}
			}
			this.action_state = ActionState.ATTR_DONE;
			return 0;
		}
```

**Land:** when the tag line ends with no trailing attr token, transition `ATTR_WS` → **`ATTR_DONE`** + `commit_attr_tail_regex("")`. When closing `>>` arrives mid-`ATTR_VAL`, position gate fails line → stay `ATTR_LINE_WAIT`.

##### Wire in `peek()` — `FormatType.ACTION_BLOCK`

```vala
				var line_complete = stripped.has_suffix(">>")
					&& (line_end != -1 || is_end_of_chunks);
				if (this.attr_fed == 0) {
					this.action_state = ActionState.ATTR_LINE_WAIT;
					this.action_attrs = new Gee.HashMap<string, string>();
					this.action_tag = "";
					this.attr_key = "";
					this.attr_val = "";
					this.attr_quote = '\0';
				}
				if (payload.length > this.attr_fed) {
					var token = payload.substring(
						this.attr_fed, payload.length - this.attr_fed);
					if (this.check_action_attrs(token, line_complete) == -1) {
						this.attr_fed = payload.length;
						return -1;
					}
					this.attr_fed = payload.length;
				}
				lang_out = "";
```

##### `handle()` — block start

```vala
					this.action_state = ActionState.BODY;
					this.body_pending = "";
					this.parser.current_action = this.action_tag;
```

On `<</action>>`: clear attrs/tag/body_pending/`attr_fed`; `action_state = ATTR_LINE_WAIT`.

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

##### Replace trace tag-line start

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

Split `<<<<<<< SE` in chunk 1, `ARCH\n` in chunk 2 → single `ACTION_MARKER` only after chunk 2 (no premature `ACTION_CONTENT` for partial line).

---

## LLM

- ℹ️ **2026-11-30** — Split from capture bug; interim stub explicit per user.
- ℹ️ **2026-11-30** — Phase 3: parser owns hunk markers; consumer [`2026-11-30-FEATURE-always-on-write-capture-display-apply.md`](2026-11-30-FEATURE-always-on-write-capture-display-apply.md).
- ℹ️ **2026-11-30** — Attr FSM: `TAG`…`ATTR_DONE`; body `BODY`/`HOLD`; no “opener” naming. **Capture bug blocked here.**