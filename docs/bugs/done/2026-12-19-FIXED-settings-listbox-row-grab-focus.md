# Settings rows in a Gtk.Box abort on grab_focus after a successful connection add

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 After OpenRouter add printed `Connection verified, found 448 models`, the app aborted.
- 🔷 The critical was `gtk_list_box_row_grab_focus: assertion 'box != NULL' failed`.
- 🔷 gdb showed the abort in `ApplicationInterface.vala:208` from `--debug-critical`.
- 🔷 Close up the bug.

### Success scenario

- Adding `https://openrouter.ai/api` still lists models and leaves the app running under `--debug --debug-critical`.
- Switching Settings to Models or Skills, and clicking a Models section header or a Skills row, does not abort.
- Connection expanders still expand, and Name / URL / API Key entries still take focus.

### Current behavior

- What you said
  - After the OpenRouter verify log, gdb hit `gtk_list_box_row_grab_focus: assertion 'box != NULL' failed`.
- Observable outcome
  - `/usr/bin/ollmchat --debug --debug-critical` aborted with `SIGABRT`.
  - Config already contains `https://openrouter.ai/api` from that add.

### Codebase observed behavior

- [`ollmapp/SettingsDialog/ConnectionsPage.vala`](../../../ollmapp/SettingsDialog/ConnectionsPage.vala) builds `boxed_list` as a `Gtk.ListBox` with `selection_mode = NONE` and appends `Adw.ExpanderRow` widgets.

```vala
			this.boxed_list = new Gtk.ListBox() {
				selection_mode = Gtk.SelectionMode.NONE
			};
			this.group.add(this.boxed_list);
```

- [`ollmapp/SettingsDialog/ModelsPage.vala`](../../../ollmapp/SettingsDialog/ModelsPage.vala) appends `Adw.PreferencesRow` section headers and `ModelRow` expanders to a `Gtk.ListBox`.
- [`ollmapp/SettingsDialog/ToolsPage.vala`](../../../ollmapp/SettingsDialog/ToolsPage.vala) appends `Rows.Tool` expanders to a `Gtk.ListBox`.
- [`ollmapp/SettingsDialog/SkillsPage.vala`](../../../ollmapp/SettingsDialog/SkillsPage.vala) appends `Adw.ActionRow` skill rows to a `Gtk.ListBox`.
- `Adw.PreferencesRow`, `Adw.ActionRow`, and `Adw.ExpanderRow` are `Gtk.ListBoxRow` subclasses.
- GTK `gtk_list_box_row_grab_focus()` requires the row parent to be a `Gtk.ListBox`.
- [`libollmchat/ApplicationInterface.vala`](../../../libollmchat/ApplicationInterface.vala) turns that GTK critical into `GLib.error` when `--debug-critical` is set.
- [`ollmapp/SettingsDialog/MainDialog.vala`](../../../ollmapp/SettingsDialog/MainDialog.vala) adds the Models page to the view stack first.
- `ModelsPage.show_loading()` unparents `loading_box` and removes the wrapper `Gtk.ListBoxRow` that `Gtk.ListBox.append()` created for that non-row child.

### Debugging

#### Current debug output

- User gdb session, `/usr/bin/ollmchat --debug --debug-critical`, 2026-12-19 16:24:45–16:24:57
  - ```
    16:24:45.395332: G_LOG_LEVEL_DEBUG :  : Connection.vala:235: Connection https://openrouter.ai/api: version probe failed (Not Found), not Ollama-native
    16:24:45.395424: G_LOG_LEVEL_DEBUG :  : Base.vala:107: Request URL: https://openrouter.ai/api/v1/models
    16:24:46.172216: G_LOG_LEVEL_DEBUG :  : ConnectionAdd.vala:251: Connection verified, found 448 models
    16:24:57.987073: G_LOG_LEVEL_CRITICAL : Gtk : gtk_list_box_row_grab_focus: assertion 'box != NULL' failed
    ** (process:3825290): ERROR (recursed) **: ApplicationInterface.vala:208: Critical warning: [Gtk] gtk_list_box_row_grab_focus: assertion 'box != NULL' failed
    ```
  - Add succeeded, then the ListBoxRow focus assertion aborted the process.
- Isolated GTK repro, 2026-12-19 17:31–17:32, `Adw.PreferencesRow` in a `Gtk.Box`
  - ```
    (python3:3853114): Gtk-CRITICAL **: 17:31:11.628: gtk_list_box_row_grab_focus: assertion 'box != NULL' failed
    ```
  - Clicking that row emits the same critical as the gdb session.
- Isolated GTK repro, 2026-12-19 17:32:27, window whose only child is `Adw.PreferencesRow` in a `Gtk.Box`
  - ```
    (python3:3853445): Gtk-CRITICAL **: 17:32:27.162: gtk_list_box_row_grab_focus: assertion 'box != NULL' failed
    ```
  - Presenting that window focuses the row and hits the same assertion.
- Isolated GTK repro, 2026-12-19 17:32:28, `Adw.ViewStack` switch onto a page whose child is `Adw.PreferencesRow` in a `Gtk.Box`
  - ```
    (python3:3853460): Gtk-CRITICAL **: 17:32:28.332: gtk_list_box_row_grab_focus: assertion 'box != NULL' failed
    (python3:3853460): Gtk-CRITICAL **: 17:32:28.334: gtk_list_box_row_grab_focus: assertion 'box != NULL' failed
    ```
  - Showing that page focuses the header row and hits the same assertion.
- Isolated GTK repro, 2026-12-19 17:32:46, `Adw.ViewStack` switch onto a page whose child is `Adw.ActionRow` in a `Gtk.Box`
  - ```
    (python3:3853885): Gtk-CRITICAL **: 17:32:46.961: gtk_list_box_row_grab_focus: assertion 'box != NULL' failed
    ```
  - Skills-style `ActionRow` in a Box fails the same way.
- Isolated GTK repro, 2026-12-19 17:32, `Adw.ViewStack` switch onto a page whose child is `Adw.ExpanderRow` in a `Gtk.Box`
  - No `gtk_list_box_row_grab_focus` critical.
  - Expander focus is forwarded to the inner header `ActionRow`, whose parent is the expander’s own `Gtk.ListBox`.
- Isolated GTK verify, 2026-12-19 17:42, `G_DEBUG=fatal-criticals`, `Adw.PreferencesGroup.add()` of a `Gtk.ListBox` holding `PreferencesRow`, `ActionRow`, and `ExpanderRow`
  - ```
    parents ListBox ListBox ListBox
    done group-focus
    done stack-switch
    loading parent ListBoxRow
    done loading
    ALL_OK
    ```
  - Focus, ViewStack switch, and the loading-box wrap cycle emitted no `gtk_list_box_row_grab_focus` critical.

#### Debug code added (remove when complete)

None.

### Proposed fix

#### ✅ Parent settings rows to `Gtk.ListBox`

- Root cause: `Gtk.ListBoxRow` widgets are children of `Gtk.Box`. Focus then calls `gtk_list_box_row_grab_focus()` with no list parent.
- Keep the current `boxed_list` field name and `Adw.PreferencesGroup.add()` placement.
- Set `selection_mode` to `NONE`, matching `Adw.PreferencesGroup`’s internal list.
- `Gtk.ListBox` has `append` / `remove` / `insert`. Replace `insert_child_after` and `reorder_child_after`.
- `Gtk.ListBox.append()` wraps a non-row child in a `Gtk.ListBoxRow`. `ModelsPage.show_loading()` must unparent `loading_box` and remove that wrapper row.

### `ollmapp/SettingsDialog/ConnectionsPage.vala` — `boxed_list` type and constructor

**Where:** field `boxed_list`, then the constructor assignment that currently builds a `Gtk.Box`.

#### Remove

```vala
		private Gtk.Box boxed_list;
```

```vala
			// Create boxed list for connections (using Box instead of ListBox to avoid hover styles)
			this.boxed_list = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
			this.group.add(this.boxed_list);
```

#### Replace with

```vala
		private Gtk.ListBox boxed_list;
```

```vala
			this.boxed_list = new Gtk.ListBox() {
				selection_mode = Gtk.SelectionMode.NONE
			};
			this.group.add(this.boxed_list);
```

### `ollmapp/SettingsDialog/ConnectionsPage.vala` — `render_file_connection()` insert

**Where:** the `insert_after` block at the end of `render_file_connection()`.

#### Remove

```vala
			if (insert_after != null) {
				this.boxed_list.insert_child_after(
					this.file_connection_row.expander, insert_after);
				return;
			}
```

#### Replace with

```vala
			if (insert_after != null) {
				var pos = 0;
				var child = this.boxed_list.get_first_child();
				while (child != null && child != insert_after) {
					pos++;
					child = child.get_next_sibling();
				}
				this.boxed_list.insert(this.file_connection_row.expander, pos + 1);
				return;
			}
```

### `ollmapp/SettingsDialog/ModelsPage.vala` — `boxed_list` type, constructor, and reorder

**Where:** field `boxed_list`, constructor assignment, and the reorder loop in `update_models_from_connection_models()`.

#### Remove

```vala
		private Gtk.Box boxed_list;
```

```vala
			this.boxed_list = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
			this.group.add(this.boxed_list);
```

```vala
				if (row.get_prev_sibling() != prev) {
					this.boxed_list.reorder_child_after(row, prev);
				}
```

#### Replace with

```vala
		private Gtk.ListBox boxed_list;
```

```vala
			this.boxed_list = new Gtk.ListBox() {
				selection_mode = Gtk.SelectionMode.NONE
			};
			this.group.add(this.boxed_list);
```

```vala
				if (row.get_prev_sibling() != prev) {
					this.boxed_list.remove(row);
					var pos = 0;
					var child = this.boxed_list.get_first_child();
					while (child != null && child != prev) {
						pos++;
						child = child.get_next_sibling();
					}
					this.boxed_list.insert(row, pos + 1);
				}
```

### `ollmapp/SettingsDialog/ModelsPage.vala` — `show_loading()` remove wrapped loading box

**Where:** the hide branch that currently calls `this.boxed_list.remove(this.loading_box)`.

#### Remove

```vala
			if (this.loading_box.get_parent() != null) {
				this.boxed_list.remove(this.loading_box);
			}
```

#### Replace with

```vala
			if (this.loading_box.get_parent() != null) {
				var wrapper = this.loading_box.get_parent();
				this.loading_box.unparent();
				this.boxed_list.remove(wrapper);
			}
```

### `ollmapp/SettingsDialog/ToolsPage.vala` — `boxed_list` type and constructor

**Where:** field `boxed_list` and the constructor assignment.

#### Remove

```vala
		private Gtk.Box boxed_list;
```

```vala
			// Create boxed list for tools (using Box instead of ListBox to avoid hover styles)
			this.boxed_list = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
			this.group.add(this.boxed_list);
```

#### Replace with

```vala
		private Gtk.ListBox boxed_list;
```

```vala
			this.boxed_list = new Gtk.ListBox() {
				selection_mode = Gtk.SelectionMode.NONE
			};
			this.group.add(this.boxed_list);
```

### `ollmapp/SettingsDialog/SkillsPage.vala` — `boxed_list` type and constructor

**Where:** field `boxed_list` and the constructor assignment.

#### Remove

```vala
		private Gtk.Box boxed_list;
```

```vala
			this.boxed_list = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
			this.group.add(this.boxed_list);
```

#### Replace with

```vala
		private Gtk.ListBox boxed_list;
```

```vala
			this.boxed_list = new Gtk.ListBox() {
				selection_mode = Gtk.SelectionMode.NONE
			};
			this.group.add(this.boxed_list);
```

### LLM

- ℹ️ Prior URL/toast report is still ✔️ at [`docs/bugs/done/2026-12-19-FIXED-ollama-api-url-and-empty-verify-toast.md`](2026-12-19-FIXED-ollama-api-url-and-empty-verify-toast.md).
- ℹ️ Android `MainDialog` uses the same `ConnectionsPage`, `ModelsPage`, and `ToolsPage`.
- ℹ️ [`docs/bugs/done/2026-09-19-FIXED-fileserver-port-not-sensitive.md`](2026-09-19-FIXED-fileserver-port-not-sensitive.md) removed `can_focus = false` from LLM expanders so suffix entries could take focus.
- ℹ️ `FileConnectionRow` and `ApprovedClientRow` still set `can_focus = false`.
- 🚫 Do not restore `can_focus = false` on LLM / File Server / Tools / Models expanders as the fix.
- 🚫 Do not swallow the GTK critical in `ApplicationInterface.debug_log`.
- 💩 ListBox rows may show the default Adwaita hover style that the Box was avoiding.
- ✔️ The ListBox parentage change is in the four Settings pages. `ninja -C build-agent-verify ollmapp/ollmchat` succeeded.
- ℹ️ `ninja -C build` still fails: meson regenerate cannot write root-owned `build/meson-private/cmake_girepository-2.0/CMakeCache.txt`, and `build/.ninja_log` is root-owned.
- ✅ User asked to close this report. The fix was one change; the earlier Phase 1 heading was unnecessary.
