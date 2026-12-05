# A write opener with one trailing `>` does not start a write

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 I suspect it sent the wrong open tag.
- 🔷 We should be a bit looser on the opener as well.

### Success scenario

- `<<write file="sample.txt">` on its own line opens a write block with `file=sample.txt`.
- `<<write file="sample.txt">>` still works, including when a chunk ends between the two trailing brackets.
- The already supported `</</write>>` closes the block and stays out of the file body.
- Ordinary HTML, other single-`>` tags, and `<<write>` without a file attribute do not open action blocks.

### Current behavior

- What you said: create `sample.txt` with about fifty lines of random text to test file editing.
- Tool calls: none.
- Assistant output excerpts (opener and closer, respectively):

```text
<<write file="sample.txt">
```

```text
</</write>>
```

- Observable product outcome: `sample.txt` was not created.

### Codebase observed behavior

- [`libocmarkdown/BlockMap.vala`](../../../libocmarkdown/BlockMap.vala) `peek` rejected a whole opener line with only one trailing `>` before it parsed any attributes.
- [`libocmarkdown/BlockMap.vala`](../../../libocmarkdown/BlockMap.vala) `peek_action_end` already accepts `</</write>>` when a `write` block is open.

### Debugging

#### Current debug output

- Source: `~/.cache/ollmchat/ollmchat.debug.log`, the 13:31 Agent Pi attempt.

```text
13:31:37.436685: G_LOG_LEVEL_DEBUG : ChatCompletions.vala:531: stream finished think_total=105 content_total=3249 last_think=false done_reason=
13:31:37.447720: G_LOG_LEVEL_DEBUG : Session.vala:452: session saved
```

- Takeaway: the response finished and was saved. Neither side logged a `File.write` RPC for the attempt.

#### Debug code added (remove when complete)

None.

### Proposed fix

### ✔️ Phase 1 — Accept one trailing bracket on a write opener

- Why: accept the observed model spelling without treating unrelated single-`>` tags as actions.
- Where: [`libocmarkdown/BlockMap.vala`](../../../libocmarkdown/BlockMap.vala), inside the `ACTION_BLOCK` branch of `peek`, before consuming the line.
- Depends on: none.

#### Remove

```vala
				if (line.has_prefix("<<") && !line.has_suffix(">>")) {
					if (line_end == -1 && !is_end_of_chunks) {
						return -1;
					}
					return 0;
				}
				if (!line.has_prefix("<<") || !line.has_suffix(">>")) {
					return 0;
				}
				var payload = line.substring(2, line.length - 4);
				if (payload.length == 0 || payload.has_prefix("/")) {
					return 0;
				}
				if (this.action_block == null) {
					this.action_block = new ActionBlock(this.parser);
				}
				var line_complete = line.has_suffix(">>")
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
				if (attr_peek != 1) {
					return 0;
				}
				lang_out = "";
				if (line_end == -1 && !is_end_of_chunks) {
					return -1;
				}
```

#### Replace with

Wait for the whole line, prefer `>>`, and limit the single-`>` spelling to a `write` action with a parsed file attribute.

```vala
				if (!line.has_prefix("<<")) {
					return 0;
				}
				if (line_end == -1 && !is_end_of_chunks) {
					return -1;
				}
				if (!line.has_suffix(">")) {
					return 0;
				}
				var suffix_len = line.has_suffix(">>") ? 2 : 1;
				var payload = line.substring(2, line.length - 2 - suffix_len);
				if (payload.length == 0 || payload.has_prefix("/")) {
					return 0;
				}
				this.action_block = new ActionBlock(this.parser);
				if (this.action_block.check_attrs(payload, true) != 1) {
					return 0;
				}
				if (suffix_len == 1 &&
					(this.action_block.tag != "write" || !this.action_block.attrs.has_key("file"))) {
					return 0;
				}
```

### LLM

- ℹ️ Saved model output: `~/.local/share/ollmchat/history/2026/12/05/13-31-13.json`, `content-stream`, `ornith-1.5:35b`.
- ℹ️ Baseline: `oc-markdown-test` on the single-`>` opener and slipped closer produced paragraph/HTML callbacks and no `START ACTION`.
- ℹ️ The existing closer handling is covered in [`2026-12-05-CLOSED-write-slash-closer.md`](2026-12-05-CLOSED-write-slash-closer.md).
- ✔️ The new [regression fixture](../../../tests/markdown/repro-action-write-single-angle.md) failed on the original parser and passes after the fix, both as one buffer and across 20 stream seeds.
- ✔️ A separate streamed probe closed correctly on `</</write>>` without a final newline.
- ✅ Closed at the user's request based on the parser regression. Desktop verification of mid-stream editor opening remains in [the streaming feature report](../2026-12-05-FEATURE-stream-new-file-into-editor.md).
