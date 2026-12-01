# Action block — key/value attribute map (markdown)

**Status:** ✅

## User decisions required

None.

## Closure (shipped 2026-12-01)

- **Product** — [`ActionBlock.vala`](../../libocmarkdown/ActionBlock.vala), [`Change.vala`](../../libocmarkdown/Change.vala), `ActionKind`, `on_action` / `on_action_marker` / `on_action_body`, attr FSM, body markers + `changes` on marker ends.
- **Verified** — `meson test -C build test-markdown-parser` (suite of 9; **test 9** [`repro-action-write-block.md`](../../tests/markdown/repro-action-write-block.md) trace matches expected).
- **Not in suite** — **test 10** false-hold fixture (see **Proposed fix → Phase 3**); invalid/mismatch shapes → [`2026-12-01-FEATURE-action-block-invalid-markdown.md`](../2026-12-01-FEATURE-action-block-invalid-markdown.md).
- **Downstream** — capture bug may use happy-path callbacks; invalid-block policy is explicitly out of scope here.

## User reported

- 🔷 Phase 2 capture doc assumed markdown passes a **key/value attribute map**; Phase 1 only passes a raw attr **string** on [`on_action_block`](../../libocmarkdown/RenderBase.vala).
- 🔷 Split markdown work into its own bug; **do not** bundle full parser changes inside the capture bug.
- 🔷 Until full parse is approved: change **signature** only, pass **empty** map, **log** that attrs are unimplemented (pointer to this file).
- 🔷 Aider header lines (`<<<<<<< SEARCH`, `=======`, `>>>>>>> REPLACE`) must be **parser events** so renderer and EditMode both react — not duplicated sniffing in GTK + Stream.
- 🔷 **Hold-off on suspicious line starts** — at line start inside the block, `HOLD_*` while a marker spelling can still match; **no** `ACTION_CONTENT` until mismatch (pump pending) or newline (commit marker/content).
- 🔷 **Attr tail** — **attribute state machine** on the `<<…>>` line: **short string tokens** (suffix deltas only); position gates per state; pairs land in **`attrs`** in **`ATTR_VAL`** — **no second regex pass** over the tail.
- 🔷 **Body markers** — coarse `<<<<` / `====` / `>>>>` hold while the line streams; at `\n`, regex `^(<<<<|====|>>>>).*$` + first-char dispatch (`<` / `=` / `>`); on hold bailout **pump pending as body** (`ACTION_CONTENT`).
- 🔷 **`ActionBlock` class** — when peek commits to a streaming `<<…>>` opener, a new **`ActionBlock`** owns tag attrs + body pass/hold until `<<</tag>>` or **bail** (not a real block — flush and **`action_block = null`**). No field reset sweeps on `BlockMap`.

## Success scenario

- `<<write file="lib/Foo.vala">>` → `on_action(true, action_block)` with `action_block.tag == "write"` and `action_block.attrs.get("file")`.
- Test 9 trace: `START ACTION SEARCH` / `END ACTION SEARCH` (divider/replace same pattern) + `ACTION BODY`; marker lines are not body.
- Test 10: line shaped like a marker but fewer than four `<`/`=`/`>` at line start after hold → `ACTION BODY` only (no marker events).
- Streaming: split before valid `SEARCH` newline → `HOLD` until `\n`, then marker event (test 9).
- Interim stub does not crash renderers; [`DummyRenderer`](../../libocmarkdown/DummyRenderer.vala) trace shows empty map + log when attr text was non-empty.

## Current behavior

- **Shipped (this report)**
  - Whole-line opener → `ActionBlock` with parsed **`tag`** + **`attrs`**; `on_action(true, block)`.
  - Body streaming + hunk markers → `on_action_body` / `on_action_marker`; `ActionBlock.changes` on marker ends.
  - Closer `<</tag>>` → `on_action(false, block)`.

## Codebase observed behavior

- [`libocmarkdown/Parser.vala`](../../libocmarkdown/Parser.vala) — `ActionKind`, `FormatType.ACTION_SEARCH` / `ACTION_DIVIDER` / `ACTION_REPLACE` (renderer via `on_node` → `on_action_marker`).
- Downstream: [`2026-11-30-FEATURE-always-on-write-capture-display-apply.md`](../2026-11-30-FEATURE-always-on-write-capture-display-apply.md) — wire `Stream` to `on_action` / markers / `changes`.

## Debugging

### Current debug output

- [`tests/markdown/repro-action-write-block.md`](../../tests/markdown/repro-action-write-block.md) — `meson test -C build test-markdown-parser` test 9.

### Debug code added (remove when complete)

None.

## Proposed fix

**Doc shape:** each change is **`#### N. path/to/file — topic`**, then **`##### Add` / `##### Replace` / `##### Remove`** with a **`**Where:**`** line (method or branch). No orphan “wire” blocks without file + edit kind ([`guide-to-writing-plans.md` Edit syntax](../../docs/guide-to-writing-plans.md#edit-syntax-contract)).

**Blocks:** capture bug is **blocked on this file** — land Phases 1→3 here before [`2026-11-30-FEATURE-always-on-write-capture-display-apply.md`](2026-11-30-FEATURE-always-on-write-capture-display-apply.md).

**Verify proposed Vala:** [`docs/coding-standards-router.md`](../../docs/coding-standards-router.md) — `gee-hashmap-access`, `property-initialization`, `switch-case`, `method-names-new-methods`, `debug-warning-statements`. **Required:** **`ActionBlock`** (`state`, `tag`, `attrs`) owns pass vs hold; attrs FSM; body **`GLib.Regex`** once at `\n` in **`HOLD`**. No `action_` prefix on members inside **`ActionBlock`**.

**Naming:** new class **`ActionBlock`** ([`ActionBlock.vala`](../../libocmarkdown/ActionBlock.vala)). Pass/hold methods live on that class: **`check_attrs`**, **`check_line`** only (no extra helpers). [`BlockMap`](../../libocmarkdown/BlockMap.vala) keeps **`peek_action_end`**, **`handle_action_result`** — delegate to `action_block` when non-null. **`tag`** + **`attrs`** on **`ActionBlock`** (Phase 2 **rename** shipped `action_open` on `BlockMap` → **`tag`** on block instance). No `feed_*` / `pump_*` / **`reset_*`** — drop instance instead.

**Architecture — `ActionBlock` owns the open block**

| Layer | Role |
|-------|------|
| **`BlockMap`** | Line/block **classification** (`peek`, `peek_action_end`). Holds `ActionBlock? action_block`. **Only** calls into it: **`check_attrs`** (opener line) and **`check_line`** (body line) — never reads **`attr_fed`**, never sets **`state`**. |
| **`ActionBlock`** | Tag attrs FSM + body pass/hold + marker regex + **`changes`** (`Markdown.Change`). Owns **`attr_fed`**, all **`state`** transitions. Created on opener; destroyed on close/bail. |
| **Lifecycle** | `new ActionBlock(parser)` ≈ fresh parser state — no field sweep on `BlockMap`. |

- 🔷 **`State`** enum + field **`state`** on **`ActionBlock`** only; **`check_attrs`** / **`check_line`** each **start with `switch (this.state)`**.
- Attr states **never pass upstream** (peek `-1` until tag line done). Body **`BODY`** / **`HOLD`**; **`GLib.Regex` only at `\n`** — `^(<<<<|====|>>>>).*$`.

**Attribute states** (the `<<write file="…">>` line — token-fed, required)

| State | Pass upstream? | On each token / position |
|-------|----------------|-------------------------|
| `ATTR_LINE_WAIT` | No | Line missing `>>` or `\n` — stay |
| `TAG` | No | Build `tag` until ` ` or end of tag token |
| `ATTR_WS` | No | Skip WS; next non-ws → `ATTR_KEY` or line end → `ATTR_DONE` |
| `ATTR_KEY` | No | Accumulate key until `=` (position in token) |
| `ATTR_EQ` | No | Expect `"` or `'` → `ATTR_VAL` |
| `ATTR_VAL` | No | Accumulate until closing quote; store pair; → `ATTR_WS`. Mid-quote without close in token → stay |
| `ATTR_DONE` | No | Tag line fully parsed (`>>` + newline); map already filled; `handle()` → `BODY` |

**Body states** (inside block)

| State | Pass upstream? | On each token |
|-------|----------------|---------------|
| `BODY` | Yes (unless entering hold) | Normal `ACTION_CONTENT` |
| `HOLD` | No | Partial: coarse `<<<<` / `====` / `>>>>` prefix. At `\n`: `^(<<<<|====|>>>>).*$` → marker or body → `BODY` |

**Terms**

| Word | Meaning |
|------|--------|
| **Tag line** | Whole-line `<<write …>>`; **`tag`** + **`attrs`**. |
| **Body** | Inside the block → **`ACTION_CONTENT`**. |
| **Token** | New suffix only (`payload.substring(attr_fed)` / chunk slice). |

- **Mid-line** unchanged: `check_action_newline`. Closer: `peek_action_end` before `check_line`.

**Downstream streaming contract** — [`2026-11-30-FEATURE-always-on-write-capture-display-apply.md`](2026-11-30-FEATURE-always-on-write-capture-display-apply.md)

- 🔷 **Hooks:** `on_action(is_start, ActionBlock)` · `on_action_marker(is_start, ActionKind)` · `on_action_body(text)`.
- 🔷 **GTK:** `on_action(true)`, marker **start**, `on_action_body`.
- 🔷 **Tool / `Stream`:** **`ActionBlock.changes`** (`Markdown.Change`: **`kind`** + **`body`**) built in parser on marker **ends**; **`on_action(false, block)`** → apply (see capture bug). No EditMode **`Change`** type.
- 🔷 **`check_line`** → marker + body; **`do_block`** → `on_action`.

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

### Phase 2 — `ActionBlock` class (attrs + body) ⏳ awaiting approval

**Goal:** One [`ActionBlock.vala`](../../libocmarkdown/ActionBlock.vala): **`check_attrs`** (tag line FSM) and **`check_line`** (body **`BODY`/`HOLD`**, marker regex, renderer callbacks). **No** follow-up “patch” sections on this file in Phase 3.

**Pass:** Trace shows `attrs=1 keys file=lib/Foo.vala`; remove interim `GLib.warning`. (Marker trace lines land with Phase 3 parser hooks.)

**Named methods on `ActionBlock`:** **`check_attrs`**, **`check_line`** only.

#### 1. `libocmarkdown/meson.build`

**Where:** `libocmarkdown` Vala source list.

##### Add

```meson
  'ActionBlock.vala',
  'Change.vala',
```

#### 2. `libocmarkdown/ActionBlock.vala` — full class (attrs + body + `changes`)

**Where:** new source file in `libocmarkdown/` — **single proposal block** for the whole class.

##### Add — class, fields, constructor

```vala
	public class ActionBlock : Object {
		Parser parser;

		private enum State {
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

		public Gee.HashMap<string, string> attrs {
			get;
			private set;
			default = new Gee.HashMap<string, string>();
		}

		/** Tag from `<<tag …>>` (e.g. write). */
		public string tag { get; private set; default = ""; }

		State state { get; set; default = State.ATTR_LINE_WAIT; }
		string attr_key { get; set; default = ""; }
		string attr_val { get; set; default = ""; }
		unichar attr_quote { get; set; default = '\0'; }
		int attr_fed { get; set; default = 0; }

		string body_pending { get; set; default = ""; }
		string segment_body { get; set; default = ""; }
		private static GLib.Regex? action_marker_regex = null;

		/** One row per marker **end** — tool input (`kind` + `body`). */
		public Gee.ArrayList<Change> changes {
			get; private set; default = new Gee.ArrayList<Change>(); }

		public ActionBlock(Parser parser) {
			this.parser = parser;
		}
```

##### Add — file `libocmarkdown/Change.vala` (same phase; **`ActionKind`** enum in Phase 3 **#### 1**)

```vala
namespace Markdown {
	public class Change : Object {
		public ActionKind kind { get; construct set; }
		public string body { get; construct set; }

		public Change(ActionKind kind, string body) {
			Object(kind: kind, body: body);
		}
	}
}
```

##### Add — method `check_attrs`

**Where:** inside `ActionBlock` (same file). **Single entry from `BlockMap.peek()`** for the opener line.

- **Args:** full tag-line **`payload`** (inside `<<…>>`), **`line_complete`** (`>>` present and newline or EOS).
- **Owns:** `attr_fed` — each call feeds `payload.substring(attr_fed)`, then sets `attr_fed = payload.length`.
- **Returns:** **`-1`** need more data; **`1`** tag line parsed (**`state` → `BODY`**); **`0`** reject / bail opener.
- **`switch (this.state)`** on the new token suffix only — no full-payload rewalk from 0.

```vala
		public int check_attrs(string payload, bool line_complete)
		{
			if (!line_complete) {
				this.state = State.ATTR_LINE_WAIT;
				return -1;
			}
			if (payload.length <= this.attr_fed) {
				return -1;
			}
			var token = payload.substring(
				this.attr_fed, payload.length - this.attr_fed);
			this.attr_fed = payload.length;
			switch (this.state) {
				case State.ATTR_LINE_WAIT:
				case State.TAG:
					var sp = token.index_of_char(' ');
					if (sp < 0) {
						this.tag += token;
						this.state = State.TAG;
						return -1;
					}
					this.tag += token.substring(0, sp);
					token = token.substring(sp);
					this.state = State.ATTR_WS;
					break;
				case State.ATTR_WS:
					token = token.lstrip();
					if (token == "") {
						return -1;
					}
					this.state = State.ATTR_KEY;
					this.attr_key = "";
					break;
				case State.ATTR_KEY:
					var eq = token.index_of_char('=');
					if (eq < 0) {
						this.attr_key += token;
						return -1;
					}
					this.attr_key += token.substring(0, eq);
					token = token.substring(eq + 1);
					this.state = State.ATTR_EQ;
					break;
				case State.ATTR_EQ:
					token = token.lstrip();
					if (token.length == 0) {
						return -1;
					}
					this.attr_quote = token.get_char(0);
					if (this.attr_quote != '"' && this.attr_quote != '\'') {
						this.state = State.BODY;
						return 1;
					}
					token = token.substring(1);
					this.state = State.ATTR_VAL;
					this.attr_val = "";
					break;
				case State.ATTR_VAL:
					var q = this.attr_quote.to_string();
					var end = token.index_of(q);
					if (end < 0) {
						this.attr_val += token;
						return -1;
					}
					this.attr_val += token.substring(0, end);
					this.attrs.set(this.attr_key, this.attr_val);
					this.attr_key = "";
					this.attr_val = "";
					token = token.substring(end + q.length);
					this.state = State.ATTR_WS;
					break;
				case State.ATTR_DONE:
					this.state = State.BODY;
					return 1;
				default:
					return -1;
			}
			if (token != "") {
				// Land: loop — re-run attr `switch` on remaining `token` in this
				// call only (do not call `check_attrs` again from inside).
			}
			if (line_complete && this.state == State.ATTR_WS) {
				this.state = State.BODY;
				return 1;
			}
			return -1;
		}
```

**Land:** tag line done → **`state = BODY`**, return **`1`**. Mid-**`ATTR_VAL`** without line end → `-1`. **`BlockMap` never assigns `state`**. Leftover **`token`** in one peek: **`while (token != "")`** around the attr **`switch`** (inline; no extra methods).

##### Add — method `check_line`

**Where:** same file. [`BlockMap.handle_action_result`](../../libocmarkdown/BlockMap.vala) delegates here when `peek_result == 0` and `action_block != null` (wire in Phase 3 **#### 4**).

- `switch (state)` — **`BODY` / `HOLD` only**; **`if (rest.contains("\n")) break;`** then partial line logic, **`return true`**; fall through to newline path.
- Body to renderer **and** **`segment_body`**; on each **`on_action_marker(false, kind)`** → **`changes.add(new Change(kind, segment_body))`**, clear **`segment_body`** (marker **starts** do not add).
- Newline path: **`stripped = line.strip()`**; reverse guard **`state != HOLD || !regex.match(stripped)`** → body + **`return false`** after clear; marker path (no **`else`**) → same clear, **`return false`**.

```vala
		public bool check_line(ref int chunk_pos, string chunk)
		{
			var rest = chunk.substring(chunk_pos, chunk.length - chunk_pos);
			var renderer = this.parser.renderer;
			switch (this.state) {
				case State.BODY:
					if (rest.contains("\n")) {
						break;
					}
					var lead = rest.lstrip();
					if (lead.length > 0
							&& (lead.has_prefix("<<<<") || lead.has_prefix("====") || lead.has_prefix(">>>>"))) {
						this.state = State.HOLD;
						this.body_pending = rest;
					} else {
						renderer.on_action_body(rest);
						this.segment_body += rest;
					}
					chunk_pos = chunk.length;
					this.parser.at_line_start = false;
					return true;
				case State.HOLD:
					if (rest.contains("\n")) {
						break;
					}
					this.body_pending += rest;
					var hold_lead = this.body_pending.lstrip();
					if (hold_lead.length > 0
							&& (hold_lead.has_prefix("<<<<") || hold_lead.has_prefix("====") || hold_lead.has_prefix(">>>>"))) {
						chunk_pos = chunk.length;
						this.parser.at_line_start = false;
						return true;
					}
					renderer.on_action_body(this.body_pending);
					this.segment_body += this.body_pending;
					this.body_pending = "";
					this.state = State.BODY;
					chunk_pos = chunk.length;
					this.parser.at_line_start = false;
					return true;
				default:
					break;
			}
			var nl = rest.index_of_char('\n');
			var in_chunk = rest.substring(0, nl);
			var line = (this.body_pending != "") ? (this.body_pending + in_chunk) : in_chunk;
			var stripped = line.strip();
			if (action_marker_regex == null) {
				action_marker_regex = new GLib.Regex("^(<<<<|====|>>>>).*$");
			}
			if (this.state != State.HOLD || !action_marker_regex.match(stripped)) {
				renderer.on_action_body(line);
				this.segment_body += line;
				this.body_pending = "";
				this.state = State.BODY;
				chunk_pos += in_chunk.length;
				this.parser.at_line_start = false;
				return false;
			}
			if (stripped[0:1] == "<") {
				renderer.on_action_marker(true, ActionKind.SEARCH);
			} else if (stripped[0:1] == ">") {
				renderer.on_action_marker(true, ActionKind.REPLACE);
				renderer.on_action_marker(false, ActionKind.REPLACE);
				this.changes.add(new Change(ActionKind.REPLACE, this.segment_body));
				this.segment_body = "";
			} else {
				renderer.on_action_marker(false, ActionKind.SEARCH);
				this.changes.add(new Change(ActionKind.SEARCH, this.segment_body));
				this.segment_body = "";
				renderer.on_action_marker(true, ActionKind.DIVIDER);
				renderer.on_action_marker(false, ActionKind.DIVIDER);
				this.changes.add(new Change(ActionKind.DIVIDER, this.segment_body));
				this.segment_body = "";
			}
			this.body_pending = "";
			this.state = State.BODY;
			chunk_pos += in_chunk.length;
			this.parser.at_line_start = false;
			return false;
		}
```

#### 3. `libocmarkdown/BlockMap.vala` — field `action_block`

**Where:** `BlockMap` class body.

##### Add

```vala
		public ActionBlock? action_block { get; private set; }
```

#### 4. `libocmarkdown/BlockMap.vala` — `peek()`, action opener branch

**Where:** `peek()` — `if (matched_block == FormatType.ACTION_BLOCK)` after `payload` is validated (not closer, not empty).

##### Remove

```vala
				var sp = payload.index_of_char(' ');
				if (sp < 0) {
					this.action_open = payload;
					lang_out = "";
				} else {
					this.action_open = payload.substring(0, sp);
					lang_out = payload.substring(sp).strip();
				}
```

##### Replace

```vala
				if (this.action_block == null) {
					this.action_block = new ActionBlock(this.parser);
				}
				var line_complete = stripped.has_suffix(">>")
					&& (line_end != -1 || is_end_of_chunks);
				var attr_peek = this.action_block.check_attrs(
					payload, line_complete);
				if (attr_peek < 0) {
					if (line_end == -1 && !is_end_of_chunks) {
						return -1;
					}
				}
				if (attr_peek == 0) {
					return 0;
				}
				lang_out = "";
```

*(When `attr_peek == 1`, keep existing byte_length / `return 1` tail in this branch.)*

#### 5. `libocmarkdown/BlockMap.vala` — `handle()`, open `ACTION_BLOCK`

**Where:** `handle()` — `case FormatType.ACTION_BLOCK:` when the block opens (before `do_block(true, …)`).

##### Remove

```vala
					if (this.action_open.length == 0) {
						return false;
					}
					this.parser.current_action = this.action_open;
```

##### Replace

```vala
					if (this.action_block == null) {
						return false;
					}
					this.parser.current_action = this.action_block.tag;
```

**Land:** **`BODY`** was already set inside **`check_attrs`** when it returned **`1`**. **`BlockMap` does not touch `ActionBlock.state`.**

#### 6. `libocmarkdown/BlockMap.vala` — `handle_action_result`, block close

**Where:** `handle_action_result` — after closer consumed (`peek_result > 0`), same place as `this.parser.current_action = ""` today.

##### Add

```vala
			this.action_block = null;
```

*(Bail path — peek/action false positive — also nulls `action_block`; land when defined.)*

#### 7. `libocmarkdown/Parser.vala` — `do_block`, `on_action`

**Where:** `do_block` — `case FormatType.ACTION_BLOCK:` (replaces Phase 1 interim stub).

##### Replace

```vala
				case FormatType.ACTION_BLOCK:
					if (this.blockmap.action_block != null) {
						this.renderer.on_action(
							is_start, this.blockmap.action_block);
					}
					break;
```

##### Remove (Phase 1 interim stub)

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

Start passes `action_block.attrs`; end passes empty map (trace `attrs=0 keys`).

#### 8. `libocmarkdown/DummyRenderer.vala` — trace attr keys

**Where:** `on_action_block` override.

##### Replace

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

#### 9. Tests

##### Replace — `tests/markdown/repro-action-write-block-expected-trace.txt` (tag line start)

```text
START ACTION_BLOCK action=write attrs=1 keys file=lib/Foo.vala
```

##### Replace — same file (block end)

```text
END ACTION_BLOCK action=write attrs=0 keys
```

---

### Phase 3 — Parser hooks + tests (markers) ⏳ awaiting approval

**Goal:** Wire **`ActionBlock.check_line`** (defined in Phase 2 **#### 2**): `ActionKind`, `FormatType.ACTION_SEARCH` / `ACTION_DIVIDER` / `ACTION_REPLACE`, **`RenderBase`** callbacks, **`BlockMap.handle_action_result`**, traces, test 9/10.

**Pass:** Test 9 — `START/END ACTION SEARCH` (etc.) trace + `ACTION BODY`; test 10 — false hold → body only.

**Not in this phase:** further edits split out of Phase 2 **`ActionBlock.vala`** header.

#### 1. `libocmarkdown/Parser.vala` — `ActionKind` (in `namespace Markdown`)

##### Add

```vala
	public enum ActionKind {
		SEARCH,
		DIVIDER,
		REPLACE,
	}
```

#### 2. `libocmarkdown/Parser.vala` — `FormatType`

**Where:** `FormatType` enum (after `ACTION_CONTENT`).

##### Add

```vala
		ACTION_SEARCH,
		ACTION_DIVIDER,
		ACTION_REPLACE,
```

#### 3. `libocmarkdown/RenderBase.vala` — `on_action`, `on_action_marker`, `on_action_body`

**Where:** public virtual hooks (replace shipped **`on_action_block`** / **`on_action_content`** when Phases 2–3 land).

##### Add — block start/end (passes **`ActionBlock`**)

```vala
		public virtual void on_action(bool is_start, ActionBlock block) {}
```

##### Remove — Phase 1 / interim

```vala
		public virtual void on_action_block(bool is_start, string action, Gee.HashMap<string, string> attrs)
```

##### Add — marker segment (no action string)

```vala
		public virtual void on_action_marker(bool is_start, ActionKind kind) {}
```

##### Replace — body (text only)

```vala
		public virtual void on_action_body(string text) {}
```

##### Remove

```vala
		public virtual void on_action_content(string action, string text) {}
```

##### Replace — `on_node` `ACTION_CONTENT` case

```vala
				case FormatType.ACTION_CONTENT:
					this.on_action_body(s1);
					return;
```

##### Add — `on_node` `ACTION_SEARCH` / `ACTION_DIVIDER` / `ACTION_REPLACE` cases

```vala
				case FormatType.ACTION_SEARCH:
				case FormatType.ACTION_DIVIDER:
				case FormatType.ACTION_REPLACE:
					var kind = ActionKind.SEARCH;
					if (type == FormatType.ACTION_DIVIDER) {
						kind = ActionKind.DIVIDER;
					} else if (type == FormatType.ACTION_REPLACE) {
						kind = ActionKind.REPLACE;
					}
					this.on_action_marker(is_start, kind);
					return;
```

**Land:** **`on_action(false, block)`** before `action_block = null` so tool can read **`block.attrs`** on close.

#### 4. `libocmarkdown/BlockMap.vala` — `handle_action_result`

**Where:** `handle_action_result(int peek_result, …)` in [`BlockMap.vala`](../../libocmarkdown/BlockMap.vala).

##### Remove — `peek_result == 0` (today’s inline body flush)

```vala
			if (peek_result == 0) {
				var remaining = chunk.substring(chunk_pos, chunk.length - chunk_pos);
				if (!remaining.contains("\n")) {
					this.parser.renderer.on_node(FormatType.ACTION_CONTENT, false, remaining, this.parser.current_action);
					return true;
				}
				var newline_pos = chunk.index_of_char('\n', chunk_pos);
				var action_text = chunk.substring(chunk_pos, newline_pos - chunk_pos);
				this.parser.renderer.on_node(FormatType.ACTION_CONTENT, false, action_text, this.parser.current_action);
				chunk_pos = newline_pos;
				this.parser.at_line_start = false;
				return false;
			}
```

##### Replace — `peek_result == 0`

```vala
			if (peek_result == 0) {
				if (this.action_block == null) {
					return this.check_action_newline(ref chunk_pos, chunk);
				}
				return this.action_block.check_line(ref chunk_pos, chunk);
			}
```

**Note:** `this.action_block = null` on block close is Phase 2 **#### 6** (not duplicated here).

#### 5. `libocmarkdown/DummyRenderer.vala` — trace `on_action_marker` + `on_action_body`

##### Replace — `on_action_block` → `on_action`

```vala
		public override void on_action(bool is_start, ActionBlock block)
		{
			print_indent();
			if (block.attrs.size == 0) {
				stdout.printf(
					"%s ACTION tag=%s attrs=0 keys\n",
					is_start ? "START" : "END",
					block.tag);
				return;
			}
			foreach (var entry in block.attrs) {
				stdout.printf(
					"%s ACTION tag=%s attrs=%zu keys %s=%s\n",
					is_start ? "START" : "END",
					block.tag,
					block.attrs.size,
					entry.key,
					entry.value);
			}
		}
```

##### Add — `on_action_marker`

```vala
		public override void on_action_marker(bool is_start, ActionKind kind)
		{
			print_indent();
			var kind_name = "SEARCH";
			if (kind == ActionKind.DIVIDER) {
				kind_name = "DIVIDER";
			} else if (kind == ActionKind.REPLACE) {
				kind_name = "REPLACE";
			}
			stdout.printf("%s ACTION %s\n", is_start ? "START" : "END", kind_name);
		}
```

##### Add — `on_action_body`

```vala
		public override void on_action_body(string text)
		{
			print_indent();
			stdout.printf("ACTION BODY text=\"%s\"\n", text);
		}
```

#### 6. Tests — markdown parser traces

##### Replace — file `tests/markdown/repro-action-write-block-expected-trace.txt`

```text
=== CALLBACK TRACE ===
START ACTION tag=write attrs=1 keys file=lib/Foo.vala
  START ACTION SEARCH
  ACTION BODY text="
"
  ACTION BODY text="<schema id="x">"
  ACTION BODY text="
"
  END ACTION SEARCH
  START ACTION DIVIDER
  END ACTION DIVIDER
  ACTION BODY text="
"
  ACTION BODY text="<schema id="y">"
  ACTION BODY text="
"
  START ACTION REPLACE
  END ACTION REPLACE
  ACTION BODY text="
"
  END ACTION tag=write attrs=0 keys
TEXT: ""
=== END TRACE ===
```

##### Add — file `tests/markdown/repro-action-marker-false-hold.md`

False hold: e.g. `<<<` (three `<`) inside `<<write>>` — coarse hold never commits; at `\n` no `^(<<<<|====|>>>>)` match (test 10).

##### Add — file `tests/markdown/repro-action-marker-false-hold-expected-trace.txt`

No `START ACTION SEARCH` (etc.) for the invalid marker line.

##### Add — file `tests/test-markdown-parser.sh`

New case after test 9 (wire paths above).

##### Add — manual streaming note (harness)

Split `<<<<` then `<<< SEARCH\n` across chunks → one `START ACTION SEARCH` after `\n`; no premature `ACTION BODY`.

---

## LLM

- ℹ️ **2026-11-30** — Split from capture bug; interim stub explicit per user.
- ℹ️ **2026-11-30** — Phase 3: parser owns hunk markers; consumer [`2026-11-30-FEATURE-always-on-write-capture-display-apply.md`](2026-11-30-FEATURE-always-on-write-capture-display-apply.md).
- ℹ️ **2026-11-30** — Attr FSM: `TAG`…`ATTR_DONE`; body `BODY`/`HOLD`; no “opener” naming. **Capture bug blocked here.**
- 🔷 **2026-12-01** — User: **`ActionBlock`** class owns tag/body pass state; `BlockMap` delegates; **`null` instance** replaces reset sweeps.
- 🔷 **2026-12-01** — Downstream: start tag → mode (markers) → body chunks → per-hunk complete; tool ignores slice stream (capture bug).
- 🔷 **2026-12-01** — **`on_action(is_start, ActionBlock)`**, **`on_action_marker(is_start, kind)`**, **`on_action_body(text)`**; tool on **marker end** + **action end** only.
- ✅ **2026-12-01** — User closed report; test 9 green; invalid shapes split to [`2026-12-01-FEATURE-action-block-invalid-markdown.md`](../2026-12-01-FEATURE-action-block-invalid-markdown.md).