# Chat hides the original request error
**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Show a better error than “Exception has been thrown”. Nothing else.
- 🔷 Keep the change limited to tidying up the error message.
- 🔷 Include the error type in the displayed message instead of replacing it with generic retry advice.

### Success scenario

- The generic handler displays the error domain, code, and original message it received.
- Specific error handlers and queue behavior are unchanged.

### Current behavior

- A chat request ends with `Unexpected error: Exception has been thrown`.
- The error tells the user nothing about why the request failed.

### Codebase observed behavior

- [`liboccoder/AgentPi/Agent.vala`](../../../liboccoder/AgentPi/Agent.vala) and [`libollmchat/Chatter/Agent.vala`](../../../libollmchat/Chatter/Agent.vala) store the original error with `set_exception(e)` and then expose Gee's generic `FutureError.EXCEPTION` to the caller.
- [`libollmchatgtk/ChatWidget.vala`](../../../libollmchatgtk/ChatWidget.vala) already has separate handling for timeout, connection failures, cancellation, and request errors.

### Debugging

#### Current debug output

- `~/.cache/ollmchat/ollmchat.debug.log`, 13:42 chat request:

  ```text
  13:42:00.143825: G_LOG_LEVEL_DEBUG : ChatCompletions.vala:396: https://ollama.roojs.com/v1/chat/completions
  13:47:00.546325: G_LOG_LEVEL_DEBUG : Session.vala:452: session saved
  ```

#### Debug code added (remove when complete)

- None.

### Proposed fix

#### `libollmchatgtk/ChatWidget.vala` — `send_chat_request`

- In the generic error handler, pass the domain and code alongside the existing message.
- Keep both chat queues unchanged.

#### Remove

```vala
				if (e is Gee.FutureError.EXCEPTION) {
					this.handle_error("The chat request failed. Please try again.");
					return;
				}
				this.handle_error(@"Unexpected error: $(e.message)");
```

#### Replace with

```vala
				this.handle_error("Unexpected error [%s:%d]: %s".printf(
					e.domain.to_string(), e.code, e.message));
```

### LLM

- ✅ Closed at the user's request. The applied fix formats the error received by the chat UI; it does not change propagation through the queue.
- ℹ️ The saved session shows the generic error. Independent authenticated requests to the same model reproduced the remote stall.
- ℹ️ The remote stall and timeout duration are outside the scope of this error-reporting change.
- ℹ️ The earlier error propagation and retry text changes are superseded by a generic formatting change.
- ✔️ The chat UI library built successfully and lint checks passed.
- ℹ️ Standards read: `temporary-variables`, `this-prefix`, `reducing-nesting`, `switch-case`, `defensive-code-null-checks`, `null-coalescing`, `method-names-new-methods`, `line-length-breaking`, `string-interpolation`, `try-catch-scope`, `file-info-try-catch`, `glib-namespace-prefix`, `property-initialization`, `signal-handlers-construct`, and `agent-compliance-gate`.
