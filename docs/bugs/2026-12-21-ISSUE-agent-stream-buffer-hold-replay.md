# Agent assistant stream: `pause(bool)`

**Status:** ✔️

### User decisions required

None.

### User reported

- 🔷 While a `<<write>>` block is applying (or after it fails), the model may still send assistant bytes; today those go straight into the edit parser and chat paint.
- 🔷 On apply failure we must not claim success; use **`reply_with_errors`** — not **`All changes were applied.`**
- 🔷 **One** API: **`pause(bool holding, bool replay = true)`**
  - **`pause(true)`** — paused; wire chunks queue as **`Response.Chunk`** in **`holding`**.
  - **`pause(false)`** — live again; triggers **`process_streaming_chunk(null, true)`** (replay inside that function).
  - **`pause(false, false)`** — live again; **drop** **`holding`** (apply failure).
  - When **`holding`** is **true**, **`replay`** is ignored.
- 🔷 gtktest1 after this ships ([gtktest1 append review](2026-12-20-ISSUE-gtktest1-append-write-review.md)).

### Success scenario

- **`pause(true)`** before async apply work.
- While paused: chunks enqueue as **`Response.Chunk`** only.
- Success → **`pause(false)`** → **`process_streaming_chunk(null, true)`** replays **`holding`** inside that call.
- Failure → **`pause(false, false)`**.
- Edit mode calls **`request.agent.pause`** only (no other pause/clear helpers).

### Current behavior

- Ingress — [`ChatCompletions`](../../libollmchat/Call/ChatCompletions.vala), [`Chat.vala`](../../libollmchat/Call/Chat.vala) → **`addChunk`** then **`handle_stream_chunk`** with no pause.
- [`Tool.apply_action`](../../liboctools/EditMode/Tool.vala) — async apply, no pause.
- **`hold_reply`** — tool round only.

### Codebase observed behavior

- [`Response.Chunk`](../../libollmchat/Response/Chunk.vala) — wire line; **`Chat.addChunk`** accumulates.
- [`EditMode.Stream`](../../liboctools/EditMode/Stream.vala) **Phase.HOLD** — new-file body only.

### Debugging

#### Current debug output

None.

#### Debug code added (remove when complete)

None.

### Proposed fix

- ℹ️ **Public on agent:** **`pause(...)`**, **`paused`**, **`holding`** (`Gee.ArrayList<Response.Chunk>`).
- ℹ️ **Scope:** only **`Agent.pause`**, **`Call.Base.process_streaming_chunk`** signature, and **`process_streaming_chunk`** bodies (**`Chat`**, **`ChatCompletions`**). No **`deliver_stream_chunk`**, no **`replay_queued_chunks`**, no other helpers.
- ℹ️ **`process_streaming_chunk(Chunk? chunk, bool replay = false)`** — **first:** if **`replay`**, drain **`agent.holding`** by calling **`process_streaming_chunk(held, false)`** for each row, then return. **Else:** if **`paused`**, **`holding.add(chunk)`**; else unchanged body. **`pause(false)`** → **`process_streaming_chunk(null, true)`** once.

## Phase 1 — `pause` + `paused` + `holding` ✔️

### [`libollmchat/Agent/Interface.vala`](../../libollmchat/Agent/Interface.vala)

**Where:** before **`hold_reply`**.

#### Add

```vala
		/**
		 * Pause or resume assistant stream delivery.
		 *
		 * @param holding true — queue wire {@link Response.Chunk} rows; false — resume
		 * @param replay when resuming: true — replay {@link holding} via
		 *     {@link Call.Base.process_streaming_chunk} with replay=true; false — drop queue
		 */
		public virtual void pause(bool holding, bool replay = true)
		{
		}
```

### [`libollmchat/Agent/Base.vala`](../../libollmchat/Agent/Base.vala)

**Where:** after **`monitored_requests`** field.

#### Add

```vala
		public bool paused { get; private set; default = false; }

		public Gee.ArrayList<OLLMchat.Response.Chunk> holding {
			get; private set; default = new Gee.ArrayList<OLLMchat.Response.Chunk>();
		}
```

**Where:** before **`hold_reply`**.

#### Add

```vala
		public override void pause(bool holding, bool replay = true)
		{
			if (holding) {
				this.paused = true;
				return;
			}
			this.paused = false;
			if (!replay) {
				this.holding.clear();
				return;
			}
			if (this.chat_call == null) {
				return;
			}
			this.chat_call.process_streaming_chunk(null, true);
		}
```

## Phase 2 — `process_streaming_chunk` only ✔️

### [`libollmchat/Call/Base.vala`](../../libollmchat/Call/Base.vala)

**Where:** virtual **`process_streaming_chunk`** declaration.

#### Remove

```vala
		protected virtual bool process_streaming_chunk(Response.Chunk chunk)
		{
			// Intentionally empty: only Chat / Create / Pull override; Base only parses and dispatches here.
			return true;
		}
```

#### Replace with

```vala
		public virtual bool process_streaming_chunk(Response.Chunk? chunk, bool replay = false)
		{
			// Intentionally empty: only Chat / ChatCompletions / Create / Pull override.
			return true;
		}
```

### [`libollmchat/Call/Chat.vala`](../../libollmchat/Call/Chat.vala)

**Where:** method **`process_streaming_chunk`**.

#### Remove

```vala
		protected override bool process_streaming_chunk(Response.Chunk stream_chunk)
		{
			var response = (Response.Chat) this.streaming_response;

			var token = response.addChunk(stream_chunk);

			// Emit stream_start signal on first chunk
			if (response.is_first_chunk) {
				response.is_first_chunk = false;
				// Always emit signal (for non-agent usage and any other listeners)
				this.stream_start();
				
				// If Chat has agent reference, also call agent method directly
				if (this.agent != null) {
					this.agent.handle_stream_started();
				}
			}

		// Emit signal if there's new content (either regular content or thinking)
		// Also emit when done=true even if no new content, so we can finalize
		// Signal will only be delivered if handlers are connected
			if (response.new_thinking.length == 0 && 
				response.new_content.length == 0 && 
				!response.done) {
				return true;
			}
			
			// Determine if this chunk is thinking content
			bool is_thinking = response.new_thinking.length > 0;
			string new_text = is_thinking ? response.new_thinking : response.new_content;
			
			// Always emit signal (for non-agent usage and any other listeners)
			this.stream_chunk(new_text, is_thinking, response);
			
			// If Chat has agent reference, also call agent method directly
			if (this.agent != null) {
				this.agent.handle_stream_chunk(new_text, is_thinking, response);
			}

			if (token == "") {
				return true;
			}
			if (!response.detect_looping(token)) {
				return false;
			}
			return true;
		}
```

#### Replace with

```vala
		public override bool process_streaming_chunk(Response.Chunk? stream_chunk, bool replay = false)
		{
			if (replay) {
				if (this.agent == null) {
					return true;
				}
				var queued = this.agent.holding;
				this.agent.holding = new Gee.ArrayList<OLLMchat.Response.Chunk>();
				foreach (var held in queued) {
					if (!this.process_streaming_chunk(held, false)) {
						return false;
					}
				}
				return true;
			}
			if (stream_chunk == null) {
				return true;
			}
			if (this.agent != null && this.agent.paused) {
				this.agent.holding.add(stream_chunk);
				return true;
			}
			var response = (Response.Chat) this.streaming_response;

			var token = response.addChunk(stream_chunk);

			// Emit stream_start signal on first chunk
			if (response.is_first_chunk) {
				response.is_first_chunk = false;
				// Always emit signal (for non-agent usage and any other listeners)
				this.stream_start();
				
				// If Chat has agent reference, also call agent method directly
				if (this.agent != null) {
					this.agent.handle_stream_started();
				}
			}

		// Emit signal if there's new content (either regular content or thinking)
		// Also emit when done=true even if no new content, so we can finalize
		// Signal will only be delivered if handlers are connected
			if (response.new_thinking.length == 0 && 
				response.new_content.length == 0 && 
				!response.done) {
				return true;
			}
			
			// Determine if this chunk is thinking content
			bool is_thinking = response.new_thinking.length > 0;
			string new_text = is_thinking ? response.new_thinking : response.new_content;
			
			// Always emit signal (for non-agent usage and any other listeners)
			this.stream_chunk(new_text, is_thinking, response);
			
			// If Chat has agent reference, also call agent method directly
			if (this.agent != null) {
				this.agent.handle_stream_chunk(new_text, is_thinking, response);
			}

			if (token == "") {
				return true;
			}
			if (!response.detect_looping(token)) {
				return false;
			}
			return true;
		}
```

### [`libollmchat/Call/ChatCompletions.vala`](../../libollmchat/Call/ChatCompletions.vala)

**Where:** new **`process_streaming_chunk`** — body is today’s **`exec_stream`** per-chunk block (move verbatim; do not factor elsewhere).

#### Add

```vala
		public override bool process_streaming_chunk(OLLMchat.Response.Chunk? chunk, bool replay = false)
		{
			if (replay) {
				if (this.agent == null) {
					return true;
				}
				var queued = this.agent.holding;
				this.agent.holding = new Gee.ArrayList<OLLMchat.Response.Chunk>();
				foreach (var held in queued) {
					if (!this.process_streaming_chunk(held, false)) {
						return false;
					}
				}
				return true;
			}
			if (chunk == null) {
				return true;
			}
			if (this.agent != null && this.agent.paused) {
				this.agent.holding.add(chunk);
				return true;
			}
			var resp = (OLLMchat.Response.Chat) this.streaming_response;

			var token = resp.addChunk(chunk);

			if (resp.is_first_chunk) {
				resp.is_first_chunk = false;
				this.stream_start();
				if (this.agent != null) {
					this.agent.handle_stream_started();
				}
			}

			bool usage_only = chunk.prompt_eval_count > 0 || chunk.eval_count > 0;
			if (resp.new_thinking.length == 0 &&
				resp.new_content.length == 0 &&
				!resp.done &&
				token == "" &&
				!usage_only) {
				return true;
			}

			if (resp.new_thinking.length > 0 ||
				resp.new_content.length > 0 ||
				resp.done) {
				bool is_thinking = resp.new_thinking.length > 0;
				string new_text = is_thinking ? resp.new_thinking : resp.new_content;
				this.stream_chunk(new_text, is_thinking, resp);
				if (this.agent != null) {
					this.agent.handle_stream_chunk(new_text, is_thinking, resp);
				}
			}

			if (token == "") {
				return true;
			}
			if (!resp.detect_looping(token)) {
				return false;
			}
			return true;
		}
```

- 💩 **`exec_stream`** still calls inline chunk handling today. Implementing pause on desktop requires that loop to call **`process_streaming_chunk(chunk)`** instead — **not** spelled out here per scope; until then only the **Ollama `Chat`** / **`Base`** JSON path uses the new guard.

## Phase 3 — Edit mode: only `pause` ✔️

### [`liboctools/EditMode/Request.vala`](../../liboctools/EditMode/Request.vala)

**Where:** first lines inside **`manager.stream_chunk.connect`**.

#### Add

```vala
				if (this.agent == null) {
					this.agent = manager.session.agent;
				}
```

### [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala)

**Where:** after **`capture.applying += 1`** (in-project path only).

#### Remove

```vala
			capture.applying += 1;
			OLLMfiles.File? loaded = null;
```

#### Replace with

```vala
			capture.applying += 1;
			if (capture.request != null && capture.request.agent != null) {
				capture.request.agent.pause(true);
			}
			OLLMfiles.File? loaded = null;
```

**Where:** each error exit that does **`capture.applying -= 1`** before **`return`** — immediately before **`applying -= 1`**, end pause with drop.

Example **`fetch_file`** catch:

#### Remove

```vala
				capture.applying -= 1;
				if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
					capture.flush.begin();
				}
				return;
```

#### Replace with

```vala
				if (capture.request != null && capture.request.agent != null) {
					capture.request.agent.pause(false, false);
				}
				capture.applying -= 1;
				if (capture.turn_done && capture.applying == 0 && capture.changes.size > 0) {
					capture.flush.begin();
				}
				return;
```

(Same **`pause(false, false)`** on every error path before **`applying -= 1`**.)

**Where:** success path at end.

#### Remove

```vala
			this.change_done(path, edit);
			capture.applying -= 1;
```

#### Replace with

```vala
			this.change_done(path, edit);
			if (capture.request != null && capture.request.agent != null) {
				capture.request.agent.pause(false);
			}
			capture.applying -= 1;
```

**Where:** **`edit.result != "applied"`** — **`pause(false, false)`** before **`applying -= 1`**.

## Phase 4 — gtktest1

- ✔️ Unblocked — product work in [gtktest1 append review](2026-12-20-ISSUE-gtktest1-append-write-review.md).

### LLM

- ℹ️ User **2026-12-21**: **`replay=true`** runs first inside **`process_streaming_chunk`** and replays **`holding`** itself; **`pause(false)`** only calls **`process_streaming_chunk(null, true)`**.
- ℹ️ **Applied** 2026-12-21; **`exec_stream`** wired to **`process_streaming_chunk`**.