# Edit-mode `write` activation + fence stream plan not viable for primary models

**Status:** ✅

**Closed** — always-on **`<<write>>`** + **SEARCH/REPLACE** design confirmed (CLI harness). Implementation work continues in [`2026-11-29-FEATURE-always-on-write-stream-implementation.md`](2026-11-29-FEATURE-always-on-write-stream-implementation.md). This file is the **syntax + harness + permissions sketch** archive.

## User decisions required

None (open product choices moved to the implementation report).

## User reported

- 🔷 `write` + fence streaming is not reliable for `ornith-1.5:35b`; always-on `<write>` POC worked without the tool.
- 🔷 This report should document **today’s EditMode**, especially **permissions** and **edit modes**, and the always-on replacement — not extra plan files.

## Success scenario

- Always-on `<<write>>` parser ships for agents that use EditMode stream apply (Pi **`write`**, skills **`edit_mode`**, etc.).
- Outside-project WRITE rules match today’s `build_perm_question()` ([`Request.vala`](../../liboctools/EditMode/Request.vala)).
- Permissions and mode behaviour in this report stay accurate for shipping code and proposed tag parser.

## Current behavior

- Harness (phone + desktop gtktest1)
  - User asks for a mid-file edit.
  - Model calls `write` with `file_path` + `edit_mode`.
  - Harness replies with fence / tag instructions and “do not call `write` again in this message”.
  - Model often emits **think-only** or **empty** assistant content, then calls **`write` again** — see [CLOSED phone session](done/2026-11-23-CLOSED-phone-agent-pi-edit-file-test.md).
- Always-on CLI repro (no `write` tool registered)
  - `ollmchat-cli` with [`tests/data/always-on-edit-brace-poc/`](../../tests/data/always-on-edit-brace-poc/) and `ornith-1.5:35b`.
  - Single assistant turn with `<write file="…">…</write>` (POC used `edit_mode="complete_file"` — drop that attribute); no `tool_calls` — excerpt in [`last-run.txt`](../../tests/data/always-on-edit-brace-poc/last-run.txt).
- Gap
  - No full agent-loop probe: **`write` offered**, edit activated, model must emit **tag** syntax in the continuing stream.

## Permissions

The app **only prompts** when the write target is **outside** the active project. Paths inside the project do not ask ([`build_perm_question()`](../../liboctools/EditMode/Request.vala)).

Always-on `<<write>>` keeps the same inside/outside rule. **Outside project**: user **allow / reject** per existing [`build_perm_question()`](../../liboctools/EditMode/Request.vala) — no session path allow-list. **Several `<<write>>` blocks** in one assistant message: one permission decision per outside target (same pattern as multiple gated writes today). Implementation: [`2026-11-29-FEATURE-always-on-write-stream-implementation.md`](../2026-11-29-FEATURE-always-on-write-stream-implementation.md).

## Edit modes

**Shipping today** — `edit_mode` on **`write`** / **`edit_mode`** ([`Request.vala`](../../liboctools/EditMode/Request.vala), default **`ast_path`**). Always-on plan: **no `edit_mode` on `<write>`** — only `file="…"` and body shape (**Proposed fix**).

**Stream apply** — [`Stream.vala`](../../liboctools/EditMode/Stream.vala) parses assistant **fences** while edit mode is active; rejects hunks that do not match the activated mode.

**Agent-facing names**

- Pi / phone: **`write`** ([`Write.vala`](../../liboctools/EditMode/Write.vala)).
- Skills agent: **`edit_mode`** ([`Tool.vala`](../../liboctools/EditMode/Tool.vala)).

### `complete_file`

- New file or **whole-file** replace on an existing path.
- Body: **plain text** (full file contents). **Not** markdown ``` fences while the **`write`** gate is in use.
- With the tool gate, a bare `` ```lang `` fence in the stream matches this mode ([`Tool.vala`](../../liboctools/EditMode/Tool.vala)).

### `line_numbers`

- Partial edit by **1-based** line range; end line **exclusive** (e.g. `` ```vala:10:15 ``` ``).
- Still in the tool schema; **not recommended** in help text — LLMs are poor at stable line ranges → **drop for always-on** (**Proposed fix**).

### `ast_path`

- Partial edit by symbol path on an **existing** file (shipping tool gate only).
- Fences: `type:Namespace-Class-Method` and suffixes ([`Tool.vala`](../../liboctools/EditMode/Tool.vala)).
- Models rarely name symbols correctly → **not planned for always-on**; partial edits there use **content chunks** only (**Proposed fix**).

### `overwrite`

- **`complete_file`** only; default **`false`** → error if file exists; **`true`** replaces without review gate in tool validation.
- Post-approval diff flow may make this redundant for always-on → likely **drop** the attribute (**Recorded syntax**).

### Always-on gap (not shipping)

- Always-on partial edits: **`<<write>>`** wrapper + **SEARCH/REPLACE** inside ([`system-search-replace.md`](../../tests/data/always-on-edit-brace-poc/system-search-replace.md)). **`<<remove>>` / `<<add>>` abandoned.**
- **XML / HTML targets** — if **`<<…>>`** holds in harness, normal `<` in file content should not clash with controls — **Testing phases** (phase 8).

## Codebase observed behavior

- [`Request.vala`](../../liboctools/EditMode/Request.vala) — validation of `edit_mode`, permission build, tool result instructs tag/fence shape for the **same** assistant message.
- [`Stream.vala`](../../liboctools/EditMode/Stream.vala) — fence streaming and apply; mode mismatch errors.
- [`Write.vala`](../../liboctools/EditMode/Write.vala) — Pi schema + short help for tag attributes.

## Debugging

### Current debug output

- Archived phone session — [done/2026-11-23-CLOSED-phone-agent-pi-edit-file-test.md](done/2026-11-23-CLOSED-phone-agent-pi-edit-file-test.md).
- Always-on POC — [`last-run.txt`](../../tests/data/always-on-edit-brace-poc/last-run.txt).

### Debug code added (remove when complete)

- None.

## Proposed fix

Always-on `<<write>>` in assistant text (retire tool-gated activation per agent when always-on ships — **User decisions required**). **No product parser** until **Testing phases** pass on delimiter + models. Prefer the examples below over enum lists.

### Recorded syntax (authoritative for spec work)

- **`<<write file="…">>`** — only **`file`** on the tag (no `edit_mode`, no `overwrite`, no AST).
- **New file** — full body as plain text inside `<<write>>` … `<</write>>`.
- **Partial edit** — Aider-style **SEARCH/REPLACE inside** the same `<<write>>` block (not whole-file rewrite). Markers: `<<<<<<< SEARCH`, `=======`, `>>>>>>> REPLACE`. SEARCH must match file bytes exactly; keep hunks small.
- **`<<…>>` on `write`** so file content can use normal single-angle XML/HTML.
- **Abandoned:** `<<remove>>` / `<<add>>`, `---`, `after`, `<<replace>>` (failed harness compliance).

### Tag vocabulary (always-on, v0)

- Outer: `<<write file="path">>`, `<</write>>`.
- Inner (existing files): SEARCH/REPLACE only — see [`system-search-replace.md`](../../tests/data/always-on-edit-brace-poc/system-search-replace.md).
- Go/no-go for a product parser follows **Testing phases**, not **User decisions required**.

### Examples — new or whole file

POC shape ([`last-run.txt`](../../tests/data/always-on-edit-brace-poc/last-run.txt)):

```xml
<<write file="sample-brace.txt">>
1
2
3 First line of content
4 Second line
…
<</write>>
```

Minimal new file:

```xml
<<write file="docs/quick-note.md">>
# Quick note

Body paragraph.
<</write>>
```

Replace entire existing file after review (no `overwrite` flag):

```xml
<<write file="src/Version.vala">>
namespace MyApp;

public const string VERSION = "2.0.0";
<</write>>
```

### Examples — partial edit (SEARCH/REPLACE inside `<<write>>`)

User message includes file text (or a path the model has read). Assistant emits one block — not a full-file rewrite:

```xml
<<write file="lib/StatsService.vala">>
<<<<<<< SEARCH
public class StatsService : Object {
	public int bump () {
=======
public class StatsService : Object {
	public void bump () {
>>>>>>> REPLACE
}
<</write>>
```

SEARCH must match the pasted file bytes exactly (including tabs). Multiple hunks in one `<<write>>` are allowed in file order.

**Multi-hunk** — two islands in one block:

```xml
<<write file="lib/StatsService.vala">>
<<<<<<< SEARCH
	public int warning_sessions { get; set; default = 100; }
=======
	public int warning_sessions { get; set; default = 120; }
>>>>>>> REPLACE
<<<<<<< SEARCH
	public bool healthy () {
		return _errors < _thresholds.warning_errors;
=======
	public bool healthy () {
		if (_sessions == 0) {
			return false;
		}
		return _errors < _thresholds.warning_errors;
>>>>>>> REPLACE
<</write>>
```

**Insert only** — REPLACE repeats SEARCH lines and adds new ones:

```xml
<<write file="lib/StatsService.vala">>
<<<<<<< SEARCH
	public Service () {
		_sessions = 0;
		_errors = 0;
		_thresholds = new Thresholds ();
	}

	public void record_session () {
=======
	public Service () {
		_sessions = 0;
		_errors = 0;
		_thresholds = new Thresholds ();
	}

	public void ping () {
		updated ();
	}

	public void record_session () {
>>>>>>> REPLACE
<</write>>
```

**Delete when text repeats** — SEARCH must include method-specific context:

```xml
<<write file="lib/StatsService.vala">>
<<<<<<< SEARCH
	public void record_error () {
		_errors++;
		stderr.printf ("metric\n");
		notify_property ("errors");
=======
	public void record_error () {
		_errors++;
		notify_property ("errors");
>>>>>>> REPLACE
<</write>>
```

### Examples — outside-project writes (permission behaviour, not syntax)

- **Inside project** — no prompt.
- **Outside project** — chat permission question per write; user **allow** or **reject** only (no session / always-allow list).
- **Reject** — block dropped; file untouched.
- **Allow** — apply through normal review/apply path; user must agree before changes land (same spirit as **run** permission for risky execute).

### Testing phases

Ordered LLM harness work to see whether **Recorded syntax** + **`<<…>>`** delimiter is viable. **Not** user gates — agent runs and scores; results go in **LLM** and fixture `last-run.txt` siblings.

**Harness (all phases)**

- Runner: [`tests/run-always-on-edit-brace-poc.sh`](../../tests/run-always-on-edit-brace-poc.sh) + `ollmchat-cli` (`--system-file`, `--user-file`, no **`write`** tool).
- Workspace: small project tree (e.g. gtktest1) or temp dir under `tests/data/always-on-edit-brace-poc/fixtures/` (create as needed).
- Models: any name your **OLLMchat connection** serves (`ollmchat-cli -m …`); not discovered via local `ollama list`. Phase 1: `./tests/run-always-on-edit-phase-1.sh MODEL` → `runs/last-run-phase-1-MODEL.txt`.
- Capture: full assistant text per run (`OLLMCHAT_POC_OUT=path`; `stdbuf` + `tee` in runner keeps **live** `--- Assistant ---` streaming). Terminal-only: unset `OLLMCHAT_POC_OUT`.
- System prompt: [`system-search-replace.md`](../../tests/data/always-on-edit-brace-poc/system-search-replace.md).

**Pass / fail (common)**

- **Pass** — response contains well-formed control tags for the phase, file bytes in examples match **Recorded syntax**, no `tool_calls` for **`write`**, file content inside `<<write>>` matches the ask (manual or diff after parser spike).
- **Fail** — single-angle `<write>` only, markdown fences instead of tags, `---` or `<<replace>>`, control tags indented inside file body, HTML/XML in the **target file** escaped or mangled, empty or think-only reply.

**Phase 1 — `<<write>>` whole-file create (small)** — ✅ passed (`ornith-1.5:35b` / `qwen3.5:35b`).

- [`user-phase-1.md`](../../tests/data/always-on-edit-brace-poc/user-phase-1.md) · `./tests/run-always-on-edit-phase-1.sh`

**Phase 2 — large create** · **Phase 3 — whole-file replace** — skipped (redundant after phase 1).

**Phase 4 — partial edit (swap)** — ✅ passed (`ornith-1.5:35b` / `qwen3.5:35b`).

- [`user-phase-4.md`](../../tests/data/always-on-edit-brace-poc/user-phase-4.md) · `./tests/run-always-on-edit-phase-4.sh [MODEL]`
- **Pass** — one hunk inside `<<write>>`, no whole-file body.

**Phase 5 — multi-hunk (two edits, one file)**

- ⏳ [`user-phase-5.md`](../../tests/data/always-on-edit-brace-poc/user-phase-5.md) · `./tests/run-always-on-edit-phase-5.sh [MODEL]`
- **Pass** — `<<write>>` with **two** SEARCH/REPLACE hunks in file order; both asks reflected; no full-file paste.

**Phase 6 — insert only (add without delete)**

- ⏳ [`user-phase-6.md`](../../tests/data/always-on-edit-brace-poc/user-phase-6.md) · `./tests/run-always-on-edit-phase-6.sh [MODEL]`
- **Pass** — new `ping ()` via anchor REPLACE (SEARCH lines preserved + new method); no unrelated deletions.

**Phase 7 — delete repeated line (context disambiguation)**

- ⏳ [`user-phase-7.md`](../../tests/data/always-on-edit-brace-poc/user-phase-7.md) · `./tests/run-always-on-edit-phase-7.sh [MODEL]`
- **Pass** — removes `stderr.printf` from **record_error** only; hunk SEARCH includes `record_error` context; `record_session` copy untouched in output.

**Later harness** — XML-in-file, outside-project paths (same **Recorded syntax**).

**Phase 10 — optional follow-ons (after 1 + 4 green)**

- ⏳ Parser apply on captured outputs (fixture corpus, not live LLM).
- ⏳ Same phases with **`write` tool registered but instructions say “use tags only”** — measure tool-call relapse.

**Fixture layout (to add under poc dir)**

```text
tests/data/always-on-edit-brace-poc/
  system.md                 # legacy single-angle (regression)
  system-search-replace.md    # harness default (phases 1, 4)
  user-phase-N-….md           # one user template per phase
  fixtures/                   # file bodies pasted into user prompts
  runs/                       # last-run-phase-N.txt captures
```

## LLM

- ℹ️ **2026-11-28** **Phase 1** = create `edit-syntax-probe.txt` (~15 random lines) via `<<write>>` (was empty-block/copy-paste probe — dropped). Runner: `stdbuf`+`tee`.
- ℹ️ **2026-11-28** **Testing phases** (10-step harness plan) added after examples; extends [`always-on-edit-brace-poc`](../../tests/data/always-on-edit-brace-poc/).
- ℹ️ **2026-11-28** **User decisions required** trimmed — only product/permission direction; syntax + harness → **Recorded syntax** / **Testing phases**.
- ℹ️ **2026-11-28** Dropped **`<<remove>>`/`<<add>>`** and **`system-double-angle.md`**; partial edits spec = **`<<write>>`** + **SEARCH/REPLACE** only.
- ℹ️ **2026-11-28** **Phase 4** passed on `ornith-1.5:35b` with SEARCH/REPLACE (`runs/last-run-phase-4-ornith-1.5-35b.txt`).
- ✅ **2026-11-29** — Design confirmed; archived to `done/`; implementation → [`2026-11-29-FEATURE-always-on-write-stream-implementation.md`](2026-11-29-FEATURE-always-on-write-stream-implementation.md).
- ℹ️ Related: [CLOSED phone](2026-11-23-CLOSED-phone-agent-pi-edit-file-test.md), [CLOSED POC](2026-11-29-CLOSED-always-on-edit-brace-syntax-poc.md), [EDIT-2.16](../plans/EDIT-2.16-edit-output-format-strategy.md).