# Saved Ollama connections request `/api/v1/models` and verify toasts an empty string

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Verify on the local connection showed a toast with an empty string.
- 🔷 Existing connections fail to work.
- 🔷 Close off the existing OpenRouter report, create a new one for this problem, and put the proposed fixes there.
- 🔷 The endpoints are actually `/api/v1/whatever`.
- 🔷 The stored URL should be without `/api` and without `/v1`, and `/v1` should be injected by the setup.
- 🔷 `url_endpoint` is correct; do not change it.
- 🔷 Apply this.

### Success scenario

- Existing saved Ollama connections `http://localhost:11434/api` and `https://ollama.roojs.com/api` list models from `/v1/models` and chat again.
- Native Ollama calls still use the stored `…/api` URL, so version is `/api/version` and chat is `/api/chat`.
- OpenRouter host `https://openrouter.ai/api` still lists models from `https://openrouter.ai/api/v1/models`.
- A failed verify or add toasts the error text on the visible dialog or Connections tab.

### Current behavior

- What you said
  - Verify on the local connection showed a toast with an empty string.
  - Existing connections fail to work.
  - Apply this.
- Observable outcome
  - Isolated CLI against the applied tree lists local Ollama models from `http://localhost:11434/v1/models`.
  - Isolated CLI chat posts to `http://localhost:11434/v1/chat/completions`.
  - Isolated CLI OpenRouter list still uses `https://openrouter.ai/api/v1/models`.
  - GUI verify toast still needs a rebuilt canonical binary and a restart.

### Codebase observed behavior

- [`libollmchat/Call/Base.vala`](../../../libollmchat/Call/Base.vala) `send_request()` calls `detect_ollama()` before `build_url()` when `is_openai`.
- [`libollmchat/Call/Base.vala`](../../../libollmchat/Call/Base.vala) `build_url()` drops a trailing `api/` only when `is_openai` and `ollama_native == 1`, then appends the unchanged `url_endpoint`.

```vala
			if (this.is_openai && this.connection.ollama_native == 1 &&
				base_url.has_suffix("api/")) {
				base_url = base_url.substring(0, base_url.length - 4);
			}
			return base_url + this.url_endpoint;
```

- [`libollmchat/Call/ChatCompletions.vala`](../../../libollmchat/Call/ChatCompletions.vala) `exec_stream()` calls `detect_ollama()` before `build_url()`.
- [`libollmchat/Call/Models.vala`](../../../libollmchat/Call/Models.vala) still sets `url_endpoint` `v1/models`.
- Native `url_endpoint` values are unchanged: `version`, `chat`, `show`, `tags`.
- [`ollmapp/SettingsDialog/ConnectionsPage.vala`](../../../ollmapp/SettingsDialog/ConnectionsPage.vala) verify failure toast sets `use_markup = false`.
- [`ollmapp/SettingsDialog/ConnectionAdd.vala`](../../../ollmapp/SettingsDialog/ConnectionAdd.vala) and [`ollmapp/android/BootstrapConnectionAdd.vala`](../../../ollmapp/android/BootstrapConnectionAdd.vala) failure toasts set `use_markup = false`.

### Debugging

#### Current debug output

- Isolated CLI `--list-models`, 2026-12-19 16:20:47, `build-agent-verify`, local Ollama `http://localhost:11434/api`, `ollama-native` `1`
  - ```
    16:20:47.495890 [G_LOG_LEVEL_DEBUG] Base.vala:107: Request URL: http://localhost:11434/v1/models
    url : http://localhost:11434/api
      - bge-m3:567m - bge-m3:567m
      - deepseek-r1:1.5b - deepseek-r1:1.5b
    ```
  - Saved-style Ollama URL lists models from `/v1/models`.
- Isolated CLI `--list-models`, 2026-12-19 16:20:47, local Ollama `http://localhost:11434/api`, `ollama-native` `-1`
  - ```
    16:20:47.535714 [G_LOG_LEVEL_DEBUG] Base.vala:107: Request URL: http://localhost:11434/api/version
    16:20:47.537664 [G_LOG_LEVEL_DEBUG] Base.vala:107: Request URL: http://localhost:11434/v1/models
    ```
  - Detect still probes `/api/version`, then models join `/v1/models`.
- Isolated CLI `--list-models`, 2026-12-19 16:20:47, OpenRouter `https://openrouter.ai/api`, `ollama-native` `-1`
  - ```
    16:20:47.575782 [G_LOG_LEVEL_DEBUG] Base.vala:107: Request URL: https://openrouter.ai/api/version
    16:20:47.785113 [G_LOG_LEVEL_DEBUG] Connection.vala:235: Connection https://openrouter.ai/api: version probe failed (Not Found), not Ollama-native
    16:20:47.785207 [G_LOG_LEVEL_DEBUG] Base.vala:107: Request URL: https://openrouter.ai/api/v1/models
    ```
  - OpenRouter keeps `/api` and lists `/api/v1/models`.
- Isolated CLI raw prompt, 2026-12-19 16:21:24, local Ollama `deepseek-r1:1.5b`
  - ```
    16:21:24.138713 [G_LOG_LEVEL_DEBUG] Base.vala:107: Request URL: http://localhost:11434/v1/models
    16:21:24.141338 [G_LOG_LEVEL_DEBUG] Base.vala:107: Request URL: http://localhost:11434/api/show
    16:21:24.911493 [G_LOG_LEVEL_DEBUG] ChatCompletions.vala:397: http://localhost:11434/v1/chat/completions
    16:21:34.139688 [G_LOG_LEVEL_DEBUG] ChatCompletions.vala:532: stream finished think_total=0 content_total=316 last_think=false done_reason=
    ```
  - Native `/show` still uses stored `…/api`. Chat uses `/v1/chat/completions` and returned content.
- Isolated CLI raw prompt, 2026-12-19 16:21:34, OpenRouter, no API key
  - ```
    16:21:34.174424 [G_LOG_LEVEL_DEBUG] Base.vala:107: Request URL: https://openrouter.ai/api/v1/models
    16:21:34.678879 [G_LOG_LEVEL_DEBUG] ChatCompletions.vala:397: https://openrouter.ai/api/v1/chat/completions
    Error: fetch returned 401: Unauthorized. Please check your API key.
    ```
  - Chat URL stays `/api/v1/chat/completions`.
- Pre-apply `~/.cache/ollmchat/ollmchat.debug.log`, 2026-12-19 16:07:55–16:09:27, `ollmchat --debug`
  - ```
    16:07:55.852229: G_LOG_LEVEL_DEBUG : Base.vala:100: Request URL: http://localhost:11434/api/v1/models
    16:07:55.944885: G_LOG_LEVEL_DEBUG : Config2.vala:626: Connection http://localhost:11434/api is not working: Failed to parse error response: <data>:1:8: Parse error: unexpected identifier `page', expected end of file
    ```
  - That run used concatenate-only Base and requested `/api/v1/models`.

#### Debug code added (remove when complete)

None.

### Proposed fix

#### ✔️ Phase 1 — Setup injects the OpenAI base; `url_endpoint` stays

- Applied in [`libollmchat/Call/Base.vala`](../../../libollmchat/Call/Base.vala) and [`libollmchat/Call/ChatCompletions.vala`](../../../libollmchat/Call/ChatCompletions.vala).
- `url_endpoint` values are unchanged.

#### ✔️ Phase 2 — Show verify and add error text in the toast

- Applied in [`ollmapp/SettingsDialog/ConnectionsPage.vala`](../../../ollmapp/SettingsDialog/ConnectionsPage.vala), [`ollmapp/SettingsDialog/ConnectionAdd.vala`](../../../ollmapp/SettingsDialog/ConnectionAdd.vala), and [`ollmapp/android/BootstrapConnectionAdd.vala`](../../../ollmapp/android/BootstrapConnectionAdd.vala).

### LLM

- ℹ️ Prior OpenRouter report is closed at [`docs/bugs/done/2026-12-19-FIXED-openrouter-v1-url-and-add-toast.md`](2026-12-19-FIXED-openrouter-v1-url-and-add-toast.md).
- ✔️ Phases 1 and 2 are in the tree.
- ℹ️ Isolated CLI used `build-agent-verify` because `ninja -C build` failed with `Error writing to build log: Permission denied` on root-owned `build/.ninja_log`.
- ℹ️ Canonical `build/ollmapp/ollmchat` is still the 16:07 binary. GUI verify needs `ninja -C build` after that log is writable, then a restart.
- ℹ️ Local Ollama list, `/api/show`, and `/v1/chat/completions` succeeded on the applied tree.
- ℹ️ OpenRouter list and chat URLs stayed `/api/v1/…`. Chat without a key returned 401.
- ℹ️ Toast `use_markup = false` is in the three UI files. The empty-title toast was not rechecked in the GTK window this turn.
- ℹ️ `https://ollama.roojs.com/api` was not rechecked this turn.
- 🚫 Do not change any `url_endpoint`.
- 🚫 Do not rewrite stored `connection.url`.
- ⏳ User GUI verify of saved connections and the verify toast.
- ℹ️ 2026-12-19 16:24 GUI add of OpenRouter verified 448 models, then `--debug-critical` aborted on `gtk_list_box_row_grab_focus`. That crash is closed in [`docs/bugs/done/2026-12-19-FIXED-settings-listbox-row-grab-focus.md`](2026-12-19-FIXED-settings-listbox-row-grab-focus.md).
- ✅ 2026-12-19: user asked to archive ticked reports out of `docs/bugs/`.
