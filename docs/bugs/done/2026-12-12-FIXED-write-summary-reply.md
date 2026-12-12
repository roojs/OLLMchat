# The write summary is not part of the chat reply

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 The write summary in `toolsReply` does not belong there. `ChatBase` should be driving the response.
- 🔷 Revert that section and split the reply into its own bug.
- 🔷 The end of the message is an agent job. A tool should be able to tell the agent it wants to send a message in response. The agent is the entry point for that.
- 🔷 Close this bug. That finishes spec 2. The code matches that spec.

### Success scenario

- Existing files are still saved once, when the model response ends.
- That save finishes before a tool call reads the file and before the next model request.
- The edit tool tells the agent it has a response message. It does not call `send_append`.
- `ChatBase` does not build that message.
- A turn with tool calls
  - The agent waits for that message, then runs the tool calls.
  - The message is one of the messages the agent returns for the next request.
- A turn with no tool calls
  - After the model message ends, the agent sends the next request with that message.
- Both turns use `hold_reply` and `want_reply`.

### Current behavior

- What you said
  - The `toolsReply` write summary does not belong there.
  - `ChatBase` should drive the response.
  - Revert that section and track the reply separately.
- A turn that only writes files
  - The edit stream saves, then starts its own next model request.
  - That request carries the write summary as a user message.
- A turn that also has tool calls
  - `toolsReply` runs the tool calls and sends the next request.
  - That request does not include the write summary.
  - The tool calls are not held until the save finishes.

### Codebase observed behavior

- [`libollmchat/Call/ChatBase.vala`](../../../libollmchat/Call/ChatBase.vala) `toolsReply()` returns immediately when the response has no tool calls. With tool calls it runs `execute_tools` and `send_append`. It does not mention writes.
- [`liboctools/EditMode/Request.vala`](../../../liboctools/EditMode/Request.vala) `with_manager` calls `flush.begin()` when the response is done, `applying` is 0, and there are changes. That call does not wait.
- [`liboctools/EditMode/Stream.vala`](../../../liboctools/EditMode/Stream.vala) `flush()` saves, then calls `send_response()` only when the turn has no tool calls.

```vala
			if (!has_tools && this.request.message_completed &&
				this.request.chat_response != null) {
				this.send_response();
			}
```

- The always-on stream sets `watch_actions`. `send_response()` then calls `reply_with_errors` with the summary and returns.
- [`liboctools/EditMode/Request.vala`](../../../liboctools/EditMode/Request.vala) `reply_with_errors()` builds a user message from that summary and calls `chat.send_append()`.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

- The agent owns the end of the model message.
- A tool calls `hold_reply` when it will have a response, then `want_reply` with that message after the save.
- `execute_tools` waits for those holds before any tool runs, then appends the messages to the list `toolsReply` already sends.
- A turn with no tool calls never enters `execute_tools`. `finish_message` waits and sends.
- `toolsReply` is not changed. `Chat.send` still runs it for tool calls.

### ✔️ `libollmchat/Agent/Interface.vala` — `hold_reply` and `want_reply`

**Why:** The edit tool has an `Agent.Interface`, not `Agent.Base`. The default does nothing, so a dummy agent still compiles.

**Where:** After `remove_stream_monitor`.

**Depends on:** none.

#### Add

After `remove_stream_monitor`. Two no-op hooks a tool uses to hand the agent a response message.

```vala
		/**
		 * Count one tool that will {@link want_reply} before this
		 * message can continue.
		 *
		 * Call it on the done chunk, before the save finishes.
		 * {@link Agent.Base.finish_message} and
		 * {@link Agent.Base.execute_tools} wait until each hold
		 * is released.
		 */
		public virtual void hold_reply()
		{
		}

		/**
		 * Hand the agent the message this tool wants sent.
		 *
		 * Releases one {@link hold_reply}. Tool calls pick it up
		 * in {@link Agent.Base.execute_tools}. A turn with no tool
		 * calls is sent by {@link Agent.Base.finish_message}.
		 *
		 * @param message Text the model should see next
		 */
		public virtual void want_reply(Message message)
		{
		}
```

### ✔️ `libollmchat/Agent/Base.vala` — holds, `want_reply`, and `finish_message`

**Why:** This is the entry point. The tool does not send. `toolsReply` does not build the text.

**Where:** Fields after `message_completed`. Method bodies on this class. `finish_message` goes after `execute_tools`.

**Depends on:** the interface hooks.

#### Add

After the `message_completed` signal. `reply_holds` is how many tools have not called `want_reply` yet. `replies` is the messages they handed over.

```vala
		public int reply_holds = 0;

		public Gee.ArrayList<Message> replies {
			get; set;
			default = new Gee.ArrayList<Message>();
		}
```

#### Add

After `chat()`, with the other interface methods. Real bodies for the interface hooks.

```vala
		/**
		 * {@inheritDoc}
		 */
		public override void hold_reply()
		{
			this.reply_holds++;
		}

		/**
		 * {@inheritDoc}
		 */
		public override void want_reply(Message message)
		{
			this.replies.add(message);
			if (this.reply_holds > 0) {
				this.reply_holds--;
			}
		}
```

#### Remove

The start of `execute_tools`, so the wait is inside the method that runs tools.

```vala
		public virtual async Gee.ArrayList<Message> execute_tools(Gee.ArrayList<Response.ToolCall> tool_calls)
		{
			var reply_messages = new Gee.ArrayList<Message>();
```

#### Replace with

```vala
		public virtual async Gee.ArrayList<Message> execute_tools(Gee.ArrayList<Response.ToolCall> tool_calls)
		{
			while (this.reply_holds > 0) {
				GLib.Idle.add(this.execute_tools.callback);
				yield;
			}
			var reply_messages = new Gee.ArrayList<Message>();
```

#### Remove

The return at the end of `execute_tools`.

```vala
			return reply_messages;
		}
```

#### Replace with

The tool's messages ride on the list `toolsReply` already sends. The list is cleared so `finish_message` does not send them again.

```vala
			foreach (var reply in this.replies) {
				reply_messages.add(reply);
			}
			this.replies.clear();
			return reply_messages;
		}
```

#### Add

After `execute_tools`. The end-of-message job for a turn that did not run tools.

```vala
		/**
		 * Send a tool response after a model message with no tool calls.
		 *
		 * Waits until every {@link hold_reply} has been released.
		 * Does nothing when no tool called {@link want_reply}.
		 * A later write on the next message comes back through here.
		 *
		 * @param response Model message that just finished
		 * @throws GLib.Error if the next send fails
		 */
		public async void finish_message(Response.Chat response) throws GLib.Error
		{
			while (this.reply_holds > 0) {
				GLib.Idle.add(this.finish_message.callback);
				yield;
			}
			if (this.replies.size == 0) {
				return;
			}
			var outbound = new Gee.ArrayList<Message>();
			outbound.add(response.message);
			foreach (var reply in this.replies) {
				this.add_message(reply);
				outbound.add(reply);
			}
			this.replies.clear();
			this.session.manager.message_added(
				new Message(
					"ui-waiting",
					"waiting for "
					+ (this.session.model_usage.model != ""
						? this.session.model_usage.display_name_with_size()
						: "Unknown model")
					+ " to reply"),
				this.session);
			var next = yield this.chat().send_append(outbound);
			yield this.finish_message(next);
		}
```

### ✔️ `libollmchat/Agent/Base.vala` — `send_async` finishes the message

**Why:** The default agent gets control back when `send` returns. That is the end of the message.

**Where:** `send_async`, the line after `chat_call.send`.

**Depends on:** `finish_message`.

#### Remove

```vala
				var response = yield this.chat_call.send(messages, cancellable);
				// Response processed via streaming callbacks / session.handle_stream_chunk
```

#### Replace with

```vala
				var response = yield this.chat_call.send(messages, cancellable);
				yield this.finish_message(response);
```

### ✔️ `liboccoder/Agent.vala` — `send_async` finishes the message

**Why:** The coder agent does not use `Agent.Base.send_async`. It has to finish the message itself.

**Where:** `send_async`, the `chat_call.send` line inside the try.

**Depends on:** `finish_message`.

#### Remove

```vala
				yield this.chat_call.send(outbound, cancellable);
```

#### Replace with

```vala
				var response = yield this.chat_call.send(outbound, cancellable);
				yield this.finish_message(response);
```

### ✔️ `liboccoder/AgentPi/PendingMessage.vala` — finish after each send

**Why:** Agent Pi does not use `Agent.Base.send_async`. `send` already runs tool calls. `finish_message` covers a write-only turn, including one that follows a queued user message.

**Where:** `run`, the `chat().send` call, and the follow-up `send_append` tail.

**Depends on:** `finish_message`.

#### Remove

```vala
				yield agent.chat().send(outbound, this.cancellable);
```

#### Replace with

```vala
				var response = yield agent.chat().send(outbound, this.cancellable);
				yield agent.finish_message(response);
```

#### Remove

```vala
					var follow_response = yield agent.chat().send_append(
						follow_batch, this.cancellable);
					if (follow_response.done &&
							follow_response.message.tool_calls.size > 0) {
						yield agent.chat().toolsReply(follow_response);
					}
```

#### Replace with

`send_append` already runs tool calls. This call is only the write-only tail.

```vala
					var follow_response = yield agent.chat().send_append(
						follow_batch, this.cancellable);
					yield agent.finish_message(follow_response);
```

### ✔️ `libollmchat/Chatter/PendingMessage.vala` — finish after send

**Why:** Chatter does not use `Agent.Base.send_async`.

**Where:** `run`, the `chat().send` line inside the try.

**Depends on:** `finish_message`.

#### Remove

```vala
				yield agent.chat().send(outbound, this.cancellable);
```

#### Replace with

```vala
				var response = yield agent.chat().send(outbound, this.cancellable);
				yield agent.finish_message(response);
```

### ✔️ `liboctools/EditMode/Request.vala` — hold on the done chunk

**Why:** The hold has to be taken before `send` returns and before `execute_tools` runs. The done chunk is that moment. The save is still `flush`.

**Where:** `Request.with_manager`, the `response.done` tail, after `this.agent` is set.

**Depends on:** `hold_reply`.

#### Remove

```vala
				this.agent = manager.session.agent;
				this.chat_response = response;
				this.message_completed = true;
				if (tool.capture.applying > 0) {
					return;
				}
```

#### Replace with

```vala
				this.agent = manager.session.agent;
				this.chat_response = response;
				this.message_completed = true;
				if (this.agent != null &&
					(tool.capture.applying > 0 || tool.capture.changes.size > 0)) {
					this.agent.hold_reply();
				}
				if (tool.capture.applying > 0) {
					return;
				}
```

### ✔️ `liboctools/EditMode/Stream.vala` — `flush` hands the summary to the agent

**Why:** The always-on stream stops calling `send_append`. The agent sends, or folds the text into the tool round. The old edit-mode stream still uses `send_response`.

**Where:** `flush`, the `has_tools` / `send_response` tail.

**Depends on:** `want_reply`. The done chunk already called `hold_reply` when there is something to save.

#### Remove

```vala
			this.saved_summary = summary;
			var has_tools = this.request.chat_response != null &&
				this.request.chat_response.message.tool_calls.size > 0;
			if (!has_tools && this.request.message_completed &&
				this.request.chat_response != null) {
				this.send_response();
			}
```

#### Replace with

```vala
			this.saved_summary = summary;
			if (this.watch_actions && this.request.agent != null) {
				this.request.agent.want_reply(new OLLMchat.Message("user", summary));
			}
			if (!this.watch_actions && this.request.message_completed &&
				this.request.chat_response != null) {
				this.send_response();
			}
```

### LLM

- ℹ️ Reverted from [save existing files at response end](../2026-12-12-FEATURE-save-existing-files-at-response-end.md). That report still owns the end-of-response save.
- ℹ️ Removed `BaseTool.finish_writes`, `EditMode.Tool.finish_writes`, and `have_capture`. Their only caller was the reverted `toolsReply` summary.
- ℹ️ `flush()` still skips `send_response()` when the turn has tool calls, so that path does not also `send_append`.
- ℹ️ Spec 2.3: [`docs/specifications/file-02-agent-editing-flow.md`](../../specifications/file-02-agent-editing-flow.md). Gap list: [agent editing does not match spec 2](../2026-12-12-ISSUE-agent-editing-flow-spec-mismatches.md).
- ✔️ Applied. `reply_holds` and `replies` have docblocks, and `execute_tools`'s docblock mentions the wait. `flush`'s docblock now points at `want_reply`.
- ℹ️ 2026-12-12: The end of the message is an agent job. The tool calls `hold_reply` and `want_reply`.
- ℹ️ `AgentPi.execute_tools` calls `base.execute_tools` first, so the wait and the append happen there. That override is unchanged.
- ℹ️ `Chat.send` still calls `toolsReply`. CLI, skill runner, and task sends stay on that path.
- 🚫 Do not put the summary back into `toolsReply` as a synthetic user message.
