# POST route: URL picks the handler, body is the standard arguments

**Status:** ✅

## User decisions required

None.

## User reported

- 🔷 A POST where the URL goes to the route.
- 🔷 The body of that POST is dealt with by the standard arguments.
- 🔷 Add an HTTP client call that sends those arguments.
- 🔷 Send them the usual way: a `Request` filled with `OLLMrpc.args`.

## Success scenario

- `POST /some/path` hits the route registered for that URL.
- The handler is the one on that route.
- The POST body is turned into `request.args` with the same binary reader already used for arguments on a normal request.
- `HttpClient.call` with a path POSTs that URL. The body is `request.args` from `OLLMrpc.args`.
- Existing JSON routes and `POST /rpc` are unchanged.

## Current behavior

- What you said
  - URL selects the route.
  - POST body should be the standard arguments.
- Observable
  - The URL already selects the route.
  - The body is not read as those arguments.
  - A body is only accepted when it is one JSON object.

## Codebase observed behavior

- [`libocrpc/Transport/HttpServer.vala`](../../../libocrpc/Transport/HttpServer.vala) `on_route` matches the URL, then builds arguments only as a path id, a JSON object, or both.
- [`libocrpc/Request.vala`](../../../libocrpc/Request.vala) already knows how to read and write the standard binary argument list.
- [`libocrpc/Transport/HttpClient.vala`](../../../libocrpc/Transport/HttpClient.vala) `call` always POSTs a whole `Request` to `rpc_path` (`/rpc`) and sends the session headers. It has no call that takes a route path and an argument list.

## Debugging

### Current debug output

None yet.

### Debug code added (remove when complete)

None.

## Proposed fix

Two edits. The URL match in `on_route` stays. A `POST` whose `Content-Type` is `application/octet-stream` fills `request.args` from the body. The body bytes are the same bytes [`Request.bin_write_prop`](../../../libocrpc/Request.vala) writes for `args` after the property name: array type byte, count, then each value. The read is the same steps as the `args` case in [`Request.bin_read_prop`](../../../libocrpc/Request.vala): count, then [`StreamValue.read`](../../../libocrpc/Bin/StreamValue.vala) for each value, appended to `request.args`. The path id is not added to that list. A JSON body still uses the path it uses today.

### ✔️ Phase 1 — Read the POST body as standard arguments

**Why:** The handler is already chosen by the URL. The body is not yet the argument list.

**Where:** [`libocrpc/Transport/HttpServer.vala`](../../../libocrpc/Transport/HttpServer.vala) `on_route`, from `var have_body` through the `s` / `o` / `so` assignment.

#### Remove

```vala
			var have_body = false;
			var body = (GLib.Object) null;
			if (route.request_type != typeof(void)) {
				var bytes = msg.get_request_body().flatten();
				if (bytes.get_size() > 0) {
					var parser = new Json.Parser();
					try {
						parser.load_from_data((string) bytes.get_data(), (ssize_t) bytes.get_size());
					} catch (GLib.Error e) {
						reply.write(new Response() {
							error = new OLLMrpc.Error.PARSE_ERROR("invalid JSON: " + e.message)
						});
						msg.set_status(400, null);
						return;
					}
					var root = parser.get_root();
					if (root == null || root.get_node_type() != Json.NodeType.OBJECT) {
						reply.write(new Response() {
							error = new OLLMrpc.Error.INVALID_REQUEST("JSON root must be an object")
						});
						msg.set_status(400, null);
						return;
					}
					var mem = new GLib.MemoryOutputStream.resizable();
					var encode_ctx = new Bin.Stream(null, new GLib.DataOutputStream(mem));
					try {
						this.json.json_to_bin(root.get_object(), encode_ctx, route.request_type);
						encode_ctx.out_stream.close();
					} catch (GLib.Error e) {
						reply.write(new Response() {
							error = new OLLMrpc.Error.INVALID_REQUEST("request decode failed: " + e.message)
						});
						msg.set_status(400, null);
						return;
					}
					var read_ctx = new Bin.Stream(
						new GLib.DataInputStream(
							new GLib.MemoryInputStream.from_bytes(mem.steal_as_bytes())
						),
						null
					);
					read_ctx.mode = this.json.mode;
					Bin.Serializable parsed;
					try {
						parsed = read_ctx.parse();
					} catch (GLib.Error e) {
						reply.write(new Response() {
							error = new OLLMrpc.Error.INVALID_REQUEST("request parse failed: " + e.message)
						});
						msg.set_status(400, null);
						return;
					}
					body = parsed;
					have_body = true;
				}
			}
			if (route.variable && have_body) {
				request.args = OLLMrpc.args("so", path_id, body);
			} else if (route.variable) {
				request.args = OLLMrpc.args("s", path_id);
			} else if (have_body) {
				request.args = OLLMrpc.args("o", body);
			}
```

#### Replace with

`POST` + `application/octet-stream` reads the count, then each value with `StreamValue.read`, and appends those values to `request.args`. Any other body keeps the JSON and path-id assembly below it.

```vala
			var have_body = false;
			var body = (GLib.Object) null;
			var content_type = msg.get_request_headers().get_one("Content-Type");
			if (content_type == null) {
				content_type = "";
			}
			var took_bin = verb == "POST" &&
				content_type.has_prefix("application/octet-stream");
			if (took_bin) {
				var bytes = msg.get_request_body().flatten();
				if (bytes.get_size() > 0) {
					var ctx = new Bin.Stream(
						new GLib.DataInputStream(
							new GLib.MemoryInputStream.from_bytes(bytes)
						),
						null
					);
					var type_byte = (uint8) 0;
					try {
						type_byte = ctx.in_stream.read_byte();
					} catch (GLib.Error e) {
						reply.write(new Response() {
							error = new OLLMrpc.Error.PARSE_ERROR("invalid bin: " + e.message)
						});
						msg.set_status(400, null);
						return;
					}
					if (type_byte != ((uint8) GLib.Type.INVALID | 0x80)) {
						reply.write(new Response() {
							error = new OLLMrpc.Error.PARSE_ERROR("invalid bin: not an argument list")
						});
						msg.set_status(400, null);
						return;
					}
					try {
						var n = ctx.in_stream.read_byte();
						var count = n & 0x7F;
						if ((n & 0x80) != 0) {
							count = (count << 8) | ctx.in_stream.read_byte();
						}
						for (var i = 0; i < count; i++) {
							var elem = ctx.in_stream.read_byte();
							request.args.add(Bin.StreamValue.read(ctx, elem));
						}
					} catch (GLib.Error e) {
						reply.write(new Response() {
							error = new OLLMrpc.Error.PARSE_ERROR("invalid bin: " + e.message)
						});
						msg.set_status(400, null);
						return;
					}
				}
			}
			if (!took_bin && route.request_type != typeof(void)) {
				var bytes = msg.get_request_body().flatten();
				if (bytes.get_size() > 0) {
					var parser = new Json.Parser();
					try {
						parser.load_from_data((string) bytes.get_data(), (ssize_t) bytes.get_size());
					} catch (GLib.Error e) {
						reply.write(new Response() {
							error = new OLLMrpc.Error.PARSE_ERROR("invalid JSON: " + e.message)
						});
						msg.set_status(400, null);
						return;
					}
					var root = parser.get_root();
					if (root == null || root.get_node_type() != Json.NodeType.OBJECT) {
						reply.write(new Response() {
							error = new OLLMrpc.Error.INVALID_REQUEST("JSON root must be an object")
						});
						msg.set_status(400, null);
						return;
					}
					var mem = new GLib.MemoryOutputStream.resizable();
					var encode_ctx = new Bin.Stream(null, new GLib.DataOutputStream(mem));
					try {
						this.json.json_to_bin(root.get_object(), encode_ctx, route.request_type);
						encode_ctx.out_stream.close();
					} catch (GLib.Error e) {
						reply.write(new Response() {
							error = new OLLMrpc.Error.INVALID_REQUEST("request decode failed: " + e.message)
						});
						msg.set_status(400, null);
						return;
					}
					var read_ctx = new Bin.Stream(
						new GLib.DataInputStream(
							new GLib.MemoryInputStream.from_bytes(mem.steal_as_bytes())
						),
						null
					);
					read_ctx.mode = this.json.mode;
					Bin.Serializable parsed;
					try {
						parsed = read_ctx.parse();
					} catch (GLib.Error e) {
						reply.write(new Response() {
							error = new OLLMrpc.Error.INVALID_REQUEST("request parse failed: " + e.message)
						});
						msg.set_status(400, null);
						return;
					}
					body = parsed;
					have_body = true;
				}
			}
			if (!took_bin && route.variable && have_body) {
				request.args = OLLMrpc.args("so", path_id, body);
			}
			if (!took_bin && route.variable && !have_body) {
				request.args = OLLMrpc.args("s", path_id);
			}
			if (!took_bin && !route.variable && have_body) {
				request.args = OLLMrpc.args("o", body);
			}
```

### ✔️ Phase 2 — Test

The route, the handler, and a Soup POST are in [`tests/rpc/http-routes-test.vala`](../../../tests/rpc/http-routes-test.vala). Phase 3 replaces that Soup POST with `HttpClient.call`.

**Why:** One POST must show the handler received the arguments from the body.

**Where:** [`tests/rpc/http-routes-test.vala`](../../../tests/rpc/http-routes-test.vala)

#### Add

Register the route next to the existing Alarm routes, inside `OLLMrpc.Http.routes(`.

```vala
				"/v1/alarms/page", "POST", "page", "ii", typeof(void), typeof(void),
```

#### Add

Handler on `RpcDummy.Alarm.Service`, after `remove`.

```vala
		public void page(OLLMrpc.Request request, int offset, int limit)
		{
			request.reply(new OLLMrpc.Response() {
				retval = OLLMrpc.val("s", "%d,%d".printf(offset, limit))
			});
		}
```

#### Add

In `run_rpc_test`, after the get-after-delete check and before `http.stop()`. The body is written with the same `StreamValue.write` the arguments list uses.

```vala
			var mem = new GLib.MemoryOutputStream.resizable();
			var ctx = new OLLMrpc.Bin.Stream(null, new GLib.DataOutputStream(mem));
			ctx.out_stream.put_byte((uint8) GLib.Type.INVALID | 0x80);
			ctx.out_stream.put_byte(2);
			OLLMrpc.Bin.StreamValue.write(ctx, OLLMrpc.val("i", 3));
			OLLMrpc.Bin.StreamValue.write(ctx, OLLMrpc.val("i", 10));
			ctx.out_stream.close();
			var page_msg = new Soup.Message(
				"POST",
				"http://127.0.0.1:%u/v1/alarms/page".printf(http.port)
			);
			page_msg.set_request_body_from_bytes(
				"application/octet-stream",
				mem.steal_as_bytes()
			);
			status = 0u;
			text = "";
			loop = new GLib.MainLoop();
			session.send_and_read_async.begin(
				page_msg, GLib.Priority.DEFAULT, null,
				(obj, res) => {
					try {
						var bytes = session.send_and_read_async.end(res);
						status = page_msg.status_code;
						text = (string) bytes.get_data();
					} catch (GLib.Error e) {
						text = e.message;
					}
					loop.quit();
				}
			);
			loop.run();
			this.check(
				command_line,
				status == 200 && text.contains("3,10"),
				"page args %u %s".printf(status, text)
			);
```

### ✔️ Phase 3 — Extend `call` for a route path

**Why:** Arguments already travel on a `Request` via `OLLMrpc.args`. `call` should send that `Request`. A path says the URL is a typed route and the body is `request.args` only.

**Where:** [`libocrpc/Transport/HttpClient.vala`](../../../libocrpc/Transport/HttpClient.vala) `call`.

Same method. `path` defaults to `""`, so every existing `call(request)` stays a `POST` to `/rpc`.

#### Replace with

Doc and signature. Empty `path` is `/rpc`. A path is the typed route.

```vala
		/**
		 * POST one {@link OLLMrpc.Request}.
		 *
		 * Empty ''path'' posts {@link rpc_path} (the whole
		 * request, JSON or bin, plus session headers).
		 * A path posts that URL under {@link base_url}.
		 * The body is {@link Request.args} in the standard
		 * argument encoding. No session headers.
		 *
		 * == Example ==
		 *
		 * {{{
		 * var response = yield client.call(new OLLMrpc.Request() {
		 *     args = OLLMrpc.args("ii", 3, 10)
		 * }, "/v1/alarms/page");
		 * }}}
		 *
		 * @param request wire request; args from {@link OLLMrpc.args}
		 * @param path route path, or ''""'' for {@link rpc_path}
		 * @return decoded {@link Response}
		 * @throws GLib.Error HTTP non-2xx or encode/parse failure
		 */
		public async Response call(Request request, string path = "") throws GLib.Error
```

#### Replace with

URL. `this.base_url + this.rpc_path` becomes the route when `path` is set.

```vala
			var url = this.base_url + this.rpc_path;
			if (path != "") {
				url = this.base_url + path;
			}
```

#### Replace with

Session headers stay on the `/rpc` call only.

```vala
			if (path == "" && this.session_id != "") {
				req_headers.replace("X-rpc-session", this.session_id);
			}
			if (path == "" && this.send_reset) {
				req_headers.replace("X-rpc-sequence", "-1");
			}
			if (path == "" && !this.send_reset) {
				req_headers.replace("X-rpc-sequence",
					"%u".printf(this.sequence));
			}
```

#### Add

Before `if (this.bin_body)`, when `path` is set: write `request.args` the same way [`Request.bin_write_prop`](../../../libocrpc/Request.vala) writes `args` after the property name, send `application/octet-stream`, and skip the full-request body below.

```vala
			if (path != "") {
				var mem = new GLib.MemoryOutputStream.resizable();
				var ctx = new Bin.Stream(null, new GLib.DataOutputStream(mem));
				if (request.args.size > 0) {
					ctx.out_stream.put_byte((uint8) GLib.Type.INVALID | 0x80);
					if (request.args.size < 128) {
						ctx.out_stream.put_byte((uint8) request.args.size);
					} else {
						ctx.out_stream.put_byte(
							(uint8) (0x80 | ((request.args.size >> 8) & 0x7F)));
						ctx.out_stream.put_byte((uint8) (request.args.size & 0xFF));
					}
					foreach (var val in request.args) {
						Bin.StreamValue.write(ctx, val);
					}
				}
				ctx.out_stream.close();
				message.set_request_body_from_bytes(
					"application/octet-stream", mem.steal_as_bytes());
				bytes = yield this.soup.send_and_read_async(
					message, GLib.Priority.DEFAULT, null);
			} else if (this.bin_body) {
```

The old `if (this.bin_body)` becomes that `else if`. The JSON `else` stays the `/rpc` JSON body.

#### Replace with

Response decode. A route reply is JSON. `/rpc` still follows `bin_body`.

```vala
			if (path == "" && this.bin_body) {
```

#### Remove

In [`tests/rpc/http-routes-test.vala`](../../../tests/rpc/http-routes-test.vala) `run_rpc_test`, the hand-built page POST.

```vala
			var mem = new GLib.MemoryOutputStream.resizable();
			var ctx = new OLLMrpc.Bin.Stream(null, new GLib.DataOutputStream(mem));
			ctx.out_stream.put_byte((uint8) GLib.Type.INVALID | 0x80);
			ctx.out_stream.put_byte(2);
			OLLMrpc.Bin.StreamValue.write(ctx, OLLMrpc.val("i", 3));
			OLLMrpc.Bin.StreamValue.write(ctx, OLLMrpc.val("i", 10));
			ctx.out_stream.close();
			var page_msg = new Soup.Message(
				"POST",
				"http://127.0.0.1:%u/v1/alarms/page".printf(http.port)
			);
			page_msg.set_request_body_from_bytes(
				"application/octet-stream",
				mem.steal_as_bytes()
			);
			status = 0u;
			text = "";
			loop = new GLib.MainLoop();
			session.send_and_read_async.begin(
				page_msg, GLib.Priority.DEFAULT, null,
				(obj, res) => {
					try {
						var bytes = session.send_and_read_async.end(res);
						status = page_msg.status_code;
						text = (string) bytes.get_data();
					} catch (GLib.Error e) {
						text = e.message;
					}
					loop.quit();
				}
			);
			loop.run();
			this.check(
				command_line,
				status == 200 && text.contains("3,10"),
				"page args %u %s".printf(status, text)
			);
```

#### Replace with

Same place. `call` takes the `Request`. The path is the route.

```vala
			var page_client = new OLLMrpc.Transport.HttpClient(
				"http://127.0.0.1:%u".printf(http.port)
			);
			OLLMrpc.Response? page_response = null;
			var page_err = "";
			loop = new GLib.MainLoop();
			page_client.call.begin(new OLLMrpc.Request() {
				args = OLLMrpc.args("ii", 3, 10)
			}, "/v1/alarms/page", (obj, res) => {
				try {
					page_response = page_client.call.end(res);
				} catch (GLib.Error e) {
					page_err = e.message;
				}
				loop.quit();
			});
			loop.run();
			this.check(command_line, page_err == "", "page error: %s".printf(page_err));
			this.check(
				command_line,
				page_response != null && page_response.retval.get_string() == "3,10",
				"page args"
			);
```

## LLM

- ✅ Closed at the user's request. The HTTP routes regression still passes.
- ✔️ Phase 3 is in `HttpClient.call` and the routes test calls it with `OLLMrpc.args("ii", 3, 10)`.
- ✔️ `./build/tests/test-rpc-http-routes` exited 0 after the permission fix.

- ℹ️ Earlier drafts of this file added a path-plus-tail codec, signature splitting, and open questions. That is not the request.
- ℹ️ Finch plan that assumed the old shape: [`finchsync/docs/plans/7.4-http-post-bin-args.md`](../../../../finchsync/docs/plans/7.4-http-post-bin-args.md).
