# Models config still shows controls we know cannot apply on OpenRouter

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Hide the stuff that we know we cannot configure on the model config page.
- 🔷 The only question is how we detect whether or not we know that we cannot configure them.
- 🔷 Ollama `GET` version is the strong indicator that the connection is Ollama.
- 🔷 When we see `supported_parameters`, that is a positive indicator.
- 🔷 If the connection is not Ollama, assume nothing is available.
- 🔷 As soon as we get `supported_parameters`, those listed parameters are available.
- 🔷 Currently what do we do about `supported_parameters`?

### Success scenario

- Expanding an Ollama model still shows the full option set and **Remove model from server**.
- Expanding a non-Ollama model with no `supported_parameters` hides every sampling knob and **Remove model from server**.
- Expanding a non-Ollama model shows only the sampling knobs named in that model’s `supported_parameters`.
- Detection does not special-case the hostname `openrouter.ai`.

### Current behavior

- What you said
  - Hide the stuff that we know we cannot configure.
  - Ollama `GET` version is the strong indicator that it is Ollama.
  - `supported_parameters` is a positive indicator.
  - If the connection is not Ollama, assume nothing is available.
  - As soon as `supported_parameters` arrives, those listed parameters are available.
  - Currently what do we do about `supported_parameters`?
- Observable outcome
  - OpenRouter `/api/v1/models` lists 479 models with `context_length` and usually `supported_parameters`.
  - Local Ollama `/v1/models` lists `id`, `object`, `created`, `owned_by` only.
  - Settings → Models still expands OpenRouter rows with Temperature, Top P, Presence Penalty, Frequency Penalty, Seed, and **Remove model from server**.

### Codebase observed behavior

- Product Vala never reads `supported_parameters`. The only mentions are in bug logs.
- [`libollmchat/Call/Base.vala`](../../../libollmchat/Call/Base.vala) `parse_models_array()` fills [`libollmchat/Response/Model.vala`](../../../libollmchat/Response/Model.vala) with `Json.gobject_deserialize`. Unknown JSON members are skipped.
- [`libollmchat/Response/Model.vala`](../../../libollmchat/Response/Model.vala) has `capabilities`, not `supported_parameters`. OpenRouter’s array is dropped on list.
- [`libollmchat/Settings/Connection.vala`](../../../libollmchat/Settings/Connection.vala) `load_models()` keeps the list `Model` as-is when `ollama_native != 1`. It never copies `supported_parameters` because the field does not exist.
- [`ollmapp/SettingsDialog/Rows/Options.vala`](../../../ollmapp/SettingsDialog/Rows/Options.vala) hides six Ollama-only rows when `connection.ollama_native != 1`. It still shows Temperature, Top P, Presence Penalty, Frequency Penalty, and Seed.

```vala
			if (connection.ollama_native == 1) {
				return;
			}

			foreach (var row in this.rows) {
				switch (row.pspec.get_name()) {
					case "num_ctx":
					case "top_k":
					case "min_p":
					case "typical_p":
					case "repeat_last_n":
					case "repeat_penalty":
						row.visible = false;
```

- [`ollmapp/SettingsDialog/ModelRow.vala`](../../../ollmapp/SettingsDialog/ModelRow.vala) always adds **Remove model from server**.
- [`libollmchat/Settings/Connection.vala`](../../../libollmchat/Settings/Connection.vala) `detect_ollama()` sets `ollama_native` from `GET` `version`. OpenRouter fails that probe and becomes `0`.
- [`libollmchat/Call/ChatCompletions.vala`](../../../libollmchat/Call/ChatCompletions.vala) sends `temperature`, `top_p`, `seed`, `stop`, `presence_penalty`, `frequency_penalty`, and `max_tokens`. It does not send `top_k`, `min_p`, or `repeat_penalty`.

### Debugging

#### Current debug output

- Isolated `GET https://openrouter.ai/api/v1/models`, 2026-12-19
  - ```
    models 479
    missing supported_parameters 5
    temperature: 354/479
    top_p: 347/479
    top_k: 232/479
    min_p: 122/479
    seed: 369/479
    presence_penalty: 229/479
    frequency_penalty: 237/479
    max_tokens: 458/479
    repetition_penalty: 168/479
    num_ctx in any supported_parameters: False
    openai/gpt-4o: frequency_penalty, logit_bias, logprobs, max_completion_tokens, max_tokens, prediction, presence_penalty, response_format, seed, stop, structured_outputs, temperature, tool_choice, tools, top_logprobs, top_p, web_search_options
    meta-llama/llama-3.3-70b-instruct: frequency_penalty, logit_bias, logprobs, max_tokens, min_p, presence_penalty, repetition_penalty, response_format, seed, stop, structured_outputs, temperature, tool_choice, tools, top_k, top_logprobs, top_p
    ```
  - OpenRouter publishes per-model support. Five models omit the array.
- Isolated `GET http://127.0.0.1:11434/v1/models`, 2026-12-19
  - ```
    {
      "id": "ollmchat-temp/bge-m3:567m-ctx128K",
      "object": "model",
      "created": 1775297244,
      "owned_by": "ollmchat-temp"
    }
    ```
  - Ollama’s OpenAI list has no `supported_parameters`. Ollama detection stays `GET` `version`.

#### Debug code added (remove when complete)

None.

### Proposed fix

#### ✔️ Phase 1 — Keep `supported_parameters` from the list JSON

- Why
  - The array is the positive indicator. Today deserialize drops it.
- Where
  - [`libollmchat/Response/Model.vala`](../../../libollmchat/Response/Model.vala): property, serialize, deserialize, and `update_from_list_model()`.
- Use the same `Gee.ArrayList<string>` pattern as `capabilities`. No JSON member walking.

#### Add — after `capabilities` on [`libollmchat/Response/Model.vala`](../../../libollmchat/Response/Model.vala)

```vala
		/**
		 * Chat parameters this model accepts, from the list API.
		 *
		 * OpenRouter fills this on ''/v1/models''. Empty when the list omitted the array.
		 */
		public Gee.ArrayList<string> supported_parameters { get; set; default = new Gee.ArrayList<string>(); }
```

#### Replace with — `capabilities` cases in `serialize_property` / `deserialize_property`

```vala
				case "capabilities":
				case "supported-parameters":
					var names = value.get_object() as Gee.ArrayList<string>;
					if (names == null) {
						return null;
					}
					var array_node = new Json.Node(Json.NodeType.ARRAY);
					array_node.init_array(new Json.Array());
					var json_array = array_node.get_array();
					foreach (var name in names) {
						json_array.add_string_element(name);
					}
					return array_node;
```

```vala
				case "capabilities":
				case "supported-parameters":
					var names = new Gee.ArrayList<string>();
					var array = property_node.get_array();
					for (int i = 0; i < array.get_length(); i++) {
						var element = array.get_element(i);
						names.add(element.get_string());
					}
					value = Value(typeof(Gee.ArrayList));
					value.set_object(names);
					return true;
```

#### Add — in `update_from_list_model()`, after the `capabilities` copy

```vala
			if (source.supported_parameters.size > 0) {
				this.supported_parameters.clear();
				foreach (var param in source.supported_parameters) {
					this.supported_parameters.add(param);
				}
			}
```

#### ✔️ Phase 2 — Hide knobs unless Ollama or `supported_parameters` names them

- Why
  - Non-Ollama starts with nothing available. `supported_parameters` turns listed knobs back on.
  - Ollama `GET` version keeps the full Ollama set. Ollama list JSON has no `supported_parameters`.
- Where
  - [`ollmapp/SettingsDialog/ModelRow.vala`](../../../ollmapp/SettingsDialog/ModelRow.vala) `expand_phase2()`: put `model_obj` on the dummy `ModelUsage`, and add Remove only when `ollama_native == 1`.
  - [`ollmapp/SettingsDialog/Rows/Options.vala`](../../../ollmapp/SettingsDialog/Rows/Options.vala) `init_rows()`: replace the current non-Ollama hide block.

#### Replace with — dummy `ModelUsage` and Remove row in `expand_phase2()`

```vala
			var dummy_config = new OLLMchat.Settings.ModelUsage() {
				options = this.options,
				connection = this.connection.url,
				model_obj = this.model
			};
			var dummy_pspec = dummy_config.get_class().find_property("options");
			this.options_widget = new Rows.Options(this.models_page.dialog, dummy_pspec, dummy_config);

			foreach (var row in this.options_widget.rows) {
				this.add_row(row);
			}

			if (this.connection.ollama_native != 1) {
				this.load_defaults();
				this.scroll_when_height_stable();
				this.is_expanding = false;
				return;
			}

			var remove_btn = new Gtk.Button.with_label("Remove model from server") {
				css_classes = { "destructive-action" },
				vexpand = false,
				valign = Gtk.Align.CENTER
			};
			var remove_row = new Adw.ActionRow();
			remove_row.add_suffix(remove_btn);
			remove_row.set_activatable_widget(remove_btn);
			this.add_row(remove_row);

			remove_btn.clicked.connect(() => {
				this.confirm_and_delete.begin();
			});
```

#### Replace with — non-Ollama hide block at the end of `init_rows()`

```vala
			if (connection.ollama_native == 1) {
				return;
			}

			foreach (var row in this.rows) {
				row.visible = false;
			}
			if (mu.model_obj == null) {
				return;
			}
			foreach (var row in this.rows) {
				var wire = row.pspec.get_name();
				if (wire == "repeat_penalty") {
					wire = "repetition_penalty";
				}
				if (wire == "num_predict") {
					wire = "max_tokens";
				}
				if (mu.model_obj.supported_parameters.contains(wire)) {
					row.visible = true;
				}
			}
```

- `num_ctx`, `typical_p`, and `repeat_last_n` stay hidden on non-Ollama unless a future list names those exact strings.
- Out of this report unless you add it
  - Mapping `tools` / `reasoning` onto `capabilities`.
  - Hiding the page-level **Add Model** button.

### LLM

- ℹ️ Prior OpenRouter URL report: [`docs/bugs/done/2026-12-19-FIXED-openrouter-v1-url-and-add-toast.md`](2026-12-19-FIXED-openrouter-v1-url-and-add-toast.md).
- ℹ️ Json.Serializable skips unknown members, which is why `supported_parameters` never lands on `Model`.
- 🔷 User rule: `ollama_native == 1` means full Ollama config. Otherwise assume nothing. `supported_parameters` is the positive unlock.
- 💩 `gpt-4o` does not list `top_k`. Llama 3.3 70B does. Showing `top_k` without sending it on chat would save a value that never leaves the app.
- 🚫 Do not special-case `openrouter.ai`.
- 🚫 Do not treat Ollama’s missing `supported_parameters` as “supports nothing”. `GET` version already proved Ollama.
- ✔️ Applied Phase 1 and Phase 2. User asked to reverse the Remove test and return early when `ollama_native != 1`.
- ✔️ `ninja -C build-agent-verify` rebuilt `ollmapp/ollmchat`.
- ℹ️ Canonical `ninja -C build` still fails: `build/meson-private/cmake_girepository-2.0/CMakeCache.txt` is root-owned.
- ⏳ GUI verify on Settings → Models is still owed: Ollama row keeps Remove and the full knob set; OpenRouter `gpt-4o` hides Remove, Top K, and Min P; Llama 3.3 70B can show Top K and Min P.
- ✅ 2026-12-19: user asked to archive ticked reports out of `docs/bugs/`.
