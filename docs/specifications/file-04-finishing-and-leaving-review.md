# 4. Finishing and leaving a file review

[Specification index](file-approval-review-flow.md) · Draft for review

What stays visible after a decision, what clears when you leave the file, and what happens if a reply fails, is lost, or arrives after you switch files.

## 4.1 Finish the visible review

- ℹ️ The daemon reports when the file leaves the queue. New edits can put it back in the queue.
- 🔷 Accepting the last visible chunk must not expose another set of old hunks.
- 🔷 If the reviewed file is still on screen after acceptance, show its blue accepted squares. Do not show a “Changes accepted” button.
- 💩 **Open decisions**
  - With more files pending, advance automatically or stay on the reviewed file?
  - Outside the rejected-new-file case in [**3.6**](file-03-approval-and-rejection.md#36-user-undoes-a-chunk-rejection-or-changes-it-to-accept), what stays visible after an all-rejected review or when the open path is removed?
- ℹ️ An earlier fix specified advance after accepting a deletion. A later stacked-review report asked to keep the reviewed file open.

```text
Viewing a.vala; accepted its last hunk; daemon returns no more pending files
Expected while still viewing a.vala:
  no pending row, no pending source highlights
  blue accepted marker, no “Changes accepted” button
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

- 💩 **Open decisions**
  - What should the editor show if a decision is refused?
  - If the reply is lost, how should the client check what happened before offering a retry?

💩 **Possible lost-reply flow**

```text
Reject clicked → connection drops before reply → outcome unknown
Reconnect → refresh the queue and file → show the recorded result
```

## 4.4 A response returns after the editor has moved

- 💩 **Proposed handling:** Update the queue, but do not paint another file's response into the open editor or overwrite unsaved text.
- 💩 **Open decision:** If a newer edit arrives for the same path while a decision is in progress, what should the editor display and what should that decision cover?

💩 **Example of the proposed handling**

```text
Request hunks for a.vala → user opens b.vala → a.vala reply arrives
Expected: b.vala stays open with its own buffer, controls, and map
```
