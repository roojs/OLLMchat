# File daemon aborts on the append write after the buffer reload

**Status:** ✅

### User decisions required

- None.

### User reported

- 🔷 Did the file server crash? We got loads of disconnect problems.
- 🔷 The file daemon crash is critical.
- 🔷 The crash has gone.
- 🔷 Close up the bug.

### Success scenario

- The same gtktest1 append write completes.
- `ollmfilesd` stays running.
- The client stays connected after `File.rpc_write`.
- Disk keeps the appended file.

### Current behavior

- What you said
  - Add ten lines to the end of this file. Use the write tool.
- Tool calls (18:21 session)
  - `read` — `testingfile.txt`
  - `bash` — `true`
  - `<<write>>` SEARCH/REPLACE with a `20:` line-number prefix
  - `bash` — `tail` and `wc -l`
  - `bash` — `tail -3 testingfile.txt`
  - `read` — `testingfile.txt` find `Pages turn slowly`
  - `<<write>>` SEARCH/REPLACE appending ten lines after the last original line
- Observable outcome
  - The staged paint showed hunk `21–30`.
  - `File.rpc_write` started.
  - The client then logged a disconnect on that write.
  - Disk kept the appended file at 1845 bytes.

### Codebase observed behavior

- [`ollmfilesd/File.vala`](../../../ollmfilesd/File.vala)
  - `realize` writes disk, then reloads the daemon buffer.

```843:845:ollmfilesd/File.vala
			yield this.buffer.write_real(content);
			GLib.debug("realize reload path=%s bytes=%d", this.path, content.length);
			yield this.buffer.read_async();
```

- [`ollmfilesd/DummyFileBuffer.vala`](../../../ollmfilesd/DummyFileBuffer.vala)
  - `read_async` replaces `this.lines` from the new disk text.
  - Replacing `this.lines` frees the previous string array.

```81:89:ollmfilesd/DummyFileBuffer.vala
		public async string read_async() throws Error
		{
			var contents = yield read_async_real();
			GLib.debug("cache reload path=%s cached_lines=%d disk_chars=%d",
				this.file.path,
				this.lines != null ? this.lines.length : 0,
				contents.length);
			this.lines = contents.split("\n");
			return contents;
		}
```

- [`ollmfilesd/DummyFileBuffer.vala`](../../../ollmfilesd/DummyFileBuffer.vala)
  - `apply_edit` stores slice string pointers in `this.lines`, then frees those same strings with the slice arrays.
- [`libocfiles/DummyFileBuffer.vala`](../../../libocfiles/DummyFileBuffer.vala)
  - The client copy rebuilds `this.lines` with `Gee.ArrayList.to_array()`.
- [`ollmfilesd/File.vala`](../../../ollmfilesd/File.vala)
  - Daemon `read` loads disk bytes and does not touch `DummyFileBuffer.lines`.

### Debugging

#### Current debug output

- **Client** — `~/.cache/ollmchat/ollmchat.debug.log`, 2026-12-24 22:12–22:13.

```
22:12:10.562577: file read path=/home/alan/gitlive/gtktest1/testingfile.txt loaded=true chars=1845
22:12:10.641957: pending reload path=/home/alan/gitlive/gtktest1/testingfile.txt chars=1845 lines=30 parts=1 new_start=21 new_end=30
22:12:14.766699: id=10 method=FileDiffPart.apply
22:12:14.950227: review bar visible=true files=0 parts=1 hunks=1
22:12:20.530688: pending reload path=/home/alan/gitlive/gtktest1/testingfile.txt chars=1251 lines=20 parts=0 new_start=0 new_end=0
22:13:19.389293: staged paint path=/home/alan/gitlive/gtktest1/testingfile.txt parts=1 proposal=2 lines=31 new_start=21 new_end=30 line1_add=0 hunk_add=1
22:13:20.629178: id=27 method=File.rpc_write
22:13:20.643346: replied id=27
```

- **Daemon** — `~/.cache/ollmchat/ollmfilesd.debug.log`, same run.

```
22:12:14.767945: part write path=/home/alan/gitlive/gtktest1/testingfile.txt action=-1 start=21 span=10 insert_chars=0 new_start=21 new_end=30 old_start=21 old_end=20
22:12:14.768023: apply_edit path=/home/alan/gitlive/gtktest1/testingfile.txt lines=20
22:12:14.768067: disk write path=/home/alan/gitlive/gtktest1/testingfile.txt bytes=1251
22:13:20.629534: recv id=27 method=File.rpc_write conn=0x643aff9f75d0
22:13:20.630650: disk write path=/home/alan/gitlive/gtktest1/testingfile.txt bytes=1893
22:13:20.634465: realize reload path=/home/alan/gitlive/gtktest1/testingfile.txt bytes=1893
22:13:20.634737: cache reload path=/home/alan/gitlive/gtktest1/testingfile.txt cached_lines=20 disk_chars=1893
```

  - Open still had the 18:21 pending append at 1845 bytes.
  - `FileDiffPart.apply` at 22:12:14 wrote 1251 bytes.
  - The later append `File.rpc_write` replied.
  - `ollmfilesd` PID 236322 stayed running.
  - Disk kept the 1893-byte append.

#### Debug code added (remove when complete)

- [`ollmfilesd/DummyFileBuffer.vala`](../../../ollmfilesd/DummyFileBuffer.vala) `read_async`: `cache reload path=… cached_lines=… disk_chars=…`
- [`ollmfilesd/DummyFileBuffer.vala`](../../../ollmfilesd/DummyFileBuffer.vala) `apply_edit`: `apply_edit path=… lines=…`
- [`ollmfilesd/File.vala`](../../../ollmfilesd/File.vala) `realize`: `realize reload path=… bytes=…`
- [`ollmfilesd/TreeBase.vala`](../../../ollmfilesd/TreeBase.vala) `load_file_content`: `load content path=… chars=…`

### ✔️ Proposed fix

- Root cause
  - At 18:00:48 the 09:15 append was rejected.
  - `apply_edit` left `testingfile.txt` `this.lines` pointing at freed strings.
  - The 18:21 `File.rpc_write` reloaded the buffer and freed that dangling 20-line cache.
- Why this change
  - [`libocfiles/DummyFileBuffer.vala`](../../../libocfiles/DummyFileBuffer.vala) already rebuilds the cache with `Gee.ArrayList.to_array()`, which copies the strings.
- Where
  - [`ollmfilesd/DummyFileBuffer.vala`](../../../ollmfilesd/DummyFileBuffer.vala) `apply_edit`.

#### Remove

```vala
			// Build new lines array efficiently using GLib.Array
			var array = new GLib.Array<string>(false, true, sizeof(string));
			array.append_vals(lines_before, lines_before.length);
			array.append_vals(replacement_lines, replacement_lines.length);
			array.append_vals(lines_after, lines_after.length);
			
			// Take ownership to avoid array copying
			this.lines = (owned) array.data;
```

#### Replace with

```vala
			var edited = new Gee.ArrayList<string>();
			edited.add_all_array(lines_before);
			edited.add_all_array(replacement_lines);
			edited.add_all_array(lines_after);
			this.lines = edited.to_array();
```

### LLM

- ℹ️ Highlight retest that hit this crash is [`docs/bugs/done/2026-12-22-FIXED-review-source-view-missing-green.md`](2026-12-22-FIXED-review-source-view-missing-green.md).
- ℹ️ Reject `apply_edit` use-after-free is [`docs/bugs/2026-12-24-ISSUE-reject-restore-and-unapprove.md`](../2026-12-24-ISSUE-reject-restore-and-unapprove.md).
- ✔️ 18:11–18:21 client log has no `FileDiffPart.apply`. That log starts at 18:11:32.
- ✔️ Daemon PID 155451 started at 18:00:13. Part `184` reject is 18:00:48.
- ✔️ Isolated write with an empty cache survived. Isolated summarize-then-write freed a valid cache and survived.
- ✔️ Isolated reject-then-write reproduced the abort: reject wrote 205 bytes, next write reloaded `cached_lines=20`.
- ✔️ `apply_edit` now rebuilds `this.lines` with `Gee.ArrayList.to_array()`. `ninja -C build` succeeded.
- ✔️ Isolated reject-then-write after that rebuild restored 1251 bytes. The next write reloaded `cached_lines=20` and replied `ok`.
- 🚫 Skip the `read_async` free. That hides the dangling cache.
- ✔️ 18:21 client `File.rpc_write id=41` disconnected. Journal: `munmap_chunk(): invalid pointer`. systemd dumped PID 155451.
- ✔️ Core PID 155451: `read_async` freed a dangling 20-line cache. New `contents` was the 1845-byte append.
- ✔️ Isolated pre-fix reject-then-write aborted after reject wrote 205 bytes and the next write reloaded `cached_lines=20`.
- ✔️ Isolated post-fix reject-then-write restored 1251 bytes. The next write reloaded `cached_lines=20` and replied `ok`.
- ✔️ Live 22:11 install started `/usr/bin/ollmfilesd` PID 236322.
- ✔️ Live 22:12:10 open still showed the 18:21 pending hunk `21–30` at 1845 bytes.
- ✔️ Live 22:12:14 `FileDiffPart.apply` wrote 1251 bytes. History `43374` part `185` is `accepted=-1`.
- ✔️ Chat for the append test started at 22:12:46, after that apply.
- ✔️ Live 22:13 `File.rpc_write id=27` replied. Cache reload was `cached_lines=20` `disk_chars=1893`.
- ✔️ No new `ollmfilesd` coredump after 21:31. PID 236322 was still running at 22:16.
- ℹ️ The 22:12 apply is not a planned reject-restore retest.
- ✔️ User confirmed the crash is done.
- ℹ️ `testingfile.txt` is outside this workspace.
- ⏳ Temporary `GLib.debug` stays until the highlight retest is done.
