# Chat model popover needs a connection filter and search

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 The model selection popover on desktop should have a search box at the bottom.
- 🔷 The cursor should be focused on that search box when the popover expands.
- 🔷 Desktop should have the same connection filter as the Models list, set to default, then the search, and nothing else.
- 🔷 Android should have the title Models.
- 🔷 On Android the search should be a button, and the rest of the bottom width can be the connection combo.
- 🔷 On Android, pressing search turns the row above into the search field and focuses it.
- 🔷 On Android, expanding the popover should not bring up the keyboard.
- 🔷 That popup needs its own class. It should not be bolted onto the chat bar.

### Success scenario

- Opening the desktop model popover shows the model list, then the connection combo set to the default connection, then Search Models.
- Desktop focus is in Search Models as soon as the popover opens, and typing filters the list.
- Opening the Android model popover shows the title Models, the list, a search button, and the connection combo filling the rest of the bottom row.
- Android does not focus search or open the keyboard when the popover expands.
- Pressing the Android search button shows the search field in the row above and focuses it.
- Picking a model still activates it, saves the default, and closes the popover.
- The model picker lives in its own class. ChatBar only places it and forwards init and sync.

### Current behavior

- What you said
  - Desktop model popover needs a search box at the bottom, focused on expand.
  - Desktop should use the same connection filter as the Models list, set to default, then search, and nothing else.
  - Android needs the title Models, a search button, and the connection combo on the rest of the bottom row.
  - Android search should turn the row above into the search field, and opening the popover should not raise the keyboard.
- Observable outcome
  - Chat bar model control is a `Gtk.DropDown` of every working-connection model except `ollmchat-temp/`.
  - The popover has no connection combo and no search box.

### Codebase observed behavior

- [`libollmchatgtk/ChatBar.vala`](../../../libollmchatgtk/ChatBar.vala) builds `model_dropdown` and binds it to `sorted_models`.

```vala
			this.model_dropdown = new Gtk.DropDown(null, null) {
				visible = false,
				hexpand = false
			};
```

- [`libollmchatgtk/ChatBar.vala`](../../../libollmchatgtk/ChatBar.vala) `init_models()` filters only `ollmchat-temp/` names, then sizes the stock DropDown popover on desktop.
- [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala) already has a connection `Gtk.DropDown` bound to `config.connections`, selected at `default_index`, plus Search Models.
- [`libollmchatgtk/List/ModelUsageFilter.vala`](../../../libollmchatgtk/List/ModelUsageFilter.vala) matches `ModelUsage.connection` to a URL.
- [`liboccoder/SelectorPull.vala`](../../../liboccoder/SelectorPull.vala) keeps search unfocusable until a tap so the phone keyboard stays down.
- [`resources/style.css`](../../../resources/style.css) styles `.chat-bar-model > button` for the DropDown child button.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

#### ✔️ Phase 1 — Replace the chat model DropDown with a filtered popover

- `Gtk.DropDown` is sealed, so the chat bar uses a `Gtk.MenuButton` and a custom popover.
- Keep the closed face: tools icon, thinking icon, ellipsized model name.
- List comes from `connection_models` through the existing sort, excluding `ollmchat-temp/`, the selected connection URL, and the search text.
- Desktop bottom row is the connection combo, then Search Models. Opening selects `connections.default_index`, clears search, and focuses the search entry.
- Android title is Models. Bottom row is a search button, then the connection combo on the remaining width. Search stays hidden and unfocused until that button is pressed; then the row above becomes Search Models and takes focus.
- Choosing a row still calls `session.activate_model`, writes `default_model_usage`, saves config, and closes the popover.
- Desktop popover still widens to `root width - 32`. Android still skips that size request.

### `libollmchatgtk/ChatBar.vala` — fields and closed button

**Where:** `model_dropdown` and the related factories, then the constructor that appends the dropdown.

#### Remove

```vala
		private Gtk.DropDown model_dropdown;
```

```vala
		private OLLMchatGtk.List.ModelUsageFactory button_factory;
		private OLLMchatGtk.List.ModelUsageFactory list_factory;
```

```vala
			this.model_dropdown = new Gtk.DropDown(null, null) {
				visible = false,
				hexpand = false
			};
			this.model_dropdown.add_css_class("chat-bar-model");
```

```vala
			this.append(this.model_dropdown);
```

#### Replace with

```vala
		private Gtk.MenuButton model_button;
		private Gtk.Popover model_popup;
		private Gtk.ListBox model_list;
		private Gtk.DropDown connection_dropdown;
		private Gtk.SearchEntry search_entry;
		private Gtk.CustomFilter model_filter;
		private Gtk.Box model_face;
		private Gtk.Image model_tools;
		private Gtk.Image model_thinking;
		private Gtk.Label model_label;
#if ANDROID
		private Gtk.Button search_button;
		private Gtk.Box search_row;
#endif
```

```vala
			this.model_tools = new Gtk.Image.from_icon_name("document-properties-symbolic") {
				visible = false,
				tooltip_text = "Supports tool calling"
			};
			this.model_thinking = new Gtk.Image.from_icon_name("weather-fog-symbolic") {
				visible = false,
				tooltip_text = "Supports thinking output"
			};
			this.model_label = new Gtk.Label("") {
				hexpand = true,
				halign = Gtk.Align.START,
				xalign = 0,
				ellipsize = Pango.EllipsizeMode.END,
				max_width_chars = 22
			};
			this.model_face = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 5);
			this.model_face.append(this.model_tools);
			this.model_face.append(this.model_thinking);
			this.model_face.append(this.model_label);
			this.model_button = new Gtk.MenuButton() {
				visible = false,
				hexpand = false,
				always_show_arrow = true,
				child = this.model_face
			};
			this.model_button.add_css_class("chat-bar-model");
```

```vala
			this.append(this.model_button);
```

### `libollmchatgtk/ChatBar.vala` — `sync_visibility()` and `init_models()`

**Where:** `model_dropdown.visible`, then the DropDown model, factories, popover size, and `notify["selected"]` handler.

#### Remove

```vala
			this.model_dropdown.visible = has_models;
```

```vala
			this.sorted_models = new OLLMchatGtk.List.SortedList<OLLMchat.Settings.ModelUsage>(
				connection_models,
				new OLLMchatGtk.List.ModelUsageSort(),
				new Gtk.CustomFilter((item) => {
					return !((OLLMchat.Settings.ModelUsage)item).model.has_prefix("ollmchat-temp/");
				})
			);
			this.button_factory = new OLLMchatGtk.List.ModelUsageFactory(22);
			this.list_factory = new OLLMchatGtk.List.ModelUsageFactory();
			this.model_dropdown.model = this.sorted_models;
			this.model_dropdown.set_factory(this.button_factory.factory);
			this.model_dropdown.set_list_factory(this.list_factory.factory);

			var popup = this.model_dropdown.get_first_child()?.get_next_sibling() as Gtk.Popover;
			if (popup != null) {
				popup.set_offset(0, 10);
				popup.show.connect(() => {
#if ANDROID
					// Android maps the surface after present. Raising the
					// minimum fails the popover size check, so the menu closes.
					return;
#endif
					var root = this.get_root();
					if (root == null) {
						return;
					}
					var width = root.get_width() - 32;
					Idle.add(() => {
						popup.set_size_request(width, -1);
						return false;
					});
				});
			}

			this.model_dropdown.notify["selected"].connect(() => {
				if (this.is_loading_models) {
					return;
				}
				if (this.model_dropdown.selected == Gtk.INVALID_LIST_POSITION) {
					return;
				}

				var model_usage = this.sorted_models.get_item_typed(
					this.model_dropdown.selected);
				if (model_usage == null || model_usage.model_obj == null) {
					return;
				}

				this.manager.session.activate_model(model_usage);
				this.manager.default_model_usage.connection = model_usage.connection;
				this.manager.default_model_usage.model = model_usage.model;
				this.manager.default_model_usage.options = model_usage.options.clone();
				this.manager.config.save();
				this.sync_visibility();
			});
```

#### Replace with

```vala
			this.model_button.visible = has_models;
```

```vala
			this.model_filter = new Gtk.CustomFilter((item) => {
				var usage = (OLLMchat.Settings.ModelUsage) item;
				if (usage.model.has_prefix("ollmchat-temp/")) {
					return false;
				}
				var selected = this.connection_dropdown.selected_item as OLLMchat.Settings.Connection;
				if (selected != null && usage.connection != selected.url) {
					return false;
				}
				var needle = this.search_entry.text.down().strip();
				if (needle == "") {
					return true;
				}
				return usage.display_name_with_size().down().contains(needle) || usage.model.down().contains(needle);
			});
			this.sorted_models = new OLLMchatGtk.List.SortedList<OLLMchat.Settings.ModelUsage>(
				connection_models,
				new OLLMchatGtk.List.ModelUsageSort(),
				this.model_filter
			);
			this.connection_dropdown = new Gtk.DropDown(this.manager.config.connections, null) {
				vexpand = false,
				valign = Gtk.Align.CENTER
			};
			this.connection_dropdown.expression = new Gtk.PropertyExpression(
				typeof(OLLMchat.Settings.Connection), null, "name");
			this.connection_dropdown.selected = this.manager.config.connections.default_index;
			this.search_entry = new Gtk.SearchEntry() {
				placeholder_text = "Search Models",
				hexpand = true
			};
			this.model_list = new Gtk.ListBox() {
				selection_mode = Gtk.SelectionMode.NONE,
				activate_on_single_click = true,
				can_focus = false
			};
			this.model_list.bind_model(this.sorted_models, (item) => {
				var model_usage = (OLLMchat.Settings.ModelUsage) item;
				var box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 5) {
					margin_start = 5,
					margin_end = 5
				};
				var tools_icon = new Gtk.Image.from_icon_name("document-properties-symbolic") {
					visible = model_usage.model_obj != null && model_usage.model_obj.can_call,
					tooltip_text = "Supports tool calling"
				};
				var thinking_icon = new Gtk.Image.from_icon_name("weather-fog-symbolic") {
					visible = model_usage.model_obj != null && model_usage.model_obj.is_thinking,
					tooltip_text = "Supports thinking output"
				};
				box.append(tools_icon);
				box.append(thinking_icon);
				box.append(new Gtk.Label(model_usage.display_name_with_size()) {
					hexpand = true,
					halign = Gtk.Align.START,
					xalign = 0
				});
				box.set_data<OLLMchat.Settings.ModelUsage>("model_usage", model_usage);
				return box;
			});
			this.model_list.set_placeholder(new Gtk.Label("No models") {
				xalign = 0,
				halign = Gtk.Align.START,
				margin_start = 12,
				margin_top = 8,
				margin_bottom = 8,
				css_classes = { "dim-label" }
			});
			var popup_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
#if ANDROID
			popup_box.append(new Gtk.Label("Models") {
				xalign = 0,
				margin_start = 12,
				margin_end = 12,
				margin_top = 8,
				margin_bottom = 4,
				css_classes = { "title-2" }
			});
#endif
			popup_box.append(new Gtk.ScrolledWindow() {
				child = this.model_list,
				hexpand = true,
				vexpand = true,
				min_content_width = 280,
				min_content_height = 200,
				max_content_height = 400,
				propagate_natural_height = true,
				hscrollbar_policy = Gtk.PolicyType.NEVER
			});
			this.model_popup = new Gtk.Popover() {
				child = popup_box
			};
			this.model_popup.set_offset(0, 10);
			this.model_button.popover = this.model_popup;
			this.connection_dropdown.notify["selected"].connect(() => {
				this.model_filter.changed(Gtk.FilterChange.DIFFERENT);
			});
			this.search_entry.changed.connect(() => {
				this.model_filter.changed(Gtk.FilterChange.DIFFERENT);
			});
			this.model_list.row_activated.connect((line) => {
				if (this.is_loading_models) {
					return;
				}
				var model_usage = line.get_child().get_data<OLLMchat.Settings.ModelUsage>("model_usage");
				if (model_usage.model_obj == null) {
					return;
				}
				this.manager.session.activate_model(model_usage);
				this.manager.default_model_usage.connection = model_usage.connection;
				this.manager.default_model_usage.model = model_usage.model;
				this.manager.default_model_usage.options = model_usage.options.clone();
				this.manager.config.save();
				this.model_button.popdown();
				this.sync_models.begin();
			});
			this.model_popup.show.connect(() => {
				this.search_entry.text = "";
				this.connection_dropdown.selected = this.manager.config.connections.default_index;
				this.model_filter.changed(Gtk.FilterChange.DIFFERENT);
#if ANDROID
				this.search_row.visible = false;
				this.search_entry.can_focus = false;
				this.search_entry.focus_on_click = false;
				var search_inner = this.search_entry.get_first_child();
				while (search_inner != null) {
					search_inner.can_focus = false;
					search_inner.focus_on_click = false;
					search_inner = search_inner.get_next_sibling();
				}
#else
				var root = this.get_root();
				if (root != null) {
					this.model_popup.set_size_request(root.get_width() - 32, -1);
				}
				Idle.add(() => {
					this.search_entry.grab_focus();
					this.search_entry.set_position(-1);
					return false;
				});
#endif
			});
```

Desktop packs the connection combo and search on the bottom row. Android packs the hidden search row, then the search button and expanding connection combo.

### `libollmchatgtk/ChatBar.vala` — `sync_models()`

**Where:** the DropDown `selected` assignment from `sorted_models.find_position`.

#### Remove

```vala
			var position = this.sorted_models.find_position(
				this.manager.session.model_usage);
			if (position != Gtk.INVALID_LIST_POSITION) {
				this.model_dropdown.selected = position;
			}
```

#### Replace with

```vala
			var usage = this.manager.connection_models.find_model(
				this.manager.session.model_usage.connection,
				this.manager.session.model_usage.model);
			if (usage == null) {
				usage = this.manager.session.model_usage;
			}
			this.model_label.label = usage.display_name_with_size();
			this.model_label.tooltip_text = usage.display_name_with_size();
			this.model_tools.visible = usage.model_obj != null && usage.model_obj.can_call;
			this.model_thinking.visible = usage.model_obj != null && usage.model_obj.is_thinking;
```

### `resources/style.css` — closed model button

**Where:** `.chat-bar-model > button` rules.

#### Replace with

```css
button.chat-bar-model {
	background: none;
	border: none;
	box-shadow: none;
	outline: none;
}

button.chat-bar-model:hover,
button.chat-bar-model:checked,
button.chat-bar-model:active {
	background: none;
	box-shadow: none;
}
```

#### ✔️ Phase 2 — Move the picker into `ModelPopover`

- Add [`libollmchatgtk/ModelPopover.vala`](../../../libollmchatgtk/ModelPopover.vala): `Gtk.Box` that owns the menu button, list, connection combo, and search.
- [`libollmchatgtk/ChatBar.vala`](../../../libollmchatgtk/ChatBar.vala) creates `ModelPopover`, appends it, and forwards `init_models()` and `sync_models()`.
- List the new source in [`libollmchatgtk/meson.build`](../../../libollmchatgtk/meson.build) and [`docs/meson.build`](../../../docs/meson.build).

### LLM

- ℹ️ Settings Models combo is [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala): `config.connections`, `name` expression, `default_index`.
- ℹ️ Android keyboard hold-off matches [`liboccoder/SelectorPull.vala`](../../../liboccoder/SelectorPull.vala).
- ℹ️ Canonical `ninja -C build` may fail on root-owned `build/.ninja_log`; compile in `build-agent-verify` if needed.
- 🚫 Do not keep `Gtk.DropDown` for the chat model list; its popover cannot take this bottom bar.
- 🚫 Do not add an All connections row; the Models page combo is the connection list only.
- ✔️ Phase 1 is in [`libollmchatgtk/ChatBar.vala`](../../../libollmchatgtk/ChatBar.vala) and [`resources/style.css`](../../../resources/style.css).
- ✔️ `ninja -C build-agent-verify ollmapp/ollmchat` rebuilt `libollmchatgtk.so`.
- ✔️ `valac --define=ANDROID` compiled the GTK chat sources, including the Android popover branches.
- ℹ️ Canonical `ninja -C build` failed: Error writing to build log: Permission denied.
- ℹ️ `/usr/bin/ollmchat --debug --debug-critical` is still running, so this session did not launch the rebuilt binary.
- ✔️ Phase 2 moved the picker to [`libollmchatgtk/ModelPopover.vala`](../../../libollmchatgtk/ModelPopover.vala). ChatBar only hosts it.
- ⏳ User GUI verify of desktop focus and Android keyboard behaviour.
- ✅ 2026-12-19: user asked to archive ticked reports out of `docs/bugs/`.
