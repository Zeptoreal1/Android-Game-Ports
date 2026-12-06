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

## Live logs

Open Actions → select the exact run → select its job. GitHub’s job page shows the live output while it runs. Port Memory can read current job and step status on demand and give you that exact link. Its downloadable text can be delayed until the job finishes. A `BlobNotFound` result while job metadata is readable does not by itself mean your GitHub connection is broken. The plain-text archive’s line numbers may differ from a step’s numbers on the live page.

- [GitHub run history and live workflow view](https://docs.github.com/en/actions/how-tos/monitor-workflows/view-workflow-run-history)
- [GitHub job and step log endpoints](https://docs.github.com/en/rest/actions/workflow-jobs)
