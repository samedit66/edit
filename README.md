# <img src="design/edit-logos/caret.svg" width="40" alt=""> edit

**A native code editor for macOS. Batteries included.**

I designed edit around a simple idea. **You should be able to find a feature even if you’ve forgotten the shortcut.**

Open a project from your terminal. Change the theme or text size right in the status bar.
Click the file path to switch between recent files. edit remembers where you left off in each one.

**[Releases](https://github.com/samedit66/edit/releases)** · [Install](#installation) · [Quick start](#quick-start) · [Features](#designed-for-everyday-use) · [Languages](#language-support) · [User guide](docs/README.md)

![Changing the text size and theme, then returning to the original file through Recent Files](docs/assets/overview.gif)

## Why I built edit

I probably used 15–20% of what VS Code and Zed had to offer.
Maybe it’s just me, but even after years of using VS Code, I still had to look up how to change the theme or make the text bigger.
Meanwhile, I could always find the Copilot button, my agent sessions, and a long list of settings I’d never touch.

Funny enough, AI is what made building my own editor feel possible.
So I built one around the way I work. I keep one file in front of me, use search and history to move around,
and bring up panels only when I need them.

**[Design comes first](docs/design-principles.md).** I care more about how the editor feels after an hour of work
than how many milliseconds it takes to launch or how quickly it compiles.
Typing, scrolling, and search should feel responsive. And if I haven’t used a feature in six months,
I should still be able to find it.

For my day-to-day work, edit is a **drop-in replacement** for VS Code and Zed.

> [!IMPORTANT]
> edit is under active development. I use it daily, but I haven’t had a chance to put every feature through its paces in real-world projects yet. Expect a few rough edges and the occasional bug.
>
> If something breaks, feels awkward, or could be simpler, I’d love to hear about it. [Issues](https://github.com/samedit66/edit/issues), feature requests, and [pull requests](https://github.com/samedit66/edit/pulls) are always welcome.

## Installation

### Download for macOS

The prebuilt app runs on **Apple Silicon** with **macOS 14 or later**. No developer tools are required.
If the releases page is empty, the first build is still in review. You can build from source below.

1. Download [edit.dmg](https://github.com/samedit66/edit/releases/latest/download/edit.dmg) from the [latest published release](https://github.com/samedit66/edit/releases).
2. Open the disk image and drag **edit.app** into **Applications**.
3. Eject the image and open edit from Applications.

> [!IMPORTANT]
> The app has an ad hoc signature and hasn’t been notarized by Apple. macOS may block the first launch.
> Read the [verification and first launch instructions](docs/README.md#installation-and-updates) before opening it.

<details>
<summary>Build from source</summary>

Install Apple’s developer tools with Swift 6 or later and the macOS SDK.

```sh
git clone https://github.com/samedit66/edit.git
cd edit
scripts/build-app.sh
open .build/edit.app
```

Run `scripts/build-dmg.sh` to create `.build/edit.dmg` and its SHA-256 checksum.

</details>

## Quick start

Open edit from Finder and press **⌘O** to pick a file or folder, or **⌘N** to start a draft.

For terminal access, add the following line to your shell profile and open a new terminal.

```sh
export PATH="/Applications/edit.app/Contents/MacOS:$PATH"
```

For a local source build, run `export PATH="$PWD/.build/release:$PATH"` from the repository root instead.

```sh
edit .                              # Open the current project
edit README.md                      # Open a file
edit Sources/edit/main.swift:42:8   # Jump to a line and column
git diff | edit -                   # Read a diff from stdin
```

To use edit with programs that wait for an editor, set `EDITOR` and `VISUAL`.

```sh
export EDITOR="edit --wait"
export VISUAL="edit --wait"
```

## Designed for everyday use

I spend a lot more time using my editor than configuring it. I’d like to keep it that way.

### One file at a time

By the time I have twenty tabs open, I’m usually looking for the file I was in five minutes ago.
So edit has no tabs.

Each window shows one project and one file. Click the file path to open **Recent Files**.
Pick a file and you’ll be back where you left off. Even after a restart, opening that file from the
project tree restores your cursor and scroll position.

![Switching between three Python files and returning to the same line in catalog.py](docs/assets/recent-files.gif)

### Everything within reach

Want bigger text? Click the font size and type a number. Wrong language? Click the language name.
See three warnings? Click the count to read them.

I like keyboard shortcuts. I also like being able to discover them while I work.
Menus and tooltips show the shortcuts alongside the actions.

- Choose from three themes right in the status bar. Fira Code comes bundled.
- Click the indentation and line ending details to see which EditorConfig files apply.
- Put the project tree on either side, or hide it. Turn on line wrapping or show whitespace in a selection.

![Opening the language picker, inspecting EditorConfig settings and reading project diagnostics](docs/assets/controls.gif)

### Finding your way around

Sometimes I remember a filename. Sometimes it’s a function name or a few words from an error message.
The same search window handles all three.

Open **Files** and type part of a name, switch to **Text** to search the project, or type `@` for symbols
in the current file and `#` for project symbols. Symbol search uses your language server.

| I want to… | Shortcut |
| --- | --- |
| Find a file or open project search | ⌘P |
| Find text in this file | ⌘F |
| Switch between recent files | ⌃Tab |
| Find a symbol in this file | ⌘⇧O |
| Find a symbol in the project | ⌘T |
| Retrace my steps | ⌃− / ⌃⇧− |

Follow a definition, check a reference, then click the back arrow to retrace your steps.
History remembers individual locations, even within the same file.

![Searching for “discount” across the project, opening a match and navigating back](docs/assets/navigation.gif)

### Saving should be boring

I don’t want to wonder whether I saved a file every time I switch to another one.
edit saves automatically. Even an untitled draft has a temporary file behind it.

If your changes conflict with an update on disk, edit pauses the save. Choose **Review** to compare
versions and save your work separately. **Format on Save** is optional and runs only when you explicitly save.

### Help when you need it

Hover over a function to read its documentation. Start a call to see which parameter you’re filling in.
If a diagnostic needs a closer look, pin it while you read the surrounding code.

The built-in Language Server Protocol (LSP) client supports these features when your server provides them.

- Complete names, insert imports, and step through snippet fields.
- See types and parameter names inline, with semantic highlighting and diagnostics.
- Jump to definitions, implementations, type definitions, and references.
- Rename symbols, apply quick fixes, and organize imports.
- Format a selection or the whole document.

Renaming a symbol across several files? Expand each file to review the changes before applying them.
**Undo Project Edit** can reverse the last project-wide edit while the affected files remain unchanged.

![Completing a Python call, reading its documentation and reviewing a rename across three files](docs/assets/intelligence.gif)

### At home in the terminal

I already have a shell and a collection of command-line tools I’m happy with.
I can pipe a diff into edit, jump straight to a line from a test failure, or let Git open a commit message.

```sh
git diff | edit -
edit Sources/edit/main.swift:42
GIT_EDITOR=edit git commit
GIT_SEQUENCE_EDITOR=edit git rebase -i HEAD~3
```

Diff and patch files highlight added and removed lines. When Git opens a commit message or rebase plan,
edit gives you **Save & Close** and **Cancel**. If you open another file to double-check something,
**Return to File** takes you back to Git’s file.

You shouldn’t have to remember how to quit your editor to finish a commit.

[Git sessions and cancellation](docs/README.md#git-sessions) · [Command-line options](docs/README.md#command-line)

![Changing pick to fixup, checking the README and returning to the rebase plan](docs/assets/git.gif)

### More than source code

Writing a README? Press **⇧⌘V** to see how your latest edits look, even before you save.
The same shortcut previews HTML and SVG in the same window.

- Check Markdown tables, task lists, footnotes, GitHub alerts, and highlighted code blocks.
- Inspect an image against different backgrounds, pause an animation, or zoom into individual pixels.
- Open an unfamiliar binary file in the read-only hex viewer.

![Previewing Markdown and SVG, inspecting a PNG in pixel mode and viewing its bytes](docs/assets/preview.gif)

## Batteries included

I wanted to open a project and start working without spending the first half hour looking for extensions.

### Language support

Syntax highlighting works out of the box. edit also comes with a language server client, formatter integrations,
and project discovery for the languages below. **Install the servers and formatters you want separately.**
Only allow tools to run in projects you trust.

| Language | Default server | Formatter options |
| --- | --- | --- |
| Python | basedpyright (also supports ty) | Ruff, Black, Blue |
| Elixir | Expert | Mix |
| JavaScript, JSX | typescript-language-server | Prettier, Biome |
| TypeScript, TSX | typescript-language-server | Prettier, Biome |
| Swift | SourceKit-LSP | swift-format |
| Rust | rust-analyzer | rustfmt |
| Eiffel | Gobo gelsp | Server formatting when available, or a custom command |

Built-in highlighting also covers Makefile, Justfile, Shell, SQL, HTML, CSS, SCSS, Sass, Less, JSON, TOML, YAML, XML,
SVG, Markdown, EditorConfig, Git messages and rebase plans, and diff and patch files.

You can [connect another language server](docs/README.md#language-servers) or [add a CLI formatter](docs/README.md#custom-formatters).

### Your project, your tools

If I’ve already told my project which version of Python or Elixir to use, why should I have to tell my editor again?

edit detects **mise** and **asdf** and looks for tools installed in your project, even when you open it from Finder.
You can also select a version manager yourself or use your login shell.

| Ecosystem | What edit looks for |
| --- | --- |
| mise | Project configuration and managed environments |
| asdf | `.tool-versions` and shims |
| Python | Virtual environments such as `.venv` and uv workspaces |
| Elixir | Mix projects and umbrella apps |
| JavaScript and TypeScript | Local `node_modules/.bin`, the TypeScript SDK, npm and pnpm workspaces |
| Swift | SwiftPM, BSP, Xcode projects, and installed toolchains |
| Rust | Cargo projects and installed rustup components |
| Eiffel | ECF files and targets |

Wondering which Python interpreter you’re using? Open **Environment Details** to see the path and how edit
chose it. Override the choice for just that package in **Settings → Tools & Trust → Project Tools**.

![Selecting a Python interpreter, inspecting the detected mise environment and checking the Python version](docs/assets/toolchains.gif)

## A few things I care about

- **Discoverability.** If I forget a shortcut, I should still be able to find the action.
- **Predictability.** I want to see what a change will do before it touches a dozen files.
- **A native Mac experience.** I use Swift, AppKit, and SwiftUI so familiar macOS controls work the way I expect.
- **Sensible defaults.** I should be able to start editing before I open Settings.
- **Responsiveness.** I judge performance by how typing, scrolling, and searching feel during a day’s work.

[Read the design principles behind edit](docs/design-principles.md)

## Documentation

[User guide](docs/README.md) · [Plugin development](docs/plugin-development.md) · [Integration tests](Tests/README.md)
