# AI agent instructions

Read README.md and relevant architecture, security, protocol and roadmap documents before implementation. Preserve the local-first model, explicit device identity, transport/protocol separation, resumable transfer semantics and safe-by-default file handling. Test integrity, retries and failure recovery for transfer changes.


## Repository workflow and cross-project synchronization

This repository's designated working branch is `development`. Continue all routine development on that branch; do not create a branch per phase, task, fix or documentation change. Before any write, read the canonical [cross-repository development policy](https://github.com/kotmartovskiy/Eng/blob/integration/model-gateway-20261126/docs/DEVELOPMENT-POLICY.md), verify the current branch head and inspect the relevant files. If the designated branch is missing or inconsistent, stop and report; do not create a replacement automatically.

When changing a shared API, data format, event, storage convention or integration protocol, identify dependent repositories and check their actual implementation/docs. Record dependents as verified, updated or pending. Do not claim cross-repository synchronization without evidence. Do not merge to `main`, release, deploy or alter production unless separately authorized. Do not force-push, reset, rebase or delete branches as routine cleanup. Report branch, commit, tests, CI status and unverified dependencies at task closeout.
