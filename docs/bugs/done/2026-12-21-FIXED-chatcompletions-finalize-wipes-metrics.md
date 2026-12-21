# ChatCompletions v1: stream finalize wipes performance metrics

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Latest change destroyed the completion metrics.

### Success scenario

- After a v1 streaming reply, the UI (and CLI) shows a metrics line such as **`Total Duration: X.XXs | Tokens In: N Out: M | Y.YY t/s`**, not **`Response completed (metrics not available)`**, when the server sent usage via **`stream_options.include_usage`**.
- Wall-clock **`total_duration`** set at end of **`exec_stream`** is still present when **`Session.finalize_streaming`** calls **`get_summary()`**.
- Agent stream **`pause`** / replay behavior unchanged ([agent stream pause](../2026-12-21-ISSUE-agent-stream-buffer-hold-replay.md)).

### Current behavior

- What you said
  - Completion metrics disappeared after recent stream / pause work.
- Observable outcome
  - Metrics **`ui`** message shows **`Response completed (metrics not available)`** (or token-only fallback missing duration) after otherwise normal v1 streams.
  - Regression correlates with routing wire chunks through **`process_streaming_chunk`** and synthesizing a terminal **`Chunk { done = true }`**.

### Codebase observed behavior

- [`libollmchat/Call/ChatCompletions.vala`](../../libollmchat/Call/ChatCompletions.vala) **`exec_stream`**
  - Accumulates usage on wire chunks via **`process_streaming_chunk`** → **`Response.Chat.addChunk`**.
  - Before fix: set **`resp.done = true`**, set wall-clock **`resp.total_duration`**, then called **`process_streaming_chunk`** with an empty **`Chunk`** whose only field was **`done = true`**.
- [`libollmchat/Response/Chat.vala`](../../libollmchat/Response/Chat.vala) **`addChunk`**
  - Assigns metrics from each chunk without merging:

```vala
			this.total_duration = chunk.total_duration;
			this.prompt_eval_count = chunk.prompt_eval_count;
			this.eval_count = chunk.eval_count;
			this.done = chunk.done;
```

  - A blank terminal chunk zeros **`total_duration`**, **`prompt_eval_count`**, and **`eval_count`** on the live **`Response.Chat`** immediately before finalize.
- [`libollmchat/History/Session.vala`](../../libollmchat/History/Session.vala) **`handle_stream_chunk`**
  - When **`response.done`**, **`finalize_streaming`** builds the **`ui`** message from **`response.get_summary()`**.
- [`libollmchat/Response/Chat.vala`](../../libollmchat/Response/Chat.vala) **`get_summary`**
  - Returns **(metrics not available)** when **`eval_duration`**, **`total_duration`**, and both token counts are zero.
- ℹ️ Prior fix and contract: [`2026-05-31-FIXED-chatcompletions-v1-metrics-missing.md`](2026-05-31-FIXED-chatcompletions-v1-metrics-missing.md) — terminal finalize must use accumulated **`resp`**, not a zeroed chunk.

### Debugging

#### Current debug output

None.

#### Debug code added (remove when complete)

None.

### Proposed fix

### ✅ Phase 1 — `exec_stream` terminal finalize without `addChunk`

**Why**

- Usage and wall-clock duration live on **`Response.Chat`** after the last wire chunk.
- Feeding a synthetic empty **`Chunk`** through **`addChunk`** clears those fields before **`handle_stream_chunk`** runs finalize.
- Pre-refactor **`exec_stream`** emitted **`stream_chunk("", false, resp)`** / **`handle_stream_chunk`** directly; restore that for the terminal step only.

**Where:** [`libollmchat/Call/ChatCompletions.vala`](../../libollmchat/Call/ChatCompletions.vala) — end of **`exec_stream`**, after **`resp.done = true`** and debug log.

#### Remove

```vala
			var end_chunk = new OLLMchat.Response.Chunk() {
				done = true
			};
			this.process_streaming_chunk(end_chunk, false);
```

#### Replace with

```vala
			// Finalize without addChunk — a blank Chunk would zero usage and duration.
			this.stream_chunk("", false, resp);
			if (this.agent != null) {
				this.agent.handle_stream_chunk("", false, resp);
			}
```

**Out of scope**

- Changing **`addChunk`** merge rules (Ollama NDJSON still sends full metric fields per line).
- **`Call.Chat`** legacy path (unchanged).

### LLM

- ℹ️ Introduced when **[agent stream pause](../2026-12-21-ISSUE-agent-stream-buffer-hold-replay.md)** centralized chunk handling in **`process_streaming_chunk`** and used a synthetic **`end_chunk`** to trigger **`resp.done`** finalize.
- ℹ️ **2026-12-21** — root cause confirmed in chat; Phase 1 applied in tree.
- ✅ **2026-12-21** — user confirmed done; archived to **`docs/bugs/done/`**.