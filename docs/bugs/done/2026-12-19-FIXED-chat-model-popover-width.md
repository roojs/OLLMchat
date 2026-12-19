# Chat model popover is nearly window-wide and slides off the button

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 The popover width is massively wide now.
- 🔷 If the application is on the right-hand side of the screen, the popover is in the middle.
- 🔷 The popover is like the full width of the screen.

### Success scenario

- Opening the desktop model popover shows a list-width menu above the model button.
- The popover stays attached to the model button when the window is on the right of the screen.
- Connection combo, Search Models, search focus, and picking a model still work.

### Current behavior

- What you said
  - The popover width is massively wide now.
  - With the application on the right-hand side of the screen, the popover is in the middle and like full width of the screen.
- Observable outcome
  - Desktop model popover opens far wider than the model names, connection combo, and search field need.
  - With the window on the right, the popover sits toward the middle of the screen and is not lined up with the model button.

### Codebase observed behavior

- [`libollmchatgtk/ModelPopover.vala`](../../../libollmchatgtk/ModelPopover.vala) on desktop `show` sets the popover minimum width to the window width minus 32.

```vala
				var root = this.get_root();
				if (root != null) {
					this.popup.set_size_request(root.get_width() - 32, -1);
				}
```

- [`libollmchatgtk/ModelPopover.vala`](../../../libollmchatgtk/ModelPopover.vala) already gives the list a `min_content_width` of 280.
- Android skips that size request in the same `show` handler.
- [`docs/bugs/done/2026-11-03-FIXED-tablet-model-dropdown-closes.md`](2026-11-03-FIXED-tablet-model-dropdown-closes.md) kept the desktop full-width request for the old `Gtk.DropDown` and skipped it on Android so the menu would stay open.

### Debugging

#### Current debug output

- `/usr/bin/ollmchat --debug --debug-critical` pid 3870715, window resized to 1200x900 at +500+80, 2026-12-19.
  - Main window `0x3000004` `1200x900+500+80`.
  - Open popover surface `0x300001c` `1092x522+92+363`.
  - Window width minus 32 is 1168. The mapped popover is 1092 wide and starts 408px left of the window.
- Same process, window moved to +700+80.
  - Main window `0x3000004` `1200x900+700+80`.
  - Open popover surface `0x300001c` `1092x522+292+363`.
  - Popover starts 408px left of the window and sits toward the middle of the 1920-wide screen.
- Screenshots
  - `/tmp/ollmchat-popover-width/popover-open.png`
  - `/tmp/ollmchat-popover-width/desktop-popover-open.png`
  - `/tmp/ollmchat-popover-width/desktop-right-open.png`

```text
VIEW 0x300001c Absolute upper-left X:  92 Absolute upper-left Y:  363 Width: 1092 Height: 522
VIEW 0x3000004 Absolute upper-left X:  500 Absolute upper-left Y:  80 Width: 1200 Height: 900
```

```text
VIEW 0x300001c Absolute upper-left X:  292 Absolute upper-left Y:  363 Width: 1092 Height: 522
VIEW 0x3000004 Absolute upper-left X:  700 Absolute upper-left Y:  80 Width: 1200 Height: 900
```

- After apply, `build-agent-verify/ollmchat.bin --debug`, window `1200x900+700+80`.
  - Open popover surface `0x3000014` `572x522+553+363`.
  - Popover is centred on the model button and stays list-width.
  - Screenshot `/tmp/ollmchat-popover-width/verify-desktop-open.png`.

```text
0x3000014 Absolute upper-left X:  553 Absolute upper-left Y:  363 Width: 572 Height: 522
0x3000004 Absolute upper-left X:  700 Absolute upper-left Y:  80 Width: 1200 Height: 900
```

#### Debug code added (remove when complete)

None. Width and position came from X window geometry and screenshots.

### ✔️ Proposed fix

- Drop the desktop `root width - 32` size request.
- Leave the list `min_content_width` of 280 so the popover sizes to the model names, connection combo, and search field.
- Keep search focus on open.
- Android already skips the size request.

### `libollmchatgtk/ModelPopover.vala` — desktop show width

**Where:** desktop branch of `popup.show`, the `root` width request before search focus.

#### Remove

```vala
				var root = this.get_root();
				if (root != null) {
					this.popup.set_size_request(root.get_width() - 32, -1);
				}
```

### LLM

- ℹ️ Related feature log: [`docs/bugs/done/2026-12-19-FIXED-chat-model-popover-search-filter.md`](2026-12-19-FIXED-chat-model-popover-search-filter.md). Phase 1 copied the old DropDown full-width request.
- ℹ️ Tablet close bug: [`docs/bugs/done/2026-11-03-FIXED-tablet-model-dropdown-closes.md`](2026-11-03-FIXED-tablet-model-dropdown-closes.md).
- ✔️ Root cause: desktop `show` forces the popover minimum to window width minus 32. GTK then centres that wide surface on the MenuButton and slides it to stay on screen.
- 🚫 Connection `Gtk.DropDown` natural width is not the cause. The open popover shows a short `Default` combo and a stretched Search Models field.
- 🚫 Long model names are not the cause. The list has a large empty region to the right of the names.
- ✔️ Applied in [`libollmchatgtk/ModelPopover.vala`](../../../libollmchatgtk/ModelPopover.vala): desktop `show` no longer sets `root width - 32`.
- ✔️ `ninja -C build` failed on root-owned `build/` files. Compiled with `ninja -C build-agent-verify`.
- ✔️ After apply, popover measured `572x522` with the window on the right, attached to the model button.
- User’s original `/usr/bin/ollmchat` was gone before verify. Verify ran `build-agent-verify/ollmchat.bin`.
- ⏳ User confirm on device, then archive.
- ✅ 2026-12-19: user asked to archive ticked reports out of `docs/bugs/`.
