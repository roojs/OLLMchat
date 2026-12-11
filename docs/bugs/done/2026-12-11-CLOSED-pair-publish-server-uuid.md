# PairPublish exposes persisted registration UUID as server_uuid

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Argus office registration rebroadcast needs the pairing UUID in `Offering.open` after `PairPublish.start`.
- 🔷 That value is already loaded in `start`; it is not a separate sqlite row.
- 🔷 Expose it under a clear public name on `PairPublish`, not a private `server_id` field.
- 🔷 Call it a UUID, not an id.
- 🔷 Write this as an OLLMchat bug, not prose inside an Argus bug.
- 🔷 I don't know why we would want to keep the on-disk server ID.
- 🔷 There is no reason to support the legacy file. Repair by hand if necessary.

### Success scenario

- After `PairPublish.start`, callers read `pair_publish.server_uuid`.
- It equals the TXT `id` on the `_rpc._tcp` advertisement.
- TXT key stays `id`.
- Desktop file is `server-uuid` under the OLLMchat user data dir.
- `start` does not read or delete `server-id`.
- A desktop that only has `server-id` publishes a new UUID. Repair that pair by hand if it breaks.
- Android and Windows stub `PairPublish` expose `server_uuid` and leave it empty.

### Current behavior

- You asked why the desktop would keep an on-disk file named `server-id`.
- [`libocrpc/Transport/PairPublish.vala`](../../../libocrpc/Transport/PairPublish.vala) keeps the UUID in a private `server_id` field.
- Argus [`server/Offering/Rpc.vala`](../../../../argusrm/server/Offering/Rpc.vala) cannot read it for the office-rebroadcast open reply.

### Codebase observed behavior

- [`libocrpc/Transport/PairPublish.vala`](../../../libocrpc/Transport/PairPublish.vala) declares the value private.

```vala
		private string server_id = "";
```

- Same file, `start` reads and writes `user_data/ollmchat/server-id`.

```vala
			var id_path = GLib.Path.build_filename(id_dir, "server-id");
```

- Same file, `commit` publishes that value as TXT key `id`.

```vala
				this.record.set("id", this.server_id);
```

- [`libocrpc/android/PairPublish.vala`](../../../libocrpc/android/PairPublish.vala) is the Android and Windows stub (`is_android or is_windows` in [`libocrpc/meson.build`](../../../libocrpc/meson.build)). It has `min_port`, `txt`, `failed`, `start`, and `stop`. It has no UUID property. `start` returns false.
- Phone [`libollmchat/Settings/FilesdClient.vala`](../../../libollmchat/Settings/FilesdClient.vala) `server_id` is the UUID saved at pair time. Certificate files live in a directory of that name. That field is not the desktop `server-id` path.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

**Consumer:** Argus [`docs/bugs/2026-12-10-FEATURE-office-controller-registration-broadcast.md`](../../../../argusrm/docs/bugs/2026-12-10-FEATURE-office-controller-registration-broadcast.md) Phase 2 (`rebroadcast_info` uses `net.pair_publish.server_uuid`). Land this OLLMchat change first, or together with that Argus work.

**Why the file stays:** later starts reload `server-uuid` so TXT `id` stays put. `start` does not read `server-id`. A desktop that only has that old file publishes a new UUID. Repair that pair by hand if it breaks.

#### Remove — field declaration at top of [`PairPublish`](../../../libocrpc/Transport/PairPublish.vala)

```vala
		private string server_id = "";
```

#### Replace with

```vala
		/**
		 * Persisted UUID published as TXT ''id'' on ''_rpc._tcp''.
		 *
		 * Loaded in {@link start} from ''server-uuid'' under the
		 * user data directory. Empty until then.
		 */
		public string server_uuid { get; private set; default = ""; }
```

#### Remove — in `start`, load and store of `server-id`

```vala
			var id_path = GLib.Path.build_filename(id_dir, "server-id");
			var id = "";
			try {
				GLib.FileUtils.get_contents(id_path, out id);
			} catch (GLib.Error e) {
				id = "";
			}
			id = id.strip();
			if (!GLib.Uuid.string_is_valid(id)) {
				id = GLib.Uuid.string_random();
				try {
					GLib.FileUtils.set_contents(id_path, id + "\n");
				} catch (GLib.Error e) {
					this.failed();
					return false;
				}
			}
			this.server_id = id;
```

#### Replace with

```vala
			var id_path = GLib.Path.build_filename(id_dir, "server-uuid");
			var id = "";
			try {
				GLib.FileUtils.get_contents(id_path, out id);
			} catch (GLib.Error e) {
				id = "";
			}
			id = id.strip();
			if (!GLib.Uuid.string_is_valid(id)) {
				id = GLib.Uuid.string_random();
				try {
					GLib.FileUtils.set_contents(id_path, id + "\n");
				} catch (GLib.Error e) {
					this.failed();
					return false;
				}
			}
			this.server_uuid = id;
```

#### Remove — class overview sentence in the same file

```vala
	 * in ''.local''. The id is created once and kept in the user data
	 * directory. {@link stop} withdraws the records.
```

#### Replace with

```vala
	 * in ''.local''. The UUID is created once and kept as
	 * ''server-uuid'' under the user data directory.
	 * {@link stop} withdraws the records.
```

#### Remove — in `commit`, TXT `id` line

```vala
				this.record.set("id", this.server_id);
```

#### Replace with

```vala
				this.record.set("id", this.server_uuid);
```

#### Add — [`libocrpc/android/PairPublish.vala`](../../../libocrpc/android/PairPublish.vala), directly after `min_port`

```vala
		/**
		 * Matches the desktop property. This stub does not load
		 * or publish a UUID. Stays empty.
		 */
		public string server_uuid { get; private set; default = ""; }
```

### LLM

- ℹ️ The earlier “keep the file name `server-id`” bullet was agent-written when this report was split out of the Argus office-rebroadcast bug. You did not ask for that. You had already said to call it a UUID.
- ✔️ 2026-12-11: no legacy read or delete of `server-id`. Repair a broken pair by hand if a desktop still has only that file and publishes a new UUID.
- 🚫 Do not read or delete `server-id` from `start`.
- ℹ️ Only [`PairPublish.start`](../../../libocrpc/Transport/PairPublish.vala) reads the desktop file. See [`docs/bugs/done/2026-10-06-CLOSED-certificate-not-registered.md`](2026-10-06-CLOSED-certificate-not-registered.md): the phone keeps PEMs in `{user_data}/ollmchat/{uuid}/`.
- 🚫 Do not rename phone [`FilesdClient.server_id`](../../../libollmchat/Settings/FilesdClient.vala) or the phone config key `server-id`. That is the saved UUID, not this path.
- 🚫 Do not rename Argus `Register.server_id`. That is the browse TXT UUID on agents, and a separate Argus cleanup.
- ℹ️ TXT key stays `id`. No RPC wire change.
- ✔️ 2026-12-11: applied on approval. Desktop [`PairPublish`](../../../libocrpc/Transport/PairPublish.vala) exposes `server_uuid` and reads `server-uuid`. Android/Windows stub exposes the same property and leaves it empty. `ninja -C build libocrpc/libocrpc.so` linked.
- ✅ 2026-12-11: user closed the report. File moved here.
