# Save existing-file `<<write>>` edits at the response boundary
**Status:** ⏳

### User decisions required

None.

### User reported

- 🔷 “We can apply them to the buffers and save them after the end of the LLM process. […] It needs to be able to save them as a set before the next turn of the LLM.”
- 🔷 “Nothing should ever read from the local file system. It should always go through the file daemon.”

### Success scenario

- One model response can stage edits to several existing files without opening their tabs.
- Later blocks for the same path see that response's earlier staged edits.
- The client saves each successful file's final text through the daemon once.
- Tool calls that may read the changed files and the next model request wait for the save results.

### Current behavior

- 🚫 Existing-file blocks still save individually as they close. That timing is invalid for this feature.
- New-file streaming is outside this report's scope.

### Codebase observed behavior

- [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala) saves each successful closed block separately.
- [`liboctools/EditMode/Request.vala`](../../liboctools/EditMode/Request.vala) waits for counted edits before its summary, then schedules a separate model request on idle.
- [`libollmchat/Call/ChatBase.vala`](../../libollmchat/Call/ChatBase.vala) can run tool calls and continue without awaiting the stream listener.
- [`liboccoder/AgentPi/PendingMessage.vala`](../../liboccoder/AgentPi/PendingMessage.vala) can send queued messages after the current call returns.
- [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) inserts old, red lines into the editor buffer when painting pending review.
  - [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) filters those lines when saving from the editor.
- [`libocfiles/File.vala`](../../libocfiles/File.vala) sends the resulting text via `File.rpc_write`, without the source version the hunks matched.
  - [`ollmfilesd/File.vala`](../../ollmfilesd/File.vala) records review history and saves one path at a time.

### Debugging

#### Current debug output

None yet.

#### Debug code added

None.

### Proposed fix

- **Stage one client working copy per existing file**
  - Use clean file text, not the rendered review diff.
  - Load unopened files through the daemon when needed.
  - Apply hunks and repeated blocks for the same path in response order.
  - Keep staging separate from the live editor so a failed hunk cannot publish a partial edit or trigger the editor's save path.
- **Include unsaved editor text in the same end-of-response save**
  - If the open file already had unsaved edits, save them together with the staged model changes for that path.
  - Do not ask the user to resolve a conflict for dirty editor text.
- **Finish the response once**
  - Wait for all closed blocks to finish staging, then save each successful file's final text once through the daemon.
  - Keep review history on the daemon.
  - Wait for all save outcomes before running tool calls that may read the changed files or sending the next model request.
  - Feed path-specific results into that same continuation.
  - Save independent successful files and report failures by path. The current per-file writes do not support all-or-nothing persistence across files.

### LLM

- ℹ️ Split from the completed [SEARCH/REPLACE matching fix](done/2026-12-05-FIXED-write-search-replace-matching.md).
- ℹ️ The response staging and save path still need a concrete implementation proposal.
- 💩 Verify red review-only lines, unsaved editor text included in the same end save, and repeated blocks for one path.
- 💩 Verify delayed and failed writes for several paths, with a tool call and a queued next model turn that must both wait for the results.
