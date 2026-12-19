# Agent file editing does not match spec 2

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Spec 1 changes are finished. Close that bug.
- 🔷 Write a bug report for the spec 2 differentials.
- 🔷 (2026-12-19) Clear up this report after verifying what is applied in the tree.

### Success scenario

- **2.2** — New files stream to disk and the editor per [`docs/specifications/file-02-agent-editing-flow.md`](../specifications/file-02-agent-editing-flow.md#22-the-write-tool-streams-a-new-file-to-disk-and-to-the-editor).
- **2.3** — Existing-file staging, one save per path at response end, deferred Accept/Reject, and reply ordering per spec **2.3**.
- **2.4 queue follow** — Review refresh and notification follow per spec **2.4** and [**4.1**](../specifications/file-04-finishing-and-leaving-review.md#41-finish-the-visible-review).
- Remaining spec **2.4** gaps tracked in active reports (see **Current behavior**).

### Current behavior

- **2.2, 2.3, and 2.4 queue follow** — Match the success scenario in the tree (2026-12-19 audit). Covered by the closed reports listed in **LLM**.
- **2.4 live write** — Still open: [`docs/bugs/2026-12-19-ISSUE-live-write-invalidate-readback.md`](../2026-12-19-ISSUE-live-write-invalidate-readback.md).
- **2.4 one pending round per file** — Still open: [`docs/bugs/2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md`](../2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).

### Codebase observed behavior

- **2.3 end save** — [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) `flush()` calls `rpc_write` once per staged path, sends deferred `FileDiffPart.apply` when `pending_update`, then clears `staged` / `baseline` / staged parts.
- **2.3 local decisions** — [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) `send_part()` and `decide_file()` return early when `file.pending_update`.
- **2.3 reply hold** — [`liboctools/EditMode/Request.vala`](../../liboctools/EditMode/Request.vala) `hold_reply()` on done; [`libollmchat/Agent/Base.vala`](../../libollmchat/Agent/Base.vala) waits before tools / next turn; summary via `want_reply()`.
- **2.4 queue follow** — [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `review_files.refreshed` opens a newly arrived path only when `current_file == null`; toasts when the bar was hidden and becomes visible; does not `open_pending_path(queue.get(0))` when the open file leaves the queue (same behavior as [finishing and leaving review](2026-12-15-FIXED-finishing-leaving-review.md) **4.1**).
- **2.4 live write (gap)** — Invalidate handler still may call `file.read()` on the path being streamed; see [`docs/bugs/2026-12-19-ISSUE-live-write-invalidate-readback.md`](../2026-12-19-ISSUE-live-write-invalidate-readback.md).

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

- This umbrella report is **closed**. Applied work lives under **`docs/bugs/done/`** (see **LLM**).
- Open product work:
  - [live write invalidate readback](../2026-12-19-ISSUE-live-write-invalidate-readback.md)
  - [stacked modified chunk approval loop](../2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md)

### LLM

- ℹ️ Spec: [`docs/specifications/file-02-agent-editing-flow.md`](../specifications/file-02-agent-editing-flow.md).
- ✔️ **2.2** — [`docs/bugs/done/2026-12-05-FIXED-write-stream-waits-until-close.md`](done/2026-12-05-FIXED-write-stream-waits-until-close.md).
- ✔️ **2.3** matching — [`docs/bugs/done/2026-12-05-FIXED-write-search-replace-matching.md`](done/2026-12-05-FIXED-write-search-replace-matching.md).
- ✔️ **2.3** staging — [`docs/bugs/done/2026-12-06-FIXED-write-save-at-response-boundary.md`](done/2026-12-06-FIXED-write-save-at-response-boundary.md).
- ✔️ **2.3** end save — [`docs/bugs/done/2026-12-12-FIXED-save-existing-files-at-response-end.md`](done/2026-12-12-FIXED-save-existing-files-at-response-end.md).
- ✔️ **2.3** write summary / reply ordering — [`docs/bugs/done/2026-12-12-FIXED-write-summary-reply.md`](done/2026-12-12-FIXED-write-summary-reply.md).
- ✔️ **2.4** queue follow (spec **4.1**) — [`docs/bugs/done/2026-12-15-FIXED-finishing-leaving-review.md`](done/2026-12-15-FIXED-finishing-leaving-review.md). Supersedes the original **Proposed fix → 2.4 stay** blocks in the 2026-12-12 draft of this report.
- ⏳ **2.4** live write — [`docs/bugs/2026-12-19-ISSUE-live-write-invalidate-readback.md`](../2026-12-19-ISSUE-live-write-invalidate-readback.md).
- ⏳ **2.4** stacked rounds — [`docs/bugs/2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md`](../2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).
- ℹ️ 2026-12-19 audit: prior **Codebase observed behavior** bullets that said `send_response()` clears `staged`, immediate daemon Accept/Reject, and `refreshed` auto-opening another file were **pre-fix**; they are not true of the current tree.