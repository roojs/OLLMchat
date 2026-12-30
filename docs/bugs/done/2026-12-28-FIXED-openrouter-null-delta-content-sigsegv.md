# OpenRouter send crashes when a stream delta has JSON null content

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 gdb showed SIGSEGV in `__strlen_avx2` from `ChatCompletions.vala:550` while sending to OpenRouter.

### Success scenario

- Sending to OpenRouter with tools and thinking enabled streams the reply without crashing.
- A v1 tool-call delta with `"content": null` is treated as empty content.
- A v1 finish delta with `"reasoning": null` is treated as empty thinking.
- Tool calls from those deltas still arrive on the assistant message.

### Current behavior

- What you said
  - Okay, we're doing some testing of the right tool, so you need to use that um to make modifications. Um, I need you to start off by adding ten lines to the end of this file you must use the write tool do you use bash to edit the file
- Tool calls
  - None recorded in the saved session.
- Observable product outcome
  - The app received SIGSEGV on send.
  - Session history stopped after the user-sent and ui rows.

### Codebase observed behavior

- [`libollmchat/Call/ChatCompletions.vala`](../../../libollmchat/Call/ChatCompletions.vala) reads `.length` on the new stream strings after `addChunk`.

```vala
			if (resp.new_thinking.length == 0 &&
				resp.new_content.length == 0 &&
				!resp.done &&
				token == "" &&
				!usage_only) {
```

- [`libollmchat/Response/Chat.vala`](../../../libollmchat/Response/Chat.vala) always constructs a dummy `message`, so `addChunk` takes the later-chunk path.
- That path copies `chunk.message.content` when it is not `""`.
- A null Vala string is not `""`, so `new_content` becomes null.
- `addChunk` then returns `this.new_thinking.length > 0 ? this.new_thinking : this.new_content`.

```vala
			} else {
				if (chunk.message.content != "") {
					this.new_content = chunk.message.content;
					this.message.content += this.new_content;
				}
				if (chunk.message.thinking != "") {
					this.new_thinking = chunk.message.thinking;
```

- [`libollmchat/Message.vala`](../../../libollmchat/Message.vala) defaults `content` and `thinking` to `""`.
- Before the fix, `deserialize_property` sent `content` through `default_deserialize_property`.
- json-glib writes JSON `null` into a string property as a null Vala string.

- [`libollmchat/Response/Chunk.vala`](../../../libollmchat/Response/Chunk.vala) mapped v1 `reasoning` with `get_string()` whenever the member exists.
- `has_member("reasoning")` is true for `"reasoning": null`.
- `Json.Node.get_string()` on a NULL node returns null, and that value was assigned to `msg.thinking`.

```vala
						if (delta_obj.has_member("reasoning")) {
							msg.thinking = delta_obj.get_member("reasoning").get_string();
							continue;
						}
						if (delta_obj.has_member("reasoning_content")) {
							msg.thinking = delta_obj.get_member("reasoning_content").get_string();
```

- The same `choices` loop already skips a null `finish_reason` by requiring `Json.NodeType.VALUE`.

### Debugging

#### Current debug output

- `~/.cache/ollmchat/ollmchat.debug.log` — 2026-12-28 07:06 send to OpenRouter, crash run

```
07:06:00.668372: G_LOG_LEVEL_DEBUG : ChatCompletions.vala:397: https://openrouter.ai/api/v1/chat/completions
07:06:00.668407: G_LOG_LEVEL_DEBUG : ChatCompletions.vala:398: {"messages":[...],"tools":[...],"model":"qwen/qwen4-35b-a3b","reasoning_effort":"medium","stream":true,"stream_options":{"include_usage":true}}
07:06:01.863303: G_LOG_LEVEL_DEBUG : Message.vala:455: tool_calls array elements=1
```

  - Last debug line is tool-call deserialize; the process died on that chunk.

- gdb backtrace from the same send

```
Thread 1 "ollmchat" received signal SIGSEGV, Segmentation fault.
__strlen_avx2 () at ../sysdeps/x86_64/multiarch/strlen-avx2.S:76
#1  ... oll_mchat_call_chat_completions_real_process_streaming_chunk (...)
    at ../libollmchat/Call/ChatCompletions.vala:550
#2  ... oll_mchat_call_base_process_streaming_chunk (...)
    at ../libollmchat/Call/Base.vala:160
#3  ... oll_mchat_call_chat_completions_exec_stream_co (...)
    at ../libollmchat/Call/ChatCompletions.vala:488
```

  - Crash site is `resp.new_content.length`.

- Live OpenRouter SSE for `qwen/qwen4-35b-a3b` with tools and `reasoning_effort: medium`

```
{"choices":[{"index":0,"delta":{"content":"","role":"assistant","reasoning":"The",...},"finish_reason":null,...}]}
{"choices":[{"index":0,"delta":{"content":null,"role":"assistant","tool_calls":[{"index":0,"id":"call_61F16E1D860E41718253B7F7","type":"function","function":{"name":"read","arguments":""}}]},"finish_reason":null,...}]}
```

  - Reasoning deltas send `"content":""`.
  - Tool-call deltas send `"content":null`.

- Live OpenRouter SSE for the same model with thinking and no tools

```
{"choices":[{"index":0,"delta":{"content":"Hi","role":"assistant"},"finish_reason":null,...}]}
{"choices":[{"index":0,"delta":{"content":"","role":"assistant","reasoning":null},"finish_reason":"stop",...}]}
```

  - The finish delta can send `"reasoning":null`.

- `Json.gobject_deserialize` of those payloads against `build-default/libollmchat/libollmchat.so`

```
tool-call delta: content = None, thinking = ''
finish delta with reasoning null: content = '', thinking = None
reasoning delta: content = '', thinking = 'The'
Json.Node.get_string() on JSON null: None
```

#### Debug code added (remove when complete)

- None.

### Proposed fix

#### ✅ `libollmchat/Message.vala` — `deserialize_property` `content`: JSON null stays `""`

- Why
  - OpenAI-style v1 uses JSON `null` for absent `content`.
  - json-glib default deserialize stores that as a null Vala string.
  - `Message.content` defaults to `""` and the stream path calls `.length` on it.
- Where
  - `Message.deserialize_property`, new `case "content"` before `default`.
- Depends on
  - None.

#### Replace with

```vala
				case "content":
					if (property_node.get_node_type() == Json.NodeType.NULL) {
						value = Value(typeof(string));
						value.set_string("");
						return true;
					}
					break;

				default:
					break;
			}
			return default_deserialize_property(property_name, out value, pspec, property_node);
```

#### ✅ `libollmchat/Response/Chunk.vala` — `choices` reasoning map: skip JSON null

- Why
  - After `Message` deserialize, this loop assigns `reasoning` / `reasoning_content` onto `thinking`.
  - `"reasoning": null` currently writes a null string onto `thinking`.
  - `finish_reason` in the same loop already requires `Json.NodeType.VALUE`.
- Where
  - `Chunk.deserialize_property` `choices` branch, the two `has_member("reasoning")` / `reasoning_content` checks.
- Depends on
  - `Message.deserialize_property` null-string mapping, so `content: null` is already `""` before this loop.

#### Replace with

```vala
						if (delta_obj.has_member("reasoning") &&
							delta_obj.get_member("reasoning").get_node_type() == Json.NodeType.VALUE) {
							msg.thinking = delta_obj.get_member("reasoning").get_string();
							continue;
						}
						if (delta_obj.has_member("reasoning_content") &&
							delta_obj.get_member("reasoning_content").get_node_type() == Json.NodeType.VALUE) {
							msg.thinking = delta_obj.get_member("reasoning_content").get_string();
							continue;
						}
```

#### ✅ `CHANGELOG.md` — Unreleased Fixed

#### Add

Under `## [1.4.29] - Unreleased` / `### Fixed`, after the thinking unlock line:

```
- OpenRouter v1 stream deltas with JSON null `content` or `reasoning` no longer crash the chat send.
```

### LLM

- ℹ️ Session `~/.local/share/ollmchat/history/2026/12/28/07-06-00.json` — Agent Pi, OpenRouter `qwen/qwen4-35b-a3b`, crash after user-sent/ui.
- ℹ️ Earlier story session `06-23-21.json` succeeded with no tools, so deltas carried string content.
- ℹ️ Tools started being sent after `Model.can_call` mapped `supported_parameters` `tools`.
- ℹ️ [`docs/bugs/done/2026-06-01-FIXED-v1-chatcompletions-thinking-missing-from-stream-and-history.md`](2026-06-01-FIXED-v1-chatcompletions-thinking-missing-from-stream-and-history.md) added the `reasoning` → `thinking` map.
- ℹ️ [`libollamaweb/Model.vala`](../../../libollamaweb/Model.vala) already treats `Json.NodeType.NULL` at deserialize.
- 🚫 Downstream `if (new_content == null)` in `ChatCompletions` would hide the wire mapping failure.
- 🚫 `Chat.addChunk` first-chunk `this.message == null` path is unused on live `Chat` objects; constructor installs a dummy message.
- 💩 GI deserialize of the finish payload showed `done` still false when `finish_reason` is `stop`. Out of scope for this crash.
- ✔️ Applied Message `case "content"` null map and Chunk reasoning VALUE checks. User asked to drop the default-branch global string-null rewrite.
- ✔️ `ninja -C build libollmchat/libollmchat.so` succeeded.
- ✔️ GI deserialize of the crash payloads now yields `content ''` and `thinking ''`; tool-call size stays 1; reasoning `'The'` still maps.
- ✅ User asked to close OpenRouter bugs on 2026-12-28.
- Coding standards slugs for the Vala edit: `temporary-variables`, `this-prefix`, `reducing-nesting`, `switch-case`, `defensive-code-null-checks`, `method-names-new-methods`, `line-length-breaking`, `brace-placement`, `agent-compliance-gate`, `serializable-classes`, `json-member-walking`, `avoiding-nullable-types`, `null-coalescing`, `property-initialization`, `gobject-construct-blocks`, `underscore-prefix`, `gee-arraylist-access`.
