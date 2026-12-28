# Design principles for edit

The everyday workflow is to open a project from a terminal, find the right place, make a change, and return to the shell. Before adding a feature, identify the step it simplifies and how someone will discover it without instructions.

## Keep the text in focus

Each window shows one project and one open file. Search, the tree, and history handle switching. Show panels when needed. Keep file actions near the file, the language picker in the status bar, and language and project preferences in Settings.

## Make controls easy to find

Give common actions a visible button or menu item. Tooltips name the action and shortcut. For toggles, explain what will change. Support mouse and keyboard selection in lists. Keep the reader’s place in the document until they confirm a choice.

## Follow macOS conventions

Use system controls, SF Symbols, and the system font. Use a monospaced font for code and line numbers. Keep the text background solid. Make hover, press, and selection visually distinct. Respect Reduce Motion and keep controls under the pointer stationary during animations.

## Make edits predictable

Preserve text and position when switching files. Offer a comparison before overwriting external changes. When an action is unavailable, explain why and how to continue.

## Keep interaction responsive

Judge performance by how typing, scrolling, and search feel in real use. Prefer the simpler implementation when those interactions are comfortable. Long background tasks must leave input responsive and discard stale results.
