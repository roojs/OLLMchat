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
- 🔷 **Stage edits in client buffers.** Save the changed set when the model finishes its response, before asking it for another response.
- 🔷 **Load project-file text through the file daemon.** The client may reuse an already-loaded buffer but must not fall back to reading the path on its own filesystem.
- ℹ️ **Current buffer access:** The write handler can use the project file's client-side buffer without opening a tab. For an open file, it can get the same buffer used by the editor. In review mode that buffer can include red lines that are not part of the file.
- ℹ️ **Current save timing:** Existing-file blocks are saved one at a time as they close. The file server receives the resulting text, not the `SEARCH`/`REPLACE` hunks.
- 💩 **Proposed staging:** Use one working copy of the actual file text per path. Apply hunks in the order emitted, then save the final text for each successful file once. Do not match or save the red review-only lines.
- 💩 **Unsaved editor text:** Do not silently include it in a model save or overwrite it. If the editor has unsaved changes or the source changes while staged, report a conflict for that file.
- ℹ️ **Write outside the stream:** For example, when a command writes a file, the daemon detects the disk change independently of the chat preview.
- ℹ️ **Tracking:** [SEARCH/REPLACE matching is fixed](../bugs/done/2026-12-05-FIXED-write-search-replace-matching.md); [saving at the response boundary is open](../bugs/2026-12-06-FEATURE-write-save-at-response-boundary.md). New-file streaming remains as described in **2.2**.

## 2.4 The daemon records the change and the client refreshes the review queue

- ℹ️ The daemon records the change and owns its review history.
- 🔷 **During a live write:** A server notification can refresh the review queue. It must not replace the live buffer with a copy of the streamed text read back from disk.
- 🔷 **Follow a new change notification**
  - Refresh the active project's queue on `event.project.invalidate_cache`.
  - Outside the live-write flow, follow a newly pending path. If the file is already open, refresh it in place.
  - An ordinary refresh must not choose another file.
- 🔷 **Several saves before review:** Finishing the visible hunks must not expose a second round of older changes for the same file.

```text
Open file = README.md
Ordinary refresh discovers a.vala       → stay on README.md
Active-project notification adds b.vala → follow b.vala
Next notification updates b.vala        → refresh b.vala in the same editor
```
