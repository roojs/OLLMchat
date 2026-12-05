#!/bin/bash
# Test script for markdown parser (libocmarkdown)
# Uses oc-markdown-test (DummyRenderer trace) and oc-md2html (HTML output).
# Tests: simple formatting, blocks (headings, lists, code, etc.), tables.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

source "$SCRIPT_DIR/test-common.sh"

# Build directory: first argument or PROJECT_ROOT/build (resolve to absolute for cd)
_build_arg="${1:-$PROJECT_ROOT/build}"
if [ -d "$_build_arg" ]; then
	BUILD_DIR="$(cd "$_build_arg" && pwd)"
elif [ -d "$PROJECT_ROOT/$_build_arg" ]; then
	BUILD_DIR="$(cd "$PROJECT_ROOT/$_build_arg" && pwd)"
else
	BUILD_DIR="$PROJECT_ROOT/build"
fi
OC_MARKDOWN_TEST="$BUILD_DIR/examples/oc-markdown-test"
OC_MD2HTML="$BUILD_DIR/examples/oc-md2html"

MD_DATA="$SCRIPT_DIR/markdown"
# Use build/tests/markdown-parser-out so it works in sandbox and meson test runs
TEST_DIR="${TEST_DIR:-$BUILD_DIR/tests/markdown-parser-out}"

setup_test_env() {
	if [ ! -f "$OC_MARKDOWN_TEST" ]; then
		echo -e "${RED}Error: oc-markdown-test not found at $OC_MARKDOWN_TEST${NC}"
		echo "Build with: meson compile -C build"
		exit 1
	fi
	if [ ! -f "$OC_MD2HTML" ]; then
		echo -e "${RED}Error: oc-md2html not found at $OC_MD2HTML${NC}"
		echo "Build with: meson compile -C build"
		exit 1
	fi
	if [ ! -d "$MD_DATA" ]; then
		echo -e "${RED}Error: Markdown test data not found at $MD_DATA${NC}"
		exit 1
	fi
	mkdir -p "$TEST_DIR"
}

# Human-readable test labels for the summary (order must match test order)
MARKDOWN_TEST_LABELS=(
	"1. Formatting (HTML)"
	"2. Blocks (callback trace)"
	"3. Tables (HTML)"
	"4. Links (callback trace)"
	"5. Indented fenced blocks (callback trace)"
	"6. Nested lists (callback trace)"
	"7. oc-frame-info format (callback trace)"
	'8. Four-backtick fence / nested ``` (callback trace)'
	'9. Action write block <<write>> (callback trace)'
	'10. Action write context fixture — random stream chunks (no crash)'
	'11. Slipped write closers (callback trace)'
	'12. Single-angle write opener (whole input and stream chunks)'
)
# Substrings that identify each test in FAILED_TESTS descriptions
MARKDOWN_TEST_KEYS=("Formatting HTML" "Blocks callback" "Tables HTML" "Links callback" "Indented fenced" "Nested lists" "oc-frame-info format" "Four-backtick fence" "Action write block" "Action write stream chunks" "Slipped write closer" "Single-angle write opener")

# Test 1: Simple formatting (bold, italic, code, etc.) → HTML
test_formatting() {
	echo "=== Test 1: Formatting (HTML output) ==="
	reset_test_state
	local testname="markdown_formatting"
	local actual="$TEST_DIR/formatting-actual.html"
	local expected="$MD_DATA/formatting-expected.html"
	# Run from tests/ so trace paths are relative; suppress stderr (debug logs)
	(cd "$SCRIPT_DIR" && "$OC_MD2HTML" "markdown/formatting.md" 2>/dev/null) > "$actual"
	test-match "$testname" "$actual" "$expected" "Formatting HTML output" || true
}

# Test 2: Blocks (headings, lists, blockquote, code block) → callback trace
test_blocks() {
	echo "=== Test 2: Blocks (callback trace) ==="
	reset_test_state
	local testname="markdown_blocks"
	local actual="$TEST_DIR/blocks-actual-trace.txt"
	local expected="$MD_DATA/blocks-expected-trace.txt"
	(cd "$SCRIPT_DIR" && "$OC_MARKDOWN_TEST" "markdown/blocks.md" 2>/dev/null) > "$actual"
	test-match "$testname" "$actual" "$expected" "Blocks callback trace" || true
}

# Test 3: Tables → HTML
test_tables() {
	echo "=== Test 3: Tables (HTML output) ==="
	reset_test_state
	local testname="markdown_tables"
	local actual="$TEST_DIR/tables-actual.html"
	local expected="$MD_DATA/tables-expected.html"
	(cd "$SCRIPT_DIR" && "$OC_MD2HTML" "markdown/tables.md" 2>/dev/null) > "$actual"
	test-match "$testname" "$actual" "$expected" "Tables HTML output" || true
}

# Test 4: Links (inline, title, reference-style, task list not links) → callback trace
test_links() {
	echo "=== Test 4: Links (callback trace) ==="
	reset_test_state
	local testname="markdown_links"
	local actual="$TEST_DIR/links-actual-trace.txt"
	local expected="$MD_DATA/links-expected-trace.txt"
	(cd "$SCRIPT_DIR" && "$OC_MARKDOWN_TEST" "markdown/links.md" 2>/dev/null) > "$actual"
	test-match "$testname" "$actual" "$expected" "Links callback trace" || true
}

# Test 5: Indented fenced code blocks (e.g. inside list items) → callback trace
test_indented_fenced_blocks() {
	echo "=== Test 5: Indented fenced blocks (callback trace) ==="
	reset_test_state
	local testname="markdown_indented_fenced_blocks"
	local actual="$TEST_DIR/indented-fenced-blocks-actual-trace.txt"
	local expected="$MD_DATA/indented-fenced-blocks-expected-trace.txt"
	(cd "$SCRIPT_DIR" && "$OC_MARKDOWN_TEST" "markdown/indented-fenced-blocks.md" 2>/dev/null) > "$actual"
	test-match "$testname" "$actual" "$expected" "Indented fenced blocks callback trace" || true
}

# Test 6: Nested lists (ul/ol with indented sub-items) → callback trace
test_nested_lists() {
	echo "=== Test 6: Nested lists (callback trace) ==="
	reset_test_state
	local testname="markdown_nested_lists"
	local actual="$TEST_DIR/nested-lists-actual-trace.txt"
	local expected="$MD_DATA/nested-lists-expected-trace.txt"
	(cd "$SCRIPT_DIR" && "$OC_MARKDOWN_TEST" "markdown/nested-lists.md" 2>/dev/null) > "$actual"
	test-match "$testname" "$actual" "$expected" "Nested lists callback trace" || true
}

# Test 7: oc-frame-info format (type.oc-frame-theme [title]) → callback trace
test_oc_frame_info_format() {
	echo "=== Test 7: oc-frame-info format (callback trace) ==="
	reset_test_state
	local testname="markdown_oc_frame_info_format"
	local actual="$TEST_DIR/oc-frame-info-format-actual-trace.txt"
	local expected="$MD_DATA/oc-frame-info-format-expected-trace.txt"
	(cd "$SCRIPT_DIR" && "$OC_MARKDOWN_TEST" "markdown/oc-frame-info-format.md" 2>/dev/null) > "$actual"
	test-match "$testname" "$actual" "$expected" "oc-frame-info format callback trace" || true
}

# Test 8: CommonMark-style outer fence with four backticks so inner triple-backtick lines stay literal
test_nested_backtick_fence() {
	echo '=== Test 8: Four-backtick fence / nested ``` (callback trace) ==='
	reset_test_state
	local testname="markdown_nested_backtick_fence"
	local actual="$TEST_DIR/nested-backtick-fence-actual-trace.txt"
	local expected="$MD_DATA/nested-backtick-fence-expected-trace.txt"
	(cd "$SCRIPT_DIR" && "$OC_MARKDOWN_TEST" "markdown/nested-backtick-fence.md" 2>/dev/null) > "$actual"
	test-match "$testname" "$actual" "$expected" "Four-backtick fence nested backticks callback trace" || true
}

# Test 9: Always-on <<write>> action block with SEARCH/REPLACE body (no inline HTML on <schema>)
test_action_write_block() {
	echo '=== Test 9: Action write block (callback trace) ==='
	reset_test_state
	local testname="markdown_action_write_block"
	local actual="$TEST_DIR/action-write-block-actual-trace.txt"
	local expected="$MD_DATA/repro-action-write-block-expected-trace.txt"
	(cd "$SCRIPT_DIR" && "$OC_MARKDOWN_TEST" "markdown/repro-action-write-block.md" 2>/dev/null) > "$actual"
	test-match "$testname" "$actual" "$expected" "Action write block callback trace" || true
}

# Test 10: repro-action-write-context.md via GTK-style random 2–8 char adds (regression for Parser assert)
test_action_write_stream_chunks() {
	echo '=== Test 10: Action write context — stream chunks (seeds 1–100) ==='
	reset_test_state
	local testname="markdown_action_write_stream"
	local fixture="markdown/repro-action-write-context.md"
	local seed
	for seed in $(seq 1 100); do
		if ! (cd "$SCRIPT_DIR" && "$OC_MARKDOWN_TEST" --stream-chunks --stream-seed "$seed" "$fixture" 2>/dev/null); then
			test_fail "$testname: Action write stream chunks seed $seed aborted"
			return 1
		fi
	done
	test_pass "$testname: Action write stream chunks seeds 1–100"
}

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

# Test 12: only the two whole-line write openers produce action callbacks
test_action_write_single_angle() {
	echo '=== Test 12: Single-angle write opener (whole input and stream chunks) ==='
	reset_test_state
	local testname="markdown_action_write_single_angle"
	local description="Single-angle write opener"
	local fixture="markdown/repro-action-write-single-angle.md"
	local actual="$TEST_DIR/action-write-single-angle-actual-trace.txt"
	local expected="$MD_DATA/repro-action-write-single-angle-expected-trace.txt"
	local seed
	for seed in 0 $(seq 1 20); do
		local args=()
		if [ "$seed" -ne 0 ]; then
			args=(--stream-chunks --stream-seed "$seed")
		fi
		if ! (cd "$SCRIPT_DIR" && "$OC_MARKDOWN_TEST" "${args[@]}" "$fixture" 2>/dev/null) |
			awk '
				/^[[:space:]]*(START ACTION tag=|END ACTION tag=)/ { print }
				/^[[:space:]]*ACTION BODY text=/ {
					print
					if ($0 ~ /^[[:space:]]*ACTION BODY text="$/ && getline > 0) print
				}
			' > "$actual"; then
			test_fail "$testname: $description seed $seed aborted"
			return
		fi
		if ! diff -u "$expected" "$actual"; then
			test_fail "$testname: $description seed $seed"
			return
		fi
	done
	test_pass "$testname: $description in whole input and 20 stream seeds"
}

# Actual/expected paths for each test (order matches MARKDOWN_TEST_LABELS)
# Expected files define correct output; test fails if parser output does not match.
MARKDOWN_ACTUAL_FILES=(
	"$TEST_DIR/formatting-actual.html"
	"$TEST_DIR/blocks-actual-trace.txt"
	"$TEST_DIR/tables-actual.html"
	"$TEST_DIR/links-actual-trace.txt"
	"$TEST_DIR/indented-fenced-blocks-actual-trace.txt"
	"$TEST_DIR/nested-lists-actual-trace.txt"
	"$TEST_DIR/oc-frame-info-format-actual-trace.txt"
	"$TEST_DIR/nested-backtick-fence-actual-trace.txt"
	"$TEST_DIR/action-write-block-actual-trace.txt"
	""
	"$TEST_DIR/action-write-slash-closer-actual-trace.txt"
	"$TEST_DIR/action-write-single-angle-actual-trace.txt"
)
MARKDOWN_EXPECTED_FILES=(
	"$MD_DATA/formatting-expected.html"
	"$MD_DATA/blocks-expected-trace.txt"
	"$MD_DATA/tables-expected.html"
	"$MD_DATA/links-expected-trace.txt"
	"$MD_DATA/indented-fenced-blocks-expected-trace.txt"
	"$MD_DATA/nested-lists-expected-trace.txt"
	"$MD_DATA/oc-frame-info-format-expected-trace.txt"
	"$MD_DATA/nested-backtick-fence-expected-trace.txt"
	"$MD_DATA/repro-action-write-block-expected-trace.txt"
	""
	"$MD_DATA/repro-action-write-slash-closer-expected-trace.txt"
	"$MD_DATA/repro-action-write-single-angle-expected-trace.txt"
)

# Print which tests passed/failed and, if any failed, show diffs again at the end
print_markdown_results() {
	local failed_flat
	failed_flat=$(IFS=; echo "${FAILED_TESTS[*]}")
	echo ""
	echo "Markdown parser suite — per test:"
	for i in "${!MARKDOWN_TEST_LABELS[@]}"; do
		if [[ -n "$failed_flat" && "$failed_flat" == *"${MARKDOWN_TEST_KEYS[$i]}"* ]]; then
			echo -e "  ${RED}✗ FAIL${NC} ${MARKDOWN_TEST_LABELS[$i]}"
		else
			echo -e "  ${GREEN}✓ PASS${NC} ${MARKDOWN_TEST_LABELS[$i]}"
		fi
	done
	echo ""
	if [ "$TESTS_FAILED" -eq 0 ]; then
		echo -e "${GREEN}Markdown parser: all ${#MARKDOWN_TEST_LABELS[@]} tests passed.${NC}"
	else
		echo -e "${RED}Markdown parser: $TESTS_FAILED of ${#MARKDOWN_TEST_LABELS[@]} tests failed.${NC}"
		echo ""
		echo "=== FAILURE DETAILS (diffs below) ==="
		for i in "${!MARKDOWN_TEST_LABELS[@]}"; do
			if [[ -n "$failed_flat" && "$failed_flat" == *"${MARKDOWN_TEST_KEYS[$i]}"* ]]; then
				local actual="${MARKDOWN_ACTUAL_FILES[$i]}"
				local expected="${MARKDOWN_EXPECTED_FILES[$i]}"
				echo ""
				echo -e "${RED}--- ${MARKDOWN_TEST_LABELS[$i]} ---${NC}"
				echo "  Actual:   $actual"
				echo "  Expected: $expected"
				if [ -f "$actual" ] && [ -f "$expected" ]; then
					echo "  Diff (expected -> actual):"
					diff -u "$expected" "$actual" | sed 's/^/    /' || true
				else
					echo "  (Re-run without cleanup to see diff; see inline diff above.)"
				fi
			fi
		done
	fi
}

# Main
echo ""
echo "=== Markdown parser test suite (${#MARKDOWN_TEST_LABELS[@]} tests) ==="
echo "  • Formatting:       oc-md2html on markdown/formatting.md → HTML"
echo "  • Blocks:           oc-markdown-test on markdown/blocks.md → callback trace"
echo "  • Tables:           oc-md2html on markdown/tables.md → HTML"
echo "  • Links:            oc-markdown-test on markdown/links.md → callback trace"
echo "  • Indented fenced:  oc-markdown-test on markdown/indented-fenced-blocks.md → callback trace"
echo "  • Nested lists:    oc-markdown-test on markdown/nested-lists.md → callback trace"
echo "  • oc-frame-info:   oc-markdown-test on markdown/oc-frame-info-format.md → callback trace"
echo "  • Nested fence:    oc-markdown-test on markdown/nested-backtick-fence.md → callback trace"
echo "  • Action write:    oc-markdown-test on markdown/repro-action-write-block.md → callback trace"
echo "  • Write stream:    oc-markdown-test --stream-chunks seeds 1–100 on markdown/repro-action-write-context.md"
echo "  • Slipped closer:  oc-markdown-test on markdown/repro-action-write-slash-closer.md → callback trace"
echo "  • Slipped opener:  oc-markdown-test on markdown/repro-action-write-single-angle.md → action callbacks"
echo ""

setup_test_env
test_formatting
test_blocks
test_tables
test_links
test_indented_fenced_blocks
test_nested_lists
test_oc_frame_info_format
test_nested_backtick_fence
test_action_write_block
test_action_write_stream_chunks
test_action_write_slash_closer
test_action_write_single_angle
print_test_summary
print_markdown_results
exit $([ "$TESTS_FAILED" -eq 0 ] && echo 0 || echo 1)
