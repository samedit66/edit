# Plugins for edit · API 1

## Add a text format without rebuilding

Create `~/Library/Application Support/edit/Plugins/Notes/manifest.json` with the following contents and restart edit.

```json
{
  "apiVersion": 1,
  "id": "notes",
  "name": "Notes",
  "files": { "extensions": ["note", "notes"] },
  "editor": "core.text"
}
```

Open `example.note` from the terminal or project tree. Look for **Notes** in the status bar. Try creating a file with ⌘N, searching its contents, saving, and reopening it. To remove the format, move the Notes directory outside Plugins and restart edit.

To bundle the plugin, put the same directory in `Sources/edit/Plugins/` and rebuild. See [Text](../Sources/edit/Plugins/Text/manifest.json) and [Markdown](../Sources/edit/Plugins/Markdown/manifest.json).

When you run `scripts/build-app.sh`, the build reads `files.extensions` from bundled manifests and lists edit as an alternate editor or viewer in Finder. The build uses known type identifiers and imports a type for each unrecognized extension. If a format has a standard identifier, add its mapping in `scripts/finder-types.swift`. Exact filenames and plugins installed in Application Support do not add Finder types. macOS decides which app opens a file by default.

## Manifest rules

Provide `apiVersion`, `id`, `name`, exactly one file selector, and exactly one of `editor` and `viewer`. Unknown keys and null values are invalid.

| Field | Requirements |
| --- | --- |
| `apiVersion` | Number `1` |
| `id` | Unique identifier matching `[a-z][a-z0-9._-]*` |
| `name` | Nonempty display label |
| `files.extensions` | Nonempty list of unique suffixes without dots matching `[a-z0-9][a-z0-9_+-]*`. The first is used for new files. Matching ignores case. |
| `files.names` | Alternative list of unique exact names matching `\.?[a-zA-Z0-9_][a-zA-Z0-9_-]*`. Must be nonempty. Matching is case-sensitive. These formats stay out of ⌘N. See [Git](../Sources/edit/Plugins/Git/manifest.json). |
| `editor` | Editor ID. `core.text` handles UTF-8 without zero bytes. |
| `preview` | Optional editor preview provider. Choose `markdown.preview`, `html.preview`, or `svg.preview`. |
| `syntax` | Optional source highlighting provider. See [registered providers](../Sources/edit/BuiltinPlugins.swift) and [bundled manifests](../Sources/edit/Plugins). |
| `embeddedSyntax` | Optional dictionary mapping extra block labels to providers. Requires `syntax`. |
| `languageServer` | Optional editor settings with `languageId` and an optional matching built-in `default` server ID. |
| `session` | Optional action bar for files passed at launch. Requires `editor`. |
| `viewer` | Read-only handler, mutually exclusive with `editor`, `preview`, and `syntax`. See [image.viewer](../Sources/edit/Plugins/Image/manifest.json). |

The registry reads bundled manifests first, then user manifests, sorting subdirectories by path in each location. The first valid registration claims its entire list. A conflicting extension, filename, ID, or block label rejects the entire later manifest. Registration errors appear at startup. Other plugins remain available. Discovery skips the open project.

## Launch sessions

The [Git Rebase manifest](../Sources/edit/Plugins/GitRebase/manifest.json) includes this field.

```json
"session": { "title": "Git Rebase", "actions": ["cancel", "saveAndClose"] }
```

Supply a nonempty `title` and at least one unique action in display order.

| Action | Result |
| --- | --- |
| `save` | Save the original document and keep the window open |
| `closeFile` | Close the document and return to the project |
| `cancel` | Revert the editor’s saves to the original file after checking for external changes, then exit with status 1 |
| `saveAndClose` | Close the window after successfully saving the original document |

The session stays bound to the launch file when changing languages or opening other files. While away, edit shows **Return to File** and keeps **Cancel** if declared. The host manages menus, shortcuts, and process termination. Omit `session` for ordinary editing.

## Add a native provider

1. Create a SwiftPM target depending on [PluginAPI](../Sources/PluginAPI/PluginAPI.swift). Add the target to the dependencies of `edit` in `Package.swift`.
2. Implement the appropriate protocol. See [MarkdownPreview](../Sources/MarkdownPlugin/MarkdownPreview.swift).
3. Register the compiled provider in [BuiltinPlugins.swift](../Sources/edit/BuiltinPlugins.swift) and reference its ID in the manifest. A manifest can only select existing providers.
4. Add tests in `Tests/EditTests`. Run `swift test`, `swift format lint --strict --recursive Sources Tests Package.swift`, and `scripts/build-app.sh`.

| Protocol | Responsibility |
| --- | --- |
| `EditorProvider` | Convert bytes to and from the shared text buffer. Decoding can run in background search. Return `nil` for unsupported input. |
| `PreviewProvider` | Build a SwiftUI view of the current buffer, including unsaved edits. |
| `SyntaxProvider` | Return source ranges and semantic roles for highlighting. |
| `ViewerProvider` | Open a URL and return a view builder. Return `nil` for unsupported data and throw on I/O errors. |

The context supplies text size and theme accent. The host manages sessions, undo history, search, saves, and conflicts. Without a match, UTF-8 opens as **Unknown**. Of the C0 and C1 controls, only tab, CR, and LF are accepted. DEL is excluded. Automatic checks stop at 8 MiB. Read-only **Raw Bytes** handles other data. Both fallbacks work with an empty registry.

All editable formats, including exact-name formats, appear in the language picker. A manual selection changes syntax and preview and stores the plugin ID by absolute path. Missing plugins fall back to automatic detection. The original reader and writer stay in place. Read errors appear separately.

## Source highlighting and previews

To reuse Python highlighting, set `"syntax": "python.syntax"` alongside `"editor": "core.text"` as in the [Python manifest](../Sources/edit/Plugins/Python/manifest.json).

Implement [SyntaxProvider](../Sources/PluginAPI/SyntaxProvider.swift) for new syntax. `spans(in:)` runs on an immutable snapshot in a background task. Return `SyntaxSpan` values with an `NSRange` in UTF-16 code units of that snapshot and a role such as `.heading` or `.keyword`. Check `Task.isCancelled` during long parses. The host cancels stale tasks and styles text on the main thread.

For a code block, return `.embedded("python")` over the body excluding fences. The registry looks up the plugin ID or extension. The host supports one nesting level and gives unknown languages plain code styling. See [MarkdownSyntax](../Sources/MarkdownPlugin/MarkdownSyntax.swift), [PythonSyntax](../Sources/PythonPlugin/PythonSyntax.swift), and [ElixirSyntax](../Sources/ElixirPlugin/ElixirSyntax.swift).

For extra lowercase labels use `"embeddedSyntax": {"console": "shell.session"}` as in [Shell](../Sources/edit/Plugins/Shell/manifest.json). Labels do not add file extensions. Unknown providers and labels already claimed by a plugin ID, extension, or another handler invalidate the manifest.

**View → Toggle Preview** (⇧⌘V) is available when the document declares a `preview` provider. `PluginContext` supplies theme colors, file and project URLs, the initial `fragment`, and the `remoteImages` preference. Call `highlight(language, code)` with a lowercase label. For local links, check that the destination stays inside the project after resolving symlinks, then call `openFile?(url, fragment)` on the main thread.

## Language servers

By default, the plugin `id` becomes the LSP `languageId`. To share Python’s server selection, include this field.

```json
"languageServer": { "languageId": "python", "default": "python.basedpyright" }
```

[Built-in registration](../Sources/edit/BuiltinPlugins.swift) supplies `python.basedpyright`. An unknown or mismatched server invalidates the manifest. The default is optional. Configure custom executables and arguments in **Settings → Language Servers**. Launch commands stay outside the manifest.

## Built-in tool profiles

`LanguageServerProvider` defines a command and arguments. Built-in Swift plugins can register a package-scoped [ToolProfile](../Sources/PluginAPI/ToolProfile.swift) in `BuiltinPlugins` for root, environment, configuration, SDK, and formatter selection. External JSON stays at API 1 and cannot load executable hooks.

Declare root markers, additional watched paths, an optional server, and CLI formatters. Use `prepare` to refine a shared workspace root before loading the environment. Then `configure` receives a `ToolContext` with the root, ancestors, user choices, and a copy of the child process environment. When `managed` is set, use the supplied PATH and leave version selection to the manager.

Use bounded `smallText` reads and shared discovery methods. Put server settings in `options` and `workspace/configuration` responses in `configuration`. Override the document `languageId` for individual extensions when needed. See [Python](../Sources/PythonPlugin/Tools.swift) and [Eiffel](../Sources/SyntaxPlugins/EiffelTools.swift).

Discovery runs in the background, including in restricted mode. Never start processes, write files, or fetch dependencies in `configure`. Declare version checks with `versionArguments`. The host manages permissions, stdin, timeouts, settings, and cancellation. Limit reports to safe hints and exclude the full environment and arbitrary arguments.
