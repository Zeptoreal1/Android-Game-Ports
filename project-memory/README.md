# Port Memory

The private Android ports handoff for a new Codex session.

| File | What it stores | Who updates it |
| :--- | :--- | :--- |
| [HANDOFF.md](HANDOFF.md) | Active project, hard constraints, last verified behavior and next steps | Codex or a maintainer after a meaningful verified change |
| [DECISIONS.md](DECISIONS.md) | Decisions, their reasoning, evidence, and what remains open | Codex or a maintainer; link the exact run or commit |
| [CI.json](CI.json) | Current run and three job states | ChatGPT task every five hours; writes only on change |
| [RECENT-CI.json](RECENT-CI.json) | Up to eight exact runs, job and check outcomes, and allowed artifact IDs/sizes | GitHub Actions on completion, or manual workflow run |

Start with the handoff, then use the exact run to answer live questions. An artifact ID only says a file was produced. A successful job never proves that a physical phone worked. A screenshot of Android Home is not a gameplay result.

For the refresher, run `python3 project-memory/refresh.py <run-metadata.json>` with a saved GitHub Actions run-list response. `--with-actions` fetches job and artifact metadata through an already authenticated GitHub CLI. The GitHub workflow checks only the first-party repair branch, limits history, allowlists job names and output fields, ignores titles and raw logs, and changes only the generated timeline. It has no Codex cost. Do not copy temporary artifact links or secret values into these files.
