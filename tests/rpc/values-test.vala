/*
 * Copyright (C) 2026 Alan Knowles <alan@roojs.com>
 *
 * Positional Request.args smoke — types here are NOT shipped in libocrpc.
 */

namespace RpcDummy
{
	public class Hello : GLib.Object
	{
		public static void rpc_register()
		{
			OLLMrpc.Request.add_class(
				"RPC-Daemon", typeof(Hello),
				"hello", ""
			);
		}

		public void hello(OLLMrpc.Request request)
		{
			request.reply(new OLLMrpc.Response() {
				retval = OLLMrpc.val("o", new OLLMrpc.Daemon() {
					version = "1.2.3"
				})
			});
		}
	}

	public class Probe : GLib.Object
	{
		public static void rpc_register()
		{
			OLLMrpc.Request.add_class(
				"Probe", typeof(Probe),
				"echo", "si",
				"blob", ""
			);
		}

		public void echo(OLLMrpc.Request request, string text, int number)
		{
			request.reply(new OLLMrpc.Response() {
				msg = text + number.to_string()
			});
		}

		public void blob(OLLMrpc.Request request)
		{
			var response = new OLLMrpc.Response();
			response.args.add(request.args.get(0));
			request.reply(response);
		}
	}
}

namespace OLLMrpcTests
{

	class TestRpcValues : RpcTestAppBase
	{
		public TestRpcValues()
		{
			base("com.roojs.ollmchat.test-rpc-values");
		}

		protected override string get_app_name()
		{
			return "test-rpc-values";
		}

		protected override void run_rpc_test(ApplicationCommandLine command_line) throws Error
		{
			var packed = OLLMrpc.args("sibt", "n", 3, true, (uint64) 7);
			this.check(command_line, packed.size == 4, "args size");
			this.check(command_line, packed.get(0).get_string() == "n", "args string");
			this.check(command_line, packed.get(1).get_int() == 3, "args int");
			this.check(command_line, packed.get(2).get_boolean(), "args bool");
			this.check(command_line, packed.get(3).get_uint64() == 7, "args uint64");
			var packed_f = OLLMrpc.args("f", 1.5);
			this.check(command_line, packed_f.size == 1, "args float size");
			this.check(command_line, packed_f.get(0).get_float() == (float) 1.5, "args float");
			var held_f = GLib.Value(typeof(float));
			held_f.set_float((float) 1.25);
			var packed_V = OLLMrpc.args("V", held_f);
			this.check(command_line, packed_V.size == 1, "args V size");
			this.check(command_line, packed_V.get(0).type() == typeof(float), "args V type");
			this.check(command_line, packed_V.get(0).get_float() == (float) 1.25, "args V float");
			var retval_V = OLLMrpc.val("V", held_f);
			this.check(command_line, retval_V.get_float() == (float) 1.25, "val V float");
			var hello = new RpcDummy.Hello();
			var objects = OLLMrpc.args("o", hello);
			this.check(command_line, objects.size == 1, "args object size");
			this.check(
				command_line,
				objects.get(0).get_object() == hello,
				"args object"
			);
			var v_i = OLLMrpc.val("i", 3);
			this.check(command_line, v_i.get_int() == 3, "val int");
			var v_o = OLLMrpc.val("o", hello);
			this.check(command_line, v_o.get_object() == hello, "val object");
			var empty = new Gee.ArrayList<GLib.Object>();
			var v_empty = OLLMrpc.val("o", empty);
			this.check(
				command_line,
				v_empty.type() == GLib.Type.INVALID,
				"val empty list"
			);
			string[] names = { "a", "b" };
			var strv = OLLMrpc.args("as", names);
			this.check(command_line, strv.size == 1, "args strv size");
			var got_names = GLib.strdupv((string[]) strv.get(0).get_boxed());
			this.check(command_line, got_names.length == 2, "args strv length");
			this.check(command_line, got_names[0] == "a", "args strv [0]");
			var strv_s = OLLMrpc.args("S", names);
			this.check(command_line, strv_s.size == 1, "args S size");
			int[] ids = { 3, 9 };
			var packed_ai = OLLMrpc.args("ai", ids, ids.length);
			this.check(command_line, packed_ai.size == 1, "args ai size");
			var got_ids = packed_ai.get(0).dup_variant();
			this.check(command_line, got_ids.n_children() == 2, "args ai length");
			this.check(command_line, got_ids.get_child_value(0).get_int32() == 3, "args ai [0]");
			this.check(command_line, got_ids.get_child_value(1).get_int32() == 9, "args ai [1]");
			int[] none = {};
			var packed_none = OLLMrpc.args("ai", none, none.length);
			var got_none = packed_none.get(0).dup_variant();
			this.check(command_line, got_none.n_children() == 0, "args ai empty");
			int64[] history_ids = { (int64) 3, (int64) 9 };
			var wides = OLLMrpc.args("ax", history_ids, history_ids.length);
			this.check(command_line, wides.size == 1, "args ax size");
			var got_wides = wides.get(0).dup_variant();
			this.check(command_line, got_wides.n_children() == 2, "args ax length");
			this.check(command_line, got_wides.get_child_value(0).get_int64() == (int64) 3, "args ax [0]");
			OLLMrpc.Daemon.rpc_register();
			RpcDummy.Hello.rpc_register();
			RpcDummy.Probe.rpc_register();
			OLLMrpc.Request.register(
				"RPC-Daemon",
				new RpcDummy.Hello()
			);
			OLLMrpc.Request.register(
				"Probe",
				new RpcDummy.Probe()
			);
			var dir = GLib.DirUtils.make_tmp("ocrpc-values-XXXXXX");
			var sock = GLib.Path.build_filename(dir, "rpc.sock");
			var listen = new OLLMrpc.Transport.SocketListen(sock);
			this.check(command_line, listen.start(), "listen start failed");
			var rpc = new OLLMrpc.Client.SocketSession("", "", sock);
			var connected = false;
			var loop = new GLib.MainLoop();
			rpc.connect.begin(new OLLMrpc.Request() {
				method = "RPC-Daemon.hello"
			}, null, (obj, res) => {
				connected = rpc.connect.end(res);
				loop.quit();
			});
			loop.run();
			this.check(command_line, connected, "client connect failed");
			this.check(command_line, rpc.hello.version == "1.2.3",
				"hello version want 1.2.3 got %s".printf(rpc.hello.version));
			var text = GLib.Value(typeof(string));
			text.set_string("n");
			var number = GLib.Value(typeof(int));
			number.set_int(3);
			var req = new OLLMrpc.Request() {
				method = "Probe.echo"
			};
			req.args.add(text);
			req.args.add(number);
			OLLMrpc.Response? response = null;
			var call_loop = new GLib.MainLoop();
			rpc.call.begin(req, (obj, res) => {
				try {
					response = rpc.call.end(res);
				} catch (GLib.Error e) {
					this.check(command_line, false, e.message);
				}
				call_loop.quit();
			});
			call_loop.run();
			this.check(command_line, response.error == null, "echo returned error");
			this.check(command_line, response.msg == "n3", "echo values not applied");
			var payload = new uint8[16];
			payload[4] = 10;
			payload[8] = 20;
			payload[12] = 30;
			var blob = GLib.Value(typeof(GLib.Bytes));
			blob.set_boxed(new GLib.Bytes(payload));
			var blob_req = new OLLMrpc.Request() {
				method = "Probe.blob"
			};
			blob_req.args.add(blob);
			response = null;
			var blob_loop = new GLib.MainLoop();
			rpc.call.begin(blob_req, (obj, res) => {
				try {
					response = rpc.call.end(res);
				} catch (GLib.Error e) {
					this.check(command_line, false, e.message);
				}
				blob_loop.quit();
			});
			blob_loop.run();
			this.check(command_line, response.error == null, "blob returned error");
			this.check(command_line, response.args.size == 1, "blob returned no value");
			var got = (GLib.Bytes) response.args.get(0).get_boxed();
			this.check(command_line, got.get_size() == 16, "blob size");
			this.check(command_line, got.get(0) == 0, "blob [0]");
			this.check(command_line, got.get(4) == 10, "blob [4]");
			var f_val = GLib.Value(typeof(float));
			f_val.set_float((float) 1.5);
			var f_req = new OLLMrpc.Request() {
				method = "Probe.blob"
			};
			f_req.args.add(f_val);
			response = null;
			var f_loop = new GLib.MainLoop();
			rpc.call.begin(f_req, (obj, res) => {
				try {
					response = rpc.call.end(res);
				} catch (GLib.Error e) {
					this.check(command_line, false, e.message);
				}
				f_loop.quit();
			});
			f_loop.run();
			this.check(command_line, response.error == null, "float returned error");
			this.check(command_line, response.args.get(0).get_float() == (float) 1.5, "float value");
			var d_val = GLib.Value(typeof(double));
			d_val.set_double(2.5);
			var d_req = new OLLMrpc.Request() {
				method = "Probe.blob"
			};
			d_req.args.add(d_val);
			response = null;
			var d_loop = new GLib.MainLoop();
			rpc.call.begin(d_req, (obj, res) => {
				try {
					response = rpc.call.end(res);
				} catch (GLib.Error e) {
					this.check(command_line, false, e.message);
				}
				d_loop.quit();
			});
			d_loop.run();
			this.check(command_line, response.error == null, "double returned error");
			this.check(command_line, response.args.get(0).get_double() == 2.5, "double value");
			var ints = new int[] { 1, 2, 3 };
			var i_req = new OLLMrpc.Request() {
				method = "Probe.blob"
			};
			i_req.args.add(GLib.Variant.new_fixed_array(
				new GLib.VariantType("i"), ints, sizeof(int)));
			response = null;
			var i_loop = new GLib.MainLoop();
			rpc.call.begin(i_req, (obj, res) => {
				try {
					response = rpc.call.end(res);
				} catch (GLib.Error e) {
					this.check(command_line, false, e.message);
				}
				i_loop.quit();
			});
			i_loop.run();
			this.check(command_line, response.error == null, "int[] returned error");
			var variant = response.args.get(0).dup_variant();
			this.check(command_line, variant.n_children() == 3, "int[] length");
			this.check(command_line, variant.get_child_value(1).get_int32() == 2, "int[] [1]");
			rpc.disconnect();
			listen.stop();
		}
	}
}

int main(string[] args)
{
	return new OLLMrpcTests.TestRpcValues().run(args);
}
