# Developing edit

- Write all documentation in English, including README files, guides, examples, and open tasks.
- Always write the application name as `edit` in lowercase, even in headings and at the start of a sentence. This applies everywhere, including the UI, documentation, examples, messages, package metadata, and build artifacts.
- Put [good design](docs/design-principles.md) first. Identify the user's task and explain how the change makes it easier. Keep the interface clear and the code simple.
- Moderate performance is enough. Keep typing, scrolling, and search responsive. Before adding complexity for speed, reproduce a delay in a real workflow and measure the effect of the change. Benchmark records are not a project goal.
- Keep [documentation](docs/README.md) focused on current usage and design principles. Keep only open work in [todo](todo/README.md). When a task ships, update the relevant guide and remove the task. Remove abandoned plans too. Git preserves the history.
- Run `swift test` and `swift format lint --strict --recursive Sources Tests Package.swift`. For packaging changes, also run the relevant build script in `scripts/`.
