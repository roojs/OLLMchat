# 2. Agent file editing flow

[Specification index](file-approval-review-flow.md) · Draft for review

## 2.1 The agent starts an edit

- ℹ️ The `<<write>>` chat preview is separate from the file write and review queue.

## 2.2 The Write tool streams a new file to disk and to the editor

- 🔷 **Write tool**
  - Take the new file's text from the incoming `<<write>>` body.
  - Send that text to the file server to save it. Use the same stream to fill the file's buffer on the client.
  - After the first successful write, signal `SourceView` locally to open the new file with that buffer.
- 🔷 **SourceView**
  - Listen for the local signal and open the file from its stream-backed buffer. Do not fetch the text back from the server with `File.read`.
  - Show later chunks in that same buffer. Do not reopen the file or wait for a server notification to display the next chunk.
- 🔷 **File server**
  - Save the text and return the write result. The server does not feed the streamed text back to the editor.
- ℹ️ **Existing connection points**
  - `EditMode.Stream` writes the buffer text through `File.rpc_write`. After the first write and file registration, it emits `ProjectManager.file_writing(file)`.
  - `SourceView` listens to `file_writing`. Its open path can display the already-loaded buffer without reading the file from the server.
  - The closing marker does not write already saved text again.
- ✔️ The [streaming regression tests](../bugs/done/2026-12-05-FIXED-write-stream-waits-until-close.md) verify that fresh and previously deleted paths write and open before the closer, show later text in the same buffer, and do not write again on close.

```text
First chunk: "one\n"
  Write tool → client buffer: "one\n"
  Write tool → file server: save "one\n"
  File server → Write tool: write succeeded
  Local file_writing signal → SourceView opens the buffer showing "one\n"

Next chunk: "two\n"
  Write tool → same client buffer: "one\ntwo\n"
  Write tool → file server: save "one\ntwo\n"
  SourceView shows both lines from the local buffer. No read-back of either chunk.
```

## 2.3 Existing files and edits outside the stream

- 🔷 **Match `SEARCH` without regard to indentation.** An exact-indentation match has no priority over any other match in the same file.
- 🔷 **If more than one place matches:** Do not change the file. Tell the model to include surrounding lines that make `SEARCH` unique.
- 🔷 **Load project-file text through the file daemon.** The client may reuse an already-loaded buffer but must not fall back to reading the path on its own filesystem.
- 🚫 **Do not save an existing file when each write block closes.** Saving one closed block at a time is invalid. It creates a separate server history entry for every block instead of one change for the whole chat response.
- 🔷 **Keep two client maps for one chat response**
  - **New files:** follow **2.2**. Stream the text to the client buffer and to the file server as the write arrives.
  - **Existing files:** keep one working copy of the real file text per path. Apply each successful `SEARCH`/`REPLACE` to that working copy in the order the model emits it. Do not match or save the red review-only lines.
- 🔷 **Open editor while staging**
  - After `SEARCH` matches one range, remove that range and append later `REPLACE` text as it arrives.
  - If that path is already open, append those bytes into the same buffer.
  - If no file is open, open the written path with the same `file_writing` rule as a new-file stream.
  - If another file is open, stay on that file.
  - That visible update is still a local buffer change. It is not yet a file-server save or a review-history entry.
  - Mark the open file as pending an update for this chat response. The editor can show add and remove blocks from the staged text even though the server does not have that history yet.
- 🔷 **Review decisions while the file is pending an update**
  - The user may Accept or Reject the visible blocks locally while the response is still running.
  - Do not send those decisions to the file server yet. Keep them as local decisions against the staged blocks.
  - After the chat response finishes and the staged write has been saved, send the deferred Accept and Reject decisions for that file. Until then, treat Accept and Reject as local-only for this pending update.
- 🔷 **Save when the chat response finishes**
  - After the model's output for this turn ends, send each successful existing file's final staged text to the file server once.
  - The server records that write as one history change for the path, even when several write blocks touched it during the response.
  - Finish those saves before tool calls that may read the changed files, and before asking the model for another response.
  - After the save for a pending-update file succeeds, send any Accept or Reject decisions the user already made locally for that file, then clear the pending-update flag.
- 🔷 **Unsaved editor text:** If the open file already had unsaved edits, include them in the same end-of-response save as the staged model changes. Do not ask the user to resolve a conflict.
- ℹ️ **Write outside the stream:** For example, when a command writes a file, the daemon detects the disk change independently of the chat preview.
- ℹ️ **Tracking:** [SEARCH/REPLACE matching is fixed](../bugs/done/2026-12-05-FIXED-write-search-replace-matching.md). [The working copy and open buffer are applied](../bugs/done/2026-12-06-FIXED-write-save-at-response-boundary.md). [Saving at the response boundary is closed](../bugs/done/2026-12-12-FIXED-save-existing-files-at-response-end.md). [Who sends the write summary](../bugs/done/2026-12-12-FIXED-write-summary-reply.md) is user-confirmed. [Queue follow **2.4** / **4.1**](../bugs/done/2026-12-15-FIXED-finishing-leaving-review.md) is closed. [Live write invalidate readback](../bugs/done/2026-12-19-FIXED-live-write-invalidate-readback.md) is closed. Remaining **2.4:** [stacked pending rounds](../bugs/2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md). Umbrella: [agent editing spec 2](../bugs/done/2026-12-19-CLOSED-agent-editing-flow-spec-mismatches.md). New-file streaming remains as described in **2.2**.

```text
During the response:
  write block for a.vala closes     → update a.vala's working copy only
  write block for open b.vala closes → update b.vala's working copy and open editor;
                                       mark b.vala pending update; show staged add/remove
  user Accepts one staged block on b.vala → keep that decision locally; no server call yet
  next write block for a.vala closes → update the same a.vala working copy again
  no File.rpc_write for a.vala or b.vala yet

When the chat response ends:
  save a.vala once → one file-server write, one history change
  save b.vala once → one file-server write, one history change
  then send the deferred Accept on b.vala → clear pending update
  then allow tool reads / the next model turn
```

## 2.4 The daemon records the change and the client refreshes the review queue

- ℹ️ The daemon records the change and owns its review history. For existing files staged in **2.3**, that history entry is created by the single save at the end of the chat response, not by each closed write block.
- 🔷 **During a live write:** A server notification can refresh the review queue. It must not replace the live buffer with a copy of the streamed text read back from disk.
- 🔷 **Follow a new change notification**
  - Refresh the active project's queue on `event.project.invalidate_cache`.
  - Outside the live-write flow, follow a newly pending path unless the user is reviewing or viewing a just-reviewed file ([**4.1**](file-04-finishing-and-leaving-review.md#41-finish-the-visible-review) — stay on the open file; toast only when the review bar appears). If the changed file is already open, refresh it in place.
  - An ordinary refresh must not choose another file.
- 🔷 **Several saves before review:** Finishing the visible hunks must not expose a second round of older changes for the same file.

```text
Open file = README.md
Ordinary refresh discovers a.vala       → stay on README.md
Active-project notification adds b.vala → follow b.vala
Next notification updates b.vala        → refresh b.vala in the same editor
```
