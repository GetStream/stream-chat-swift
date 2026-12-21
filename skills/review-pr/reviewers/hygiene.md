# Hygiene

Scope: every added line, in code, comments, scripts, docs, fixtures and PR text. Rules come from AGENTS.md "Public repository", "Security & credentials" and "Code documentation". This repository is public, so treat each `required` finding here as blocking.

- `required` No details of the private backend or internal tooling: database names and schemas, service names, ports and hostnames, private repository names, paths and layout, internal environment variables, feature flags, logs or command output from those systems.
- `required` No customer names, in code, comments, PR text or changelog text.
- `required` No credentials or API keys. Examples use placeholders such as `YOUR_STREAM_KEY`.
- `required` No absolute home paths.
- `convention` No comments that narrate the change. A comment explains a non-obvious constraint.
- `convention` No marker prefixes in comments, such as `NOTE:` or `FIXME:`. DocC callouts such as `- Note:` are fine.

Report the file and line and the category. Do not repeat a secret's value in the report.
