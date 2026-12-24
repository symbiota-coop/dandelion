# Automation

The workflows that run coding agents on this repo. Read this before changing one, its prompt or its models. `AGENTS.md` covers the rest: CI's tests and lint job (Tests, Linting, and `docs/agents/TESTS.md`) and the nightly package updates (Dependencies, and `docs/agents/DEPENDENCIES.md`).

This file is here rather than at `.github/README.md`, which GitHub would show as the repo's front page in place of the root `README.md`.

## Logs are public

This repo's workflow logs are public, so keep emails and query results out of anything its workflows print.

## Daily bug reviews

- `daily-bug-review-claude.yml`, `-codex.yml` and `-opencode.yml` run Claude, Codex and opencode on the same prompt (`.github/prompts/daily-bug-review.md`), with the steps they share in `.github/actions`
- Their models are in `config/models.yml`, under `workflows`. opencode takes a list, each with its own effort where it has a choice of them, and runs a review with each

## Issues to pull requests

- When someone with write access opens an issue, Claude works on it and opens a pull request from `claude/issue-<number>`, or comments if there's nothing to change (`issue-to-pr.yml`, with the prompt `.github/prompts/issue-to-pr.md`)
- So do the daily bug reviews' bug issues. Bots open them, with no write access, and an issue opened with a workflow's own token starts no workflow, so `issue-to-pr.yml` also runs when a review on master finishes (`workflow_run`), on the open `bug` issues `github-actions[bot]` or `claude[bot]` opened while it ran with that review's title prefix (the reviews run at the same time, so the others' issues open meanwhile too, and without it each would run twice). It takes only their title and body, never comments. Add a review's workflow name to its `workflow_run` list when adding one
- The `no-pr` label skips it

## Replies to users' emails

- Claude drafts replies to users' emails, with the prompt `.github/prompts/user-query-replies.md`
- Its tool permissions are beside the prompt (`user-query-replies.settings.json`): only tools that read, as emails are untrusted
- No Bash, not even git's read commands: their own options write files (`git log --output=.git/config`) and run commands (`git show --ext-diff` with the `diff.external` that wrote), so an email could have it run anything, beside its MCP servers' production credentials
- It has a Gmail MCP server of its own, `script/gmail_mcp.rb`, which drafts but can't send. It keeps only a few tags of the agent's HTML, with no attributes but a link's http(s) or mailto `href`, as an `<img>` or stylesheet would load when the draft's opened, sending whatever an email got the agent to put in its URL
- Stephen can forward a customer's email from stephen@symbiota.coop to stephen@dandelion.events to have a reply drafted. `create_draft` addresses the draft to the customer named in the forward, so it only trusts a forward that Gmail's own `Authentication-Results` say came from symbiota.coop, by its DKIM signature, as symbiota.coop has no DMARC policy and anyone could write its address in a From
- Its workflow runs from a private repo, because its logs hold emails. It checks this one out and reads its model from `config/models.yml` (`workflows.claude`), so moving or renaming those needs a change there too
