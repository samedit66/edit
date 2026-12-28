# Using edit

[Installation](#installation-and-updates) · [Command line](#command-line) · [Git](#git-sessions) · [Files](#files-and-drafts) · [Search](#search-and-history) · [Previews](#previews-and-images) · [Settings](#settings) · [Tools](#project-tools-and-trust) · [LSP](#language-servers) · [Shortcuts](#code-navigation) · [Formatting](#formatting) · [EditorConfig](#editorconfig)

Open edit from Finder and press **⌘O** to choose a file or folder, or **⌘N** to start a draft. Picking a file in this dialog opens its parent folder in the sidebar. Each window holds one project and one open file.

In Finder, select one or more text files and choose **Open With → edit**, or drag them onto the app icon. Each file opens in its own window with its parent folder in the sidebar. An empty welcome window takes the first file. Existing projects, drafts, and waiting sessions stay open.

## Installation and updates

Download `edit.dmg` and `edit.dmg.sha256` from the same [GitHub release](https://github.com/samedit66/edit/releases).
The prebuilt app requires Apple Silicon and macOS 14 or later. To check for download errors, run this in the folder containing both files.

```sh
shasum -a 256 -c edit.dmg.sha256
```

Expect `edit.dmg: OK`. If it fails, discard the download. The checksum verifies the bytes against the release file. It cannot verify the developer’s identity.

Open the DMG, drag **edit.app** to **Applications**, eject the image, then launch edit from Applications.
The disk image is unsigned. The app is ad hoc signed without an Apple Developer ID or Apple notarization.

If macOS cannot verify the developer, first confirm that you trust the source. After trying to open edit, go to **System Settings → Privacy & Security**, choose **Open Anyway** for edit if available, and confirm.
Stop if macOS reports malware or damage. See [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445).

To update, quit edit and replace the old app in Applications with the new copy. Check the installed version with `/Applications/edit.app/Contents/MacOS/edit --version`. For terminal setup or a source build, see the [README](../README.md#installation).

## Command line

After [setting up your PATH](../README.md#quick-start), pass one path per invocation. A folder becomes the project root. For a file, edit uses the nearest enclosing directory with `.git` or the file’s own directory.

```sh
edit .                     # Current directory
edit notes                 # Folder
edit notes/day.txt:42:15   # Line and optional column
edit -g notes/day.txt:42   # Also --goto
edit +42 notes/day.txt     # Line 42
edit -- -notes.txt         # Name starting with a dash
edit new.txt               # Create on first save, including autosave
edit renderer.bin          # Offer to inspect bytes
git diff | edit -          # Read stdin until EOF
edit --wait README.md      # Wait for the editing session
edit --help                # Also -h
edit --version             # Also -v
```

The standalone release binary opens the current directory with no arguments. The app bundle opens the welcome screen with no arguments. Use `edit .` for either build. A new file needs an existing parent directory. Input from stdin stays in a separate temporary directory as `stdin.txt`, including your edits.

By default, edit opens a new window and releases the terminal. `-n`, `--new`, and `--new-window` explicitly select this behavior.

| Option | When the calling program resumes |
| --- | --- |
| `-w`, `--wait` | When you close the window. Closing the original file with × also closes its window. Saving or switching files keeps the session open. |
| `--foreground` | When the app exits. The × button retains its usual behavior. |

For a waiting program, use `export EDITOR="edit --wait"` and `export VISUAL="edit --wait"`. In an ordinary waiting session, **File → Cancel Wait** (⌘.) saves your changes and exits with status 1. Git cancellation works differently.

## Git sessions

To use edit for one rebase, run `GIT_SEQUENCE_EDITOR=edit git rebase -i HEAD~3`. To make it your default for rebase plans and commit messages, run the following with edit on your PATH.

```sh
git config --global sequence.editor edit
git config --global core.editor edit
```

Launching with an existing `git-rebase-todo`, `COMMIT_EDITMSG`, `MERGE_MSG`, or `TAG_EDITMSG` file automatically enables waiting and shows **Git Rebase** or **Git Message**. Opening one from the tree or selecting the language manually only changes highlighting. Rebase plans highlight commands, abbreviations, `-C`, `-c`, and hashes. Messages highlight subjects and trailers such as `Signed-off-by:`. Both recognize `#` comments.

- **Save & Close** (⌘W) saves and confirms. **⌘S** only saves. Resolve write conflicts in **Review** first.
- **Return to File** brings back the original document. Closing or quitting while viewing another file first returns you to the original for review. Close again to confirm.
- **Cancel** (⌘.) exits with status 1 and discards the original draft, reversing edit’s own saves and autosaves to that file. External changes on disk take precedence. Other files keep their changes.

Canceling the initial plan prevents Git from starting the rewrite. During an ongoing rebase, cancellation ends only this editor invocation. Use `git rebase --abort` to abort the entire rebase.

## Files and drafts

Without a project, **⌘N** starts an Untitled draft backed by a temporary file. Press **⌘S** to choose a permanent location. When leaving a draft, save it, return to editing, or choose **Don’t Save** to remove the temporary copy.

The project tree lists folders before files at every level. Each group is sorted by name, ignoring case and comparing numbers by value (for example, `file2` comes before `file10`).

In a project, use the pencil button or the context menu on a folder or tree header. The circular arrow refreshes the tree. The active file has a stripe on the left. Error and warning counts appear separately on the right.

| Action | Control |
| --- | --- |
| Create a file | ⌘N, then choose a format or type a recognized extension |
| Create a folder | ⇧⌘N |
| Rename a file | Return in the tree, then Return to confirm or Esc to cancel |
| Move a file to Trash | ⌘⌫, then confirm |
| Close a file and keep the project | × beside the path |

The original file of a Git or `--wait` session is protected against renaming and deletion.

### Makefiles and justfiles

Open `GNUmakefile`, `makefile`, or `Makefile` to highlight targets, directives and variables. Tab defaults to a literal tab for Make recipes. Check the indentation settings if existing indentation, language preferences or EditorConfig select spaces.

Open `justfile`, `Justfile`, or `.justfile` to highlight recipes, attributes and `{{…}}` expressions. Run commands in your terminal. In Markdown, use `make` or `makefile` and `just` or `justfile` as code block labels.

### Saving and conflicts

Press **⌘S** to save immediately. By default, edit saves one second after the last change and immediately on focus loss, file switch, or close. External updates reload while preserving the cursor. If changes conflict, writing pauses. Choose **Review** to compare the disk version and save your work separately.

### File types and raw bytes

Click the language in the status bar, type a name, and choose with the arrow keys and Return. Esc cancels. This changes highlighting and preview while preserving the filename and how the file is saved. The choice persists by absolute path. Choose **Reset to Automatic** to clear it.

See [supported languages](../README.md#language-support). JSX and TSX recognize tag and attribute names. Style preprocessors share CSS rules. Eiffel highlights contracts and uses XML for `.ecf`. JSON and TOML highlight incomplete documents. Diffs show additions in green and removals in red.

Unrecognized UTF-8 text opens as **Unknown** with editing and autosave. For files over 8 MiB, choose **Check Text** to read and validate the entire file. If validation fails, choose **View Raw Bytes** or **Cancel** to return to the previous file.

Choose **Raw Bytes** in the language picker to save changes and inspect the file read-only. Each row shows the offset, up to 16 hexadecimal bytes, and ASCII with dots for nonprinting bytes. Use the arrows for 8 KiB pages. You can zoom, select, and copy. **Back to Text** resumes editing.

## Search and history

| Shortcut | Action |
| --- | --- |
| ⌘P | Search **Files** by partial name or choose **Text** to search project contents |
| ⌘F | Search the current file |
| ⌃Tab | Return to the previous file |
| ⌃− / ⌃⇧− | Go back or forward in location history |

Text search includes **Unknown** text files and groups matches by file. Search returns up to 100 results. Use ↑ and ↓ to select, Return to open at the match, and Esc to dismiss. Under **Aa**, **Smart Case** matches both `port` and `Port` for `port`, but only `Port` for `Port`. Choose **Match Case** or **Ignore Case** to override it.

Hold Control and use Tab, ⇧Tab, or the arrows to browse **Recent Files**. Release Control to open or press Esc to cancel. Clicking the path also opens the list. It keeps up to 30 distinct files until you switch projects or quit.

The toolbar arrows follow up to 100 locations, including jumps within a file. Jumping somewhere new after going back replaces the forward history. Changing projects clears history. Changing servers preserves it.

The status bar lets you copy the absolute path and jump to a line and column. The tree and **Files** restore the cursor and vertical scroll position by path across launches. Text matches and explicit command-line positions take precedence.

## Previews and images

Press **⇧⌘V** to switch between **Source** and **Preview** for Markdown, HTML, and SVG. Preview includes unsaved changes. Return to Source to edit. WebKit runs with document scripts disabled. Standalone HTML renders inline styles and blocks images and external resources.

### Markdown

[Open the sample](../Tests/Fixtures/markdown-preview.md) from the repository root to try tables, nested lists, quotes, tasks, footnotes, strikethrough, emoji codes, and GitHub alerts. Task checkboxes are read-only. Use `> [!TIP]` followed by a quoted line for an alert. Other kinds are `NOTE`, `IMPORTANT`, `WARNING`, and `CAUTION`.

Source keeps markup visible, bolds headings, and underlines links. Preview filters HTML using GitHub Flavored Markdown rules. Inside `<details>` leave blank lines after `</summary>` and before `</details>`.

- Label fenced blocks with a plugin ID or extension, such as `python`, `py`, `exs`, `tsx`, or `patch`. **Copy** excludes the fences. HTML examples stay literal.
- For scripts use `sh`, `bash`, `zsh`, `shell`, `shell-script`, or `shellscript`. For transcripts use `console`, `terminal`, `shell-session`, `shellsession`, `bash-session`, `sh-session`, or `zsh-session`. Source highlights prompts and commands, leaving output plain. With no prompt it highlights the block as a script. Commands never run.
- Heading links scroll within the document. Relative links can open project files at a heading. HTTP and HTTPS links open in the browser and `mailto:` opens your mail app.
- Local PNG, JPEG, GIF, WebP, and SVG paths resolve relative to the document inside the project. **Settings → Appearance → Load Remote Images in Markdown Preview** permits HTTPS images and badges. It defaults to off. Enabling it allows documents in **all projects** to contact image hosts.

### Images

Open PNG, APNG, JPEG, WebP, AVIF, GIF, HEIC, HEIF, BMP, TIFF, ICO, or ICNS from the tree, file search, or terminal. The viewer shows format, dimensions, and size and reloads changes from disk. It shows the first TIFF page, primary HEIF image, or largest ICO/ICNS variant.

- Toggle the transparency background between checkerboard, white, and black. Animated GIF, WebP, and PNG play automatically unless Reduce Motion is on. **Pause** holds the frame and **Play** resumes or restarts.
- Pinch or press ⌘+ and ⌘− to zoom. Click the percentage or press ⌘0 for 100%. **Fit** avoids enlarging small images. ⌘C copies the image.
- The grid button enables pixel mode for raster images, disables smoothing, and zooms to at least 800%, where pixel boundaries appear. Click again to turn it off.
- Raster images are read-only. **View Raw Bytes** opens the hex viewer. **Back to Image** returns.
- SVG opens as XML source. **⇧⌘V** renders it as an image with embedded styles, gradients, and masks. Zooming renders again up to 4096 pixels on the longest side.

## Settings

Press **⌘,** or click the gear. Search sections and options on the left. **⌘W** closes the active window. **Appearance** controls the theme, font size, and sidebar visibility and location. The sidebar starts on the right.

The status bar offers **Icy** (default), **Violet**, and **Monochromator**. Use ⌘− and ⌘+ (or ⌘=) for text and line numbers, or enter 10–36 pt and press Return or leave the field. Esc cancels. ⌘0 restores 16 pt. The app bundles Fira Code 6.2.

**Appearance → Text Editor** applies across projects and launches.

| Setting | Options |
| --- | --- |
| Auto Save | 500 ms, 1 s, 2 s, 5 s, or **On Focus Change** to disable the timer while retaining other save triggers |
| Wrap Lines | On by default. Turn off for horizontal scrolling. |
| Show Whitespace | **Selection** (default), **Always**, or **Never**. Spaces appear as · and tabs as →. |

In **Formatting**, **Language Servers**, and **Inlay Hints**, the language picker changes global preferences for that language without changing the open document. Use **Tools & Trust** for package overrides.

## Project tools and trust

When edit finds a server for a file, it asks whether to trust the folder. **Stay Restricted** keeps editing, search, highlighting, and saving available. It skips shell and mise environment loading, servers, external formatters, and version checks. **Trust Until Closed** lasts until closing or changing projects. **Always Trust This Project** also applies to future changes in that folder.

Only trust familiar projects. Shell profiles, manager settings, tools, and child processes can run code, read files, and use the network with your permissions. **Settings → Tools & Trust → Trust → Revoke Project Trust** stops tools launched by edit. Earlier actions and detached processes can persist.

See the [server and formatter list](../README.md#language-support). Install the tools separately. In **Settings → Tools & Trust → Project Tools**, choose a root, interpreter, server, formatter, or executable for the detected package. Expand **Executable Paths** under **Language Tools** to select a binary, reveal it in Finder, or copy its path. Package choices override window root settings, which override global language preferences. Explicit paths stay pinned if a tool disappears. Choose **Automatic** to resume discovery.

The window root bounds trust and discovery. edit checks ancestors of the file up to that boundary or a nested Git repository. The tree and search retain the whole window scope. Under **Status**, **Environment Details** shows selected paths and sources without variable values. **Installed Versions** shows version checks. Return to **Project Tools** to reset package overrides with **Reset Project Tools…**. Use **Search Paths** to add or remove executable directories for all projects. Select the trust indicator in the header to manage the current project and saved folders.

### Environment selection

When launched from the command line, edit uses the environment it inherited from the terminal. When opened from Finder, edit loads exported variables from an interactive login shell in your home directory after you trust the project. **Refresh Tools** retries failed environment loads. Tools launch directly without shell aliases or functions.

Choose **Project Tools → Environment** for the package and language.

| Choice | How it works |
| --- | --- |
| Automatic | Checks from the working root up to the search boundary. Uses mise for `mise.toml`, `.mise.toml`, their local variants, and `.config/mise/config.toml`. For `.tool-versions`, considers installed managers, shim order on PATH, and active mise. Choose manually if ambiguous. Defaults to Shell without configuration. |
| Shell | Keeps the inherited or loaded shell environment, including active shims. |
| mise | Runs `mise exec -- /usr/bin/env -0` in the working root with automatic installation disabled. edit never runs `mise trust`. Check mise configuration and trust in your terminal if loading fails. |
| asdf | Prepends `$ASDF_DATA_DIR/shims` or `~/.asdf/shims` to PATH. The shim selects the version at launch. |

Managers interpret their own configuration and may use settings outside the project. Explicit paths and package tools can take priority over PATH. Servers and CLI formatters run in the working root. Environment loading errors block launch.

**⚠ mise** means a requested version is missing and edit selected a system program. Launch remains available. Click the warning and check **Environment Details** for the version and actual path. The warning clears when mise confirms installation. This check uses `mise ls --current --no-global --offline --json` and skips the warning if the query is unavailable.

Files in one working root share an environment. About once a second, edit checks known configuration files, `.env`, the selected shim directory, and the mise installation index when applicable. Installing tools or running `asdf reshim` triggers rediscovery. After changing shell profiles or sourced files, choose **Reload Environment**. Environment changes restart the active server.

### Language-specific discovery

- **Python** defaults to **basedpyright**. Install it separately with `uv tool install basedpyright` or make `basedpyright-langserver` available on PATH. edit passes `--stdio`. You can also select **ty** in **Language Servers**.

  edit checks `pyproject.toml`, `setup.py`, `setup.cfg`, uv workspaces, and `.venv`, `venv`, `env`, or `.env` directories with `pyvenv.cfg`. Simple numeric `requires-python` constraints apply when the version is known. **Choose Environment Folder…** preserves virtual environment symlinks and sets `configuration.environment.python` for ty. In Automatic mode, ty can use its own configuration. A local Ruff can work alongside a global ty.
- **Elixir** uses the nearest `mix.exs` and literal `apps_path` in umbrellas. For dynamic settings, select the shared root manually. Discovery never evaluates `mix.exs`.
- **JavaScript and TypeScript** use Node, local `node_modules/.bin`, and the TypeScript SDK. Discovery understands `workspaces` arrays in `package.json` and simple `packages` lists in `pnpm-workspace.yaml`. It skips execution of PnP and bundler configuration.
- **Swift** checks SwiftPM, BSP, Xcode, and installed toolchains. Full Xcode indexing may require a separate build server.
- **Rust** requires installed components behind rustup proxies. rustfmt requires a known edition. Discovery skips builds when identifying Cargo workspace members.
- **Eiffel** uses gelsp and answers `workspace/configuration`. Select an ECF under **Project Tools** if several exist. The default target is optional. XML containing external declarations is skipped.

Discovery handles simple literals and one wildcard per path segment. For complex TOML, YAML, PEP 440 constraints, rustup, or Mix settings, verify paths in **Environment Details**.

## Language servers

Open the language picker in the status bar to see the current server and its status. **No LSP** means no server is selected. If the server is unavailable, choose **Tools & Trust → Status → Refresh Tools**. The status shows when edit checks tools, starts the server, or reconnects. If the server remains unavailable, check the time of the last check and the reason shown below the server name.

Choose a server or **None** under **Settings → Language Servers**. **Add Server…** activates a custom server. Pick an executable and enter one argument per line without shell quotes, for example `pyright-langserver` with `--stdio`. Paths containing spaces stay together. Edit or remove entries under **Custom Servers**. Confirm **Remove** to delete the configuration and keep the executable on disk. Removing the global selection restores the language default.

Servers receive document text and must support stdio and UTF-16 positions. edit uses one active server per language and shares a process among compatible documents. Changing the root, server, or environment may restart it. Both push and pull diagnostics are supported.

### Diagnostics and hints

Hover over underlined text to read diagnostics for the current buffer. Click the status bar counts or press **⌘⇧M** for **Problems**. Choose **Project** or **Current File**. Filter by path, message, source, or code. Each of four severity icons shows the filtered count and toggles visibility. F8 and ⇧F8 cycle through matches. Click a row to open the file and expand details, copy the message, follow related locations, or use **Quick Fix…** when available. ↑ collapses details.

In **Language Servers**, toggle **Semantic Highlighting**. Under **Inlay Hints**, toggle type and parameter hints separately per language. Hints require server support and stay outside selections, copied text, and saved files. Hover for details, ⌘Click to follow a supplied location, or choose **Insert Type Annotation** if the server provided an edit. ⌘Z undoes it.

### Completions and signatures

Suggestions appear after two name characters or a server trigger such as a dot, including when you type it over selected text. Press **⌃Space** or choose **Edit → Show Completions** if macOS uses the shortcut. Browse with arrows or Page Up/Down, scroll documentation with ⇧Page Up/Down, and accept with Return, Tab, or a click. Esc dismisses.

An offered import is applied with the completion, such as `defaultdict` from `collections`. ⌘Z undoes both. In snippets, Tab and ⇧Tab move between fields and Esc exits. Try `Enum.ma` in a Mix project with Expert (`--stdio`) and select `map(enumerable, fun)`.

As you type arguments, the active parameter is highlighted. **Edit → Show Signature Help** (⌃⇧Space) opens signatures manually. Switch overloads with ↑ and ↓.

## Code navigation

| Action | Shortcut |
| --- | --- |
| Go to Definition | ⌘Click or F12 |
| Go to Implementation | ⌥⌘Click or ⌥F12 |
| Go to Type Definition | ⌃F12 |
| Find All References | ⇧F12 |
| Next / Previous Reference | ⌥F8 / ⌥⇧F8 |
| Go to Symbol in File / Project | ⌘⇧O / ⌘T |
| Show Hover | ⌥⌘K |

Hover for 400 ms by default to see signatures and documentation. Diagnostics appear first on underlined text. Pin the card or press ⌥⌘K and scroll with Page Up/Down. Repeat the shortcut to switch between documentation and diagnostics. Esc closes it. **Settings → Diagnostics** controls automatic hover, delay, and Quick Fix visibility. Manual hover remains available.

Choose among multiple definitions in the results list. Jumps within a file keep unsaved text and undo history. Switching files saves with conflict checks. Local definitions outside the project can open without changing its root. For Python implementations, edit looks for `.py` or `.pyw` and falls back to definitions, possibly a base class. If only `.pyi` stubs are available, the cursor stays put.

In **⌘P**, type `@name` for file symbols or `#name` for project symbols. A lone `@` selects the current symbol. Project search starts with the first letter and uses the active file’s server. Escape literal leading characters with `\@` or `\#` in Files. Text mode treats both literally.

Servers can highlight occurrences under the cursor. Filter references by path or line text and toggle **Include Declaration** to query again. Use arrows, Return, and Esc to navigate, open, and close. Reference shortcuts cycle through the full list. **Navigate → Show Last References** restores the selection and filter. Use ↻ to refresh while keeping the path and position. Search again after editing the source.

### Refactoring

Use **F2** to rename a symbol, **⌘.** for code actions on a name, diagnostic, or selection, and **⌥⇧O** to organize imports manually. Rename and code actions also appear in the context menu. Python rename options include ty, BasedPyright, and pylsp. For import sorting, try Ruff with the argument `server`.

Review multi-file changes by expanding files in the comparison. Return applies all changes and Esc cancels. Request edits again if files changed. Dynamic attributes and unknown types can hide references. Run project tests after renaming a public method.

Use ⌘Z for local changes. **Edit → Undo Project Edit / Redo Project Edit** keeps one project operation in memory until you switch projects or quit. Further changes to affected files can block undo. Applying a project edit also saves pending text in the affected open document. Undo keeps that text.

Only text edits within the project are supported. Actions requiring server commands show an explanation. Refactoring is disabled during cancellable external editing sessions.

### Connection recovery

On disconnect, malformed transport data, or startup timeout, edit retries once with the same trusted server and environment. Another failure within a minute requires a manual restart. Recovery resends current text and leaves prior diagnostics **Pending** with fixes disabled until refreshed. Formatting, rename, and code actions require a new request.

Under **Tools & Trust → Status**, choose **Restart Server** after dependency changes or inspect **Last Issue** and **Recent Events**. **Copy Diagnostics** includes status and up to 30 session events, excluding source, arguments, paths, and arbitrary server messages. The environment’s **Copy Report** includes local paths.

LSP header errors report the message number, header size, and first case-sensitive `Content-Length:` offset. A positive offset may indicate unexpected leading data. Invalid JSON-RPC reports body size. Neither includes response or document text.

## Formatting

Choose **Settings → Formatting → Formatter** per language or **Tools & Trust → Project Tools → Formatter** per package. **Inherit** uses project settings and **Use Global Setting** at the root restores language preferences. You can keep ty for suggestions and use Black for formatting. **Automatic** can use a capable active server or a configured CLI fallback such as Ruff for Python. **None** disables formatting.

| Action | Shortcut |
| --- | --- |
| Format Document | ⌥⇧F |
| Format Selection | ⌃⌥F |
| Cancel request | Esc |
| Undo result | ⌘Z |

Both commands appear under **Edit** and in the context menu. Black expands selections to whole lines. Ruff accepts ranges. Blue and the tested Expert version format whole documents. If neighboring lines change, review the comparison before applying.

**Format on Save** defaults to off and runs only on explicit save. Autosave, file switches, and closing skip it. On failure, edit reports the error and saves your input with normal conflict checks.

LSP document and range formatting are negotiated separately. Both send the current document, UTF-16 positions where applicable, and effective `tabSize` and `insertSpaces`. On-type formatting stays off. A `null` response means no edits and keeps the selected tool. Expert may return it while indexing. Retry after indexing.

### Custom formatters

In **Settings → Formatting → Add Formatter…**, supply a name and a trusted executable or path. For `ruff format --stdin-filename {file} -`, set **Executable** to `ruff` and enter one argument per line in **Document arguments**.

```text
format
--stdin-filename
{file}
-
```

The process runs directly in the working root with your permissions. Omit shell quotes. Read the full UTF-8 buffer from stdin, return the full document on stdout, and send diagnostics to stderr. Use a mode that leaves the source file untouched and exits with zero on success. **Selection arguments** is a separate complete list. Leaving it blank disables selection formatting.

| Placeholder | Value |
| --- | --- |
| `{file}`, `{filename}`, `{directory}`, `{project}` | Full path, filename, containing directory, project root |
| `{tabSize}`, `{insertSpaces}` | Indent width and `true` or `false` |
| `{maxLineLength}` | EditorConfig `max_line_length`. Missing values prevent launch. |
| `{startLine}`, `{startColumn}` | Selection start |
| `{endLine}`, `{endColumn}` | Exclusive end |
| `{lastLine}` | Last affected line, inclusive |

Substitution happens once per argument. CLI positions start at one and columns count Unicode scalars. Black accepts `--line-ranges={startLine}-{lastLine}`. For Ruff, enter `--range` and then `{startLine}:{startColumn}-{endLine}:{endColumn}` on the next line.

Commands have ten seconds. Standard streams use temporary files in a private directory removed afterward. Launch failures, invalid UTF-8, and empty output for nonempty input invalidate edits. Both CLI and LSP check the buffer and disk. Changing text, server, or formatter cancels a pending request.

## EditorConfig

edit reads [EditorConfig](https://spec.editorconfig.org/) files from the document folder up to `root = true` or the filesystem root, even above the project. Closer files and later matching sections win. `unset` clears inherited rules. Disk checks pick up changes. Click indentation and line ending details in the status bar to see tab width and configuration links. Project rules override language preferences without changing them.

| Property | Behavior |
| --- | --- |
| `indent_style`, `indent_size`, `tab_width` | Control indentation, displayed tabs, and formatter options |
| `end_of_line` | LF, CRLF, or CR. Otherwise Enter uses the first existing ending or LF. |
| `trim_trailing_whitespace`, `insert_final_newline` | Clean up edited files on explicit save, switch, and close |
| `charset` | `utf-8-bom` adds a BOM and `utf-8` removes it. Otherwise the original BOM is preserved outside text, search, and LSP. |
| `max_line_length` | Draws a column guide without inserting line breaks |

Other encodings and `spelling_language` are unsupported. Explicit save applies line endings and cleanup after formatting. Leaving an edited file applies them even after autosave. Timer and focus saves preserve raw input.

Tab and ⇧Tab adjust one or several lines. Enter continues indentation. Backspace in leading whitespace returns to the previous level. Without explicit rules or language settings, edit samples up to 500 nonempty lines in the first 64 KiB. Ambiguous results keep language defaults. Check **Detected from File** or choose **Reset Language Indentation** to clear an override.

The editor highlights `.editorconfig` sections, keys, values, and comments. Globs support ranges such as `[a-z]`. Put a literal hyphen first, as in `[-az]`.

[Plugin development](plugin-development.md) · [Integration tests](../Tests/README.md) · [Design principles](design-principles.md)
