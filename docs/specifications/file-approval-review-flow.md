# File approval and review flow

**Status: Draft for review.** This is a behavior spec, not an implementation plan.

- 🔷 **User requirement** — stated in this discussion or recorded in an earlier report.
- ℹ️ **Reference** — existing behavior or wire details, not a new requirement.
- 💩 **Unconfirmed** — a suggestion, assumption, or question from the draft. It is not a requirement. An example marked 💩 is illustrative, not an acceptance test.

This covers project-file changes from the first reviewable change through the user's decision, the result on disk, and what the editor shows afterward. Chat previews and permission prompts are separate: seeing a diff in chat is not the same as having a file in the review queue, and accepting a change is not a Git commit.

## Review by section

1. [Application startup and project load](file-01-startup-and-project-load.md)
2. [Agent file editing flow](file-02-agent-editing-flow.md)
3. [File approval and rejection](file-03-approval-and-rejection.md)
4. [Finishing and leaving a file review](file-04-finishing-and-leaving-review.md)

## 5. Where to check the contract

**5.1 Implementation and tests**

- **Daemon:** [`FileWithHistory`](../../ollmfilesd/FileWithHistory.vala) builds the pending queue; [`FileHistory`](../../ollmfilesd/FileHistory.vala) and [`FileDiffPart`](../../ollmfilesd/FileDiffPart.vala) own the review decisions.
- **Client:** [`ReviewFiles`](../../libocfiles/ReviewFiles.vala) applies queue updates; [`SourceView`](../../liboccoder/SourceView.vala), [`ChangeView`](../../liboccoder/ChangeView.vala), and [`ReviewBar`](../../liboccoder/Diff/ReviewBar.vala) own the editor presentation.
- **Regression tests:** [`review-flow-test`](../../tests/review-flow-test.vala) covers initial selection and change notifications; [`stacked-review-scenario-test`](../../tests/stacked-review-scenario-test.vala) covers stacked edits and buffer repaint; [`stacked-review-widget-test`](../../tests/stacked-review-widget-test.vala) covers completed-review presentation. These are starting points, not proof that every step above already passes.

**5.2 Cite the numbered step in future reports**

- For example: “[**1.4**](file-01-startup-and-project-load.md#14-choose-what-to-show-when-the-project-opens) fails: opened `README.md` with an empty queue, but the diff bar was visible.” Put new policy decisions here before using a fix to settle them.
- Earlier decisions and conflicts:
  - [Rescan when restoring a project at startup](../bugs/done/2026-12-05-FIXED-startup-project-rescan-skipped.md).
  - [File selection and refresh](../bugs/done/2026-11-16-FIXED-diff-preview-open-and-map.md) and [advance after a deletion approval](../bugs/done/2026-11-14-FIXED-approve-deleted-advance.md).
  - [Stacked approval and repaint](../bugs/2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).
  - [Choosing a snapshot for a missing file](../bugs/done/2026-12-05-CLOSED-deleted-file-approval-without-content.md).
  - [Deletion with nothing to show](../bugs/done/2026-12-05-CLOSED-deleted-file-shown-empty.md) and [rejecting a file addition](../bugs/done/2026-11-15-FIXED-reject-added-file-truncates.md).
  - [Restore a rejected new file on Unapprove](../bugs/done/2026-10-03-FIXED-unapprove-rejected-new-file.md).
