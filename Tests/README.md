# Integration tests

Run `swift test` from the repository root. The default suite uses a local test server. The checks below opt into installed tools and external project checkouts. Use trusted sources, especially when running project tests. See [tool discovery](../docs/README.md#project-tools-and-trust) for installation paths and environment selection.

## Completions and signatures

Install ty, basedpyright-langserver, pylsp, Expert, and Elixir. Set `EDIT_EXPERT` to an absolute path if Expert is outside PATH. These tests use temporary projects and isolated settings.

```sh
EDIT_TEST_TY=1 EDIT_TEST_COMPLETION=1 EDIT_EXPERT="$PWD/.build/tools/expert" swift test
```

## Standalone files

`singleFileLSP` opens each file in its own directory without Git or project metadata. It checks the working directory and language, grants trust, and requests completions and hover information from the default server.

Make ty, Expert, Elixir, Node.js, typescript-language-server, TypeScript, SourceKit-LSP, rust-analyzer, and Gobo gelsp available through PATH or automatic discovery.

```sh
PATH="$PWD/.build/tools:$PATH" EDIT_TEST_SINGLE_FILE=1 swift test --filter 'singleFileLSP|switchStandaloneRustFiles'
```

Coverage includes `.py`, `.exs`, `.js`, `.jsx`, `.ts`, `.tsx`, `.swift`, `.rs`, and `.e`. `switchStandaloneRustFiles` checks the server PID, completions, and hover while switching between two files and back. The default suite checks message order and accumulated paths against the local server.

## Symbols and references

Place `coloredstrings` with `src/coloredstrings/logger.py` and `jason` 1.4.5 with `lib/jason.ex` under one directory. Expert creates an index. Point `EDIT_SYMBOL_PROJECTS` at their parent.

```sh
EDIT_SYMBOL_PROJECTS=/path/to/checkouts EDIT_EXPERT="$PWD/.build/tools/expert" \
  EDIT_TEST_TY=1 EDIT_TEST_COMPLETION=1 swift test
```

Add `--filter realSymbolNavigation` to isolate navigation. Tests locate `StyleBuilder` and `Encode.encode`, open results in other files, navigate back, and repeat without declarations.

## Refactoring

Install ty, basedpyright-langserver, pylsp, Ruff, and Expert. Use the same checkout layout with the full Jason 1.4.5 source. Tests operate on temporary copies. To run the projects’ own suites, fetch Jason dependencies with `MIX_ENV=test mix deps.get --only test` in its checkout and supply Python 3.11+ with pytest.

```sh
EDIT_REFACTOR_PROJECTS=/path/to/checkouts \
EDIT_REFACTOR_PYTHON=/path/to/venv/bin/python \
EDIT_EXPERT="$PWD/.build/tools/expert" \
swift test --filter realRefactoring
```

Omit `EDIT_REFACTOR_PYTHON` to verify edits and undo without pytest or `mix test`. For documentation scrolling run `EDIT_TEST_TY=1 swift test --filter realScrollableHover`.

## Formatter comparisons

Prepare coloredstrings and jason as for refactoring. Install ty, basedpyright-langserver, Ruff, Black, Blue, and Expert. Install python-lsp-server and autopep8 in the same environment for pylsp.

```sh
EDIT_FORMAT_PROJECTS=/path/to/checkouts \
EDIT_FORMAT_PYLSP=/path/to/venv/bin/pylsp \
EDIT_REFACTOR_PYTHON=/path/to/pytest-venv/bin/python \
EDIT_EXPERT="$PWD/.build/tools/expert" \
swift test --filter realFormatting
```

Each case gets its own project copy. Tests format a modified buffer, repeat, undo, redo, and compare the result with a direct formatter invocation. Setting `EDIT_REFACTOR_PYTHON` also runs pytest or `mix test` on the result.

## Diagnostics, highlighting, and hints

Place coloredstrings, httpx, jason, and decimal in one directory. Install ty, basedpyright-langserver, pylsp, Ruff, and Expert. Set `EDIT_FORMAT_PYLSP` for a separate pylsp environment.

```sh
EDIT_PRESENTATION_PROJECTS=/path/to/checkouts \
EDIT_EXPERT="$PWD/.build/tools/expert" \
swift test --filter realPresentation
```

On temporary copies, the test introduces errors, checks diagnostics and available display features, changes the theme, restores text, saves, and disconnects. It also checks navigation to a closed file and back with ty, and symbol recovery after syntax repairs with Expert.

## Discovery and server startup

Use temporary projects to check local installations.

- `EDIT_TEST_TOOLS=1 swift test` covers SourceKit-LSP, gelsp, and formatting with Ruff, Mix, swift-format, and rustfmt.
- `EDIT_TEST_TY=1` adds switching between two environments without installing packages.
- `EDIT_TEST_COMPLETION=1` requires ty, BasedPyright, pylsp, and Expert. Use `EDIT_EXPERT` to locate Expert.

```sh
EDIT_TEST_SERVERS=1 swift test --parallel --filter realLanguageFeatures
```

This creates separate JavaScript, TypeScript, Rust, and Swift projects. Install Node, typescript-language-server, TypeScript, Cargo, rust-analyzer, and SourceKit-LSP. For local discovery set `EDIT_NODE_MODULES` to a prepared `node_modules` directory with TypeScript and its server. The test copies it into each JS/TS project. Set `EDIT_RUST_ANALYZER` to the full binary path to add its directory to test project settings. Tests install nothing. They check trust prompts, type information, definition jumps, and symbol updates before saving.

## EditorConfig and Markdown

Run `scripts/test-editorconfig.sh` with Swift, Git, CMake, and CTest. The first run downloads a pinned revision of [editorconfig-core-test](https://github.com/editorconfig/editorconfig-core-test) into `.build`. Subsequent runs work offline.

For a manual preview check, open the repository in edit, select the [Markdown fixture](Fixtures/markdown-preview.md), and press **⇧⌘V**.
