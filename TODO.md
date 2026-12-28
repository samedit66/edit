# Ideas to explore in edit

## Elixir refactorings inspired by RefactorEx

[RefactorEx](https://github.com/gp-pereira/refactorex#readme) groups transformations under Ctrl+. and uses F2 for rename. Try the same workflows through [existing shortcuts in edit](docs/README.md#refactoring) before assigning new keys.

- [ ] **On a call, press `⌘.`** Try introducing and removing a pipe between `Enum.map(items, fun)` and `items |> Enum.map(fun)`. Verify that nested calls, comments and parentheses survive a round trip.
- [ ] **Select a pipeline stage and press `⌘.`** Insert `|> IO.inspect()` immediately after it to inspect the intermediate value. Offer removal on that line. Check that removing the probe leaves other logging intact.
- [ ] **Select an expression, press `⌘.`, then F2.** Try extracting a variable and renaming the new binding. Check scope, name collisions and evaluation order. Explore extracting and inlining module aliases next.

First check which actions Expert already returns for the cursor and selection. Compare the missing actions with RefactorEx on the same examples. Record whether each result supplies text edits or requires a server command or extra input. edit currently accepts only in-project text edits. Verify undo with ⌘Z before considering a second server or dedicated shortcuts.
