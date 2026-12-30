# Review-flow tests read `connect_error.message` after a successful connect

**Status:** ✔️

### User decisions required

None.

### User reported

- 🔷 Both stream tests exited 0 here (there is an unrelated `oll_mrpc_error_get_message` critical in stderr).
- 🔷 That was reported on one of the tests. It should be dealt with.

### Success scenario

- `./build/tests/test-review-flow write_stream existing` exits 0 with no `oll_mrpc_error_get_message` critical.
- `./build/tests/test-review-flow write_stream fresh` exits 0 with no `oll_mrpc_error_get_message` critical.
- A failed stub connect still prints `connect failed` plus the session error text.
- The same success-path critical is gone from the default review-flow run and from `test-stacked-review-scenario`.

### Current behavior

- What you said
  - Both stream tests exited 0, with an unrelated `oll_mrpc_error_get_message` critical in stderr.
  - That critical was reported on one of the tests and should be dealt with.
- Tool calls
  - None. This is the review-flow harness, not a chat session.
- Observable product outcome
  - `write_stream existing` and `write_stream fresh` both exit 0.
  - Each run prints `G_LOG_LEVEL_CRITICAL :  : oll_mrpc_error_get_message: assertion 'self != NULL' failed`.
  - The default `test-review-flow` run and `test-stacked-review-scenario` print the same critical after stub hello succeeds.

### Codebase observed behavior

- [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) `connect_error` is null after a successful `connect`.

```39:44:libocrpc/Client/Session.vala
		 * Last {@link connect} failure (boot, socket, handshake, or hello).
		 *
		 * Null when {@link connected} is true, and before the first failure.
		 * A hello error reply keeps that {@link OLLMrpc.Error}.
		 */
		public OLLMrpc.Error? connect_error { get; protected set; default = null; }
```

- [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala) `run_test` builds the fail string before `check` looks at `connected`.
  - Vala evaluates every argument, so a successful connect still reads `rpc.connect_error.message`.

```274:278:tests/review-flow-test.vala
		var connected = yield rpc.connect(new OLLMrpc.Request() {
			method = "RPC-Daemon.hello",
			args = OLLMrpc.args("iss", 1, "review-flow", OLLMchat.VERSION)
		});
		this.check(command_line, connected, "connect failed " + rpc.connect_error.message);
```

- [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala) `gtktest1_review_paint` uses the same success-path read.
- [`tests/stacked-review-scenario-test.vala`](../../tests/stacked-review-scenario-test.vala) `run_test` uses the same success-path read.
- [`tests/rpc/RpcTestAppBase.vala`](../../tests/rpc/RpcTestAppBase.vala) `check` only uses `message` when `ok` is false.
  - The getter still runs, because the caller already built the string.
- [`ollmapp/Window.vala`](../../ollmapp/Window.vala), [`ollmapp/SettingsDialog/FileConnectionRow.vala`](../../ollmapp/SettingsDialog/FileConnectionRow.vala), [`examples/oc-vector-index.vala`](../../examples/oc-vector-index.vala), and [`examples/oc-vector-search.vala`](../../examples/oc-vector-search.vala) read `connect_error.message` only after `connect` returns false.
- [`docs/bugs/2026-12-26-FEATURE-session-connect-hello-error-code.md`](2026-12-26-FEATURE-session-connect-hello-error-code.md) changed those test strings from `rpc.connect_error` to `rpc.connect_error.message`.
  - When `connect_error` was a string, a successful connect left `""` and the concat was harmless.

### Debugging

#### Current debug output

- `./build/tests/test-review-flow write_stream existing` and `fresh`, 2026-12-29 18:28, stderr only

```
18:28:51.270218: G_LOG_LEVEL_CRITICAL :  : oll_mrpc_error_get_message: assertion 'self != NULL' failed
exit_existing=0
18:28:51.415062: G_LOG_LEVEL_CRITICAL :  : oll_mrpc_error_get_message: assertion 'self != NULL' failed
exit_fresh=0
```

- gdb `break oll_mrpc_error_get_message` on `write_stream existing`, 2026-12-29 18:29

```
#0  oll_mrpc_error_get_message (self=0x0) at ../libocrpc/Error.vala:27
#1  review_flow_test_real_run_test_co (_data_=...) at ../tests/review-flow-test.vala:278
```

- Default `./build/tests/test-review-flow` and `./build/tests/test-stacked-review-scenario`, 2026-12-29 18:30, before the fail-path change

```
18:30:00.981389: G_LOG_LEVEL_CRITICAL :  : oll_mrpc_error_get_message: assertion 'self != NULL' failed
18:30:01.133719: G_LOG_LEVEL_CRITICAL :  : oll_mrpc_error_get_message: assertion 'self != NULL' failed
```

- After the fail-path change, 2026-12-29, same four commands

```
exit_existing=0
exit_fresh=0
exit_default=0
```
  - No `oll_mrpc_error_get_message` line on those runs.

#### Debug code added (remove when complete)

None.

### ✔️ Proposed fix

- Root cause
  - Successful stub hello leaves `connect_error` null.
  - The tests concatenate `connect_error.message` into the `check` fail string on every run.
- Why this change
  - Product callers already read `connect_error.message` only after `connect` returns false.
  - `check` cannot skip that getter, because Vala evaluates the message first.
  - Fail only when `connected` is false, then read the error text.

#### Remove — [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala) `run_test` connect check

```vala
		this.check(command_line, connected, "connect failed " + rpc.connect_error.message);
```

#### Replace with — [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala) `run_test` connect check

```vala
		if (!connected) {
			this.fail(command_line, "connect failed " + rpc.connect_error.message);
		}
```

#### Remove — [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala) `gtktest1_review_paint` connect check

```vala
		this.check(command_line, connected, "connect failed " + rpc.connect_error.message);
```

#### Replace with — [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala) `gtktest1_review_paint` connect check

```vala
		if (!connected) {
			this.fail(command_line, "connect failed " + rpc.connect_error.message);
		}
```

#### Remove — [`tests/stacked-review-scenario-test.vala`](../../tests/stacked-review-scenario-test.vala) `run_test` connect check

```vala
		this.check(command_line, connected, "connect failed " + rpc.connect_error.message);
```

#### Replace with — [`tests/stacked-review-scenario-test.vala`](../../tests/stacked-review-scenario-test.vala) `run_test` connect check

```vala
		if (!connected) {
			this.fail(command_line, "connect failed " + rpc.connect_error.message);
		}
```

### LLM

- ℹ️ User quoted the previous verify note on [`docs/bugs/2026-12-29-FEATURE-stream-replace-into-live-file.md`](2026-12-29-FEATURE-stream-replace-into-live-file.md) and asked to deal with the critical.
- ℹ️ gdb shows `self=0x0` in `oll_mrpc_error_get_message` from `review-flow-test.vala:278`.
- ℹ️ Same leftover is on review-flow line 550 and stacked-review line 253.
- ℹ️ [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) `dispatch_message` already guards `response.error != null` before reading `.message`.
- 🚫 Do not put a dummy `OLLMrpc.Error` on success. The hello-error-code feature made `connect_error` null on purpose.
- 🚫 Do not add `connect_error != null` around the getter. Read it only on the failed-connect path.
- 🚫 Do not change `RpcTestAppBase.check` to delay message evaluation. The caller is the success-path read.
- ℹ️ Other RPC tests already use `"client connect failed"` with no `connect_error` read.
- ✔️ Applied the three fail-path reads. `ninja -C build` succeeded.
- ✔️ `write_stream existing`, `write_stream fresh`, and default `test-review-flow` exit 0 with no `oll_mrpc_error_get_message` critical.
- ✔️ `test-stacked-review-scenario` no longer prints that critical. It still prints the separate `expected three hunks on open` assertion.
