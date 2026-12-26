# Standalone migration

Scope: independent builds, versioned local contracts, public examples, CI and release artifacts, and library consumption. Preserve wire behavior, existing histories, local edits and worlds. No publishing, licensing change or archival as part of local checks.

- Server owns server v1. Engine consumes that snapshot and owns engine v1. Controller consumes engine v1 and owns HTTP v1. Bindings use local package mappings.
- Keep live Unix socket/SHM requirements explicit. Prefer real compatible peers and offline fixtures over introducing another backend framework.
- `scripts/integration-test.sh` checks both copies byte-for-byte. A mismatch prompts review, not an automatic update. `--live` checks HTTP health, bearer enforcement and the engine connection without changing any bots.

## Verification

- Tested together: server `b29593b`, engine `15c9a7b`, controller `95ece08`. Compared legacy and current descriptors: unchanged apart from moving the Go package option to generation time. Both vendored schemas matched their owners. A deliberately changed copy and a missing API token failed the workspace checks as expected.
- Fresh local clones without submodules: Java 17 Gradle check/build (19 core tests), Python 3.12 CLI/schema import and Pyright; Rust all targets (148 passed, 21 live tests ignored), docs, Clippy with warnings denied, release binary and offline preview; Go race tests, vet, binary build and unchanged regenerated bindings. Actionlint and OpenAPI validation passed locally. External Go and Rust consumers compiled, and the Rust planner avoided a synthetic hazard.
- Disposable loopback Minecraft 1.19.4, Fabric and Carpet: direct Python list/spawn/action/despawn, engine with no controller, Rust and Go info clients, HTTP auth and bot lifecycle including a successful four-tick wait. Confirmed a custom build version in the live handshake. Stopped the test processes.
- Separate self-review covered file moves, schema ownership, generated bindings, release paths and version reporting. Hosted workflows, releases, mirror changes and license grants are not verified by these local checks.
