# Model remove still uses a click plus a confirmation warning

**Status:** ✔️

### User decisions required

None.

### User reported

- 🔷 Change the model remove button into a long press button.
- 🔷 Get rid of the secondary warning.

### Success scenario

- Expanding an Ollama model shows **Remove model from server** as a hold button.
- A short click does not delete the model and toasts that the button must be held.
- Holding the button for the full hold time deletes the model from the server.
- The Delete Model confirmation dialog does not appear.
- A failed delete still shows the Delete failed dialog.
- Expanding a non-Ollama model still hides **Remove model from server**.

### Current behavior

- What you said
  - Change the model remove button into a long press button.
  - Get rid of the secondary warning.
- Observable product outcome
  - Expanding an Ollama model shows a destructive **Remove model from server** button.
  - A click opens **Delete Model?** with a long warning body.
  - Delete runs only after the dialog’s Delete response.

### Codebase observed behavior

- [`ollmapp/SettingsDialog/ModelRow.vala`](../../ollmapp/SettingsDialog/ModelRow.vala) adds a labelled destructive `Gtk.Button` on Ollama rows.
  ```vala
  var remove_btn = new Gtk.Button.with_label("Remove model from server") {
      css_classes = { "destructive-action" },
      vexpand = false,
      valign = Gtk.Align.CENTER
  };
  ```
- The same file’s `confirm_and_delete()` shows `Adw.AlertDialog("Delete Model?", message)` before `Call.Delete`.
- [`liboccoder/HoldButton.vala`](../../liboccoder/HoldButton.vala) is the existing hold control. Review bar Accept All / Reject All use it: short click toasts, `confirmed` runs the action.
- [`ollmapp/SettingsDialog/ModelsPage.vala`](../../ollmapp/SettingsDialog/ModelsPage.vala) has no toast overlay. [`ollmapp/SettingsDialog/ConnectionsPage.vala`](../../ollmapp/SettingsDialog/ConnectionsPage.vala) wraps its scrolled list in `Adw.ToastOverlay`.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

Reuse `OLLMcoder.HoldButton` on the model row. A full hold deletes. Drop the confirmation dialog. Keep the delete-failed dialog.

### ✔️ Phase 1 — Hold button and drop confirmation

#### Replace with — `ollmapp/SettingsDialog/ModelRow.vala` remove control

```vala
			var remove_btn = new OLLMcoder.HoldButton() {
				label = "Remove model from server",
				vexpand = false,
				valign = Gtk.Align.CENTER
			};
			var remove_row = new Adw.ActionRow();
			remove_row.add_suffix(remove_btn);
			this.add_row(remove_row);

			remove_btn.short_click.connect(() => {
				this.models_page.toast_overlay.add_toast(
					new Adw.Toast("Hold to remove model from server"));
			});
			remove_btn.confirmed.connect(() => {
				this.confirm_and_delete.begin();
			});
```

#### Replace with — `confirm_and_delete()` start

```vala
		private async void confirm_and_delete()
		{
			this.expanded = false;
			this.sensitive = false;
```

#### Add — `ollmapp/SettingsDialog/ModelsPage.vala` toast overlay

Same wrap as Connections: `toast_overlay` around `scrolled_window`.

### LLM

- ℹ️ HoldButton default duration is 2000 ms. Review bar uses that default.
- ℹ️ `scroll_to()` walks to `scrolled_window.get_child()`, so wrapping the scrolled window in a toast overlay does not change that walk.
- ℹ️ Delete-failed dialog stays. It is an error, not the confirmation warning.
- ℹ️ Changelog: add a Changed bullet under `## [1.4.28] - Unreleased`.
- ✔️ 2026-12-23 — ModelRow uses `OLLMcoder.HoldButton`. Short click toasts. Full hold deletes with no confirmation dialog. ModelsPage wraps the list in a toast overlay.
- ⏳ `ninja -C build` could not write `build/.ninja_log` because that file is owned by root. Rebuild after the tree is writable.
