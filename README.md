## Agent Skills

A collection of reusable AI agent skills, tools, workflows, and integrations to extend AI capabilities

### Skills

| Skill | Description |
|-------|-------------|
| [clean-code](.claude/skills/clean-code/SKILL.md) | Use when writing code, writing tests, refactoring, fixing bugs, or reviewing code for readability; applies Clean Code practices (meaningful names, small functions, SOLID, DRY, clean tests, and safe incremental refactoring) to keep code simple and maintainable |
| [commit-message](.claude/skills/commit-message/SKILL.md) | Use when writing a commit message, committing changes, or amending, squashing, or rewording commits; applies Conventional Commits as a single, user-friendly line with no body or trailers |
| [doc2md](.claude/skills/doc2md/SKILL.md) | Use when asked to convert PDF, Word (.docx), or Excel (.xlsx, .xls) files to Markdown, or to read, summarize, or search these documents through Markdown |
| [idea-mcp](.claude/skills/idea-mcp/SKILL.md) | Use when about to call an IntelliJ IDEA MCP tool for the first time (mcp__idea__* or idea-*, or under any other server name; also when deferred or when only an execute_tool for IDE MCP tools is listed), or when a task needs what only the IDE can do (library or JDK sources, who calls a method, rename refactoring, compile and inspection errors, run configurations and tests, the debugger, database tools) - also without such tools, because the IDE's MCP server answers over HTTP. Not needed for plain text searches, reads and edits of project files, and not when working in a git worktree or another folder the IDE does not have open |

### idea-mcp: Three modes to reach the IDE's tools

Requirements, in every mode, also HTTP:

- IntelliJ IDEA is running.
- Your project is open in the IDE.
- The MCP server is enabled under `Settings | AI | MCP Server` ([JetBrains docs](https://www.jetbrains.com/help/idea/mcp-server.html)).

The skill picks the mode from the tools the IDE lists to the agent. To change what it lists, open `Settings | AI | MCP Server | Exposed Tools`:

- **Enabled**, per tool: select it for every tool the agent may use, in either mode.
- **Router-only**, per tool: select it to hide the tool behind `execute_tool` (Router mode), or clear it to list the tool itself (Direct mode).
- **Enable router-only mode for**: which agents the Router-only choice applies to. With "All agents", it applies to every agent. With "ACP agents only", any other agent, such as one in a terminal, gets every enabled tool listed (Direct mode).

![Direct mode lists every IDE tool to the agent and is best if tools load on demand. Router mode lists one tool, execute_tool, and is the safe default. HTTP mode calls the server from the shell, reaches tools directly or through execute_tool, and is the automatic fallback.](docs/images/idea-mcp-three-modes.png)

Token counts are approximate, differ by agent and model, and cover tool definitions only (148 tools, IntelliJ IDEA 2026.3.2).

#### tool-definitions.jsonl: How the agent looks up hidden tools

In **Router mode**, and in HTTP mode too, the agent reaches hidden tools through the router, `execute_tool`. The router runs them, but does not say which exist or what parameters they take. The skill's script looks them up in a saved copy of the tool definitions, `references/tool-definitions.jsonl` in the skill's folder. If the IDE lists every tool, you don't need it.

To save it the first time, or again when the agent asks you to:

1. Set `Settings | AI | MCP Server | Exposed Tools | Enable router-only mode for` to "ACP agents only".
2. Ask the agent to run `idea-http.sh save`, or run it yourself.
3. Set the option back.

![Why it is needed, in Router and HTTP mode: execute_tool runs the hidden tools but does not list them, and the agent gets their names and parameters from tool-definitions.jsonl, one definition at a time. How to get it: you set "ACP agents only", you or the agent runs idea-http.sh save, and you set it back. When to save it: when there is no copy yet, the IDE has a new version, or a saved definition fails in a call.](docs/images/idea-mcp-tool-definitions.png)

#### Related evidence: Netflix

Netflix connected JetBrains code intelligence to AI coding agents, and compared the same tasks with and without the engine. With the engine:

- Agents were typically 20-30% more efficient (tokens and time).
- The best case was about 65%, in code navigation.
- Correctness did not drop.

Netflix tested the JetBrains headless engine, not the IDE's MCP server or this skill. The results depend on the model, agent and task.

Article: [How Netflix Made AI Coding Agents More Efficient with JetBrains IDE Intelligence](https://blog.jetbrains.com/ai/2026/10/how-netflix-made-ai-coding-agents-more-efficient/)

#### Coming next: IDE CLI

JetBrains plans to make IntelliJ code intelligence available to coding agents through a new tool, IDE CLI. According to the plan:

- Agents can find usages, resolve library symbols, check diagnostics and refactor safely.
- Agents can use the debugger and profiler on a running application.
- IDE CLI runs in a terminal or in CI, without an open IDE window.

As of December 2026, several companies are testing IDE CLI, starting with Java and Kotlin. JetBrains gives no release date, and plans can change.

Article: [Redefining the IDE: Intelligence, Delivered Everywhere](https://blog.jetbrains.com/blog/2026/12/15/redefining-the-ide-intelligence-delivered-everywhere/)
