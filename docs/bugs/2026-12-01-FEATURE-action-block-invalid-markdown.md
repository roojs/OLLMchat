# Action block — invalid or mismatched markdown

**Status:** ⏳

## User decisions required

None.

## User reported

- 🔷 Close the attrs/markers parser work; handle **invalid** action-block shapes in a **separate** report.
- 🔷 Concerns: opener without closer (when does parsing stop?), opener/closer **tag mismatch** (`<<write>>` … `<</other>>`), malformed opener lines, false marker holds — define product behavior and tests later.
- 🔷 Invalid-scenario write-up should show **sample input** and **DummyRenderer trace** per case, not a summary table only.

## Success scenario

- Automated fixtures for each agreed invalid/mismatch class with stable DummyRenderer traces (or explicit “reject” trace line).
- Streaming without closer: bounded behavior — no **assert** on `flush()`; wrong closer and missing closer are distinguishable from a valid close if product needs that.
- Wrong closer tag: policy chosen (body forever vs bail vs invalid flag) and tested.
- Opener not a whole line: never half-open an `ACTION_BLOCK` (no HTML fallback for `<<write` fragments when the line was meant to be an action opener).
- False marker lines (`<<<` etc.) stay **`ACTION BODY`** only (test 10 fixture).

## How probes were run

- Binary: `build/examples/oc-markdown-test` ([`DummyRenderer`](../../libocmarkdown/DummyRenderer.vala) trace).
- **2026-12-01:** `printf '…' | build/examples/oc-markdown-test /dev/stdin` (same as `add` + `flush` on full buffer).
- **Regression (automated):** `meson test -C build test-markdown-parser` covers the valid block, randomized chunking, and slipped closer and opener forms.
- **False-marker coverage:** Current test 10 checks that randomized chunking does not abort. It is not a trace assertion that `<<<` stays action body text.

## Current behavior — probe results

Each subsection: **sample in**, **what fired**, **excerpt** (trace only). Happy path first for contrast.

### A — Valid block (test 9 reference)

- **Sample in**

```markdown
<<write file="lib/Foo.vala">>
<<<<<<< SEARCH
<schema id="x">
=======
<schema id="y">
>>>>>>> REPLACE
<</write>>
```

- **What fired**
  - `on_action(true)` with `attrs` (`file=lib/Foo.vala`).
  - Marker pairs: `START/END ACTION SEARCH`, `DIVIDER`, `REPLACE`.
  - Body between markers via `on_action_body`.
  - `on_action(false)` on `<</write>>`.
- **Trace excerpt**

```text
START ACTION tag=write attrs=1 keys file=lib/Foo.vala
  START ACTION SEARCH
  ACTION BODY text="<schema id="x">"
  END ACTION SEARCH
  START ACTION DIVIDER
  END ACTION DIVIDER
  ACTION BODY text="<schema id="y">"
  START ACTION REPLACE
  END ACTION REPLACE
  END ACTION tag=write attrs=0 keys
```

### B — Opener, no closer (document ends with newline)

- **Sample in**

```markdown
<<write file="x">>
line one
line two

```

(Final newline after `line two` — typical “message ended”.)

- **What fired**
  - Block opens; both lines are `ACTION BODY`.
  - No `<</write>>` line.
  - **`flush()`** closes at EOS in [`Parser.add`](../../libocmarkdown/Parser.vala) with **`ActionBlock.has_error == true`**.
  - Trailing `TEXT: ""` lines after `END ACTION`.
- **Trace excerpt**

```text
START ACTION tag=write attrs=1 keys file=x
  ACTION BODY text="line one"
  ACTION BODY text="line two"
  TEXT: ""
  TEXT: ""
  END ACTION tag=write attrs=0 keys error=1
```

### B′ — Opener, no closer (no trailing newline)

- **Sample in**

```markdown
<<write file="x">>
line one
line two
```

(Buffer ends immediately after `two` — no `\n` after last body line.)

- **What fired**
  - Same as B: both lines `ACTION BODY`; no matching closer.
  - **`flush()`** tidies block — **`END ACTION` + `error=1`** (no assert; partial tail flushed as body).
- **Trace excerpt**

```text
START ACTION tag=write attrs=1 keys file=x
  ACTION BODY text="line one"
  ACTION BODY text="line two"
  END ACTION tag=write attrs=0 keys error=1
```

### C — Wrong closer tag (line ends with newline)

- **Sample in**

```markdown
<<write file="x">>
body
<</read>>

```

- **What fired**
  - `<</read>>` is **not** a closer; line is **`ACTION BODY`** (carry on — correct).
  - EOS close: **`END ACTION` + `error=1`** because no matching `<</write>>`.
- **Trace excerpt**

```text
START ACTION tag=write attrs=1 keys file=x
  ACTION BODY text="body"
  ACTION BODY text="<</read>>"
  TEXT: ""
  TEXT: ""
  END ACTION tag=write attrs=0 keys error=1
```

### C′ — Wrong closer tag (no newline after `>>`)

- **Sample in**

```markdown
<<write file="x">>
body
<</read>>
```

(No `\n` after `>>`.)

- **What fired**
  - Same as C; wrong tag stays content; **`END ACTION` + `error=1`** on flush.
- **Trace excerpt**

```text
START ACTION tag=write attrs=1 keys file=x
  ACTION BODY text="body"
  ACTION BODY text="<</read>>"
  END ACTION tag=write attrs=0 keys error=1
```

### D — Closer with spaces inside brackets (not a valid closer)

- **Sample in**

```markdown
<<write file="x">>
body
<< /write >>
```

- **What fired**
  - Inner payload must be exactly `/<tag>` after whole-line strip — spaces inside `<<…>>` make ` /write ` fail `has_prefix("/")` ([`peek_action_end`](../../libocmarkdown/BlockMap.vala)).
  - Line is **`ACTION BODY`**; block ends at EOS with **`error=1`** (same class as wrong-tag closer).
- **Trace excerpt**

```text
START ACTION tag=write attrs=1 keys file=x
  ACTION BODY text="body"
  ACTION BODY text="<< /write >>"
  END ACTION tag=write attrs=0 keys error=1
```

### E — False marker (`<<<`, not a hunk line)

- **Sample in**

```markdown
<<write>>
<<<
more text
<</write>>
```

- **What fired**
  - No `START ACTION SEARCH` (or other marker events) for `<<<`.
  - `<<<` and `more text` are **`ACTION BODY` only** — intended **test 10** behavior.
- **Trace excerpt**

```text
START ACTION tag=write attrs=0 keys
  ACTION BODY text="<<<"
  ACTION BODY text="more text"
  END ACTION tag=write attrs=0 keys
```

### F — Opener split across lines (not a whole-line `<<…>>`)

- **Sample in**

```markdown
<<write file="x"
still on same line >>
<</write>>
```

- **What fired**
  - **No** `START ACTION` — opener line never committed.
  - Paragraph + inline HTML via [`DummyRenderer`](../../libocmarkdown/DummyRenderer.vala) `on_html` / `on_other` (not the `ACTION …` trace lines) — same harness, different callbacks than scenario A.
- **Trace excerpt**

```text
START: <p>
  TEXT: "<"
  TEXT: "<write file="x""
END: <p>
START: <p>
  TEXT: "still on same line >>"
END: <p>
START: <p>
  TEXT: "<"
END: <write>
```

### G — Tag-only opener, no attributes

- **Sample in**

```markdown
<<write>>
hello
<</write>>
```

- **What fired**
  - Valid action block (`attrs=0 keys`).
  - Body + normal close — not an “invalid” case; included as boundary.
- **Trace excerpt**

```text
START ACTION tag=write attrs=0 keys
  ACTION BODY text="hello"
  END ACTION tag=write attrs=0 keys
```

### H — Immediate closer (empty body)

- **Sample in**

```markdown
<<write>>
<</write>>
after close
```

- **What fired**
  - `START ACTION` then **`END ACTION` on next line** with no body callbacks between.
  - Following `after close` is normal paragraph text **outside** the block.
- **Trace excerpt**

```text
START ACTION tag=write attrs=0 keys
  END ACTION tag=write attrs=0 keys
START: <p>
  TEXT: "after close"
END: <p>
```

## Codebase observed behavior

- **Opener / closer** — [`BlockMap.peek`](../../libocmarkdown/BlockMap.vala) and [`peek_action_end`](../../libocmarkdown/BlockMap.vala): whole-line `<<…>>` checked on the **raw** `line` slice (`has_prefix("<<")` / `has_suffix(">>")`); no `line.strip()` or payload `.strip()`. Leading space on the line → not an action tag line (eat may still see `<<` after indent, then validation returns 0).
- **EOS close** — [`Parser.add`](../../libocmarkdown/Parser.vala) `is_end_of_chunks` + open `ACTION_BLOCK`: set **`has_error`**, `do_block(false)`, clear parser/blockmap fields (same steps as [`handle_action_result`](../../libocmarkdown/BlockMap.vala) on a matching closer).
- **Valid closer** — `handle_action_result` when `peek_action_end` matches; `has_error` stays false; no `error=` on end trace.
- **Existing-file edits** — [`Stream.on_action`](../../liboctools/EditMode/Stream.vala) rejects `has_error` after the existence check resolves. If the parser reaches EOS while the check is still pending, it marks the stream closed before reaching that guard.
  - When the pending check then finds an existing file, its callback calls [`Tool.apply_action`](../../liboctools/EditMode/Tool.vala) without rechecking `has_error`.

## Debugging

### Current debug output

None beyond probe traces in **Current behavior — probe results** above.

### Debug code added (remove when complete)

None.

## Proposed fix

**Done (2026-12-01)** — EOS tidy + `has_error` on [`ActionBlock`](../../libocmarkdown/ActionBlock.vala); wrong-tag lines stay body (C/C′).

**Still open**

- Assert the remaining invalid-case traces in the automated suite, including false markers.
- Verify the existing-file reject path both before and after the daemon's existence reply. An EOS error must not be treated as a valid close just because the reply was still pending.

## LLM

- ℹ️ **2026-12-01** — Split from [`done/2026-12-01-CLOSED-action-block-key-value-attributes.md`](done/2026-12-01-CLOSED-action-block-key-value-attributes.md).
- 🔷 **2026-12-01** — User asked per-scenario samples + DummyRenderer traces; replaced summary table.
- ✔️ **2026-12-01** — **B′/C′:** assert kept; `check_line` partial-line return matches fenced/`check_action_newline` (emit tail, do not advance `chunk_pos`); EOS `has_error`.
- ✔️ **2026-12-06** — Markdown suite passed. Direct trace probes confirmed that a mismatched closer stays body text and ends with `error=1`, and that `<<<` stays body text.
- ℹ️ **2026-12-06** — The pending existence-check gap is from code inspection. It has not been reproduced end to end.