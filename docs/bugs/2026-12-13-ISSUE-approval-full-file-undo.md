# Undo of a full-file accept or reject does not match spec 3

**Status:** ⏳

### User decisions required

None.

### User reported

- 🔷 Phase 3 and Phase 4 are good to go. Once they are done, split the bug, close it, and put the last two phases in a new bug.

### Success scenario

- Undo of a full-file accept or reject rolls the open file back to the latest review checkpoint (**3.8**, **3.9**).

### Current behavior

- What you said
  - Refresh and bulk decide are closed.
  - Full-file undo stays open.
- Full-file undo
  - The menu item is Reset.
  - It sends `FileHistory.decide` with action 0 while the file is still in the queue.
  - Nothing records a checkpoint when the review opens, or when the agent later edits that file.

### Codebase observed behavior

- **3.8** and **3.9** no checkpoints. [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) Reset calls `decide_file(approve_id, 0)`. Nothing records a review state when the file is opened, or when the agent later edits it.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

- These were phases 5 and 6 of [review refresh and bulk decide](done/2026-12-12-FIXED-approval-review-refresh-and-bulk.md). The numbers stay.
- No code fences until a phase is chosen.

### Phase 5 — Record the two checkpoints (**3.8**, **3.9**)

- About 150 lines. `SourceView` when a review opens, and the agent apply path when it changes that same open file.
- Nothing stores a review snapshot today. Reset is `decide_file(approve_id, 0)` and only while the file is still queued.
- This phase stores the text and the hunk decisions at those two moments. It does not add the undo action.

### Phase 6 — Undo the full-file decision (**3.8**, **3.9**)

- About 180 lines. `ReviewBar` undo actions, then one save of the later checkpoint and a pending review of that text.
- Depends on Phase 5. Undo Full-File Accept and Undo Full-File Reject both use the later of the two checkpoints.

### LLM

- ℹ️ Spec 3: [`docs/specifications/file-03-approval-and-rejection.md`](../specifications/file-03-approval-and-rejection.md).
- ℹ️ Phases 3 and 4 are user-closed in [review refresh and bulk decide](done/2026-12-12-FIXED-approval-review-refresh-and-bulk.md).
- ℹ️ Phases 1 and 2 are user-closed in [file approval and rejection](done/2026-12-12-FIXED-approval-rejection-spec-mismatches.md).
- ℹ️ Spec 2 queue follow (**2.4**) is still open in [agent editing does not match spec 2](2026-12-12-ISSUE-agent-editing-flow-spec-mismatches.md). It is not part of this report.
- ℹ️ The older stacked round stays on [stacked hunk approval](2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).
- ℹ️ Phase sizes from the code as it stood before phases 3 and 4: Phase 5 ~150, Phase 6 ~180.
