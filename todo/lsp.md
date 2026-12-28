# LSP reliability

- [ ] Run a long session in a large project while switching files, projects, and servers. Check typing and scrolling latency, memory use, and process shutdown. Record server versions and add regression tests for reproducible failures.
- [ ] Check Problems and counts after switching branches, bulk formatting, renaming, and deleting closed files. If diagnostics go stale, inspect external change handling and preservation of unsaved text.
- [ ] Simulate a crash between two file writes during refactoring. Assess recovery after restarting, including subsequent external edits.
- [ ] Reproduce intermittent gelsp header read failures. Correlate message number, header size, and `Content-Length` offset with the server version and reproduction steps.

[Run integration tests](../Tests/README.md)
