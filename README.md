## Agent Skills

A collection of reusable AI agent skills, tools, workflows, and integrations to extend AI capabilities

### Skills

| Skill | Description |
|-------|-------------|
| [clean-code](.claude/skills/clean-code/SKILL.md) | Use when writing code, writing tests, refactoring, fixing bugs, or reviewing code for readability; applies Clean Code practices (meaningful names, small functions, SOLID, DRY, clean tests, and safe incremental refactoring) to keep code simple and maintainable |
| [doc2md](.claude/skills/doc2md/SKILL.md) | Use when asked to convert PDF, Word (.docx), or Excel (.xlsx, .xls) files to Markdown, or to read, summarize, or search these documents through Markdown |
| [idea-mcp](.claude/skills/idea-mcp/SKILL.md) | ALWAYS use when IntelliJ IDEA MCP tools (mcp__idea__*) are available, even if deferred - load before the first search, read, or edit of any project file, whatever the task. Prefer these IDE tools; shell commands and built-in file tools are for plain lookups and for what the IDE cannot do |

### User-invoked Skills

These skills set `disable-model-invocation: true`: the agent never starts them on its own. Run them with `/<skill-name>`.

| Skill | Description |
|-------|-------------|
| [orchestrate](.claude/skills/orchestrate/SKILL.md) | Runs a task test-first, with a QA subagent writing failing tests and an implementer making them pass, then rounds of focused reviewer subagents (requirements, QA, clean code, security) until no blocking findings remain. |
