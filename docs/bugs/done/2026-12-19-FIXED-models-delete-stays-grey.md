# Deleted models stay grey in Settings and never leave the list

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Selected a few models on the Default Ollama connection in the Models dialogue and deleted them.
- 🔷 The rows turned grey and stayed grey instead of disappearing after the delete reply.
- 🔷 Asked whether the delete reply is honoured.
- 🔷 Do not overload getters and setters for this change.
- 🔷 Apply coding standards: do not put one argument per line on the `items_changed.connect` call.
- 🔷 After the list-sync fix, removing a model crashes the app.
- 🔷 Close this up. It seems to work fine.

### Success scenario

- Confirming delete greys the row while the request is in flight.
- After a successful delete, that row leaves the Models list without pressing Refresh.
- The app stays running after that delete.
- A failed delete shows the error dialog and the row becomes usable again.
- Pull completion still adds the new model to the same list.

### Current behavior

- What you said
  - Deleted a few models from the Default connection in Settings → Models.
  - Those rows turned grey and did not disappear.
  - Asked whether the client honours the delete reply.
  - After the list-sync fix, removing a model crashes.
- Observable outcome
  - First repro: debug log showed four `DELETE` requests, each followed by a model-list refresh, and the rows stayed grey.
  - After the `items_changed` connect landed, a Default-connection delete logged `https://ollama.roojs.com/api/delete`, then model-list refresh, then `scroll_to`, then `SIGSEGV` in `gtk_widget_get_visible`.

### Codebase observed behavior

- [`ollmapp/SettingsDialog/ModelRow.vala`](../../../ollmapp/SettingsDialog/ModelRow.vala) greys the row, waits for `Call.Delete.exec_delete()`, then refreshes `models_page.connection_models`. Success leaves the row insensitive. Failure sets `sensitive = true` and shows **Delete failed**.

```vala
			this.expanded = false;
			this.sensitive = false;
			try {
				var delete_call = new OLLMchat.Call.Delete(this.connection, this.model.name);
				yield delete_call.exec_delete();
				yield this.models_page.connection_models.refresh();
			} catch (GLib.Error e) {
				this.sensitive = true;
```

- [`libollmchat/Call/Delete.vala`](../../../libollmchat/Call/Delete.vala) sends `DELETE` `/api/delete` with body `{"name":"<model>"}` and waits for `send_request()`.
- [`libollmchat/Call/Base.vala`](../../../libollmchat/Call/Base.vala) throws on any status other than 200, so a failed reply does not continue into refresh.
- [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala) builds its own `ConnectionModels`. `render_models()` connects `items_changed` once, then refreshes and syncs the UI.

```vala
		public async void render_models()
		{
			if (this.store_changed_id == 0) {
				this.store_changed_id = this.connection_models.items_changed.connect(
					(model, position, removed, added) => {
						this.sync_ui_from_store.begin();
					});
			}
```

- [`ollmapp/SettingsDialog/MainDialog.vala`](../../../ollmapp/SettingsDialog/MainDialog.vala) later replaces that store with `history_manager.connection_models` and calls `render_models()`, so the handler is attached to the shared store.

```vala
			if (this.parent.history_manager != null) {
				this.models_page.connection_models =
					this.parent.history_manager.connection_models;
				this.models_page.render_models.begin();
			}
```

- [`ollmapp/android/MainDialog.vala`](../../../ollmapp/android/MainDialog.vala) does the same replacement.
- [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala) parents rows on a `Gtk.ListBox`. `ModelRow` is an `Adw.ExpanderRow`, which is a `Gtk.ListBoxRow`.
- The same file drops a deleted model row with `this.boxed_list.remove(row)`, then drops the `model_rows` map entry. Reorder of remaining rows uses the same `Gtk.ListBox.remove` call.

```vala
			foreach (var key in keys_to_remove) {
				var row = this.model_rows.get(key);
				this.boxed_list.remove(row);
				this.model_rows.unset(key);
			}
```

- [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala) `cleanup_removed_models()` drops a section header with `this.boxed_list.remove(header)`. `Adw.PreferencesRow` is also a `Gtk.ListBoxRow`.
- [`ollmapp/SettingsDialog/ConnectionsPage.vala`](../../../ollmapp/SettingsDialog/ConnectionsPage.vala) removes approved-client rows with `this.boxed_list.remove(row)`.

### Debugging

#### Current debug output

- `~/.cache/ollmchat/ollmchat.debug.log`, desktop `--debug`, 2026-12-19 18:17:25–18:17:51. The file was later overwritten by an 18:23 restart; this excerpt is from the earlier read.
  - ```
    18:17:25.954645: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://ollama.roojs.com/api/delete
    18:17:26.669801: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: http://localhost:11434/v1/models
    18:17:26.671185: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://ollama.roojs.com/v1/models
    18:17:26.962861: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://openrouter.ai/api/v1/models
    18:17:31.911498: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://ollama.roojs.com/api/delete
    18:17:32.647127: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: http://localhost:11434/v1/models
    18:17:32.648729: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://ollama.roojs.com/v1/models
    18:17:32.837048: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://openrouter.ai/api/v1/models
    18:17:36.630951: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://ollama.roojs.com/api/delete
    18:17:37.288651: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: http://localhost:11434/v1/models
    18:17:37.289710: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://ollama.roojs.com/v1/models
    18:17:37.706017: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://openrouter.ai/api/v1/models
    18:17:51.106229: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://ollama.roojs.com/api/delete
    18:17:51.653141: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: http://localhost:11434/v1/models
    18:17:51.654686: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://ollama.roojs.com/v1/models
    18:17:51.893452: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://openrouter.ai/api/v1/models
    ```
  - Each delete is followed by the model-list refresh that `confirm_and_delete()` runs only after `exec_delete()` returns.

- Isolated `Call.Delete` against the same Default connection, fake name `ollmchat-delete-probe-does-not-exist`
  - Request body `{"name":"ollmchat-delete-probe-does-not-exist"}`.
  - URL `https://ollama.roojs.com/api/delete`.
  - Client error `model 'ollmchat-delete-probe-does-not-exist' not found`.
  - Direct `DELETE` of that fake name returns HTTP 404. Empty body returns 400 `missing request body`. `{"name":…}` and `{"model":…}` are both accepted.

- `build/ollmapp/ollmchat-cli --list-models` after the four deletes
  - Default connection visible rows: 30.

- `~/.cache/ollmchat/ollmchat.debug.log`, `build/ollmapp/ollmchat --debug`, 2026-12-19 18:41:48–18:42:00
  - ```
    18:41:48.570239: G_LOG_LEVEL_DEBUG : ModelsPage.vala:522: scroll_to: y_viewport=247 y_content=436 target=416 -> value=416
    18:41:48.634282: G_LOG_LEVEL_DEBUG : ModelsPage.vala:522: scroll_to: y_viewport=20 y_content=436 target=416 -> value=416
    18:41:48.849680: G_LOG_LEVEL_DEBUG : ModelsPage.vala:522: scroll_to: y_viewport=20 y_content=436 target=416 -> value=416
    18:41:53.675675: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://ollama.roojs.com/api/delete
    18:41:54.372572: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: http://localhost:11434/v1/models
    18:41:54.373776: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://ollama.roojs.com/v1/models
    18:41:54.755270: G_LOG_LEVEL_DEBUG : Base.vala:107: Request URL: https://openrouter.ai/api/v1/models
    18:42:00.739134: G_LOG_LEVEL_DEBUG : ModelsPage.vala:522: scroll_to: y_viewport=171 y_content=383 target=363 -> value=363
    ```
  - Delete and refresh ran. Content height then dropped from 436 to 383, so the list had already relaid out. The next layout pass crashed.

- User gdb session, same run, after that last `scroll_to`
  - ```
    Thread 1 "ollmchat" received signal SIGSEGV, Segmentation fault.
    0x00007ffff72eecf5 in gtk_widget_get_visible () from /lib/x86_64-linux-gnu/libgtk-4.so.1
    (gdb) bt
    #0  0x00007ffff72eecf5 in gtk_widget_get_visible () at /lib/x86_64-linux-gnu/libgtk-4.so.1
    #4  0x00007ffff71bbfe0 in gtk_layout_manager_measure () at /lib/x86_64-linux-gnu/libgtk-4.so.1
    #36 0x00007ffff72f36ef in gtk_widget_allocate () at /lib/x86_64-linux-gnu/libgtk-4.so.1
    #55 0x000055555556fa87 in oll_mapp_main (args=0x7fffffffdc68, args_length1=3) at ../ollmapp/Application.vala:150
    ```
  - Crash is in GTK measure/allocate, not in the delete HTTP call.

- Isolated GTK repro, 2026-12-19 18:44, `Gtk.ListBox` of `Adw.ExpanderRow` children, `G_DEBUG=fatal-warnings`
  - `row.unparent()` then drop the Python ref: layout finished, then `win.destroy()` aborted in `gtk_list_box_remove_all` → `gtk_list_box_remove` → `g_object_ref` assertion `G_IS_OBJECT`.
  - Same sequence with `lst.remove(row)`: destroy survived, exit 0.
  - `gtk_list_box_measure_width_for_height` walks `box->children` and calls `gtk_widget_get_visible` on each sequence row.

#### Debug code added (remove when complete)

None.

### Proposed fix

### ✅ `ollmapp/SettingsDialog/ModelsPage.vala` — connect `items_changed` after the shared store is assigned

**Why:** [`ollmapp/Window.vala`](../../../ollmapp/Window.vala) builds Settings before `history_manager` exists, so [`ollmapp/SettingsDialog/MainDialog.vala`](../../../ollmapp/SettingsDialog/MainDialog.vala) later replaces `connection_models`. The constructor connected `items_changed` on the private store, then the swap left that handler behind. Delete refreshed the shared store and the grey row never left.

**Where:** Keep `connection_models` as `{ get; set; }`. Drop the constructor `items_changed.connect`. Connect once at the start of `render_models()`, which [`MainDialog.show_dialog`](../../../ollmapp/SettingsDialog/MainDialog.vala) already calls after assigning `history_manager.connection_models`. Same path on Android.

**Depends on:** none.

#### Remove

```vala
			this.connection_models.items_changed.connect((
				model,
				position,
				removed,
				added
			) => {
				this.sync_ui_from_store.begin();
			});

```

#### Add

Place the handler id with the other ModelsPage fields, after `private AddModelDialog? add_model_dialog = null;`.

```vala
		private ulong store_changed_id = 0;
```

#### Add

At the start of `render_models()`, before `if (this.is_rendering)`.

```vala
			if (this.store_changed_id == 0) {
				this.store_changed_id = this.connection_models.items_changed.connect(
					(model, position, removed, added) => {
						this.sync_ui_from_store.begin();
					});
			}
```

### ✅ `ollmapp/SettingsDialog/ModelsPage.vala` — remove deleted `Gtk.ListBox` rows with `boxed_list.remove`

**Why:** `boxed_list` is a `Gtk.ListBox`. `ModelRow` and the section header are `Gtk.ListBoxRow` children. `gtk_widget_unparent()` detaches the widget and can drop the last ref, but `Gtk.ListBox` keeps that row in `box->children`. The next measure walks that sequence and calls `gtk_widget_get_visible` on the stale row. `gtk_list_box_remove()` unparents and removes the sequence entry. The reorder loop in the same method already uses `this.boxed_list.remove(row)`.

**Where:** `update_models_from_connection_models()` delete loop, and `cleanup_removed_models()` header loop.

**Depends on:** the `items_changed` connect above, which is what now runs this removal after delete.

#### Replace with

In `update_models_from_connection_models()`, the `keys_to_remove` loop.

```vala
			foreach (var key in keys_to_remove) {
				var row = this.model_rows.get(key);
				this.boxed_list.remove(row);
				this.model_rows.unset(key);
			}
```

#### Replace with

In `cleanup_removed_models()`, the `headers_to_remove` loop.

```vala
			foreach (var key in headers_to_remove) {
				var header = this.section_headers.get(key);
				this.boxed_list.remove(header);
				this.section_headers.unset(key);
			}
```

### LLM

- ℹ️ Earlier CLI count: [`docs/bugs/done/2026-12-19-FIXED-models-page-connection-filter.md`](2026-12-19-FIXED-models-page-connection-filter.md) recorded 34 visible Default models today.
- ✔️ Delete client honours the reply: non-200 throws; 200 continues to `refresh()`. The 18:17 log shows that refresh after each delete.
- ✔️ Server honoured the four deletes: visible Default count 34 → 30.
- ✔️ First root cause: `MainDialog.show_dialog()` swaps `ModelsPage.connection_models` after the constructor connected `items_changed` on the discarded instance. `confirm_and_delete()` refreshes the replacement store and leaves the row grey, waiting for a UI sync that never runs.
- 🚫 Do not re-enable the row on the success path as the fix. The row should leave the list.
- 🚫 Do not change the delete request body. The live server accepts `name`, and the probe round-trip works.
- 🚫 Do not replace the auto `connection_models` property with a custom getter/setter. User rejected that shape.
- ✔️ Product-code edit was reverted after the user asked for report and proposal first.
- ℹ️ Settings is constructed in `Window` before `history_manager` exists, which is why `show_dialog()` swaps the store later.
- ✔️ **Proposed fix** `connect` call now keeps lambda parameters grouped, per `line-length-breaking`.
- ✔️ User approved the delayed `items_changed` connect. Applied in [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala).
- ✔️ `ninja -C build ollmapp/ollmchat` linked `build/ollmapp/ollmchat` after that apply.
- ℹ️ Full `ninja -C build` then failed on unrelated `tests/review-flow-test.vala`: `Gtk.TextBuffer` has no `forward_search`.
- ✔️ Device verify of the connect: delete now reaches row removal. The grey-row stall is gone. The process then `SIGSEGV`s.
- ✔️ Crash root cause: `update_models_from_connection_models()` still calls `row.unparent()` from the old `Gtk.Box` parent. After [`docs/bugs/done/2026-12-19-FIXED-settings-listbox-row-grab-focus.md`](2026-12-19-FIXED-settings-listbox-row-grab-focus.md), `boxed_list` is a `Gtk.ListBox`. Unparent leaves the row in `Gtk.ListBox`’s private sequence. Isolated repro: `unparent` then destroy hits `gtk_list_box_remove` / `g_object_ref`; `lst.remove` survives.
- ✔️ `scroll_to` at 18:42:00 is a later layout trigger, not the fault. `ModelRow` expand/collapse tick callbacks call it.
- 🚫 Do not keep `unparent()` and add a null check around measure. The row must leave the `Gtk.ListBox` through `gtk_list_box_remove`.
- ℹ️ [`ollmapp/SettingsDialog/ConnectionsPage.vala`](../../../ollmapp/SettingsDialog/ConnectionsPage.vala) still `unparent()`s connection expanders. That is a separate path from this Models delete crash.
- ℹ️ `show_loading()` still unparents `loading_box` and then `boxed_list.remove(wrapper)`, because `Gtk.ListBox.append()` wraps that non-row child. Leave that path.
- ✔️ Applied `boxed_list.remove` for deleted model rows and removed section headers. Existing in-tree pattern: the reorder loop in the same method, and `ConnectionsPage` approved-row removal.
- ✔️ `ninja -C build ollmapp/ollmchat` linked after that apply.
- ✔️ Isolated GTK verify: `lst.remove` of an `Adw.ExpanderRow`, reorder, filter, layout, and destroy survived with `G_DEBUG=fatal-warnings`.
- ✅ User confirmed the whole fix: successful Models delete removes the row and the app stays running.
- Coding slugs for the apply: `temporary-variables`, `this-prefix`, `reducing-nesting`, `switch-case`, `defensive-code-null-checks`, `method-names-new-methods`, `line-length-breaking`, `brace-placement`, `signal-handlers-construct`, `property-initialization`, `gee-hashmap-access`, `gee-arraylist-access`, `agent-compliance-gate`.
