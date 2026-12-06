# Pair publish cannot add TXT fields besides id

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Create a bug report for `PairPublish` in OLLMchat.
- 🔷 Add a generic way to publish extra TXT fields.
- 🔷 Do not add a variable for one caller's feature.

### Success scenario

- A caller can store TXT pairs on the publish object before `start`.
- Those pairs are on the `_rpc._tcp` TXT record with `id`.
- `id` is still this server's id, even if a caller supplies `id` or another casing of that key.
- A publish with no extra pairs is unchanged.
- The stub shared by Android and Windows exposes the same property and still does not publish.

### Current behavior

- What you said
  - `PairPublish` needs a generic TXT addition.
  - A flag for one product feature is the wrong shape.
- Observable
  - The only TXT key a caller can get is `id`.
  - The service record that holds TXT is private.

### Codebase observed behavior

- [`libocrpc/Transport/PairPublish.vala`](../../../libocrpc/Transport/PairPublish.vala) `commit` freezes the service and sets one key.

```vala
this.record.freeze();
this.record.set("id", this.server_id);
```

- `record` is private. A caller cannot call `set` itself.
- [`libocrpc/android/PairPublish.vala`](../../../libocrpc/android/PairPublish.vala) matches the desktop properties that exist today. `start` returns false.
- [`libocrpc/meson.build`](../../../libocrpc/meson.build) builds that stub on both Android and Windows.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

- Extra TXT pairs live on the publish object.
- `commit` skips all casings of the reserved `id` key before writing the server id.
- An empty map leaves the record as it is today.

#### Add — [`libocrpc/Transport/PairPublish.vala`](../../../libocrpc/Transport/PairPublish.vala), directly after `min_port`

```vala
		/**
		 * Extra TXT pairs published with this service.
		 *
		 * Set DNS-SD key/value pairs before {@link start}. The ''id'' key
		 * is reserved in every casing and always holds this server's id.
		 */
		public Gee.HashMap<string, string> txt {
			get; set; default = new Gee.HashMap<string, string>();
		}
```

#### Remove — `commit`, the freeze and the `id` write

```vala
				this.record.freeze();
				this.record.set("id", this.server_id);
```

#### Replace with

```vala
				this.record.freeze();
				foreach (var entry in this.txt.entries) {
					if (entry.key.ascii_casecmp("id") == 0) {
						continue;
					}
					this.record.set(entry.key, entry.value);
				}
				this.record.set("id", this.server_id);
```

#### Add — [`libocrpc/android/PairPublish.vala`](../../../libocrpc/android/PairPublish.vala), directly after `min_port`

```vala
		/**
		 * Matches the desktop property. This stub does not publish.
		 */
		public Gee.HashMap<string, string> txt {
			get; set; default = new Gee.HashMap<string, string>();
		}
```

### LLM

- ✅ Closed at the user's request. The pairing-flow regression still passes.
- ℹ️ Argus registration wants a TXT key `is-bulk` whose value is `1` or `0`. That key stays in the Argus report. This report does not name it on `PairPublish`.
- ℹ️ Argus report: `argusrm` `docs/bugs/2026-12-05-ISSUE-registration-protocol.md` phase 2. After this map exists, that phase calls `txt.set` before `start`.
- ℹ️ Linux is the publisher. Windows uses the same non-publishing stub as Android.
- ℹ️ Avahi's GObject TXT table compares keys byte-for-byte, but DNS-SD keys are case-insensitive (RFC 6763 §6.4). Writing `id` last alone would leave entries such as `ID` in the record.
- 🚫 Do not add a `bulk` property, or any other caller-specific field, on this class.
- ✔️ Applied the approved TXT map on the Linux publisher and the shared Android/Windows stub.
- ✔️ An isolated Linux Avahi publish-and-browse check verified the id-only default, extra TXT pairs, reserved `id` and `ID`, and republishing after clearing the map.
- ✔️ The Linux desktop build, API documentation build, and RPC pairing-flow test passed.
