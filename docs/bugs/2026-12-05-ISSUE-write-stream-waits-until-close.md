# `<<write>>` writes the file only after streaming ends

**Status:** ⏳

### User decisions required

None.

### User reported

- 🔷 The editor opened the file after it had been written. It did not write the file as it was streaming.

### Success scenario

- For a path absent from disk inside the project, the first body text reaches disk before `<</write>>`.
- The editor opens once after the first successful write, even if later body text is already queued.
- Later text appears in the open editor and reaches disk before the closer when it arrives with time for the write to complete.
- The closer does not write the already saved body again.
- Existing files still apply on close. The chat frame is unchanged.

### Current behavior

- Request: create `sample.txt` with about fifty lines of text to test file editing.
- Tool calls:
  - The assistant emitted a `<<write>>` block for `sample.txt`. The write itself was not a tool call.
  - After the write, the assistant used `bash` to verify the line count and first three lines.
- Observable outcome:
  - The client made one write request after the assistant stream had ended.
  - The editor opened the completed file. It showed no intermediate text.

### Codebase observed behavior

- [`Stream.on_action`](../../liboctools/EditMode/Stream.vala) checks `fetch_file` at the opener. Any returned file puts the block on the close-time `apply_action` path.
- [`Folder.fetch_file`](../../libocfiles/Folder.vala) checks the client cache and daemon index, not disk existence.
  - Daemon [`File.fetch`](../../ollmfilesd/File.vala) can return a pending-approval row even when the path is no longer in the project tree.
  - Client [`File.exists`](../../libocfiles/File.vala) is the separate daemon disk probe.
- [`Stream.push_stream`](../../liboctools/EditMode/Stream.vala) only registers the file and emits `file_writing` once the writer has caught up with `held`. An uninterrupted body can delay the signal even when a write has already succeeded.
- [`SourceView`](../../liboccoder/SourceView.vala) can open a newly pending file after a review-list refresh. Opening after the write does not establish that it received `file_writing`.

### Debugging

#### Current debug output

- Source: `~/.cache/ollmchat/ollmchat.debug.log`, 13:58 desktop retry.
  ```
  13:58:05.743515: G_LOG_LEVEL_DEBUG : SocketSessionBase.vala:259: id=32 method=File.fetch
  13:58:05.758348: G_LOG_LEVEL_DEBUG : Session.vala:327: replied id=32
  13:58:14.464716: G_LOG_LEVEL_DEBUG : ChatCompletions.vala:531: stream finished think_total=82 content_total=2675 last_think=false done_reason=
  13:58:14.476408: G_LOG_LEVEL_DEBUG : SocketSessionBase.vala:259: id=34 method=File.rpc_write
  13:58:14.477741: G_LOG_LEVEL_DEBUG : Session.vala:339: notification method=event.project.invalidate_cache object_type=Project
  13:58:14.524790: G_LOG_LEVEL_DEBUG : Session.vala:327: replied id=34
  13:58:14.564198: G_LOG_LEVEL_DEBUG : SourceView.vala:704: file read path=/home/alan/gitlive/gtktest1/sample.txt loaded=true chars=2569
  ```

#### Debug code added (remove when complete)

None.

### Proposed fix

### Phase 1 — Replay a write stream in the existing editor test

- Extend [`test-review-flow`](../../tests/review-flow-test.vala) with a separate `write_stream` scenario. Keep the existing diff and review checks.
  - It already runs a real `SourceView` and a stub file server over a private socket. That lets the test assert both the RPC order and what the user sees, which a dummy buffer alone cannot do.
  - Link the existing test target against `octools_vapi_dep` in [`tests/meson.build`](../../tests/meson.build).
  - Construct the real `EditMode.Stream.with_tool` and feed its parser separate `add` calls for the opener, first body chunk, later body chunk, and closer. Do not call `on_action` or `on_action_body` directly.
  - Use a temporary project directory and have the stub persist the exact `File.rpc_write` payload there before acknowledging. Stub `File.fetch` and `File.exists` independently, and let `File.register` return the file row after the first write. No model or live daemon is needed.
- Script the ordering with RPC checkpoints:
  1. Feed the opener alone. Assert no write and no editor open.
  2. Feed `first` with no closer. At the first write, check the exact bytes on disk and hold the reply.
  3. Feed `\nsecond\n` while that reply is held. Assert the editor has not opened and the second payload has not been sent yet.
  4. Release the first write reply and allow registration. At `SourceView.file_changed`, assert the editor opened on `first`. A second write arriving before this signal fails the test.
  5. Let the second write finish. Assert the same editor buffer and the file on disk both contain `first\nsecond\n`.
  6. Send the closer. Assert there were exactly two writes and one editor open for that path.
- Run separate path cases:
  - Never used: no index row and no file on disk. This isolates the first-write notification ordering.
  - Previously deleted: index row present and no file on disk. This isolates index membership being mistaken for disk existence.
  - Existing: index row and file on disk. Use a complete replacement and assert zero writes and zero `file_writing` signals before the closer, then one write after it.
- Return no pending review rows in this scenario, so review auto-open cannot satisfy the editor assertion. Use bounded waits for observable events and hold replies explicitly to create ordering, without timed sleeps.
- Run with `meson test -C build test-review-flow --print-errorlogs` using the same GTK environment as the existing test.

### Phase 2 — Correct the branches the test reproduces

- In [`Stream.on_action`](../../liboctools/EditMode/Stream.vala), if a missing path is routed to close because of its index row, use the daemon disk probe to choose the live-write branch. Keep existing files on the close path.
- In [`Stream.push_stream`](../../liboctools/EditMode/Stream.vala), finish first-write registration and emit `file_writing` before draining newer snapshots. Keep the writer busy through registration so later chunks queue behind it.
- Record the failing checkpoints before writing the exact product hunks. Use the same scripted run to verify the changes.

### LLM

- ℹ️ The [original feature and applied proposal](done/2026-12-05-CLOSED-stream-new-file-into-editor.md) are archived separately.
- ℹ️ The late write and `All changes were applied.` reply identify the close-time `apply_action` path in the reported run. The separate `file_writing` delay does not explain the lack of earlier writes in that run.
- ℹ️ `sample.txt` is the path from the [earlier deletion report](done/2026-12-05-CLOSED-deleted-file-shown-empty.md). Its disk state at the opener is unverified.
- ℹ️ The [single-`>` opener fix](done/2026-12-05-CLOSED-write-opener-single-angle.md) passed parser regression tests. Those tests do not check when disk writes or editor opens happen.
- ℹ️ The 13:42 retry ended with `Unexpected error: Exception has been thrown` before saving any assistant output. It did not exercise this path.
