# Add Model select clears the search box and leaves weights empty

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Search for models works; searching for Qwen 4 returns hits.
- 🔷 After selecting a result, the search box goes blank instead of retaining the selection.
- 🔷 The model weights are unavailable.
- 🔷 The later change wrote the matched name into the search text. That was wrong: the matched name belongs in the placeholder. Putting it in the text keeps search opening over and over.

### Success scenario

- Selecting a search hit clears the typed query and shows that model name as the search-box placeholder.
- The results popup stays closed after select.
- The Size row lists the tag weights from the model’s ollama.com tags page (for `qwen4`: `latest` / `35b-a3b` at 37GB, and the other published variants).
- Background tag refine continues past the first model.

### Current behavior

- What you said
  - Search works and Qwen 4 hits appear.
  - Selecting a hit blanks the search box.
  - Model weights are unavailable.
  - Writing the matched name into the entry text retriggers search and the popup keeps opening.
- Observable outcome
  - Live `--live qwen4` returns library `qwen4` plus namespaced Qwen4 builds.
  - `https://ollama.com/library/qwen4/tags` parses to 8 tags with sizes (`37GB`, `114GB`, `36GB`).
  - `--session --refine qwen4` now finishes all 28 hits and writes `qwen4` tags.
  - HEAD `item_selected` set `placeholder_text` to `model.name` while the entry still held the query, then the pulldown cleared the entry. Placeholder notify only copies onto the entry when the text is already empty, so the box went blank.
  - Clearing with `entry.text = ""` emits `search_changed("")`, which `queue_search("")` turns into `session.cancel()`.
  - The applied `set_text(model.name)` left non-empty search text, so `items_changed` and `loading` kept calling `set_popup_visible(true)`.

### Codebase observed behavior

- [`ollmapp/SettingsDialog/AddModelDialog.vala`](../../../ollmapp/SettingsDialog/AddModelDialog.vala) `item_selected` sets `placeholder_text` to `model.name` after the pulldown has cleared the entry.
- The same file reopens the popup from `items_changed` and `loading` whenever `get_search_text()` is not empty.
- [`ollmapp/SettingsDialog/SearchablePulldown.vala`](../../../ollmapp/SettingsDialog/SearchablePulldown.vala) `notify["placeholder-text"]` updates `entry.placeholder_text` only when `entry.text == ""`.
- `set_text` stores `last_search_text` first, so a programmatic clear does not emit `search_changed`.
- [`libollamaweb/Search/Session.vala`](../../../libollamaweb/Search/Session.vala) `refine` waits 1s with `GLib.Timeout.add` and resumes with `this.refine.callback()`.

### Debugging

#### Current debug output

- `oc-test-ollamaweb --live qwen4`, 2026-12-19

```
q='qwen4' hits=28
```

- Tags parse of live `library/qwen4/tags`

```
downloads 1700000 features ['vision', 'tools', 'thinking'] tags 8
{'name': 'latest', 'size': '37GB', 'context': '1M', 'input': 'Text, Image'}
{'name': '35b-a3b', 'size': '37GB', 'context': '1M', 'input': 'Text, Image'}
```

- `oc-test-ollamaweb --session --refine qwen4` with `timeout 8`, before the throttle fix

```
q='qwen4' hits=28 refine_queue=28
files 28
refined kiwi_kiwi/Qwen4-abliterated-35b tags 1 downloads 692
refined count 1
qwen4.json refined None tags 0
```

- `oc-test-ollamaweb --session --refine qwen4`, after the throttle fix

```
q='qwen4' hits=28 refine_queue=28
json files 28
refined 28
qwen4 refined True tags 8 downloads 1700000
latest 37GB
35b-a3b 37GB
35b-a3b-dflash2-nvfp4 37GB
35b-a3b-q4_K_M 37GB
35b-a3b-bf16 114GB
35b-a3b-gguf-bf16 114GB
35b-a3b-mlx-bf16 114GB
35b-a3b-nvfp4 36GB
```

#### Debug code added (remove when complete)

None.

### Proposed fix

#### ✔️ Replace with — [`libollamaweb/Search/Session.vala`](../../../libollamaweb/Search/Session.vala) refine throttle

```vala
					if (this.refine_queue.size > 0 && !this.enrich_cancellable.is_cancelled()) {
						GLib.Timeout.add(
							Session.TAG_FETCH_INTERVAL_MS,
							() => {
								this.refine.callback();
								return false;
							}
						);
						yield;
					}
```

#### ✔️ Replace with — [`ollmapp/SettingsDialog/SearchablePulldown.vala`](../../../ollmapp/SettingsDialog/SearchablePulldown.vala) select handlers

Clear the entry with `set_text("")` **before** `item_selected`, on click and Enter. Do not write the model name into the entry.

```vala
			this.list.activate.connect((position) => {
				this.set_popup_visible(false);
				this.set_text("");
				this.item_selected(position);
			});
```

```vala
				this.set_popup_visible(false);
				var model = this.list.model;
				if (!(model is Gtk.SingleSelection)) {
					return true; // Consume the event
				}
				var selection = model as Gtk.SingleSelection;
				var pos = selection.selected;
				if (pos == Gtk.INVALID_LIST_POSITION) {
					return true; // Consume the event
				}
				this.set_text("");
				this.item_selected(pos);
				return true; // Consume the event
```

#### ✔️ Replace with — `set_text` so a programmatic clear does not start a new search

```vala
		public void set_text(string text)
		{
			this.last_search_text = text;
			this.entry.text = text;
		}
```

#### ✔️ Replace with — [`ollmapp/SettingsDialog/AddModelDialog.vala`](../../../ollmapp/SettingsDialog/AddModelDialog.vala) `item_selected`

Keep `placeholder_text = model.name`. Remove `set_text(model.name)`. The pulldown has already cleared the entry, so placeholder notify can apply the selected name.

```vala
			this.model_pulldown.item_selected.connect((position) => {
				if (position == Gtk.INVALID_LIST_POSITION) {
					return;
				}
				this.selection.selected = position;
				var model = this.selection.get_item(position) as OllamaWeb.Model;
				if (model == null || model.slug == "") {
					return;
				}
				this.model_pulldown.placeholder_text = model.name;
				this.update_size_dropdown();
				if (model.tags.size == 0) {
					var queue = this.search_results.session.refine_queue;
					for (var i = 0; i < queue.size; i++) {
						if (queue.get(i) != model.slug) {
							continue;
						}
						queue.remove_at(i);
						break;
					}
					queue.insert(0, model.slug);
					if (!this.search_results.session.enriching) {
						this.search_results.session.refine.begin();
					}
				}
				model.notify["list_markup"].connect(() => {
					if (this.selected_model.slug != model.slug) {
						return;
					}
					this.update_size_dropdown();
				});
			});
```

### LLM

- ℹ️ Search HTML fix: [`docs/bugs/done/2026-12-19-FIXED-ollamaweb-search-html-changed.md`](2026-12-19-FIXED-ollamaweb-search-html-changed.md). User confirmed search works.
- ✔️ qwen4 tags HTML is fine; empty Size list is missing refine, not missing site weights.
- ✔️ Test app for this path is [`examples/oc-test-ollamaweb.vala`](../../../examples/oc-test-ollamaweb.vala). `--session --refine qwen4` now finishes all 28 hits and writes `qwen4` tags.
- 🚫 Writing `model.name` into the entry text. User said the matched name belongs in the placeholder.
- ✔️ Root cause of the looping popup: non-empty search text makes `items_changed` / `loading` reopen the popup while refine updates rows.
- ✔️ Root cause of the original blank box: placeholder was set before the entry was cleared, and notify skipped the update.
- ✔️ Root cause of cancelled refine on the original clear: `entry.text = ""` emitted `search_changed("")` and `queue_search("")` called `session.cancel()`.
- ✅ User confirmed Add Model select, placeholder, and weights are working.
- Coding-standards slugs: `temporary-variables`, `this-prefix`, `reducing-nesting`, `switch-case`, `defensive-code-null-checks`, `method-names-new-methods`, `line-length-breaking`, `brace-placement`, `glib-namespace-prefix`, `gee-arraylist-access`, `signal-handlers-construct`, `property-initialization`, `agent-compliance-gate`.
