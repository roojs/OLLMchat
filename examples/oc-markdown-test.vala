/*
 * Copyright (C) 2026 Alan Knowles <alan@roojs.com>
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 3 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public License
 * along with this library; if not, write to the Free Software Foundation,
 * Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA
 */

/**
 * Example: oc-markdown-test {markdown file}
 *
 * Parses markdown file and outputs callback trace using DummyRenderer.
 * Extends TestAppBase for standard debug options, log handling, and help.
 */
class TestMarkdown : TestAppBase
{
	private static bool opt_stream_chunks = false;
	private static uint opt_stream_seed = 0;

	protected override string help { get; set; default = """
Usage: {ARG} [OPTIONS] <markdown_file>

Parses markdown file and outputs callback trace using DummyRenderer.

Arguments:
  markdown_file              Path to a markdown file to parse

Options:
  -d, --debug                 Enable debug output
      --stream-chunks         Feed like oc-test-gtkmd --stream (2–8 chars per add)
      --stream-seed SEED      GLib.Random seed for --stream-chunks (reproducible)

Examples:
  {ARG} README.md
  {ARG} --debug tests/markdown/links.md
  {ARG} --stream-chunks tests/markdown/repro-action-write-context.md
"""; }

	public TestMarkdown()
	{
		base("com.roojs.ollmchat.test-markdown");
	}

	protected override string get_app_name()
	{
		return "oc-markdown-test";
	}

	private const OptionEntry[] stream_options = {
		{ "stream-chunks", 0, 0, OptionArg.NONE, ref opt_stream_chunks, "GTK-style random 2–8 char adds", null },
		{ "stream-seed", 0, 0, OptionArg.INT, ref opt_stream_seed, "Random seed", "SEED" },
		{ null }
	};

	protected override OptionContext app_options()
	{
		var opt_context = new OptionContext(this.get_app_name());
		var base_opts = new OptionEntry[3];
		base_opts[0] = base_options[0];  // debug
		base_opts[1] = base_options[1];  // debug-critical
		base_opts[2] = { null };
		opt_context.add_main_entries(base_opts, null);
		var app_group = new OptionGroup("oc-markdown-test", "Stream options", "Show stream options");
		app_group.add_entries(stream_options);
		opt_context.add_group(app_group);
		return opt_context;
	}

	public override OLLMchat.Settings.Config2 load_config()
	{
		return new OLLMchat.Settings.Config2();
	}

	protected override string? validate_args(string[] remaining_args)
	{
		if (remaining_args.length < 2 || remaining_args[1] == "") {
			return "ERROR: Markdown file is required.\n" + help.replace("{ARG}", remaining_args[0]);
		}
		return null;
	}

	protected override async void run_test(ApplicationCommandLine command_line, string[] remaining_args) throws Error
	{
		var file_path = remaining_args[1];
		if (!GLib.Path.is_absolute(file_path)) {
			file_path = GLib.Path.build_filename(GLib.Environment.get_current_dir(), file_path);
		}
		if (!GLib.FileUtils.test(file_path, GLib.FileTest.EXISTS)) {
			command_line.printerr("ERROR: File not found: %s\n", file_path);
			throw new GLib.IOError.NOT_FOUND("File not found: " + file_path);
		}

		string markdown_content;
		try {
			GLib.FileUtils.get_contents(file_path, out markdown_content);
		} catch (GLib.FileError e) {
			command_line.printerr("ERROR: Failed to read file '%s': %s\n", file_path, e.message);
			throw new GLib.IOError.FAILED("Failed to read file: %s", e.message);
		}

		var renderer = new Markdown.DummyRenderer();

		// Print path as given so test output is stable (not absolute)
		command_line.print("=== PARSING MARKDOWN FILE: %s ===\n", remaining_args[1]);
		command_line.print("=== FILE CONTENT (first 200 chars) ===\n");
		command_line.print("%.200s...\n\n", markdown_content);
		command_line.print("=== CALLBACK TRACE ===\n");

		renderer.start();
		if (opt_stream_chunks) {
			if (opt_stream_seed != 0) {
				GLib.Random.set_seed(opt_stream_seed);
			}
			this.add_stream_chunks(renderer, markdown_content);
		} else {
			renderer.add(markdown_content);
		}
		renderer.flush();

		command_line.print("=== END TRACE ===\n");
	}

	/** Same chunk sizing as {@link TestGtkMd.stream_content_chunks} (no timers). */
	private void add_stream_chunks(Markdown.DummyRenderer renderer, string markdown_content)
	{
		var pos = 0;
		var cc = markdown_content.char_count();
		while (pos < cc) {
			var chunk_chars = (int) (GLib.Random.next_int() % 7 + 2);
			var end_ci = int.min(pos + chunk_chars, cc);
			var start_byte = markdown_content.index_of_nth_char(pos);
			var end_byte = end_ci >= cc
				? markdown_content.length
				: markdown_content.index_of_nth_char(end_ci);
			renderer.add(markdown_content.substring(start_byte, end_byte - start_byte));
			pos = end_ci;
		}
	}
}

int main(string[] args)
{
	var app = new TestMarkdown();
	return app.run(args);
}
