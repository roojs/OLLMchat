# 4. Finishing and leaving a file review

[Specification index](file-approval-review-flow.md) · Draft for review

- ℹ️ **Tracking:** [**4.1**–**4.3**](../bugs/done/2026-12-15-FIXED-finishing-leaving-review.md) (closed). [**4.4**](../bugs/done/2026-12-18-FIXED-review-decision-in-flight-lock.md) (closed).

What stays visible after a decision, what clears when you leave the file, and what happens if a reply fails, is lost, or arrives after you switch files.

## 4.1 Finish the visible review

- ℹ️ The daemon reports when the file leaves the queue. New edits can put it back in the queue.
- 🔷 Accepting the last visible chunk must not expose another set of old hunks.
- 🔷 **Never advance automatically:** Always stay on the reviewed file, even when more files are pending, so the user has a chance to reconsider before manually selecting the next file.
- 🔷 If the reviewed file is still on screen after acceptance, show its blue accepted squares. Do not show a “Changes accepted” button.
- 🔷 **After an all-rejected review:** Stay on the file with its decided markers visible until the user closes it or moves on ([**3.4**](file-03-approval-and-rejection.md#34-user-rejects-a-file), [**3.9**](file-03-approval-and-rejection.md#39-user-undoes-a-full-file-rejection)).
- 🔷 **New LLM edit arrives while a file is open:** Do not switch away. Keep the current file open until the user leaves it manually, and update the queue. While the review bar is already visible, the file control (left, right, and “File N of M”) shows that the count changed. Do not toast. When the review bar was hidden and this refresh shows it, toast once that a new change arrived.

```text
Viewing a.vala; accepted its last hunk; b.vala is still pending
Expected while still viewing a.vala:
  stay on a.vala (do not auto-advance to b.vala)
  no pending row for a.vala, no pending source highlights
  blue accepted markers, no “Changes accepted” button

While still on a.vala, b.vala already pending, an edit arrives for c.vala:
  stay on a.vala
  file control updates (for example “File 1 of 2”)
  no toast

While still on a.vala, review bar hidden, an edit arrives for c.vala:
  stay on a.vala
  review bar appears
  toast once that a new change arrived
```

## 4.2 Leave the file

- 🔷 Only the currently open file can have a selected hunk. Closing or switching away from it clears that selection.
- 🔷 Clear the completion marker when the user leaves the file. Do not load it at startup or show it on the next file.
- ℹ️ Leaving a file with undecided hunks does not accept or reject them.

```text
a.vala, blue marker → open README.md, queue empty → no diff bar
Return to a.vala later, still no pending change   → no diff bar
Leave a.vala with one hunk pending               → a.vala stays in the queue
```

## 4.3 A decision fails or its reply is lost

- 🔷 **First failure or lost reply:** Retry automatically once and show a toast that the decision is being retried.
- 🔷 **Second failure:** Show a dialog reporting that the connection has been lost, offering **Retry** or **Close application**.
  - ℹ️ Saving local state to reconcile later is deferred for a future version.

```text
Decision fails / reply lost → toast “Retrying…” → automatic retry once
Second failure              → dialog: connection lost (Retry / Close application)
```

## 4.4 While a decision is in flight or a late response arrives

- 🔷 **Lock the editor while waiting:** While a decision is in flight, visually lock the editor so it cannot be edited.
- 🔷 **Queue concurrent activity:** Additional Accept/Reject actions may be queued, and incoming LLM changes are queued until the in-flight decision finishes.
- 🔷 **Late response for another file:** If a reply arrives for a file that is no longer open, update the queue only — do not paint another file's response into the open editor.

```text
Decision in flight for a.vala:
  editor visually locked (no manual edits)
  incoming LLM change for a.vala → queued until the decision finishes

Request hunks for a.vala → user opens b.vala → a.vala reply arrives:
  update queue only; b.vala stays open with its own buffer, controls, and map
```
