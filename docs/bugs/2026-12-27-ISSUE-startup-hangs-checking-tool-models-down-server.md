# Startup overlay hangs on Checking tool models when one LLM server is down

**Status:** ✔️

### User decisions required

None.

### User reported

- 🔷 One of the LLM servers is down, so boot up gets stuck on checking tool models.
- 🔷 Why are you storing strings? Store the error. Follow our existing design.
- 🔷 Can we fix this — avoid nested try catch.

### Success scenario

- Boot reaches the main window when one configured LLM connection is down and another still works.
- The overlay does not stay on **Checking tool models…** while a connection that already failed the startup check is contacted again.
- A required tool model on that down connection shows the existing SearchFault banner after the overlay closes.
- A required tool model on a working connection still verifies as today.

### Current behavior

- What you said
  - One of the LLM servers is down, so boot up gets stuck on checking tool models.
- Tool calls
  - None. This is startup, before chat.
- Observable outcome
  - `ollmchat --debug` started at 19:47:57.
  - Overlay stayed on the tool-model step until 19:50:16.
  - Main window then continued: daemon hello, file read, review bar.

### Codebase observed behavior

- [`libollmchat/Settings/Config2.vala`](../../libollmchat/Settings/Config2.vala) `check_connections` lists models with a 5 second timeout, then restores the connection timeout.

```vala
				connection.timeout = 5;  // 5 seconds - connection check should be quick
				try {
					var models_call = new OLLMchat.Call.Models(connection);
					yield models_call.exec_models();
					connection.is_working = true;
					yield connection.detect_ollama();
				} catch (Error e) {
					connection.is_working = false;
					GLib.debug("Connection %s is not working: %s", connection.url, e.message);
				} finally {
					connection.timeout = original_timeout;
				}
```

- [`libollmchat/Settings/Connection.vala`](../../libollmchat/Settings/Connection.vala) default timeout is 300 seconds.

```vala
			this.timeout = 300; // Default timeout
```

- [`libollmchat/Settings/ConnectionModels.vala`](../../libollmchat/Settings/ConnectionModels.vala) `refresh` skips connections already marked not working.

```vala
				if (!connection.is_working) {
					continue;
				}
```

- [`libollmchat/Settings/ModelUsage.vala`](../../libollmchat/Settings/ModelUsage.vala) `verify_model` does not look at `is_working`. It always calls `load_models`.

```vala
			try {
				yield connection_obj.load_models();
			} catch (GLib.Error e) {
				this.is_valid = false;
				this.fault = SearchFault.LIST_FAILED;
				this.detail = e.message;
				return false;
			}
```

- [`ollmapp/Initialize.vala`](../../ollmapp/Initialize.vala) sets the overlay to **Checking tool models…**, then yields `ensure_required_models`.
- Same file `ensure_required_models` yields `verify_model` for each required tool model.
- [`liboctools/CodebaseSearch/Config.vala`](../../liboctools/CodebaseSearch/Config.vala) `required_models` returns embed and analysis.
- Config on this machine: embed is `http://localhost:11434/api` `bge-m3:latest`. Analysis is `https://ollama.roojs.com/api` `qwen3-coder:30b`.
- [`libollmchat/Settings/SearchFault.vala`](../../libollmchat/Settings/SearchFault.vala) `LIST_FAILED` banner text uses `detail`.

### Debugging

#### Current debug output

- `~/.cache/ollmchat/ollmchat.debug.log` from the 19:47:57 `ollmchat --debug` run.
  - Connection check times out `https://ollama.roojs.com/api` after 5 seconds, then tool-model verify contacts it again and sits until 19:50:16.

```
19:47:57.634378: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://ollama.roojs.com/v1/models
19:48:03.543443: G_LOG_LEVEL_DEBUG : Config2.vala:608: Connection https://ollama.roojs.com/api is not working: Socket I/O timed out
19:48:03.543807: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://openrouter.ai/api/v1/models
…
19:48:04.367286: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: http://localhost:11434/v1/models
19:48:04.372990: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://ollama.roojs.com/v1/models
19:48:04.577103: G_LOG_LEVEL_DEBUG : GSocketClient: TCP connection successful
19:48:04.577229: G_LOG_LEVEL_DEBUG : GSocketClient: Starting application layer connection
19:48:04.577260: G_LOG_LEVEL_DEBUG : GSocketClient: Connection successful!
19:50:16.286000: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: http://localhost:11434/v1/models
```

  - Gap from the second roojs `/v1/models` at 19:48:04 to the next localhost list at 19:50:16 is about 132 seconds. That is the overlay hang.
- Host probes at 19:51.
  - `http://localhost:11434/api/tags` HTTP 200 in 0.001s.
  - `https://ollama.roojs.com/api/tags` TLS completes, then `SSL_ERROR_SYSCALL` with no HTTP body.
  - `https://openrouter.ai/api/v1/models` HTTP 200.

#### Debug code added (remove when complete)

None.

### Proposed fix

- Root cause
  - Startup already marked `https://ollama.roojs.com/api` not working after the 5 second models check.
  - `check_connections` then restored the 300 second LLM timeout.
  - `ensure_required_models` still yielded `verify_model` for analysis on that connection.
  - `verify_model` ignored `is_working` and called `load_models`, which listed models again on the long timeout.
  - `ConnectionModels.refresh` already skips `!is_working`. Tool-model verify does not.
- Fix
  - Keep the models-check failure as the caught error, same shape as [`Session.connect_error`](../../libocrpc/Client/Session.vala).
  - Nullable. Success leaves it null. No dummy error. No stored message string.
  - `verify_model` returns `LIST_FAILED` immediately when the connection is already not working.
  - Banner `detail` reads `check_error.message`, the same way callers print `connect_error.message`.

#### [`libollmchat/Settings/Connection.vala`](../../libollmchat/Settings/Connection.vala)

**Where:** after `is_working`. Runtime field. Holds the last models-check error, or null.

#### Add

```vala
		/**
		 * Last models-check failure.
		 *
		 * Null when {@link is_working} is true, and before the first failure.
		 * Not saved to config.
		 */
		public GLib.Error? check_error;
```

#### [`libollmchat/Settings/Config2.vala`](../../libollmchat/Settings/Config2.vala) — `check_connections`

**Where:** success and failure arms. Keep the caught error. Clear it on success.

#### Replace with

```vala
				try {
					var models_call = new OLLMchat.Call.Models(connection);
					yield models_call.exec_models();
					connection.is_working = true;
					connection.check_error = null;
					yield connection.detect_ollama();
				} catch (Error e) {
					connection.is_working = false;
					connection.check_error = e;
					GLib.debug("Connection %s is not working: %s", connection.url, e.message);
				} finally {
```

#### [`ollmapp/SettingsDialog/MainDialog.vala`](../../ollmapp/SettingsDialog/MainDialog.vala) — `check_all_connections`

**Where:** success and failure arms. Same store as `Config2.check_connections`.

#### Replace with

```vala
						yield models_call.exec_models();
						connection.is_working = true;
						connection.check_error = null;
					} finally {
						connection.timeout = original_timeout;
					}
				} catch (Error e) {
					connection.is_working = false;
					connection.check_error = e;
					GLib.debug("Connection %s is not working: %s", connection.url, e.message);
```

#### [`ollmapp/android/MainDialog.vala`](../../ollmapp/android/MainDialog.vala)

**Where:** the models-check success and failure arms.

#### Replace with

```vala
						yield models_call.exec_models();
						connection.is_working = true;
						connection.check_error = null;
					} finally {
						connection.timeout = original_timeout;
					}
				} catch (GLib.Error e) {
					connection.is_working = false;
					connection.check_error = e;
					GLib.debug(
						"Connection %s is not working: %s",
						connection.url, e.message
					);
```

#### [`libollmchat/Settings/ModelUsage.vala`](../../libollmchat/Settings/ModelUsage.vala) — `verify_model`

**Where:** after the unknown-connection return, before `load_models`. Skip a connection the startup check already marked down. Banner text comes from the stored error.

#### Add

```vala
			if (!connection_obj.is_working) {
				this.is_valid = false;
				this.fault = SearchFault.LIST_FAILED;
				this.detail = connection_obj.check_error.message;
				return false;
			}
```

**Where:** `verify_model` docblock. Record that a down connection is not listed again.

#### Replace with

```vala
		 * Returns false if connection is empty, model is empty, connection is not found,
		 * the connection is not working, or if there's an error fetching models.
		 * Returns true only if the model is available.
		 * Sets {@link fault}. {@link detail} holds the list-models error, if any.
```

### LLM

- ℹ️ Prior hang: [`docs/bugs/done/2026-09-21-CLOSED-startup-stuck-checking-tool-models.md`](done/2026-09-21-CLOSED-startup-stuck-checking-tool-models.md). That one was auto-pull of a deleted model. This hang is a down connection.
- ℹ️ `is_working` default is true. Callers that never run `check_connections` still list models. `ollmfilesd` `open_vector_db` is that path.
- 🚫 Do not shorten `load_models` timeout for every verify. Listing plus `show_model` on a working server is not a 5 second check.
- 🚫 Do not add a new SearchFault. `LIST_FAILED` already carries the list error.
- 🚫 Do not store `e.message` on the connection. [`Session.connect_error`](../../libocrpc/Client/Session.vala) keeps the error object. Callers read `.message` only when they show the failure.
- ✔️ First apply stored `check_error` as a string. User rejected that.
- ✔️ `check_error` is nullable `GLib.Error`. Checks store the caught error. `verify_model` reads `check_error.message` for the banner.
- ✔️ `ninja -C build-default ollmapp/ollmchat` succeeded. `ninja -C build` cannot write `build/.ninja_log` (`root`).
- ✔️ Settings `check_all_connections` now uses the same flat `try` / `catch` / `finally` as `Config2.check_connections`. Android copy matches.
- ⏳ Device verify: restart `ollmchat --debug`. The already-running process is the old binary. Overlay should leave **Checking tool models…** without a second long wait on `https://ollama.roojs.com/v1/models`.
- ℹ️ Config secrets stay out of this log.
- ℹ️ Slugs read before Vala edits: `docblocks`, `temporary-variables`, `this-prefix`, `reducing-nesting`, `defensive-code-null-checks`, `method-names-new-methods`, `line-length-breaking`, `brace-placement`, `underscore-prefix`, `property-initialization`, `serializable-classes`, `try-catch-scope`, `debug-warning-statements`, `agent-compliance-gate`. Also `docs/code-documentation.md` and `docs/build-rules.md`.
