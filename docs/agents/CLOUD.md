# Cloud agents and MCP servers: the detail

The detail behind AGENTS.md's Cloud agents and MCP servers sections. Read it when you work in a cloud environment (Claude Code on the web), browse the app with Playwright, or change `script/agent-env/`, `.mcp.json` or how MCP servers run.

## Shared setup

Shared setup lives in `script/agent-env/`:

- `system-deps.sh`: apt packages, Chromium, MongoDB
- `ruby.sh`: the Gemfile's Ruby, for images without it
- `node.sh`: the Node in `.nvmrc`, which CI's setup-node also reads, for images without its major; installed at a prefix of its own rather than over the image's Node
- `browser-path.sh`: prints the Chromium for `BROWSER_PATH`
- `install.sh`: bundle install, npm ci for the linters and uv for zizmor, actionlint and ShellCheck (which only warn if they fail), `.env` files, the pre-commit hook
- `start-services.sh`: starts MongoDB
- `start-web.sh`: starts Puma in the background, logging to `log/web.log`, for environments with no terminal to keep it in

A tool's own setup only calls these, plus anything that applies to that tool alone (Claude Code's proxy CA and `CLAUDE_ENV_FILE`).

## Claude Code on the web

- A `SessionStart` hook in `.claude/settings.json` runs `.claude/remote-setup.sh`
- It starts the web process on boot, in the background (`script/agent-env/start-web.sh`) with logs in `log/web.log`. Puma takes about 20 seconds to boot, so if port 3000 isn't answering yet, check the log or wait rather than starting a second copy
- It fills `.mcp.json`'s `${VAR}`s from the cloud environment's variables
- Browsing the app with Playwright: Chromium ignores `HTTPS_PROXY`, so pass it or CDN assets (jQuery etc.) won't load and nothing works: `chromium.launch({ executablePath: process.env.BROWSER_PATH, args: ['--proxy-server=' + process.env.HTTPS_PROXY] })`. Don't use Playwright's `proxy` option: it sends localhost through the proxy too, which rejects it. The setup script trusts the proxy's CA in Chromium's NSS store (`~/.pki/nssdb`); never ignore certificate errors instead. Cuprite gets the proxy from `test/setup/capybara.rb`

## MCP servers

- Project MCP servers come from the committed `.mcp.json`, which Claude Code reads, its `${VAR}`s filled from your shell. Other tools don't read it, so each has its own committed copy of the same servers, with secrets read from the environment rather than written in: `.codex/config.toml` (`env_vars` and `bearer_token_env_var`; Codex only reads it in trusted projects) and `.opencode/opencode.json` (`{env:VAR}`), which `rake mcp:sync` writes from it. Variables in `.mcp.json` can't have defaults (`${VAR:-x}`), as the others can't express them
- Local (stdio) servers run through `script/mcp-server`, never `npx -y`: it installs `mcp/package-lock.json` (npm ci, no install scripts) when it changes and runs the server from it, so neither the server nor its dependencies can be a release inside the cooldown, and it clears the environment but for the basics and the variables named with `--keep`, so a server doesn't get every other credential in a cloud environment (`test_local_mcp_servers_run_pinned_and_scrubbed`)
- MongoDB MCP: `.mcp.json` runs `mongodb-atlas-mcp-remote`, a proxy to the Atlas Managed MCP Server (`https://mcp.mongodb.com`), with read-only access to production
