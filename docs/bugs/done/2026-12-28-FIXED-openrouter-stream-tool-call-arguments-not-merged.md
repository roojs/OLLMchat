# OpenRouter stream tool-call deltas are delivered to the tool before the call is built

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Check the session log. Calls failed again.
- 🔷 Are we certain this is the LLM not sending correct info, or might we not be sending the tool description in a format it understands?
- 🔷 Ah so it's a streaming tool call which is the issue?
- 🔷 The proposed fix looks wrong. We should be reading the stream and holding off delivering the output to the tool until we have built the tool call.
- 🔷 I don't see any update. You are still messing around with arguments.
- 🔷 Follow planning standard — Remove / Replace with.
- 🔷 I don't get why this plan even talks about modification to arguments.
- 🔷 Are you removing backward compatibility with Ollama? Why are tool-calls being removed?
- 🔷 Why clear tool calls? That does not make sense. Why modify it?
- 🔷 Why are you clearing on a clean object?
- 🔷 Tool fragments rebuild can be a helper method.
- 🔷 I don't get the Part 1 tool call to tool call json loop. This should be based on reality that some LLM connections deliver one way and others in the streaming way.
- 🔷 Call it tool buffer, rather than fragments.
- 🔷 That buffer should be an object, not a JSON object, and it should have been parsed in the standard way already.
- 🔷 Double looping the buffer and the tool calls size seems odd. It will not need to hunt for tool calls. It should be in order.
- 🔷 Denest with continue.
- 🔷 Alias `tool_calls` as `tools` in `build_tools` to simplify the code.
- 🔷 Alias as `calls`, not `tools`.
- 🔷 Rename `build_tools` as `parse_buffer`.
- 🔷 Apply the proposed fix.
- 🔷 Rename to `args_buffer`. Wire is a horrible name.

### Success scenario

- Stream tool-call deltas stay held until the stream finishes and the call is built.
- An OpenRouter Agent Pi turn that calls `read` runs with the `file_path` from that built call.
- An Ollama stream that sends complete `tool_calls` still delivers those calls to the tool after the stream ends.
- Session history stores one assistant tool call per streamed `index`, with the assembled arguments object.
- The follow-up chat request after those tool replies succeeds.
- Non-stream and session-history `tool_calls` deserialize stays as it is today.

### Current behavior

- What you said
  - Okay, we're doing some testing of the right tool, so you need to use that um to make modifications. Um, I need you to start off by adding ten lines to the end of this file you must use the write tool do you use bash to edit the file
- Tool calls
  - `read` with empty arguments `{}`
  - empty tool name with empty id, twice
- Observable product outcome
  - UI showed `File Read Requested` with an empty `File:` line.
  - `read` returned `ERROR: File path parameter is required but was not provided or is empty`.
  - Two later tool replies said the requested tool name was empty.
  - The next model turn ended with `Unexpected error [gee-future-error-quark:1]: Exception has been thrown`.

- Assistant tool-calls stored in the session

```
"tool-calls" : [
  {
    "id" : "chatcmpl-tool-91852b41fac80ece",
    "function" : {
      "name" : "read",
      "arguments" : {            }
    }
  },
  {
    "id" : "",
    "function" : {
      "name" : "",
      "arguments" : {            }
    }
  },
  {
    "id" : "",
    "function" : {
      "name" : "",
      "arguments" : {            }
    }
  }
]
```

- Tool replies stored in the session

```
ERROR: File path parameter is required but was not provided or is empty
ERROR: You requested a tool called ' ', however we only have these tools: 'bash', 'browser', 'codebase_search', 'Glob', 'LS', 'read', 'session_fetch', 'Read', 'Grep'
ERROR: You requested a tool called ' ', however we only have these tools: 'bash', 'browser', 'codebase_search', 'Glob', 'LS', 'read', 'session_fetch', 'Read', 'Grep'
```

### Codebase observed behavior

- [`libollmchat/Response/Chat.vala`](../../../libollmchat/Response/Chat.vala) `addChunk` appends every streamed `tool_calls` element as a new call.

```vala
				foreach (Response.ToolCall tool_call in chunk.message.tool_calls) {
					this.message.tool_calls.add(tool_call);
				}
```

- [`libollmchat/Response/ToolCall.vala`](../../../libollmchat/Response/ToolCall.vala) stores `id` and `function`.
- Stream deltas also carry `index`.
- Later argument fragments omit `id` and `function.name`.

- [`libollmchat/Response/CallFunction.vala`](../../../libollmchat/Response/CallFunction.vala) parses `arguments` on each delta.
- A JSON string that is empty or incomplete leaves `arguments` as `{}`.

```vala
					if (property_node.get_node_type() != Json.NodeType.VALUE) {
						value.set_boxed(this.arguments);
						return true;
					}
					Json.Node? parsed = null;
					var parser = new Json.Parser();
					try {
						parser.load_from_data(property_node.get_string(), -1);
						parsed = parser.get_root();
					} catch (Error e) {
						value.set_boxed(this.arguments);
						return true;
					}
```

- [`libollmchat/Agent/Base.vala`](../../../libollmchat/Agent/Base.vala) `execute_tools` runs every stored tool call, including empty names.
- [`libollmchat/Tool/BaseTool.vala`](../../../libollmchat/Tool/BaseTool.vala) `execute` reads `tool_call.function.arguments`.
- [`libollmchat/Call/ChatBase.vala`](../../../libollmchat/Call/ChatBase.vala) `toolsReply` already waits until `response.done`.
- Delivery still uses whatever `addChunk` already appended to `message.tool_calls`, including unfinished stream fragments.

### Debugging

#### Current debug output

- `~/.cache/ollmchat/ollmchat.debug.log` — 2026-12-28 07:14 OpenRouter Agent Pi send

```
07:14:04.708683: G_LOG_LEVEL_DEBUG : Message.vala:455: tool_calls array elements=1
07:14:04.709127: G_LOG_LEVEL_DEBUG : Message.vala:455: tool_calls array elements=1
07:14:04.709911: G_LOG_LEVEL_DEBUG : Message.vala:455: tool_calls array elements=1
07:14:04.710927: G_LOG_LEVEL_DEBUG : ChatCompletions.vala:499: stream finished think_total=194 content_total=0 last_think=false done_reason=tool_calls
07:14:04.714276: G_LOG_LEVEL_DEBUG : Base.vala:246: Executing tool 'read' (id='chatcmpl-tool-91852b41fac80ece')
07:14:04.746010: G_LOG_LEVEL_DEBUG : RequestBase.vala:227: RequestBase.execute: Tool 'read' threw error: File path parameter is required but was not provided or is empty
07:14:04.746943: G_LOG_LEVEL_DEBUG : Base.vala:246: Executing tool '' (id='')
07:14:04.747632: G_LOG_LEVEL_DEBUG : Base.vala:246: Executing tool '' (id='')
07:14:04.751805: G_LOG_LEVEL_CRITICAL : json_object_set_member: assertion 'node != NULL' failed
07:14:04.751984: G_LOG_LEVEL_CRITICAL : json_object_set_member: assertion 'node != NULL' failed
```

  - Three stream chunks each deserialized one `tool_calls` element.
  - The app then executed `read` and two empty tool names.

- Follow-up request body from the same log, assistant `tool_calls` excerpt

```
{"role":"assistant","content":"","thinking":"The user wants to append 10 lines to the end of testingfile.txt using the write tool (SEARCH/REPLACE format), not bash. In order to match the last line, I first need to read the end of the file.","tool_calls":[{"id":"chatcmpl-tool-91852b41fac80ece","function":{"name":"read","arguments":"{}"}},{"id":"","function":{"name":"","arguments":"{}"}},{"id":"","function":{"name":"","arguments":"{}"}}]}
```

- Live OpenRouter SSE for `qwen/qwen4-35b-a3b` with a `read` tool, 2026-12-28

```
TOOL 1 [{"index": 0, "id": "chatcmpl-tool-80452d0e593d704d", "type": "function", "function": {"name": "read", "arguments": ""}}]
TOOL 2 [{"index": 0, "function": {"arguments": ""}}]
TOOL 3 [{"index": 0, "function": {"arguments": "{\"file_path\": \"testing"}}]
TOOL 4 [{"index": 0, "function": {"arguments": "file.txt"}}]
TOOL 5 [{"index": 0, "function": {"arguments": "\"}"}}]
FINISH 6 tool_calls
```

  - One `read` call is split across `index` 0.
  - The first delta has `id` and `name`.
  - Later deltas carry argument string fragments only.

- Isolated OpenRouter replay of the same 07:14 request body, 2026-12-28

```
NONSTREAM tool_calls [{"type": "function", "index": 0, "id": "call_9844E9308F414F42AD4E251D", "function": {"name": "read", "arguments": "{\"file_path\":\"/home/alan/gitlive/gtktest1/testingfile.txt\"}"}}]
STREAM assembled {"0": {"id": "chatcmpl-tool-808d1f7685c483a2", "name": "read", "arguments": "{\"file_path\": \"/home/alan/gitlive/gtktest1/testingfile.txt\"}"}}
```

  - The same tools payload produces a complete `read` call with `file_path`.
  - Streaming only splits that same arguments string across deltas.

- Isolated OpenRouter POST of the malformed follow-up shape from this session

```
HTTP 400
{"error":{"message":"messages[3]: tool messages must include a non-empty string tool_call_id","code":400,...}}
```

#### Debug code added (remove when complete)

- None.

### Proposed fix

Ollama delivers complete `tool_calls`. Those keep the current `addChunk` append. OpenRouter and other OpenAI-style streams send one call as indexed deltas. `Message` already deserializes those deltas to `ToolCall` the standard way. Those parsed objects go on `tool_buffer`. `parse_buffer` rebuilds the finished calls before `toolsReply`.

Live `Response.Chat` always has a dummy `message`, so `addChunk` uses the later-chunk loop. The first-chunk `this.message == null` loop stays as it is.

### ✔️ Phase 1 — buffer standard-parsed tool-call objects

### 1. `libollmchat/Response/ToolCall.vala` — keep stream `index` on the parsed object

- Why
  - Later deltas for the same call carry `index` and omit `id`.
  - Standard deserialize already sees `index`; the parsed `ToolCall` needs to keep it.
- Where
  - Field after `id`.
- Depends on
  - None.

#### Add — after `public string id { get; set; default = ""; }`

```vala
		public int index { get; set; default = -1; }
```

`serialize_property` already returns `null` for names other than `id` and `function`, so `index` stays off the request wire. `deserialize_property` `default` fills `index`.

### 2. `libollmchat/Response/CallFunction.vala` — keep the arguments string the standard parser already read

- Why
  - Standard deserialize already reads `arguments`.
  - A stream fragment is incomplete JSON, so `arguments` stays `{}` and the string is dropped.
  - `parse_buffer` joins those already-read strings, then parses the finished call.
- Where
  - Field after `arguments`.
  - `deserialize_property` `case "arguments"`.
- Depends on
  - None.

#### Add — after `public Json.Object arguments { get; set; default = new Json.Object(); }`

```vala
		public string args_buffer { get; set; default = ""; }
```

#### Add — in `case "arguments"`, immediately after `this.arguments = new Json.Object();`

```vala
					this.args_buffer = "";
```

#### Add — in the `Json.NodeType.OBJECT` branch, immediately after `this.arguments = property_node.get_object();`

```vala
						this.args_buffer = Json.to_string(property_node, false);
```

#### Add — in the string branch, immediately before `parser.load_from_data(property_node.get_string(), -1);`

```vala
					this.args_buffer = property_node.get_string() != null ? property_node.get_string() : "";
```

#### Remove

```vala
						parser.load_from_data(property_node.get_string(), -1);
```

#### Replace with

Parse the string the standard path already stored.

```vala
						parser.load_from_data(this.args_buffer, -1);
```

`serialize_property` already returns `null` for names other than `name` and `arguments`, so `args_buffer` stays off JSON. Complete argument strings still parse here as today.

### 3. `libollmchat/Response/Chat.vala` — `tool_buffer`

- Why
  - Streaming connections hold parsed `ToolCall` objects until the call is built.
- Where
  - Class fields, immediately after `back_tokens`.
- Depends on
  - None.

#### Add — after `back_tokens`

```vala
		/**
		 * Parsed OpenAI-style stream tool-call objects held until {@link parse_buffer}.
		 * Empty when the connection delivers complete tool calls.
		 */
		public Gee.ArrayList<Response.ToolCall> tool_buffer { get; set; default = new Gee.ArrayList<Response.ToolCall>(); }
```

### 4. `libollmchat/Response/Chat.vala` — `serialize_property`: keep `tool_buffer` off JSON

- Why
  - The buffer is stream state.
- Where
  - `serialize_property` exclude cases, with `back-tokens`.
- Depends on
  - §3.

#### Remove

```vala
				case "back-tokens":
					// Exclude computed properties, call (circular), streaming loop state
					return null;
```

#### Replace with

Exclude the buffer with the other non-wire Chat fields.

```vala
				case "back-tokens":
				case "tool-buffer":
					// Exclude computed properties, call (circular), streaming loop state
					return null;
```

### 5. `libollmchat/Response/Chat.vala` — `addChunk`: later-chunk loop follows the connection delivery

- Why
  - Ollama delivers complete tool calls; the current append is correct.
  - OpenRouter streams indexed deltas; those parsed `ToolCall` objects go on `tool_buffer`.
- Where
  - The later-chunk `foreach (Response.ToolCall tool_call in chunk.message.tool_calls)` in `addChunk`, after `this.message.role = chunk.message.role;`.
- Depends on
  - §3.

#### Remove

```vala
				foreach (Response.ToolCall tool_call in chunk.message.tool_calls) {
					this.message.tool_calls.add(tool_call);
				}
```

#### Replace with

Ollama keeps the current append. Other connections buffer the already parsed `ToolCall` objects.

```vala
				if (this.connection.ollama_native == 1) {
					foreach (Response.ToolCall tool_call in chunk.message.tool_calls) {
						this.message.tool_calls.add(tool_call);
					}
				}
				if (this.connection.ollama_native != 1) {
					foreach (Response.ToolCall tool_call in chunk.message.tool_calls) {
						this.tool_buffer.add(tool_call);
					}
				}
```

### ✔️ Phase 2 — rebuild the tool buffer, then deliver

### 6. `libollmchat/Response/Chat.vala` — `parse_buffer`: rebuild `tool_buffer`

- Why
  - User allowed a helper for the rebuild.
  - `addChunk` and v1 `exec_stream` both need the same rebuild.
- Where
  - New method on `Response.Chat`, immediately after `addChunk`.
- Depends on
  - §1 `index`.
  - §2 `args_buffer`.
  - §3 `tool_buffer`.

#### Add — immediately after `addChunk`

```vala
		/**
		 * Rebuild complete tool calls from {@link tool_buffer}.
		 *
		 * Joins parsed stream objects in buffer order, parses the finished arguments
		 * string, and appends those calls to {@link message}.
		 */
		public void parse_buffer()
		{
			if (this.tool_buffer.size == 0) {
				return;
			}
			var calls = this.message.tool_calls;
			foreach (var buffered in this.tool_buffer) {
				if (calls.size == 0 ||
					buffered.index < 0 ||
					calls.get(calls.size - 1).index != buffered.index) {
					calls.add(buffered);
					continue;
				}
				if (buffered.id != "") {
					calls.get(calls.size - 1).id = buffered.id;
				}
				if (buffered.function.name != "") {
					calls.get(calls.size - 1).function.name = buffered.function.name;
				}
				calls.get(calls.size - 1).function.args_buffer += buffered.function.args_buffer;
			}
			for (var i = 0; i < calls.size; i++) {
				if (calls.get(i).function.args_buffer == "") {
					continue;
				}
				var parser = new Json.Parser();
				try {
					parser.load_from_data(calls.get(i).function.args_buffer, -1);
				} catch (Error e) {
					continue;
				}
				if (parser.get_root() == null || parser.get_root().get_node_type() != Json.NodeType.OBJECT) {
					continue;
				}
				calls.get(i).function.arguments = parser.get_root().get_object();
			}
		}
```

### 7. `libollmchat/Response/Chat.vala` — `addChunk`: rebuild when a done chunk arrives

- Why
  - A done chunk can arrive before `toolsReply`.
- Where
  - `addChunk`, immediately before the existing `return`.
- Depends on
  - §6 `parse_buffer`.

#### Add — immediately before `return this.new_thinking.length > 0 ? this.new_thinking : this.new_content;`

```vala
			if (this.done) {
				this.parse_buffer();
			}
```

### 8. `libollmchat/Call/ChatCompletions.vala` — `exec_stream`: rebuild when the v1 stream ends

- Why
  - v1 chunks often leave `chunk.done` false.
  - `exec_stream` sets `resp.done = true` after the loop, then notifies the UI and returns to `toolsReply`.
- Where
  - `exec_stream`, immediately after `resp.done = true;`.
- Depends on
  - §6 `parse_buffer`.

#### Add — immediately after `resp.done = true;`

```vala
			resp.parse_buffer();
```

`toolsReply` stays as it is. It already waits for `response.done`, then runs `response.message.tool_calls`.

Ollama `ollama_native == 1` keeps appending complete `tool_calls` in `addChunk`. `parse_buffer` returns immediately when `tool_buffer` is empty.

### ✔️ Phase 3 — changelog

### 9. `CHANGELOG.md` — unreleased Fixed line

- Why
  - Record the stream hold-and-build fix.
- Where
  - `## [1.4.29] - Unreleased` / `### Fixed`, immediately after the OpenRouter null-content line.
- Depends on
  - §6, §7, and §8.

#### Add — after the OpenRouter null-content Fixed line

```
- OpenAI-style streamed tool-call deltas are held until the stream finishes, then the built call is delivered to the tool.
```

### LLM

- ℹ️ Session `~/.local/share/ollmchat/history/2026/12/28/07-14-03.json` — Agent Pi, OpenRouter `qwen/qwen4-35b-a3b`.
- ℹ️ Crash on `"content": null` is already closed in [`docs/bugs/done/2026-12-28-FIXED-openrouter-null-delta-content-sigsegv.md`](2026-12-28-FIXED-openrouter-null-delta-content-sigsegv.md). This run streamed to `done_reason=tool_calls`.
- ℹ️ [`docs/bugs/done/2026-06-01-FIXED-tool-calls-missing-history-and-out-of-order-stream-markers.md`](2026-06-01-FIXED-tool-calls-missing-history-and-out-of-order-stream-markers.md) left fragment merge as optional because `qwen3.6:latest` did not split arguments.
- ℹ️ Follow-up HTTP 400 is a consequence of empty tool replies with empty `tool_call_id`.
- ℹ️ `json_object_set_member` criticals fired while building that follow-up request.
- ℹ️ Replay of the 07:14 request: `read` tool schema has `required: ["file_path"]` and `file_path` type `string`. Non-stream and assembled stream both return that path.
- ℹ️ `session_fetch.parameters.properties.reference.type` is `""` in the same request. That did not stop this turn from calling `read` with a path.
- 🚫 Do not skip empty tool names in `execute_tools` as the fix. The empty calls are the unmerged fragments.
- 🚫 Do not treat `{}` as a successful `read`.
- 🚫 Previous proposal merged fragments onto `message.tool_calls` during the stream and parsed JSON on every delta. User rejected that.
- 🚫 Second proposal still led with `args_buffer` and per-delta argument handling. User rejected that.
- 🚫 Third proposal still changed `CallFunction` argument storage. User asked why the plan talks about modifying arguments.
- 🔷 Hold stream fragments until the tool call is built, then deliver that call to the tool.
- 🚫 Holding raw `Json.Object` stream JSON. User asked for a parsed object buffer.
- 🔷 Call the hold list `tool_buffer`.
- 🔷 Buffer parsed `ToolCall` objects from the standard deserialize path.
- ℹ️ Standard `CallFunction` parse of an incomplete fragment leaves `arguments` as `{}`. `args_buffer` keeps the string that parser already read so `parse_buffer` can join and parse the finished call.
- ℹ️ `toolsReply` already waits for `response.done`. The missing step is building the call before that delivery.
- ℹ️ v1 `exec_stream` sets `done` after the SSE loop. Native Ollama sets `done` on the last chunk inside `addChunk`.
- 🚫 Do not remove `tool_calls` deserialize. The earlier **Remove** of that case was a rewrite; the case stays.
- 🚫 Do not `tool_calls.clear()`. Live stream `message.tool_calls` starts empty; built calls are added when the stream ends.
- 🚫 Do not `clear()` `tool_buffer`. Each send creates a new `Response.Chat`.
- ℹ️ Ollama non-stream never uses `addChunk`. Ollama stream keeps the current complete `tool_calls` append.
- 🔷 Tool buffer rebuild can be a helper method. Plan names `Response.Chat.build_tools`.
- 🔷 Some connections deliver complete tool calls; others stream deltas. `addChunk` follows `connection.ollama_native`.
- ℹ️ Live `addChunk` uses the later-chunk loop. The first-chunk `this.message == null` loop stays unchanged.
- 🔷 `parse_buffer` walks `tool_buffer` in order and merges onto the last built call when `index` continues. No hunt through `message.tool_calls`.
- 🔷 `parse_buffer` loops denest with `continue`.
- 🔷 `parse_buffer` aliases `this.message.tool_calls` as `calls`.
- 🔷 Helper method is `Response.Chat.parse_buffer`.
- ✔️ Applied **Proposed fix**. `ninja -C build` succeeded.
- ℹ️ OpenRouter v1 last chunks usually leave `chunk.done` false, so `addChunk` does not call `parse_buffer`. `exec_stream` calls `parse_buffer` after `resp.done = true`.
- 🔷 Rename the kept arguments string to `args_buffer`.
- ✅ User asked to close this issue on 2026-12-28.
