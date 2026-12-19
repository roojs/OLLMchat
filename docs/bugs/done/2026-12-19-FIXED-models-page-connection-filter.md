# Preferences Models search lists every connection, including hundreds of OpenRouter models

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Add a combo box on the model search in preferences to filter by connection.
- 🔷 Default to only showing the default connection so the list does not get flooded with the OpenRouter models.
- 🔷 Reuse the existing model and connection store for the dropdown instead of rebuilding a separate list.
- 🔷 Make a predefined connections store in the base library, since it is only a GLib `ListModel`.
- 🔷 Upgrade `connections` to be the connection list, instead of keeping a map and a separate list.
- 🔷 The connections object should manage the default connection and return things like the index of the default.
- 🔷 Whenever we load up the data, that is where we should be deciding the default. We should not have an iterating through the list situation.
- 🔷 Have a notify on the added connections on default to flag up when a default changes, and then the connection list can update its default connection.
- 🔷 `Config2.default_connection()` has become rather pointless now.
- 🔷 You do not really need to call it default connections, you just call it default.
- 🔷 Not a hundred percent sure why you actually need to store the notifies.
- 🔷 Realistically, are you ever going to remove it and then add the same object.
- 🔷 The select model button should be to the left of the search, not to the right.

### Success scenario

- Settings → Models shows the connection combo to the left of Search Models.
- On open, the combo is the default connection, and the list shows that connection’s models only.
- Switching the combo to another connection shows that connection’s models.
- Search Models still filters by model name inside the current connection choice.
- Refresh keeps the combo choice.

### Current behavior

- What you said
  - Add a combo box on the model search for the preferences to filter by connection.
  - Default to only showing the default connection so the list does not get flooded with the OpenRouter models.
- Observable outcome
  - CLI `--list-models` prints 2 local models, 34 default-connection models, and 448 OpenRouter models.
  - Settings → Models currently has Search Models, Add Model, and Refresh, with no connection combo.

### Codebase observed behavior

- [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala) builds the action bar with Search Models, Add Model, and Refresh.

```vala
			this.search_entry = new Gtk.SearchEntry() {
				placeholder_text = "Search Models",
				hexpand = true
			};
```

- [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala) `sync_ui_from_store()` walks every working connection in `connection_models.connection_map`.
- [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala) `filter_models()` matches model name only. Header hide-if-empty is commented out.
- [`ollmapp/SettingsDialog/AddModelDialog.vala`](../../../ollmapp/SettingsDialog/AddModelDialog.vala) already fills a `Gtk.DropDown` from `config.connections` and selects `is_default`.
- [`libollmchat/Settings/ConnectionModels.vala`](../../../libollmchat/Settings/ConnectionModels.vala) is the model `ListModel`. `connection_map` groups those models by connection URL.
- [`libollmchatgtk/List/ModelUsageFilter.vala`](../../../libollmchatgtk/List/ModelUsageFilter.vala) filters `ModelUsage` rows by `connection_url`. Empty URL matches all.
- [`ollmapp/SettingsDialog/Rows/Model.vala`](../../../ollmapp/SettingsDialog/Rows/Model.vala) already binds a settings model dropdown to `ConnectionModels` plus `ModelUsageFilter`.
- [`libollmchat/Settings/Config2.vala`](../../../libollmchat/Settings/Config2.vala) `default_connection()` returns the connection with `is_default`.
- Saved config default is `https://ollama.roojs.com/api` named `Default`. Other connections are `http://localhost:11434/api` and `https://openrouter.ai/api`.

### Debugging

#### Current debug output

- Isolated CLI `--list-models`, 2026-12-19, `build-agent-verify/ollmapp/ollmchat-cli`, saved config connections
  - ```
    total model rows 484
    2 http://localhost:11434/api
    34 https://ollama.roojs.com/api
    448 https://openrouter.ai/api
    ```
  - OpenRouter is most of the combined list.

#### Debug code added (remove when complete)

None.

### Proposed fix

#### ✔️ Phase 1 — Connection combo on Models search, default connection selected

- Add a `Gtk.DropDown` on the Models action bar next to Search Models.
- Fill it from `config.connections`, with **All connections** first.
- First fill selects the `is_default` connection. Later fills keep the current URL when it is still present.
- `filter_models()` hides rows that fail the search text or the selected connection, and hides a connection header when that section has no visible rows.
- After load and store sync, re-apply the filter so Refresh does not flash the full OpenRouter list.

#### Add — fields on [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala)

```vala
		private Gtk.DropDown connection_dropdown;
		private Gtk.StringList connection_list;
		private Gee.ArrayList<string> connection_urls;
		private bool loading_connections = false;
		private bool connections_loaded = false;
```

#### Add — combo on the action bar after the search bar

```vala
			this.connection_urls = new Gee.ArrayList<string>();
			this.connection_list = new Gtk.StringList(null);
			this.connection_dropdown = new Gtk.DropDown(this.connection_list, null) {
				vexpand = false,
				valign = Gtk.Align.CENTER
			};
			this.connection_dropdown.notify["selected"].connect(() => {
				if (this.loading_connections) {
					return;
				}
				this.filter_models(this.search_filter);
			});
			this.action_widget.append(this.connection_dropdown);
```

#### Replace with — start of `render_models()`

```vala
			this.loading_connections = true;
			var keep_url = "";
			if (this.connections_loaded &&
			    this.connection_dropdown.selected != Gtk.INVALID_LIST_POSITION &&
			    (int)this.connection_dropdown.selected < this.connection_urls.size) {
				keep_url = this.connection_urls.get((int)this.connection_dropdown.selected);
			}
			this.connection_urls.clear();
			this.connection_list = new Gtk.StringList(null);
			this.connection_urls.add("");
			this.connection_list.append("All connections");
			var default_index = 0;
			var keep_index = 0;
			var index = 1;
			foreach (var entry in this.dialog.app.config.connections.entries) {
				this.connection_urls.add(entry.key);
				var display_name = entry.key;
				if (entry.value.name != "" &&
				    entry.value.name != entry.key &&
				    entry.value.name != entry.value.url) {
					display_name = entry.value.name + " (" + entry.key + ")";
				}
				this.connection_list.append(display_name);
				if (entry.value.is_default) {
					default_index = index;
				}
				if (keep_url != "" && entry.key == keep_url) {
					keep_index = index;
				}
				index++;
			}
			this.connection_dropdown.model = this.connection_list;
			if (!this.connections_loaded) {
				this.connection_dropdown.selected = default_index;
			} else if (keep_url == "") {
				this.connection_dropdown.selected = 0;
			} else if (keep_index > 0) {
				this.connection_dropdown.selected = keep_index;
			} else {
				this.connection_dropdown.selected = default_index;
			}
			this.connections_loaded = true;
			this.loading_connections = false;
```

#### Replace with — `filter_models()`

```vala
		public void filter_models(string search_text)
		{
			var search_lower = search_text.down();
			var connection_url = "";
			if (this.connection_dropdown.selected != Gtk.INVALID_LIST_POSITION &&
			    (int)this.connection_dropdown.selected < this.connection_urls.size) {
				connection_url = this.connection_urls.get((int)this.connection_dropdown.selected);
			}

			foreach (var entry in this.model_rows.entries) {
				var parts = entry.key.split("#", 2);
				if (parts.length != 2) {
					entry.value.visible = false;
					continue;
				}

				var matches_search = (search_lower == "" || parts[1].down().contains(search_lower));
				var matches_connection = (connection_url == "" || parts[0] == connection_url);
				entry.value.visible = matches_search && matches_connection;
			}

			foreach (var entry in this.section_headers.entries) {
				var connection_has_visible = false;
				foreach (var model_entry in this.model_rows.entries) {
					if (model_entry.key.has_prefix(entry.key + "#") && model_entry.value.visible) {
						connection_has_visible = true;
						break;
					}
				}
				entry.value.visible = connection_has_visible;
			}
		}
```

#### Add — re-apply filter after the list is shown or synced

- End of `sync_ui_from_store()` after `cleanup_removed_models()`:

```vala
			this.filter_models(this.search_filter);
```

- End of `show_loading(false)` after headers are shown:

```vala
			this.filter_models(this.search_filter);
```

#### ✔️ Phase 2 — Drive the combo and filter from `ConnectionModels`

- Drop the hand-built `Gtk.StringList` and URL array.
- Put `Connection` objects from `connection_models.connection_map` into a `GLib.ListStore`, same DropDown pattern as the Add Model size list.
- First store item is a dummy `Connection` named **All connections** with empty URL, matching `ModelUsageFilter`.
- After store sync, refill that list and keep the current URL when it is still present. First fill selects `config.default_connection()`.
- `filter_models()` sets `ModelUsageFilter.connection_url` from the selected `Connection` and hides a row when `find_model()` fails the filter or the search text.

#### Replace with — combo fields and setup

```vala
		private Gtk.DropDown connection_dropdown;
		private GLib.ListStore connection_store;
		private OLLMchatGtk.List.ModelUsageFilter connection_filter;
		private OLLMchat.Settings.Connection all_connection;
		private bool loading_connections = false;
		private bool connections_loaded = false;
```

```vala
			this.connection_store = new GLib.ListStore(typeof(OLLMchat.Settings.Connection));
			this.connection_filter = new OLLMchatGtk.List.ModelUsageFilter("");
			this.all_connection = new OLLMchat.Settings.Connection() {
				name = "All connections",
				url = ""
			};
			this.connection_dropdown = new Gtk.DropDown(
				this.connection_store,
				new Gtk.PropertyExpression(typeof(OLLMchat.Settings.Connection), null, "name")
			) {
				vexpand = false,
				valign = Gtk.Align.CENTER
			};
```

#### Replace with — `render_models()` combo fill removed; fill after store sync

- `render_models()` only refreshes the store and syncs UI.
- `sync_ui_from_store()` refills `connection_store` from `connection_map` after the rows are updated, then calls `filter_models()`.

#### Replace with — connection match in `filter_models()`

```vala
			var selected = this.connection_dropdown.selected_item as OLLMchat.Settings.Connection;
			this.connection_filter.connection_url = selected != null ? selected.url : "";
```

```vala
				var model_usage = this.connection_models.find_model(
					entry.value.connection.url,
					entry.value.model.name
				);
				if (model_usage == null || !this.connection_filter.match(model_usage)) {
					entry.value.visible = false;
					continue;
				}
				entry.value.visible = (search_lower == "" || entry.value.model.name.down().contains(search_lower));
```

#### ✔️ Phase 3 — Predefined `ConnectionList` in `libollmchat`

- Add [`libollmchat/Settings/ConnectionList.vala`](../../../libollmchat/Settings/ConnectionList.vala): `GLib.ListModel` of `Connection`, same shape as `ConnectionModels`.
- `Config2` owns one `connection_list` and refreshes it after load, clone, and connections deserialize.
- Models combo binds to `config.connection_list`. Drop the page-local `GLib.ListStore` and dummy **All connections** row.
- First fill still selects the default connection.

#### Add — [`libollmchat/Settings/ConnectionList.vala`](../../../libollmchat/Settings/ConnectionList.vala)

```vala
	public class ConnectionList : Object, GLib.ListModel
	{
		public Config2 config { get; construct; }
		public Gee.ArrayList<Connection> items { get; private set; default = new Gee.ArrayList<Connection>((a, b) => {
				return a.url == b.url;
			});
		}

		public void refresh()
		{
			// sync items to config.connections
		}
	}
```

#### Add — [`libollmchat/Settings/Config2.vala`](../../../libollmchat/Settings/Config2.vala)

```vala
		public ConnectionList connection_list;
```

```vala
			this.connection_list = new ConnectionList(this);
```

```vala
					this.connection_list.refresh();
```

#### Replace with — combo bind on [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala)

```vala
			this.connection_filter = new OLLMchatGtk.List.ModelUsageFilter("");
			this.dialog.app.config.connection_list.refresh();
			this.connection_dropdown = new Gtk.DropDown(this.dialog.app.config.connection_list, null) {
				vexpand = false,
				valign = Gtk.Align.CENTER
			};
```

#### ✔️ Phase 4 — `Config2.connections` is the `ConnectionList`

- [`libollmchat/Settings/ConnectionList.vala`](../../../libollmchat/Settings/ConnectionList.vala) is the store. It keeps `items` for the `ListModel` and a URL map for `get` / `set` / `has_key` / `unset` / `size`.
- [`libollmchat/Settings/Config2.vala`](../../../libollmchat/Settings/Config2.vala) `connections` is that `ConnectionList`. Drop `connection_list` and `refresh()`.
- JSON still writes `connections` as a URL-keyed object.
- Call sites that walked `entries` or `keys` walk `items` and use `connection.url`.
- Models combo binds to `config.connections`.

#### Replace with — [`libollmchat/Settings/Config2.vala`](../../../libollmchat/Settings/Config2.vala)

```vala
		public ConnectionList connections { get; set; default = new ConnectionList(); }
```

#### Replace with — combo bind on [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala)

```vala
			this.connection_dropdown = new Gtk.DropDown(this.dialog.app.config.connections, null) {
				vexpand = false,
				valign = Gtk.Align.CENTER
			};
```

#### ✔️ Phase 5 — `ConnectionList` owns the default connection

- [`libollmchat/Settings/ConnectionList.vala`](../../../libollmchat/Settings/ConnectionList.vala) exposes `default_connection`, `default_index`, `index(url)`, and `choose_default`.
- [`libollmchat/Settings/Config2.vala`](../../../libollmchat/Settings/Config2.vala) `default_connection()` reads `connections.default_connection`.
- [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala) selects `connections.default_index`, or `connections.index(keep_url)` on later fills.
- [`ollmapp/SettingsDialog/AddModelDialog.vala`](../../../ollmapp/SettingsDialog/AddModelDialog.vala) uses `connections.default_index`.
- [`ollmapp/SettingsDialog/ConnectionsPage.vala`](../../../ollmapp/SettingsDialog/ConnectionsPage.vala) calls `connections.choose_default` and syncs the default switches from `is_default`.

#### Add — [`libollmchat/Settings/ConnectionList.vala`](../../../libollmchat/Settings/ConnectionList.vala)

```vala
		public Connection? default_connection {
			get {
				foreach (var connection in this.items) {
					if (connection.is_default) {
						return connection;
					}
				}
				return null;
			}
		}

		public int default_index {
			get {
				if (this.default_connection == null) {
					return 0;
				}
				return this.items.index_of(this.default_connection);
			}
		}

		public int index(string url)
		{
			if (!this.has_key(url)) {
				return -1;
			}
			return this.items.index_of(this.get(url));
		}
```

#### Replace with — combo selection on [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala)

```vala
			this.connection_dropdown.selected = this.dialog.app.config.connections.default_index;
			if (this.connections_loaded && keep_url != "") {
				var keep_index = this.dialog.app.config.connections.index(keep_url);
				if (keep_index >= 0) {
					this.connection_dropdown.selected = keep_index;
				}
			}
```

#### ✔️ Phase 6 — Store `default` at load; notify keeps it current

- [`libollmchat/Settings/ConnectionList.vala`](../../../libollmchat/Settings/ConnectionList.vala) stores `default` and `default_index` when a connection is added.
- Added connections notify `is-default`. The list updates `default` from that notify.
- Do not store notify handler ids. Add and edit create a new `Connection`; remove drops the old one.
- Lookups read the stored `default`. They do not walk `items`.
- Drop [`libollmchat/Settings/Config2.vala`](../../../libollmchat/Settings/Config2.vala) `default_connection()`. Callers read `config.connections.default`.

#### Replace with — stored default on [`libollmchat/Settings/ConnectionList.vala`](../../../libollmchat/Settings/ConnectionList.vala)

```vala
		public Connection? @default { get; private set; }

		public int default_index { get; private set; default = 0; }
```

#### Replace with — add path on [`libollmchat/Settings/ConnectionList.vala`](../../../libollmchat/Settings/ConnectionList.vala)

```vala
			item.notify["is-default"].connect(() => {
				if (item.is_default) {
					var previous = this.default;
					this.default = item;
					this.default_index = this.items.index_of(item);
					if (previous != null && previous != item) {
						previous.is_default = false;
					}
					return;
				}
				if (this.default != item) {
					return;
				}
				if (this.size == 1) {
					item.is_default = true;
					return;
				}
				var next = this.items.get(0);
				if (next == item) {
					next = this.items.get(1);
				}
				next.is_default = true;
			});
			if (!item.is_default) {
				return;
			}
			var previous = this.default;
			this.default = item;
			this.default_index = position;
			if (previous != null && previous != item) {
				previous.is_default = false;
			}
```

#### Remove — [`libollmchat/Settings/Config2.vala`](../../../libollmchat/Settings/Config2.vala)

```vala
		public Connection? default_connection()
		{
			return this.connections.default_connection;
		}
```

#### Replace with — callers

```vala
			var default_connection = this.manager.config.connections.default;
```

### LLM

- ℹ️ CLI `--url` does not restrict `--list-models`; the count run listed every saved connection.
- ℹ️ Canonical `ninja -C build` cannot write root-owned `build/.ninja_log`. Compile in `build-agent-verify`.
- ℹ️ Include **All connections** so the previous full list stays reachable.
- 🚫 Do not add a helper method for combo fill; inline it in `render_models()`.
- ✔️ Phase 1 is in [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala).
- ✔️ `ninja -C build-agent-verify ollmapp/ollmchat` succeeded.
- ℹ️ Isolated GUI launch of the rebuilt binary opened a second OLLMchat window. Settings click on that window was skipped, so the combo was not screenshotted this turn.
- ℹ️ The already-running `/usr/bin/ollmchat` Settings → Models still shows the unfiltered OpenRouter list (`claude-opus-5.5`, and the rest).
- ℹ️ Canonical `ninja -C build` still cannot write root-owned `build/.ninja_log`.
- ✔️ Phase 2 is in [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala).
- ✔️ `ninja -C build-agent-verify ollmapp/ollmchat` succeeded after Phase 2.
- ℹ️ Canonical `ninja -C build` still cannot write root-owned `build/.ninja_log`.
- 🚫 Do not launch OLLMchat from the agent session to verify this.
- ⏳ User GUI verify of Settings → Models on a rebuilt binary.
- ✔️ Phase 3 is in [`libollmchat/Settings/ConnectionList.vala`](../../../libollmchat/Settings/ConnectionList.vala), [`libollmchat/Settings/Config2.vala`](../../../libollmchat/Settings/Config2.vala), and [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala).
- ✔️ `ninja -C build-agent-verify ollmapp/ollmchat` succeeded after Phase 3.
- ℹ️ Canonical `ninja -C build` failed regenerating `build.ninja`: Permission denied on root-owned `build/meson-private/cmake_girepository-2.0/CMakeCache.txt`.
- 🚫 Do not keep a page-local `GLib.ListStore` of connections once `Config2.connection_list` exists.
- ✔️ Phase 4: `Config2.connections` is `ConnectionList`. `connection_list` is gone.
- ✔️ `ninja -C build-agent-verify ollmapp/ollmchat ollmapp/ollmchat-cli` succeeded after Phase 4.
- ✔️ Phase 5 stored lookups on `ConnectionList`, then Phase 6 replaced the scan with stored `default`.
- ✔️ `Config2.default_connection()` is gone. Callers read `config.connections.default`.
- ✔️ `ninja -C build-agent-verify ollmapp/ollmchat ollmapp/ollmchat-cli` succeeded after Phase 6.
- ✔️ Dropped `default_notify`. Connections are not removed and re-added as the same object.
- ✔️ Models action bar now appends the connection combo, then Search Models, then Add Model and Refresh.
- ✔️ `ninja -C build-agent-verify` rebuilt `ollmapp/ollmchat` after the combo moved left of search.
- ✅ 2026-12-19: user asked to archive ticked reports out of `docs/bugs/`.
