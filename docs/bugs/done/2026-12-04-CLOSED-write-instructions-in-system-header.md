# System header has no `<<write>>` instructions when capture is on

**Status:** ✅

## User decisions required

None.

## User reported

- 🔷 Look at the last couple of sessions where the write tool was attempted and nothing tried to use it.
- 🔷 Are the instructions missing from the system information?
- 🔷 Inject the instructions into the header of the system message when that tool is enabled.
- 🔷 This is a new bug, so the injection approach can be reviewed.
- 🔷 `resources/pi-prompts` is the wrong place. The text is a tool prompt.
- 🔷 Put it in the tool body, the same way other tools carry theirs.
- 🔷 Do not special-case Agent Pi.
- 🔷 Do it where the tools and the session are built, or where the system message is built, in libollmchat.
- 🔷 That layer should let a tool inject text into the system message.
- 🔷 No separate callable flag. On the base tool, empty tool content is what means it is not callable.
- 🔷 `parameter_description` is not an extra check. `description` is the text injected into the tool, and an empty `description` is the flag.
- 🔷 The method on `ChatBase` is `system_message`, not `inject_tool_system`.
- 🔷 Do not collect the tool bodies in an `ArrayList` of strings. Build them into an empty string.
- 🔷 Do not create a system message when the outbound list has none. Return.

## Success scenario

- An active tool with a system body contributes that text to the system message on every chat send.
- The always-on edit tool’s body is the `<<write file="…">>` rules.
- That tool is not offered as a function, because its `description` is empty.
- Turning that tool inactive drops the body from the next system message.
- Agent Pi, code-assistant, chatter, and child agents all pick this up from the same send path when that send already has a system message.
- A send with no system message is left unchanged.
- The Agent Pi header no longer lists a `write` tool.
- Code-assistant no longer tells the model to call `edit_mode` or `edit_file`.

## Current behavior

- **What you said** (`09-53-36`, Agent Pi, project `gtktest1`)
  - Create `sample.txt` with about fifty lines of random text.
  - This is a test of the write file tool.
  - Do not use bash.
- **Tool calls**
  - `codebase_search`
  - `bash` with command `ls`
  - `Read` on `/home/alan/gitlive/gtktest1/sample.txt` (four times)
- **Observable**
  - No `<<write>>` block.
  - No `write` or `edit_mode` tool call.
  - Assistant text said it would use the write tool, then stopped on this:

```text
I don't have write access in my available tools here — I can only read, search, and run bash. I do have Bash access, though, so I'm happy to create the file via echo/heredoc instead — just say the word.
```

- **Earlier turn** (`09-50-34`, same request, bash not forbidden)
  - `codebase_search`, then `bash` running Python that wrote `sample.txt` (`Wrote 50 lines`), then `read` of that file.
  - No `<<write>>` block.

## Codebase observed behavior

- Other tools put their instructions on the class, as [`Bash.Tool.description`](../../../liboctools/Bash/Tool.vala) does. That string is the function schema, not a system-message slot.
- [`BaseTool`](../../../libollmchat/Tool/BaseTool.vala) has `description` and `parameter_description`. Nothing on the tool is copied into the system message.
- [`Factory.configure_tools`](../../../libollmchat/Agent/Factory.vala) copies active manager tools onto the chat call, skipping names in the agent’s `forbidden` list.
- [`Chat.serialize_property`](../../../libollmchat/Call/Chat.vala) (`tools`) sends every active tool on the call. Inactive tools are skipped. There is no “system body only” path.
- [`Chat.send`](../../../libollmchat/Call/Chat.vala) and [`ChatCompletions.send`](../../../libollmchat/Call/ChatCompletions.vala) transmit the messages they are given. They do not read tools for prompt text.
- [`Registry.fill_tools`](../../../liboctools/Registry.vala) constructs the always-on edit tool and does not `register_tool` it. Android does the same in [`OllmchatWindow`](../../../ollmapp/android/OllmchatWindow.vala).
- Agent Pi’s forbid list includes `edit_mode`, so registering that name would still drop it from the Agent Pi tools array.
- [`initial.md`](../../../resources/pi-prompts/initial.md) still lists `write` as a tool. [`making_code_changes.md`](../../../resources/ollmchat-agents/code-assistant/making_code_changes.md) still says call `edit_mode`. [`tool_calling.md`](../../../resources/ollmchat-agents/code-assistant/tool_calling.md) still says call `edit_file`.

## Debugging

### Current debug output

- `~/.cache/ollmchat/ollmchat.debug.log` at 09:53, the outbound system message for `09-53-36`.

```text
Available tools:
- read: Read file contents
- write: Write or edit files using stream-captured code fences
- bash: Execute bash commands (ls, grep, find, etc.)
...
- **Date** - `2026-12-04`
- **OS** - `Ubuntu 25.04`
- **Current file** - `/home/alan/gitlive/gtktest1/test-file.txt`
Current working directory: /home/alan/gitlive/gtktest1
```

- Same request’s `tools` array names: `bash`, `browser`, `codebase_search`, `Glob`, `LS`, `read`, `session_fetch`, `Read`, `Grep`.
- Takeaway: the header names `write`, and the tool list sent to the model does not.

### Debug code added (remove when complete)

None.

## Proposed fix

**Verify proposed Vala:** `temporary-variables`, `this-prefix`, `reducing-nesting`, `brace-placement`, `line-length-breaking`, `glib-namespace-prefix`, `property-initialization`, `docblocks`, `defensive-code-null-checks`, `method-names-new-methods`.

**Method this proposal names:** `system_message` on [`ChatBase`](../../../libollmchat/Call/ChatBase.vala). No other new methods.

The write rules live on the edit tool, as `system_message`. libollmchat appends every active tool’s system body onto the system message inside `send`. Agent prompt files are not the injection site.

`description` is the text injected into the tool schema. An empty `description` means the tool is not copied onto the chat call and not sent in the tools array. `parameter_description` is not part of that check. There is no `callable` flag. The edit tool keeps `system_message` and returns an empty `description`.

### ✔️ Phase 1 — tools can inject a system body

#### `libollmchat/Tool/BaseTool.vala`

**Why:** The body belongs on the tool. Default empty so existing tools change nothing.

**Add** next to `description`:

```vala
/**
 * Text appended to the system message when this tool is active.
 *
 * Empty for tools whose instructions live only in
 * {@link description}. Not sent in the tools array.
 */
public virtual string system_message {
    get {
        return "";
    }
}
```

#### `libollmchat/Agent/Factory.vala`

**Why:** `configure_tools` is where session tools are copied onto the call. An empty `description` means there is nothing to call.

**Add** inside the `configure_tools` loop, with the existing `active` check:

```vala
if (entry.value.description == "") {
    continue;
}
```

#### `liboctools/Child/Factory.vala`

**Why:** This override does not use `Factory.configure_tools`. The same empty-`description` check applies before it copies a tool onto the call.

**Add** after `manager.tools.get(tool_name)`:

```vala
if (tool.description == "") {
    continue;
}
```

#### `libollmchat/Call/Chat.vala` and `libollmchat/Call/ChatCompletions.vala`

**Why:** Both `tools` serializers are the array the model sees. A tool that reached the call with an empty `description` is still not callable.

**Add** in each `tools` loop, with the existing `active` check:

```vala
if (tool.description == "") {
    continue;
}
```

Use the loop’s tool variable (`tool` in `Chat`, `entry.value` in `ChatCompletions`).

#### `libollmchat/Call/ChatBase.vala`

**Why:** `send` is the one path every agent uses. Appending here covers Agent Pi, code-assistant, chatter, and child agents without each factory knowing the write syntax.

**Add:**

```vala
/**
 * Append each active tool's system body onto the system message.
 *
 * Walks the session manager's tools, not the chat call, so a
 * tool with empty call content still contributes. Skips a body that is already
 * in the system message, so a tool-reply send does not repeat it.
 * Returns when the outbound list has no system message.
 */
protected void system_message(Gee.ArrayList<Message> messages)
{
    if (this.agent == null) {
        return;
    }
    Message? system = null;
    foreach (var msg in messages) {
        if (msg.role == "system") {
            system = msg;
            break;
        }
    }
    if (system == null) {
        return;
    }
    var block = "";
    foreach (var entry in this.agent.session.manager.tools.entries) {
        var tool = entry.value;
        if (!tool.active || tool.system_message == "") {
            continue;
        }
        if (block != "") {
            block += "\n\n";
        }
        block += tool.system_message;
    }
    if (block == "" || system.content.contains(block)) {
        return;
    }
    if (system.content != "") {
        system.content += "\n\n";
    }
    system.content += block;
}
```

#### `libollmchat/Call/Chat.vala` and `libollmchat/Call/ChatCompletions.vala`

**Why:** Both `send` implementations are the request boundary. [`ReplayChat.send`](../../../libollmchat/Call/ReplayChat.vala) does not call the model, so it does not inject.

**Add** at the start of each `send`, after the empty-messages check:

```vala
this.system_message(messages);
```

### ✔️ Phase 2 — edit tool body, registered, no call content

#### `liboctools/EditMode/Tool.vala`

**Why:** This is the tool that is on. `system_message` is the `<<write>>` rules. An empty `description` is what keeps it out of the tools array. `parameter_description` stays as it is.

**Replace with** the `description` getter:

```vala
public override string description {
    get {
        return "";
    }
}
```

**Add:**

```vala
public override string system_message {
    get {
        return """
File creates and edits are not a tool call. Put each one in the assistant message as a whole-line block:

<<write file="PATH">>
<<<<<<< SEARCH
exact existing lines
=======
replacement lines
>>>>>>> REPLACE
<</write>>

- PATH is absolute, or relative to the current working directory.
- Each hunk is SEARCH, then =======, then REPLACE. Repeat hunks in the same block for several edits.
- SEARCH must match the file once.
- A block with no SEARCH or REPLACE lines replaces the whole file. Use that to create a file.
- Close the block with <</write>> on its own line.
- Do not use bash to create or edit file contents.
- Do not call write, edit_mode, or edit_file.
""";
    }
}
```

#### `liboctools/Registry.vala`

**Add** after the existing `Request.with_manager` construction:

```vala
manager.register_tool(edit_tool);
```

#### `ollmapp/android/OllmchatWindow.vala`

**Add** the same `register_tool(edit_tool)` next to the Android `Request.with_manager` construction.

`active` stays the enable switch. The listener is still constructed there. This phase does not add a settings row.

### ✔️ Phase 3 — drop the stale edit instructions

**Why:** The injected body is contradicted while these lines remain.

#### `resources/pi-prompts/initial.md`

**Remove** the available-tools bullet:

```markdown
- write: Write or edit files using stream-captured code fences
```

#### `resources/ollmchat-agents/code-assistant/making_code_changes.md`

**Remove** the opening through the `edit_mode` numbered list and the “must close the code block” warning.

**Add** in their place:

```markdown
File creates and edits follow the `<<write>>` instructions in the system message. Do not call edit_mode.
```

Keep the later “code must run” list.

#### `resources/ollmchat-agents/code-assistant/tool_calling.md`

**Remove** the `edit_file` special-workflow lines.

## LLM

- 🚫 **2026-12-04** — User rejected `resources/pi-prompts/write.md`, a `{write_md}` token, and Agent Pi / code-assistant fill sites. Injection is a tool body plus `ChatBase.system_message`.
- 🚫 **2026-12-04** — User rejected the name `inject_tool_system`. The `ChatBase` method is `system_message`.
- 🚫 **2026-12-04** — User rejected `Gee.ArrayList<string>` for the tool bodies. [`ArrayList for Strings`](../../coding-standards.md#arraylist-for-strings) says build into an empty string when the list exists only to be joined.
- 🚫 **2026-12-04** — User rejected inserting a system message when the outbound list has none. `ChatBase.system_message` returns.
- ℹ️ Related apply path: [`docs/bugs/2026-12-04-CLOSED-always-on-write-stream-to-tool.md`](2026-12-04-CLOSED-always-on-write-stream-to-tool.md). That bug does not change prompts.
- ℹ️ Sessions: `~/.local/share/ollmchat/history/2026/12/04/09-50-34.json` and `09-53-36.json`. Model `ornith-1.5:35b`.
- 🚫 **2026-12-04** — User rejected a `callable` flag. Empty `description` is the not-callable indicator. `parameter_description` is not part of that check.
- ℹ️ `write_file` stays registered. Its description is non-empty, so it stays callable. Task skills still call it. The edit tool body does not forbid `write_file`.
- ℹ️ Agent Pi’s forbid list still contains `edit_mode`. The empty-content check skips it as well.
- ℹ️ The listener still runs when `active` is false. Only the system body follows `active`. No settings toggle in this bug.
- ℹ️ [`resources/pi-prompts/NOTICE`](../../../resources/pi-prompts/NOTICE) still says `write` is EditMode-based. It is not sent to the model. Left as-is.
- ✔️ **2026-12-04** — Applied all three phases. `ninja -C build` exited 0. Not user-confirmed.
- ✅ **2026-12-05** — User confirmed the write path works. Archived.
