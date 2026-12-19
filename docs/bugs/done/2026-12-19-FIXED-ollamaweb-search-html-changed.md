# Ollama.com search HTML changed; live model search parse is stale

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 There was test code for Ollama model searching.
- 🔷 It looks currently broken, possibly because the website was updated.

### Success scenario

- `oc-test-ollamaweb --live llama` returns hits with description and pull counts filled from the current ollama.com search HTML.
- `oc-test-ollamaweb --live xenia` returns namespaced user-model hits (`user/model` slugs), not an empty list.
- Tags-page refine still fills tag rows, and also fills downloads and capability features from the current tags HTML.
- Offline `meson test --suite ollamaweb` passes against refreshed fixtures, including a namespaced search snapshot.

### Current behavior

- What you said
  - Test code for Ollama model searching is currently broken; the website may have been updated.
- CLI
  - `./build/examples/oc-test-ollamaweb --live llama`
  - `./build/examples/oc-test-ollamaweb --session llama`
  - `./build/examples/oc-test-ollamaweb --live xenia`
  - `./tests/test-ollamaweb-parse.sh ./build`
- Observable outcome
  - Offline fixture tests still pass (6 parse + merge).
  - `--live llama` prints `hits=20`.
  - Those 20 rows have empty `description` and omit `pulls`.
  - `--live xenia` prints `hits=0`.
  - Parsing live `https://ollama.com/search?q=llama&o=newest` yields 0 rows.
  - Live tags parse for `gemma3` still fills 29 tags, with no `downloads` and no `features`.

### Codebase observed behavior

- [`libollamaweb/Search/Parser.vala`](../../../libollamaweb/Search/Parser.vala) `parse_search` selects result rows with `/library/` links only.

```vala
			unowned Xml.XPath.NodeSet? nodes = this.eval_nodes(
				ctxt,
				"//*[@id='searchresults']//li[@x-test-model]"
				+ " | //ul[@role='list']/li[@x-test-model]"
				+ " | //*[@id='searchresults']//ul[@role='list']/li[.//a[starts-with(@href,'/library/')]]"
			);
```

- `parse_row` reads description from `p[contains(@class,'text-neutral-800')]` and pulls from `x-test-pull-count` or a sibling of the text `Pulls`.
- `page_features` requires `flex-wrap` and `space-x-2` around `bg-indigo-50` spans.
- `page_downloads` reads only `//*[@x-test-pull-count]`.
- [`examples/oc-test-ollamaweb.vala`](../../../examples/oc-test-ollamaweb.vala) `--live` / `--session` hit the real site; [`tests/test-ollamaweb-parse.sh`](../../../tests/test-ollamaweb-parse.sh) only checks stored HTML.
- Current search rows use `a[href="/user/model"]` for namespaced models, `p.line-clamp-2.text-black` for the blurb, and `span[title="N downloads"]` for the count. Tags pages dropped `x-test-pull-count` and use `flex flex-wrap gap-2` for capability badges.

### Debugging

#### Current debug output

- After parser update, live CLI, 2026-12-19

```
q='llama' hits=40
q='xenia' hits=23
```

- Before parser update, live CLI, 2026-12-19

```
q='llama' hits=20
q='llama' hits=20 refine_queue=20
q='xenia' hits=0
```

- Parse of curl snapshot `https://ollama.com/search?q=llama`

```
parse-only hits 20
{"slug":"llama4","name":"llama4","description":"","features":["vision","tools"]}
```

- Parse of curl snapshot `https://ollama.com/search?q=llama&o=newest`

```
hits 0
```

- Parse of curl snapshot `https://ollama.com/library/gemma3/tags`

```
{'slug': 'gemma3', 'downloads': None, 'features': None, 'refined': True}
tags 29
```

- Offline suite against stored July fixtures (before refresh)

```
ollamaweb parse: 6 passed, 0 failed
PASS search-double-merge
```

- Offline suite after fixture refresh

```
ollamaweb parse: 7 passed, 0 failed
PASS search-double-merge
```

#### Debug code added (remove when complete)

None.

### ✔️ Proposed fix

Same pattern as [`docs/bugs/done/2026-07-19-FIXED-libollamaweb-model-search-broken.md`](2026-07-19-FIXED-libollamaweb-model-search-broken.md): extend the HTML selectors for the new markup, keep the old selectors, refresh fixtures.

#### Replace with — [`libollamaweb/Search/Parser.vala`](../../../libollamaweb/Search/Parser.vala) `parse_search` row XPath

```vala
			/* Pre-2026-07: li[@x-test-model]. 2026-07: /library/ rows. 2026-12: namespaced /user/model rows. */
			unowned Xml.XPath.NodeSet? nodes = this.eval_nodes(
				ctxt,
				"//*[@id='searchresults']//li[@x-test-model]"
				+ " | //ul[@role='list']/li[@x-test-model]"
				+ " | //*[@id='searchresults']//ul[@role='list']/li"
			);
```

#### Replace with — `parse_row` description and pulls fallbacks

```vala
			model.description = this.text(anchor, ".//p[contains(@class,'text-neutral-800')]");
			if (model.description == "") {
				model.description = this.text(anchor, ".//p[contains(@class,'line-clamp-2')]");
			}
			var pulls_text = this.text(anchor, ".//*[@x-test-pull-count]");
			if (pulls_text == "") {
				pulls_text = this.text(
					anchor,
					".//span[contains(normalize-space(.),'Pulls')]/preceding-sibling::span[1]"
				);
			}
			if (pulls_text == "") {
				pulls_text = this.text(anchor, ".//span[contains(@title,'downloads')]");
			}
			model.pulls = this.parse_count(pulls_text);
```

#### Replace with — `page_features` and `page_downloads`

```vala
			unowned Xml.XPath.NodeSet? caps = this.eval_nodes(
				ctxt,
				"//div[contains(@class,'flex-wrap') and contains(@class,'space-x-2')]"
				+ "//span[contains(@class,'bg-indigo-50')]"
				+ " | //div[contains(@class,'flex-wrap') and contains(@class,'gap-2')]"
				+ "//span[contains(@class,'bg-indigo-50')]"
			);
```

```vala
			unowned Xml.XPath.NodeSet? nodes = this.eval_nodes(ctxt, "//*[@x-test-pull-count]");
			if (nodes != null && nodes.length() > 0) {
				model.downloads = this.parse_count(this.node_content(nodes.item(0)));
				return;
			}
			nodes = this.eval_nodes(
				ctxt,
				"//span[contains(normalize-space(.),'Downloads')]/preceding-sibling::span[1]"
			);
			if (nodes == null || nodes.length() == 0) {
				return;
			}
			model.downloads = this.parse_count(this.node_content(nodes.item(0)));
```

#### Fixtures

- Refresh `tests/data/ollamaweb/search-*.html` and `tags-*.html` from the current site.
- Add `search-q-xenia.html` for namespaced rows.
- Regenerate `*.expected.json` with `oc-test-ollamaweb --write-golden`.
- Update [`tests/data/ollamaweb/README.md`](../../../tests/data/ollamaweb/README.md).

### LLM

- ℹ️ Prior same-surface fix: [`docs/bugs/done/2026-07-19-FIXED-libollamaweb-model-search-broken.md`](2026-07-19-FIXED-libollamaweb-model-search-broken.md)
- ℹ️ Live CLI: [`examples/oc-test-ollamaweb.vala`](../../../examples/oc-test-ollamaweb.vala)
- ℹ️ Snapshots during debug: `/tmp/ollamaweb-debug/`
- ✔️ Root cause: ollama.com search/tags HTML changed again (tailwind `v=e0e6cce4…`). Offline tests still pass because fixtures are the July snapshots.
- ✔️ `--live llama` still finds library slugs, so the failure is easy to miss unless description/pulls or a namespaced query is checked.
- 🚫 Cloud badges stay `bg-cyan-50`; July goldens already omitted `cloud` from search features. Leave that as-is.
- ✔️ Parser + fixtures applied. Live `--live llama` → 40 hits with descriptions; `--live xenia` → 23 namespaced hits. Offline suite 7 parse + merge PASS.
- ✔️ Tags HTML parse: gemma3 downloads 42.7M, features `vision`, 29 tags.
- ℹ️ `--session --refine gemma3` saved one refined row then stalled in the 1 s throttle `yield` in [`libollamaweb/Search/Session.vala`](../../../libollamaweb/Search/Session.vala) (`throttle_done` is set by the timeout, but the coroutine is not resumed). Separate from the HTML parse break; not changed in this pass.
- ℹ️ `ninja -C build` cannot write root-owned `build/.ninja_log`; `libollamaweb.so` was compiled and linked with the same commands ninja listed.
- Coding-standards slugs for the Vala edit: `temporary-variables`, `this-prefix`, `reducing-nesting`, `switch-case`, `defensive-code-null-checks`, `method-names-new-methods`, `line-length-breaking`, `brace-placement`, `gee-hashmap-access`, `gee-arraylist-access`, `avoiding-nullable-types`, `agent-compliance-gate`.
- ✅ 2026-12-19: user asked to archive ticked reports out of `docs/bugs/`.
