# Context-Dock Settings redesign

One native, searchable Settings window. Optimize for changing shortcuts, switching providers, connecting apps, and reviewing data access.

| Sidebar | Former destinations |
| --- | --- |
| General | General, About, Updates |
| Appearance | Appearance |
| Shortcuts | Hotkeys |
| Search & Actions | Find, global commands, selection and media actions, workflows |
| AI Providers | Ask & Providers |
| Apps & Integrations | Apps, legacy adapters and app packs, Store / Packs and Creator |
| Privacy & Permissions | Privacy, macOS permissions, Browser Library |
| Advanced | Advanced, Labs, maintenance and storage |

Keep existing page identifiers and the integration destination decoder. Settings search and legacy notifications should reach the existing owners of each preference. Preserve existing values and avoid a second preferences store.

App detail exposes Tools & Skills, Connections, Agent, and Access & Permissions. Connections houses MCP servers and UTCP / OpenAPI endpoints, using the existing app-scoped stores. Adding MCP uses the selected app’s bundle ID. A connection test initializes the configured server and discovers tools without calling them. Registration and connectivity are separate facts. App Pet routing is tracked separately.

Privacy shows system grants separately from app policy, Safari extension status, and browser import. Safari and Global search use browser data instead of bookmark and history menu entries. Provider status distinguishes install, launch, authentication, and catalog problems.

## Acceptance

- Compare old and new screenshots in light and dark appearance at the default and minimum window sizes.
- Check keyboard navigation, search, legacy deep links, and settings persistence.
- Verify MCP setup and discovery in Melon, a ChatGPT Subscription test message, and Safari bookmark and history results in Safari and Global search.
- Run the repository check and launch the shared signed build before owner review.
