/*
 * Copyright (C) 2026 Alan Knowles <alan@roojs.com>
 *
 * Typelib remote new smoke — Gio types are not shipped in libocrpc.
 */

namespace OLLMrpcTests
{
	public class TestActor : GLib.Object, OLLMrpc.Live.Interface
	{
		public uint64 rpc_lid { get; set construct; default = 0; }
	}

	public class TestActorX11 : TestActor
	{
	}

	public class TestMenu : GLib.Object, OLLMrpc.Live.Interface
	{
		public uint64 rpc_lid { get; set construct; default = 0; }
	}

	public class TestFile : GLib.Object, OLLMrpc.Live.Interface
	{
		public uint64 rpc_lid { get; set construct; default = 0; }
	}
}

namespace RpcDummy
{
	public class Hello : GLib.Object
	{
		public static void rpc_register()
		{
			OLLMrpc.Request.add_class(
				"RPC-Daemon", typeof(Hello),
				"hello", "",
				"actors", ""
			);
		}

		public void hello(OLLMrpc.Request request)
		{
			request.reply(new OLLMrpc.Response());
		}

		public void actors(OLLMrpc.Request request)
		{
			var actor = new OLLMrpcTests.TestActorX11();
			request.connection.export(actor);
			request.reply(new OLLMrpc.Response() {
				retval = OLLMrpc.val("o", actor)
			});
		}
	}
}

namespace OLLMrpcTests
{

	class TestRpcGi : RpcTestAppBase
	{
		public TestRpcGi()
		{
			base("com.roojs.ollmchat.test-rpc-gi");
		}

		protected override string get_app_name()
		{
			return "test-rpc-gi";
		}

		protected override void run_rpc_test(ApplicationCommandLine command_line) throws Error
		{
			OLLMrpc.Bin.register("Gio-Menu", typeof(TestMenu));
			OLLMrpc.Bin.register("Gio-File", typeof(TestFile));
			OLLMrpc.Gi.register("Gio", "2.0");
			OLLMrpc.Bin.register_alias("Gio-Menu", GLib.Type.from_name("GMenu"));
			OLLMrpc.Bin.register_alias("Gio-File", GLib.File.new_for_path("/").get_type());
			OLLMrpc.Bin.register("Test-Actor", typeof(TestActor));
			OLLMrpc.Bin.register_alias("Test-Actor", typeof(TestActorX11));
			var off_startup = OLLMrpc.Gi.vfunc_offset("Gio", "Application", "startup");
			var off_activate = OLLMrpc.Gi.vfunc_offset("Gio", "Application", "activate");
			this.check(command_line, off_startup != off_activate, "vfunc offsets not distinct");
			this.check(command_line,
				off_startup == OLLMrpc.Gi.vfunc_offset("Gio", "Application", "startup"),
				"vfunc offset cache miss");
			this.check(command_line,
				off_activate == OLLMrpc.Gi.vfunc_offset("Gio", "Application", "activate"),
				"vfunc offset activate cache miss");
			var app_type = typeof(GLib.Application);
			var slot = OLLMrpc.Gi.vfunc_slot(app_type, "Gio", "Application", "activate");
			unowned var klass = app_type.class_peek();
			this.check(command_line, klass != null, "Application class_peek null");
			var direct = *(void**) ((char*) klass + off_activate);
			this.check(command_line, slot == direct, "vfunc_slot mismatch");
			var names = OLLMrpc.Gi.vfunc_names("Gio", "Application");
			var has_activate = false;
			var has_startup = false;
			foreach (var name in names) {
				if (name == "activate") {
					has_activate = true;
					continue;
				}
				if (name == "startup") {
					has_startup = true;
				}
			}
			this.check(command_line, has_activate && has_startup, "vfunc_names missing known vfuncs");
			RpcDummy.Hello.rpc_register();
			OLLMrpc.Request.register("RPC-Daemon", new RpcDummy.Hello());
			var dir = GLib.DirUtils.make_tmp("ocrpc-gi-XXXXXX");
			var sock = GLib.Path.build_filename(dir, "rpc.sock");
			var listen = new OLLMrpc.Transport.SocketListen(sock) {
				live_handles = true
			};
			this.check(command_line, listen.start(), "listen start failed");
			var rpc = new OLLMrpc.Client.SocketSession("", "", sock) {
				live_handles = true
			};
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
			OLLMrpc.Response? response = null;
			var call_loop = new GLib.MainLoop();
			rpc.call.begin(new OLLMrpc.Request() {
				method = "Gio-Menu.new"
			}, (obj, res) => {
				try {
					response = rpc.call.end(res);
				} catch (GLib.Error e) {
					this.check(command_line, false, e.message);
				}
				call_loop.quit();
			});
			call_loop.run();
			this.check(command_line, response.error == null, "new returned error");
			this.check(command_line, response.retval.type() != GLib.Type.INVALID, "new returned no object");
			this.check(command_line, rpc.proxies.size == 1, "proxy not bound");
			var lease_id = (uint64) 0;
			foreach (var id in rpc.proxies.keys) {
				this.check(command_line, id != 0, "handle is 0");
				this.check(command_line, rpc.proxies.get(id) == response.retval.get_object(),
					"proxy is not retval");
				lease_id = (uint64) id;
			}
			var live_obj = (OLLMrpc.Live.Interface) response.retval.get_object();
			this.check(command_line, live_obj.rpc_lid == lease_id, "proxy missing rpc_lid");
			response = null;
			var items_loop = new GLib.MainLoop();
			rpc.call.begin(new OLLMrpc.Request() {
				method = "Gio-Menu.get_n_items",
				lease_id = lease_id
			}, (obj, res) => {
				try {
					response = rpc.call.end(res);
				} catch (GLib.Error e) {
					this.check(command_line, false, e.message);
				}
				items_loop.quit();
			});
			items_loop.run();
			this.check(command_line, response.error == null, "get_n_items returned error");
			this.check(command_line, response.retval.type() != GLib.Type.INVALID, "get_n_items returned no value");
			this.check(command_line, response.retval.get_int() == 0, "empty menu is not 0");
			response = null;
			var file_loop = new GLib.MainLoop();
			rpc.call.begin(new OLLMrpc.Request() {
				method = "Gio-File.new_for_path",
				args = OLLMrpc.args("s", GLib.Path.build_filename(dir, "missing"))
			}, (obj, res) => {
				try {
					response = rpc.call.end(res);
				} catch (GLib.Error e) {
					this.check(command_line, false, e.message);
				}
				file_loop.quit();
			});
			file_loop.run();
			this.check(command_line, response.error == null, "new_for_path returned error");
			this.check(command_line, response.retval.type() != GLib.Type.INVALID, "new_for_path returned no object");
			var file_id = (uint64) 0;
			foreach (var id in rpc.proxies.keys) {
				if (id == lease_id) {
					continue;
				}
				file_id = (uint64) id;
			}
			this.check(command_line, file_id != 0, "file handle is 0");
			response = null;
			var base_loop = new GLib.MainLoop();
			rpc.call.begin(new OLLMrpc.Request() {
				method = "Gio-File.get_basename",
				lease_id = file_id
			}, (obj, res) => {
				try {
					response = rpc.call.end(res);
				} catch (GLib.Error e) {
					this.check(command_line, false, e.message);
				}
				base_loop.quit();
			});
			base_loop.run();
			this.check(command_line, response.error == null, "get_basename returned error");
			this.check(
				command_line,
				response.retval.type() == typeof(string),
				"get_basename retval type"
			);
			this.check(
				command_line,
				response.retval.get_string() == "missing",
				"get_basename not missing"
			);
			response = null;
			GLib.Error? read_error = null;
			var read_loop = new GLib.MainLoop();
			rpc.call.begin(new OLLMrpc.Request() {
				method = "Gio-File.read",
				lease_id = file_id
			}, (obj, res) => {
				try {
					response = rpc.call.end(res);
				} catch (GLib.Error e) {
					read_error = e;
				}
				read_loop.quit();
			});
			read_loop.run();
			this.check(command_line, read_error != null, "read of missing path did not throw");
			try {
				throw read_error;
			} catch (GLib.FileError e) {
				this.check(command_line, e.message != "Internal error", "message is Internal error");
				this.check(command_line, e.code != (int) OLLMrpc.RpcErrorCode.INTERNAL_ERROR,
					"gerror_code is INTERNAL_ERROR");
			} catch (GLib.IOError e) {
				this.check(command_line, e.message != "Internal error", "message is Internal error");
				this.check(command_line, e.code != (int) OLLMrpc.RpcErrorCode.INTERNAL_ERROR,
					"gerror_code is INTERNAL_ERROR");
			} catch (GLib.Error e) {
				this.check(command_line, false, "not a file/I/O error: " + e.message);
			}
			response = null;
			GLib.Error? params_error = null;
			var params_loop = new GLib.MainLoop();
			rpc.call.begin(new OLLMrpc.Request() {
				method = "Gio-Menu.get_n_items",
				lease_id = (uint64) 999999
			}, (obj, res) => {
				try {
					response = rpc.call.end(res);
				} catch (GLib.Error e) {
					params_error = e;
				}
				params_loop.quit();
			});
			params_loop.run();
			this.check(command_line, params_error != null, "bad lease_id did not throw");
			try {
				throw params_error;
			} catch (OLLMrpc.RpcErrorCode e) {
				this.check(command_line, e.code == (int) OLLMrpc.RpcErrorCode.INVALID_PARAMS,
					"gerror_code is not INVALID_PARAMS");
			} catch (GLib.Error e) {
				this.check(command_line, false, "not RpcErrorCode: " + e.message);
			}
			response = null;
			var actors_loop = new GLib.MainLoop();
			rpc.call.begin(new OLLMrpc.Request() {
				method = "RPC-Daemon.actors"
			}, (obj, res) => {
				try {
					response = rpc.call.end(res);
				} catch (GLib.Error e) {
					this.check(command_line, false, e.message);
				}
				actors_loop.quit();
			});
			actors_loop.run();
			this.check(command_line, response.error == null, "actors returned error");
			this.check(command_line, response.retval.type() != GLib.Type.INVALID, "actors returned no object");
			this.check(command_line, response.retval.get_object().get_type() == typeof(TestActor),
				"actors stub is not Test-Actor");
			var actor = response.retval.get_object();
			var actor_handle = (OLLMrpc.Live.Interface) actor;
			this.check(command_line, actor_handle.rpc_lid != 0, "actors handle is 0");
			this.check(command_line,
				rpc.proxies.has_key((int) actor_handle.rpc_lid)
					&& rpc.proxies.get((int) actor_handle.rpc_lid) == actor,
				"actors proxy missing rpc_lid");
			rpc.disconnect();
			listen.stop();
		}
	}
}

int main(string[] args)
{
	return new OLLMrpcTests.TestRpcGi().run(args);
}
