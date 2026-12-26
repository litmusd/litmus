# Workspace Context

This directory contains the repositories for the **Litmus** multi-agent Minecraft system. When working from this workspace, keep these repository roles in mind:

- `litmus-server`: standalone Java bridge (`core` and `fabric`); owns Server v1 and includes a Python CLI. Future gameplay mods belong in separate repositories.
- `litmus-engine`: standalone Rust library and execution service; consumes a pinned Server v1 snapshot and owns Engine v1.
- `litmus-controller`: standalone Go client and HTTP/SSE gateway; consumes a pinned Engine v1 snapshot and owns HTTP v1.
- `litmus-proto`: historical only. Change protocols in their owning repositories, then explicitly update downstream copies and pins. No sibling checkout, submodule or workspace script may be required by a component build. Use `scripts/integration-test.sh` for optional cross-project checks.

Each repository may include its own `AGENTS.md` with repository-specific architecture, build commands, and rules; this root `AGENTS.md` defines the workspace-wide workflow, delegation, and version-control rules.

---

## Agent Delegation

The primary agent acts as the **brain and leader**: it owns planning, architecture and design decisions, user communication, scoping, task orchestration, final review, and version-control oversight.

**Do not use built-in subagents** (e.g., native subagent spawning or swarms). Handle implementation and verification directly.

When planning work or reviewing changes, you may consult Google Antigravity (`agy`) through the `agy-cli` skill for a second opinion. Treat its suggestions as reference material, not approval. The primary agent remains responsible for final decisions and verification.

For every `agy` call, explicitly select **Gemini Helium** or **Gemini Neon**. **Never use Carbon**, even as a fallback, because it consumes credits too quickly. If neither allowed model is available, skip `agy` and continue independently.

---

## Development Workflow

Use this workflow for every request unless the user explicitly requests a different process. Before starting any work, give the user a concise plan in advance, regardless of how small or straightforward the request appears. The plan is a communication requirement, not a separate approval gate for trivial work.

### Planning

- Before implementation, investigation, or read-only analysis begins, state your understanding of the user's intent, the intended scope and actions, and how the result will be verified. The plan must be specific enough for the user to catch a misunderstanding or wrong assumption before work starts.
- Send the plan before the first action. For small tasks the plan may be short, but it must still be explicit; do not replace it with a task checklist.

### Design approval

- For substantial features, structural refactors, or ambiguous behavior, inspect the relevant code first, then present a concise design proposal before editing implementation code. Wait for the user's approval unless the design is already approved in the conversation.
- Include intended behavior and concrete acceptance examples, relevant edge cases, proposed ownership and interfaces, key assumptions, the main alternative and tradeoff, and how correctness will be verified. Identify decisions that require user judgment; do not substitute a long task list for design reasoning.
- Treat the user's implementation suggestions as proposals to evaluate. Explain material problems and recommend a better approach before implementation.
- Small, clear fixes that preserve the existing design may proceed directly after the required plan has been communicated.
- When a design has consequential uncertainty, propose the smallest working end-to-end slice and an early review checkpoint as part of the design. Only pause at that checkpoint if it was agreed with the user.

### Autonomous implementation

- After design approval, carry the agreed scope through implementation, verification, review, and fixes. Manage stages internally; report progress without requesting approval at each stage. Approval continues across turns.
- Choose routine implementation details, follow existing conventions, and fix failures within scope without asking the user to supervise each step.
- Pause before a material departure from approved behavior or architecture, substantial scope expansion, a new production dependency, an unapproved public API compatibility break, or an unresolved product, permission, or data ownership decision with materially different outcomes. Explain the issue and recommend a concrete choice. Continue independent work that does not depend on the answer.
- A dependency, API change, or other decision explicitly included in the approved design does not need approval again.
- Keep changes focused and reviewable. For long tasks, keep a concise task-specific execution note in the affected project's documentation with approved scope, decisions, progress, and verification evidence. Do not create process files for small tasks or include secrets or sensitive data in these notes.

### Verification and review

- Run the affected project's required checks and meaningful behavior tests. Verify acceptance examples and relevant failure paths; passing tests alone does not establish that the design or requirements are correct.
- For substantial code changes, perform a separate review pass after implementation and disclose how the review was performed.
- Investigate findings, fix valid issues within scope, and rerun affected checks. Do not expand the task to address unrelated findings; report those separately.
- Hand back a concise summary of behavior changes, consequential decisions and code locations needing human attention, checks actually run and their results, deviations from the design, and remaining concerns or unverified behavior.
- After all work is complete, include in the final response an implementation structure overview listing affected files or modules and their responsibilities, followed by an explanation of the logic of each key function or code path changed, including inputs, outputs, control flow, and important failure handling. For documentation-only work, list the changed sections and the purpose of each rule instead.
- In the final summary, list every commit created during the task with its repository, short commit hash, commit subject, and number of files changed. Also report any remaining uncommitted task changes for the user's final review. If no commits were created, state that explicitly. Do not equate self-review or a local commit with human approval to merge, publish, or deploy.

---

## Version Control

- Do not use `git worktree` or create agent worktrees. Use a regular branch in the existing checkout when isolation is needed; normal Git branches are sufficient.
- Local commits are authorized during implementation of approved work and small, clear fixes. Commit when a coherent part of the functionality, milestone, or stage is complete; do not wait for approval at each commit. A user request to leave changes uncommitted overrides this default.
- Multiple commits per task are allowed and encouraged when the task contains separable changes. Each commit must do one thing: contain one focused, coherent, reviewable change. Do not combine unrelated fixes, features, or refactors in a single commit.
- A commit must not change more than 7 files. If a coherent change would exceed that limit, split it into sequential, independently reviewable commits by responsibility. Keep each implementation with its relevant tests and required documentation rather than separating them into artificial commits.
- Plan commit boundaries around those focused changes. Keep each change's implementation, related tests, and required documentation together. Do not split a change into commits that cannot stand on their own, create a commit for every internal step, or commit knowingly broken intermediate code just to mark a stage complete.
- Before each commit, review the intended diff and run checks appropriate to that milestone. Fix failures introduced by the change first. If required verification cannot run, report the limitation and leave that milestone uncommitted rather than implying that it passed. Complete project-required checks before handoff.
- Use a simple lowercase English verb followed by a brief, concrete description of the change for commit subjects. Prefer verbs such as `add`, `remove`, `fix`, `modify`, `make`, or `update`. Use imperative wording, sentence case is not needed, and omit the trailing period. Do not add type/scope prefixes such as `feat:`, `fix(api):`, or `docs:`. Describe the change rather than the workflow; avoid generic subjects such as `finish stage 2`.
- Inspect staged and unstaged changes before starting and before committing. Stage only changes belonging to the current task; never include unrelated or pre-existing user changes without explicit authorization. If changes overlap and cannot be safely separated, leave them uncommitted and explain why.
- Preserve the user's staged and unstaged work; do not discard, revert, or stash it. Do not amend existing commits, rewrite history, push, or merge unless the user explicitly authorizes the action. Use follow-up commits for later fixes.
- When working across separate Git repositories in the workspace, make commits in each affected repository and report their hashes separately; do not initialize a repository in the workspace root merely to create a checkpoint.
