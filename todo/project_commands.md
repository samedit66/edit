# Project Commands in edit

Planned work, independent of the LSP milestones. Commit each step from PC.1 through PC.10 separately.

## Goal

Discover recipes in the open project’s `justfile`, show descriptions and parameters, run the chosen recipe, and display output below the editor. Keep one source of commands for edit, the terminal, and CI. Avoid manual registration, JSON settings, and new editor dependencies.

The intended workflow is to open a project, press ⌘⇧R, type `test`, choose a recipe, and press Return. If a test fails, click its path in the output, fix the error, and press ⌘R to rerun. Use navigation history to return to the previous location.

Keep three responsibilities separate.

- LSP provides diagnostics, hints, navigation, and refactoring.
- A formatter reads the buffer on stdin and returns the full text on stdout. ⌘Z can undo the result.
- Project Commands operate on disk. For example, `just format` may rewrite the whole project and `just serve` may run until stopped.

## Architecture

Keep the implementation in `Sources/edit`. No new dependencies or PluginAPI changes are needed at this stage.

| File | Responsibility |
| --- | --- |
| `ProjectCommands.swift` | Current project state, recipe cache, last command, and active run |
| `JustCommandProvider.swift` | Finding the justfile, reading metadata, and preparing arguments |
| `CommandRunner.swift` | Launch, stream reading, and process group shutdown |
| `CommandOutput.swift` | Text buffer, control sequences, and links |
| `CommandPicker.swift` | Recipe search, keyboard selection, and parameter entry |
| `CommandPanel.swift` | Output panel and process controls |

Have `Workspace` own `ProjectCommands` as it owns `ProjectSearch`. Update UI state on the main thread. Run discovery, stream reading, and large data processing in the background. Reset state on project changes. Discard stale responses using the run ID and project root.

Keep the runner independent of the recipe source with these models.

- `ProjectCommand` holds ID, qualified name, description, groups, aliases, and parameters.
- `CommandParameter` holds name, required status, default description, passing convention, and allowed value count.
- `CommandInvocation` holds executable URL, argument array, and working directory.
- Track idle, preparing, running, stopping, success, failure with exit code, and cancellation. Record each run’s ID, command, arguments, root, start and end times, and output.

Persist only panel height in UserDefaults. Keep the last command, arguments, and output in memory until the project changes or edit closes. Avoid a persistent log.

## PC.1. Tool discovery and environment

1. Resolve `just` through existing project tool discovery and environment settings.
2. Check project trust before metadata queries and execution. Revoking trust must stop the active command and block new runs.
3. Pass the expanded PATH to just so recipes can find uv, mix, and elixir when launched from Finder. Preserve other environment variables.
4. Test Finder and terminal launches, paths with spaces, a missing executable, and LSP and CLI formatter regressions. Preserve the `CLIFormatting.swift` contract.

## PC.2. Find and read the justfile

1. Look for `justfile`, `Justfile`, and `.justfile` directly in `Workspace.root`, respecting filesystem case sensitivity. Follow just’s ambiguity rules or show a clear error. Skip ancestors and nested projects.
2. Reuse `Target` in `Project.swift`. Use the opened folder itself or, for a file, its nearest ancestor containing `.git` or its own directory.
3. Request metadata with an explicit file. The following command was verified locally with just 1.60.0.

   ```sh
   just --justfile /project/justfile --dump --dump-format json
   ```

4. Decode the response in memory using Decodable. Keep the JSON dump off disk. Never run recipes or `just --evaluate` to list commands.
5. Show public recipes, documentation, parameters, groups, and imports. Hide private recipes using metadata. Search aliases without duplicate rows. Use qualified module names such as `db::migrate`. Leave dependencies and expression evaluation to just.
6. Distinguish a missing file, missing just, empty list, syntax error, and incompatible response. Show just’s message and offer to open the file or retry discovery.
7. Test zero-argument and parameterized recipes, groups, privacy, modules, aliases, and imports with fixtures and real just.

## PC.3. Project state and refresh

1. Check for the file when opening a project. Fetch metadata on first opening the command list. Require explicit user action to execute a recipe.
2. Reuse the `Window.swift` timer for lightweight change checks. Avoid invoking just every second.
3. Invalidate the cache on justfile creation, modification, rename, and deletion. Refresh an open list after saving in edit. Recheck imports and modules when reopening. Query metadata again if dependencies cannot be enumerated reliably.
4. Add **Refresh Commands** and **Open Justfile**. Block stale recipes after a failed refresh.
5. Cover every change to `Workspace.root`, including `changeRoot()` and direct assignment when saving elsewhere. Clear cache, arguments, output, and last command. Test switching projects while loading recipes.

## PC.4. Run and stop

1. Launch just directly with an argument array, explicit justfile path, and `Workspace.root` as the working directory. Avoid shell strings. Close stdin for noninteractive runs.
2. Allow one active command per project with no fixed timeout. Offer **Cancel** or **Stop and Run** for a second request. Wait for the first process to finish.
3. Read stdout and stderr independently and asynchronously. Refer to `LSPTransport.swift` while keeping a separate lifecycle. Drain both streams after exit. Distinguish exit status, signal, cancellation, and launch failure.
4. Create a separate process group and verify `posix_spawn` on macOS. Send SIGINT to the group, then SIGTERM after a delay and SIGKILL for stuck processes. Never signal the editor’s own group. Handle detached processes separately.
5. Test fast success, failure, simultaneous heavy output, a long-running server, hangs, repeated stops, and child cleanup. A stopped local server must release its port.

## PC.5. Command picker and arguments

Use a separate overlay modeled on project search. Keep argument state independent of `ProjectSearch`. Show recipe name, description, group, parameters, last command, source file, and result count. Filter by name, description, and aliases.

Check these proposed shortcuts for conflicts with existing app and system commands.

| Action | Shortcut |
| --- | --- |
| Run Project Command… | ⌘⇧R |
| Run Last Command | ⌘R |
| Stop Command | ⌘⌥. |
| Toggle Command Output | ⌘J |
| Select row | ↑ ↓ |
| Open form or run | Return |
| Close list or form | Esc |

Add a **Run** menu in `main.swift` with these commands, **Clear Command Output**, **Refresh Commands**, and **Open Justfile**. Add **Run Project Command…** to **More** in `Toolbar.swift` without a permanent toolbar button.

### Parameter form

| Recipe | Behavior |
| --- | --- |
| `test:` | Run immediately on explicit selection |
| `test path:` | Require one field |
| `serve port="8000":` | Allow the default |
| `build target mode="debug":` | Show required and optional fields |
| `test *args:` | Accept zero or more separate arguments |
| `test +args:` | Require at least one argument |

- Support named parameters and flags when described by the installed version of just. Explain unsupported forms.
- Leave default expressions unevaluated. Omit optional arguments when ordering permits. Never shift later values into a skipped positional slot.
- Add **Current File**, **Absolute Path**, **Current Directory**, **Current Line**, **File and Line**, and **Choose File…**. Use project-relative paths for Current File. An Elixir example is `test/jason_test.exs:42`.
- Preview the final command and arguments before running from the form. Pass each value separately, including paths with spaces. Recommend exported parameters and quoting for values in shell recipes.
- Revalidate the recipe and parameters before repeating. Never add `--yes`. Warn about `[confirm]` limitations without an interactive terminal.
- Test keyboard navigation, cancellation, focus restoration, empty fields, repeats, and no open file.

## PC.6. Output panel

1. In `Window.swift`, place the existing document area and `CommandPanel` inside a `VSplitView`. Keep the project tree full height on either side. Preserve the status bar and special session panel.
2. Use a read-only `NSTextView` inside an `NSScrollView`. Support selection, copy, search, a monospaced font, and all themes.
3. Show command, state, duration, and exit code. Provide rerun, stop, clear, and hide. Hiding keeps the process running. A status bar indicator reopens the panel.
4. Handle split UTF-8 sequences, partial lines, carriage returns, and basic ANSI colors. Strip unsupported control sequences. Determine success from process termination. Output on stderr alone is insufficient to indicate failure.
5. Append batches every 30–50 ms. Start with a 5 MB limit. Trim old lines with a truncation marker, bound individual long lines, and keep draining output after reaching the limit.
6. Follow output only when already at the bottom. Otherwise preserve the reading position and show a jump-to-end button.
7. Test heavy output, resizing, hiding an active run, and reopening without losing output.

## PC.7. Navigate from output to code

Recognize relative and absolute paths in pytest, Python, Ruff, and Elixir output.

```text
file.py:12
file.py:12:8
/path/to/file.py:12:8
File "/path/to/file.py", line 12
lib/example.ex:42
test/example_test.exs:15
```

Allow only existing files inside the project after normalizing paths and resolving symlinks. Open on click through existing navigation and add the origin to `NavigationHistory`. Test spaces, Unicode, ANSI colors, invalid coordinates, and back navigation. Keep command results separate from LSP diagnostics.

## PC.8. Saving and external changes

1. Call `Workspace.finish()` before running. Block launch on conflicts or save failure. Avoid repeating Format on Save before `just format`.
2. Keep `checkDisk()` active during execution. Check again on completion, failure, or cancellation because partial changes may remain.
3. Reload a clean document while preserving cursor, selection, and scroll through `TextChangeMapping`. On concurrent typing, show a conflict and keep the draft. Show a distinct state for deletion.
4. Refresh the tree, search, and open LSP document. Notify the server of detected file changes when supported. Test creation, deletion, and bulk formatting.
5. Exclude external changes from **Undo Project Edit** because edit cannot predict the command’s full effects. Use version control for bulk recovery.

## PC.9. Shutdown and errors

- When changing projects during a run, offer **Cancel** or **Stop and Open**. Stop the process before switching roots.
- In `main.swift`, coordinate window closing and `applicationShouldTerminate` with `finishLaunch()` and asynchronous LSP shutdown. Prevent double stops and hangs.
- Handle missing executables, justfile changes during runs, and stream errors. Preserve active run state during recipe refresh.
- Check external editing sessions with cancellation and saving. Prevent automatic writes over conflicting documents.
- Test closing the panel, file, project, window, and app during execution. Verify normal child processes exit.

## PC.10. Project checks and documentation

Use isolated copies of trusted projects. Compare runs in edit and the terminal for output, exit code, file contents, navigation, stopping, and repeating. Check every theme, shortcuts, and large output. Run the editor tests, Swift lint, release build, and signature verification. Document controls and limitations.
