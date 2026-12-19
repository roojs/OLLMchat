# OpenRouter add requests `/api/v1/v1/models` and the Connections UI stays silent

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Trying to test with OpenRouter after setting up the connection.
- 🔷 Debug log shows `Request URL: https://openrouter.ai/api/v1/v1/models`.
- 🔷 The UI gives no feedback when adding the connection; it should at least toast any issues.
- 🔷 Ollama native testing is outside the scope of these general fixes.
- 🔷 Call.Base should not strip the URL; that belongs in the connection entry/data.
- 🔷 Normalize on the UI side, not on the data storage side.
- 🔷 Apply the proposed fix.
- 🔷 Close off the existing one.

### Success scenario

- Adding an LLM connection with host `https://openrouter.ai/api/v1` lists models from `https://openrouter.ai/api/v1/models`.
- Chat completions for that connection go to `https://openrouter.ai/api/v1/chat/completions`.
- A failed add or verify toasts the error on the visible dialog or Connections tab.
- After a successful OpenRouter add, the model dropdown is filled from the `/v1/models` list, using each model `id` as the chat model name.

### Current behavior

- What you said
  - OpenRouter connection was set up for a test.
  - Debug printed `https://openrouter.ai/api/v1/v1/models` twice.
  - Add produced no UI feedback.
- Observable outcome
  - The models request hits a doubled `/v1` path.
  - The add dialog stays open with no toast or alert.

### Codebase observed behavior

- [`libollmchat/Call/Base.vala`](../../libollmchat/Call/Base.vala) `build_url()` ensures a trailing `/` on `connection.url`, then appends `url_endpoint`.

```vala
			if (!base_url.has_suffix("/")) {
				base_url += "/";
			}
			return base_url + this.url_endpoint;
```

- [`ollmapp/SettingsDialog/ConnectionAdd.vala`](../../ollmapp/SettingsDialog/ConnectionAdd.vala) `test_and_save()` strips a trailing `/` and `/v1`, writes the host back into the entry, and toasts empty-host and connect failures.
- [`ollmapp/android/BootstrapConnectionAdd.vala`](../../ollmapp/android/BootstrapConnectionAdd.vala) uses the same host rewrite and toasts.
- [`ollmapp/SettingsDialog/ConnectionRow.vala`](../../ollmapp/SettingsDialog/ConnectionRow.vala) `apply_config()` strips a trailing `/` and `/v1` and writes the URL back into the entry.
- [`ollmapp/SettingsDialog/ConnectionsPage.vala`](../../ollmapp/SettingsDialog/ConnectionsPage.vala) `verify_connection()` toasts a failed verify on the Connections tab overlay.
- [`libollmchat/Call/Models.vala`](../../libollmchat/Call/Models.vala) copies `id` onto `name` whenever `id` is non-empty.
- [`libollmchat/Settings/Connection.vala`](../../libollmchat/Settings/Connection.vala) `load_models()` calls `detect_ollama()` and stores the list model when `ollama_native != 1`.

### Debugging

#### Current debug output

- User `--debug` capture, 2026-12-19 15:50:22
  - ```
    15:50:22.220442: G_LOG_LEVEL_DEBUG :  : Base.vala:104: Request URL: https://openrouter.ai/api/v1/v1/models
    …
    15:50:22.635363: G_LOG_LEVEL_DEBUG :  : Base.vala:104: Request URL: https://openrouter.ai/api/v1/v1/models
    ```
  - Two identical doubled URLs: first `Call.Models`, then `Connection.try_api()` after the first list failed.
- curl, 2026-12-19, no API key
  - ```
    GET https://openrouter.ai/api/v1/v1/models → HTTP 404 {"error":{"message":"Not Found","code":404}}
    GET https://openrouter.ai/api/v1/models → HTTP 200, 478 models
    GET https://openrouter.ai/v1/models → HTTP 404 HTML
    POST https://openrouter.ai/api/v1/show → HTTP 404 {"error":{"message":"Not Found","code":404}}
    GET http://127.0.0.1:11434/v1/models → HTTP 200
    GET http://127.0.0.1:11434/api/v1/models → HTTP 404
    ```
  - Ollama OpenAI models are on host `/v1`, so a stored `…/api` URL still needs a host OpenAI base; OpenRouter needs the `/api` kept after `/v1` is removed.
- Isolated CLI `--list-models`, 2026-12-19 16:06:13, `--url https://openrouter.ai/api`
  - ```
    16:06:13.836731 [G_LOG_LEVEL_DEBUG] Base.vala:100: Request URL: https://openrouter.ai/api/v1/models
    url : https://openrouter.ai/api
      - intellect-4 [prime-intellect] - prime-intellect/intellect-4
    ```
  - 478 models listed; chat `id` is the printed model name.
- Isolated CLI `--model prime-intellect/intellect-4`, 2026-12-19 16:06:45
  - ```
    16:06:45.944768 [G_LOG_LEVEL_DEBUG] Base.vala:100: Request URL: https://openrouter.ai/api/v1/models
    16:06:46.352478 [G_LOG_LEVEL_DEBUG] Base.vala:100: Request URL: https://openrouter.ai/api/version
    16:06:46.469438 [G_LOG_LEVEL_DEBUG] Connection.vala:235: Connection https://openrouter.ai/api: version probe failed (Not Found), not Ollama-native
    16:06:46.470329 [G_LOG_LEVEL_DEBUG] Base.vala:100: Request URL: https://openrouter.ai/api/v1/models
    ```
  - `load_models()` kept the list; no `/show` request.
- Isolated CLI raw prompt, 2026-12-19 16:07:07, no API key
  - ```
    16:07:07.649748 [G_LOG_LEVEL_DEBUG] ChatCompletions.vala:396: https://openrouter.ai/api/v1/chat/completions
    16:07:07.649826 [G_LOG_LEVEL_DEBUG] ChatCompletions.vala:397: {"messages":[{"role":"system","content":"You are a test.\n"},{"role":"user","content":"ping"}],"model":"prime-intellect/intellect-4","reasoning_effort":"medium","stream":true,"stream_options":{"include_usage":true}}
    Error: fetch returned 401: Unauthorized. Please check your API key.
    ```
  - Chat URL and model `id` are correct; OpenRouter still needs a key.

#### Debug code added (remove when complete)

None.

### Proposed fix

#### ✅ Phase 1 — Normalize the host in the Connections UI; Base only concatenates

- Why
  - The add/edit fields are where the user types `https://openrouter.ai/api/v1`.
  - Strip a trailing `/` and a trailing `/v1` there, then write that host back into the entry.
  - `https://openrouter.ai/api/v1` becomes `https://openrouter.ai/api`.
  - [`Call.Base.build_url`](../../libollmchat/Call/Base.vala) then joins `connection.url` with `v1/models` and gets `https://openrouter.ai/api/v1/models`.
  - Do not add a [`Connection`](../../libollmchat/Settings/Connection.vala) setter or `openai_url` field.
- [`ollmapp/SettingsDialog/ConnectionAdd.vala`](../../ollmapp/SettingsDialog/ConnectionAdd.vala) `test_and_save()`

#### Remove

```vala
			if (!host.has_prefix("http://") && !host.has_prefix("https://")) {
				host = "https://" + host;
			}
```

#### Replace with

```vala
			if (!host.has_prefix("http://") && !host.has_prefix("https://")) {
				host = "https://" + host;
			}
			if (host.has_suffix("/")) {
				host = host.substring(0, host.length - 1);
			}
			if (host.has_suffix("/v1")) {
				host = host.substring(0, host.length - 3);
			}
			this.host_entry.text = host;
```

- [`ollmapp/android/BootstrapConnectionAdd.vala`](../../ollmapp/android/BootstrapConnectionAdd.vala) `test_and_save()` — same host rewrite, writing `this.host_entry.text`.

#### Remove

```vala
			if (!host.has_prefix("http://") && !host.has_prefix("https://")) {
				host = "https://" + host;
			}
```

#### Replace with

```vala
			if (!host.has_prefix("http://") && !host.has_prefix("https://")) {
				host = "https://" + host;
			}
			if (host.has_suffix("/")) {
				host = host.substring(0, host.length - 1);
			}
			if (host.has_suffix("/v1")) {
				host = host.substring(0, host.length - 3);
			}
			this.host_entry.text = host;
```

- [`ollmapp/SettingsDialog/ConnectionRow.vala`](../../ollmapp/SettingsDialog/ConnectionRow.vala) `apply_config()`

#### Remove

```vala
			if (!url.has_prefix("http://") && !url.has_prefix("https://")) {
				url = "https://" + url;
			}
			var prefix = url;
			if (prefix.has_suffix("/")) {
				prefix = prefix.substring(0, prefix.length - 1);
			}
```

#### Replace with

```vala
			if (!url.has_prefix("http://") && !url.has_prefix("https://")) {
				url = "https://" + url;
			}
			if (url.has_suffix("/")) {
				url = url.substring(0, url.length - 1);
			}
			if (url.has_suffix("/v1")) {
				url = url.substring(0, url.length - 3);
			}
			this.urlEntry.text = url;
			var prefix = url;
```

- [`libollmchat/Call/Base.vala`](../../libollmchat/Call/Base.vala) `build_url()`

#### Remove

```vala
			if (this.is_openai && base_url.has_suffix("api/")) {
				// OpenAI-compatible v1 endpoints live at host/v1/..., not host/api/v1/...
				base_url = base_url.substring(0, base_url.length - 4);
			}
```

#### ✅ Phase 2 — Toast add and verify failures

- Why
  - `ConnectionAdd` already emits `error_occurred`, and nothing on the settings Connections tab listens.
  - `Adw.PreferencesDialog.add_toast` shows the error on the add dialog that stays open.
  - Verify happens on the Connections tab, so that overlay toasts.
- [`ollmapp/SettingsDialog/ConnectionAdd.vala`](../../ollmapp/SettingsDialog/ConnectionAdd.vala) `test_and_save()`

#### Remove

```vala
			if (host == "") {
				this.error_occurred("Host is required");
				return;
			}
```

#### Replace with

```vala
			if (host == "") {
				this.add_toast(new Adw.Toast("Host is required") {
					timeout = 5
				});
				this.error_occurred("Host is required");
				return;
			}
```

#### Remove

```vala
				if (!(yield connection.try_api())) {
					connection.timeout = original_timeout;
					this.next_button.sensitive = true;
					this.spinner.spinning = false;
					this.spinner.visible = false;
					this.error_occurred("Failed to connect: " + connect_error);
					return;
				}
```

#### Replace with

```vala
				if (!(yield connection.try_api())) {
					connection.timeout = original_timeout;
					this.next_button.sensitive = true;
					this.spinner.spinning = false;
					this.spinner.visible = false;
					this.add_toast(new Adw.Toast("Failed to connect: " + connect_error) {
						timeout = 5
					});
					this.error_occurred("Failed to connect: " + connect_error);
					return;
				}
```

- [`ollmapp/android/BootstrapConnectionAdd.vala`](../../ollmapp/android/BootstrapConnectionAdd.vala) `test_and_save()` — same toasts on that dialog, keeping the existing `error_occurred` alerts.

#### Remove

```vala
			if (host == "") {
				this.error_occurred("Host is required");
				return;
			}
```

#### Replace with

```vala
			if (host == "") {
				this.add_toast(new Adw.Toast("Host is required") {
					timeout = 5
				});
				this.error_occurred("Host is required");
				return;
			}
```

#### Remove

```vala
					if (!(yield connection.try_api())) {
						this.error_occurred("Failed to connect: " + connect_error);
						return;
					}
```

#### Replace with

```vala
					if (!(yield connection.try_api())) {
						this.add_toast(new Adw.Toast("Failed to connect: " + connect_error) {
							timeout = 5
						});
						this.error_occurred("Failed to connect: " + connect_error);
						return;
					}
```

#### Remove

```vala
			} catch (Error e) {
				this.error_occurred("Failed to connect: " + e.message);
```

#### Replace with

```vala
			} catch (Error e) {
				this.add_toast(new Adw.Toast("Failed to connect: " + e.message) {
					timeout = 5
				});
				this.error_occurred("Failed to connect: " + e.message);
```

- [`ollmapp/SettingsDialog/ConnectionsPage.vala`](../../ollmapp/SettingsDialog/ConnectionsPage.vala) `verify_connection()`

#### Remove

```vala
				if (!(yield test_connection.try_api())) {
					test_connection.timeout = original_timeout;
					GLib.warning("Failed to verify connection: " + connect_error);
					return;
				}
```

#### Replace with

```vala
				if (!(yield test_connection.try_api())) {
					test_connection.timeout = original_timeout;
					this.toast_overlay.add_toast(new Adw.Toast("Failed to verify connection: " + connect_error) {
						timeout = 5
					});
					return;
				}
```

#### ✅ Phase 3 — Use `/v1/models` `id` and keep list models when `/show` is missing

- Why
  - OpenAI-compatible list `id` is the chat model identifier.
  - OpenRouter also fills `name` with a display label, so the current empty-name check keeps the wrong string.
  - `/show` is not an OpenRouter endpoint; `load_models()` then drops every listed model.
- [`libollmchat/Call/Models.vala`](../../libollmchat/Call/Models.vala) `exec_models()`

#### Remove

```vala
			foreach (var m in list) {
				if (m.name == "" && m.id != "") {
					m.name = m.id;
				}
			}
```

#### Replace with

```vala
			foreach (var m in list) {
				if (m.id != "") {
					m.name = m.id;
				}
			}
```

- [`libollmchat/Settings/Connection.vala`](../../libollmchat/Settings/Connection.vala) `load_models()`

#### Add — after `var models_list = yield client.models();`

```vala
			yield this.detect_ollama();
```

#### Add — inside the `foreach`, after `model.connection = this;`

```vala
				if (this.ollama_native != 1) {
					this.models.set(model.name, model);
					continue;
				}
```

### LLM

- ℹ️ Official OpenRouter base URL is `https://openrouter.ai/api/v1`.
- ℹ️ Stripping `/api` from `https://openrouter.ai/api` would request `https://openrouter.ai/v1/models`, which is also 404.
- ℹ️ Listing OpenRouter models succeeds without an API key; chat still needs the key.
- ℹ️ Agent tools stay off until list capabilities are mapped: `can_call` reads `capabilities`, and OpenRouter puts `tools` in `supported_parameters`.
- 💩 Follow-up, not this fix: map OpenRouter `supported_parameters` / `architecture` onto `Model.capabilities` so tools and thinking can turn on.
- 🚫 Do not normalize in [`Connection`](../../libollmchat/Settings/Connection.vala) storage or a `url` setter.
- 🚫 Do not add `/v1` stripping or other path rewriting in [`Call.Base.build_url`](../../libollmchat/Call/Base.vala).
- 🚫 Do not special-case the hostname `openrouter.ai`.
- 🚫 Ollama native testing is out of scope for this report.
- ✅ User asked to close this report and track the later verify-toast and existing-connection failures separately.
- ℹ️ Follow-up report: [`docs/bugs/done/2026-12-19-FIXED-ollama-api-url-and-empty-verify-toast.md`](2026-12-19-FIXED-ollama-api-url-and-empty-verify-toast.md).
