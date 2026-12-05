# A write block stays open on `</</write>` and `</</write>>`

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 The closer it is emitting is still invalid XML, so it is probably a good marker.
- 🔷 Accept that for the time being.
- 🔷 Accept the one it is doing.
- 🔷 Create a bug report and propose the parser changes to accept that.
- 🔷 Keep the previous `peek_action_end` shape that checks `has_prefix` and `has_suffix`.
- 🔷 Widen the accepted prefixes and suffixes.
- 🔷 Do not match the whole closer string.

### Success scenario

- Accepted prefixes are `<<` and `</<`.
- Accepted suffixes are `>>` and `>`. `>>` is tested before `>`.
- The text between that prefix and suffix is `/` plus the open tag.
- `<</write>>`, `<</write>`, `</</write>>`, and `</</write>` all close a `write` block.
- `</</write>` with no newline after it still closes at end of stream.
- `</write>` does not close. It starts with `</`, not `<<` or `</<`.
- Those closing lines are not stored as file text.
- `meson test -C build test-markdown-parser` covers those lines.

### Current behavior

- What you said: create `sample.txt` in this project with about fifty lines of random text, as a file-editing harness test.
- Tool calls
  - The write turn called no tool.
  - The next turn called `bash` with `wc -l`, `head -5`, and `tail -3` on `/home/alan/gitlive/gtktest1/sample.txt`.
- Assistant block

```text
<<write file="/home/alan/gitlive/gtktest1/sample.txt">>
The quick brown fox jumps over the lazy dog.
</</write>
```

- Harness reply

```text
No changes were applied.

  • code block was not applied: <<write>> ended without <</write>>.
```

- Observable product outcome
  - `sample.txt` was not created.
  - The opener was `<<write file="/home/alan/gitlive/gtktest1/sample.txt">>`.
  - The closer line was `</</write>`.
- Prior attempt, same request
  - The closer line was `</</write>>`.
  - The harness reply was the same missing-closer text.

### Codebase observed behavior

- [`libocmarkdown/BlockMap.vala`](../../../libocmarkdown/BlockMap.vala) `peek_action_end` closes only a whole line that starts with `<<`, ends with `>>`, and whose middle is `/` plus the open tag.

```vala
			if (!line.has_prefix("<<") || !line.has_suffix(">>")) {
				return 0;
			}
			var payload = line.substring(2, line.length - 4);
			if (!payload.has_prefix("/")) {
				return 0;
			}
			var closer_action = payload.substring(1);
			if (closer_action != expected_action) {
				return 0;
			}
```

- [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `on_action` records `block.has_error` as `<<write>> ended without <</write>>.`
- [`libocmarkdown/Parser.vala`](../../../libocmarkdown/Parser.vala) sets `has_error` when the action block is still open at end of stream.
- [`liboctools/EditMode/Tool.vala`](../../../liboctools/EditMode/Tool.vala) `system_message` still tells the model the only closer is `<</write>>`.

### Debugging

#### Current debug output

- Source: `~/.cache/ollmchat/ollmchat.debug.log`, chat send 2026-12-05 09:33:10, project `/home/alan/gitlive/gtktest1`.

```text
## Writing files
...
<<write file="PATH">>
entire file contents
<</write>>
...
- Finish the block with <</write>> on its own line. That closer is exactly two < characters, a slash, the word write, then two > characters. No other closer is accepted.
```

- Takeaway: that send contained both write examples and the exact-closer rule.

```text
</</write>
```

- Takeaway: the assistant message ended on that line. There was no newline after it.

- Source: `build/examples/oc-markdown-test` on a two-block sample, 2026-12-05. Closers `</</write>>` and `</</write>`.

```text
START ACTION tag=write attrs=1 keys file=a.txt
  ACTION BODY text="one"
  ACTION BODY text="
"
  ACTION BODY text="</</write>>"
  ACTION BODY text="
"
  ACTION BODY text="<<write file="b.txt">>"
  ACTION BODY text="
"
  ACTION BODY text="two"
  ACTION BODY text="
"
  ACTION BODY text="</</write>"
  ACTION BODY text="
"
  TEXT: ""
  TEXT: ""
  END ACTION tag=write attrs=0 keys error=1
```

- Takeaway: both slipped lines stayed body text. The block ended with `error=1`.

#### Debug code added (remove when complete)

None.

### Proposed fix

### ✔️ Phase 1 — Widen the prefix and suffix checks

- Why
  - Keep the `has_prefix` / `has_suffix` tests. Do not compare the whole line to one string.
  - Prefix `</<` covers `</</write>` and `</</write>>`.
  - Suffix `>` covers `</</write>` and `<</write>`. Suffix `>>` stays.
  - The middle is still `/` plus the open tag, so `</write>` stays body text.
- Where: [`libocmarkdown/BlockMap.vala`](../../../libocmarkdown/BlockMap.vala) `peek_action_end`, the docblock and the prefix / suffix tests. The newline return below that test stays.
- Depends on: none.

#### Remove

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
			if (!payload.has_prefix("/")) {
				return 0;
			}
			var closer_action = payload.substring(1);
			if (closer_action != expected_action) {
				return 0;
			}
```

#### Replace with

```vala
		/**
		 * Checks if the current line closes the open action tag.
		 *
		 * Accepted prefixes are << and </<. Accepted suffixes are >> and >.
		 * The text between them must be / plus the open tag.
		 * A prefix with no suffix yet waits when the line is not finished.
		 *
		 * @param chunk The text chunk
		 * @param chunk_pos Start of the line to check
		 * @param expected_action Tag name from the opener (e.g. write)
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
			var prefix_len = line.has_prefix("<<") ? 2 : 0;
			if (prefix_len == 0 && line.has_prefix("</<")) {
				prefix_len = 3;
			}
			var suffix_len = line.has_suffix(">>") ? 2 : 0;
			if (suffix_len == 0 && line.has_suffix(">")) {
				suffix_len = 1;
			}
			if (prefix_len > 0 && suffix_len == 0) {
				if (line_end == -1 && !is_end_of_chunks) {
					return -1;
				}
				return 0;
			}
			if (prefix_len == 0 || suffix_len == 0) {
				return 0;
			}
			var payload = line.substring(prefix_len, line.length - prefix_len - suffix_len);
			if (!payload.has_prefix("/")) {
				return 0;
			}
			var closer_action = payload.substring(1);
			if (closer_action != expected_action) {
				return 0;
			}
```

### ✔️ Phase 2 — Parser fixture for the wider closers

- Why: lock prefix `</<`, suffix `>>`, suffix `>`, and a `</write>` line that stays body text.
- Where: new fixtures under `tests/markdown/`, and [`tests/test-markdown-parser.sh`](../../../tests/test-markdown-parser.sh) test 11.
- Depends on: Phase 1.

#### Add

New file `tests/markdown/repro-action-write-slash-closer.md`. Three accepted closers, then a `</write>` line that must stay inside the last block.

```markdown
<<write file="a.txt">>
one
</</write>>
<<write file="b.txt">>
two
</</write>
<<write file="d.txt">>
four
<</write>
<<write file="c.txt">>
three
</write>
```

#### Add

New file `tests/markdown/repro-action-write-slash-closer-expected-trace.txt`. Callback trace for that fixture. The last block ends with `error=1`.

```text
=== PARSING MARKDOWN FILE: markdown/repro-action-write-slash-closer.md ===
=== FILE CONTENT (first 200 chars) ===
<<write file="a.txt">>
one
</</write>>
<<write file="b.txt">>
two
</</write>
<<write file="d.txt">>
four
<</write>
<<write file="c.txt">>
three
</write>
...

=== CALLBACK TRACE ===
START ACTION tag=write attrs=1 keys file=a.txt
  ACTION BODY text="one"
  ACTION BODY text="
"
  END ACTION tag=write attrs=0 keys
START ACTION tag=write attrs=1 keys file=b.txt
  ACTION BODY text="two"
  ACTION BODY text="
"
  END ACTION tag=write attrs=0 keys
START ACTION tag=write attrs=1 keys file=d.txt
  ACTION BODY text="four"
  ACTION BODY text="
"
  END ACTION tag=write attrs=0 keys
START ACTION tag=write attrs=1 keys file=c.txt
  ACTION BODY text="three"
  ACTION BODY text="
"
  ACTION BODY text="</write>"
  ACTION BODY text="
"
  TEXT: ""
  TEXT: ""
  END ACTION tag=write attrs=0 keys error=1
=== END TRACE ===
```

#### Remove

```bash
	'9. Action write block <<write>> (callback trace)'
	'10. Action write context fixture — random stream chunks (no crash)'
)
# Substrings that identify each test in FAILED_TESTS descriptions
MARKDOWN_TEST_KEYS=("Formatting HTML" "Blocks callback" "Tables HTML" "Links callback" "Indented fenced" "Nested lists" "oc-frame-info format" "Four-backtick fence" "Action write block" "Action write stream chunks")
```

#### Replace with

```bash
	'9. Action write block <<write>> (callback trace)'
	'10. Action write context fixture — random stream chunks (no crash)'
	'11. Slipped write closers (callback trace)'
)
# Substrings that identify each test in FAILED_TESTS descriptions
MARKDOWN_TEST_KEYS=("Formatting HTML" "Blocks callback" "Tables HTML" "Links callback" "Indented fenced" "Nested lists" "oc-frame-info format" "Four-backtick fence" "Action write block" "Action write stream chunks" "Slipped write closer")
```

#### Remove

```bash
	"$TEST_DIR/action-write-block-actual-trace.txt"
	""
)
```

#### Replace with

```bash
	"$TEST_DIR/action-write-block-actual-trace.txt"
	""
	"$TEST_DIR/action-write-slash-closer-actual-trace.txt"
)
```

#### Remove

```bash
	"$MD_DATA/repro-action-write-block-expected-trace.txt"
	""
)
```

#### Replace with

```bash
	"$MD_DATA/repro-action-write-block-expected-trace.txt"
	""
	"$MD_DATA/repro-action-write-slash-closer-expected-trace.txt"
)
```

#### Remove

```bash
		echo -e "${GREEN}Markdown parser: all 10 tests passed.${NC}"
	else
		echo -e "${RED}Markdown parser: $TESTS_FAILED of 10 tests failed.${NC}"
```

#### Replace with

```bash
		echo -e "${GREEN}Markdown parser: all 11 tests passed.${NC}"
	else
		echo -e "${RED}Markdown parser: $TESTS_FAILED of 11 tests failed.${NC}"
```

#### Remove

```bash
echo "=== Markdown parser test suite (10 tests) ==="
```

#### Replace with

```bash
echo "=== Markdown parser test suite (11 tests) ==="
```

#### Remove

```bash
echo "  • Write stream:    oc-markdown-test --stream-chunks seeds 1–100 on markdown/repro-action-write-context.md"
echo ""
```

#### Replace with

```bash
echo "  • Write stream:    oc-markdown-test --stream-chunks seeds 1–100 on markdown/repro-action-write-context.md"
echo "  • Slipped closer:  oc-markdown-test on markdown/repro-action-write-slash-closer.md → callback trace"
echo ""
```

#### Add

In [`tests/test-markdown-parser.sh`](../../../tests/test-markdown-parser.sh), immediately after `test_action_write_stream_chunks`, add test 11. It compares the slipped-closer fixture to its expected trace.

```bash
# Test 11: wider </< >> > closers close; </write> stays body text
test_action_write_slash_closer() {
	echo '=== Test 11: Slipped write closers (callback trace) ==='
	reset_test_state
	local testname="markdown_action_write_slash_closer"
	local actual="$TEST_DIR/action-write-slash-closer-actual-trace.txt"
	local expected="$MD_DATA/repro-action-write-slash-closer-expected-trace.txt"
	(cd "$SCRIPT_DIR" && "$OC_MARKDOWN_TEST" "markdown/repro-action-write-slash-closer.md" 2>/dev/null) > "$actual"
	test-match "$testname" "$actual" "$expected" "Slipped write closer callback trace" || true
}
```

#### Remove

```bash
test_action_write_stream_chunks
print_test_summary
```

#### Replace with

```bash
test_action_write_stream_chunks
test_action_write_slash_closer
print_test_summary
```

### LLM

- ℹ️ Last send 2026-12-05 09:33:10. Agent Pi. Project `/home/alan/gitlive/gtktest1`. Log `~/.cache/ollmchat/ollmchat.debug.log`.
- ℹ️ Prior attempt the same morning closed with `</</write>>`. This attempt closed with `</</write>` and no trailing newline.
- ℹ️ The system text in that send was the updated `Tool.system_message` (whole-file example, SEARCH/REPLACE example, exact `<</write>>` rule). The model used the whole-file shape and the right opener.
- ℹ️ Prompt text stays as it is. This report only widens the prefix and suffix sets in `peek_action_end`.
- ℹ️ **2026-12-05** — User rejected matching the whole closer string. Keep `has_prefix` / `has_suffix`. Accepted prefixes `<<` and `</<`. Accepted suffixes `>>` and `>`.
- 🚫 Do not treat `</write>`, `<<write>>`, or a closer with spaces as a close.
- ✔️ **2026-12-05** — Applied Phase 1 and Phase 2. `meson test -C build test-markdown-parser` passed. The slipped-closer trace matched the fixture.
- ✅ **2026-12-05** — User confirmed the write path works. Archived.
