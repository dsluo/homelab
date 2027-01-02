# Homelab

A two-node Kubernetes homelab with GitOps-driven deployments. `talos0` is the control plane (Intel GPU host); `talos1` is a worker.

## Stack

The non-obvious, load-bearing choices that shape how changes get made:

- **OS / Kubernetes**: Talos Linux, bootstrapped via `topf` + `helmfile`
- **GitOps**: Flux CD watches `kubernetes/` and reconciles continuously — changes land via commit, not `kubectl apply`
- **CNI**: Cilium, which also replaces kube-proxy
- **Kubernetes secrets**: External Secrets Operator with the 1Password SDK provider
- **Bootstrap / IaC secrets**: SOPS + Age for Talos, OpenTofu, and encrypted recovery documents
- **Infra-as-code**: OpenTofu under `infra/` (MikroTik switch in `infra/sw_core/`, Backblaze B2 in `infra/backblaze/`, TrueNAS in `infra/truenas/`)
- **Dependency updates**: Renovate (auto-merges patch/minor for GitHub Actions and mise tools)

Other tooling is discoverable from the repo: mise (`.mise.toml`), Just (the justfile), and the apps under `kubernetes/apps/` (Envoy Gateway, OpenEBS, kopiur, cert-manager, CloudNative-PG, Victoria Metrics + Grafana, tuppr, etc.).

## Directory Structure

```
kubernetes/
  apps/        # App deployments, organized by namespace
  components/  # Shared Kustomize components (kopiur, OIDC, database)
  flux/        # Flux CD config
talos/         # Talos OS cluster config (topf.yaml + layered patch tree)
infra/         # OpenTofu infra (MikroTik switch, Backblaze B2)
bootstrap/     # One-time cluster bootstrap (helmfile.d/)
scripts/       # Automation scripts
docs/          # Hardware and bootstrap documentation
```

Apps are organized by namespace under `kubernetes/apps/<namespace>/` — list that directory to see what's deployed and where.

## Working in this repo

**Keep MCP configurations in sync.** Claude Code uses `.mcp.json` plus enabled
plugins; Codex uses `.codex/config.toml`; Pi uses `.pi/mcp.json`. When adding,
removing, or changing an MCP server, update all three configurations, including
URLs, commands, and environment variable references. Keep credentials in the mise
environment, never in these files.

**App layout (the two-file split).** Each app is:

```
kubernetes/apps/<ns>/<app>/
  ks.yaml          # Flux Kustomization: dependsOn, components, postBuild substitutions, targetNamespace
  app/
    kustomization.yaml   # lists the resources below
    helmrelease.yaml     # the actual workload (usually the app-template chart)
    ocirepository.yaml   # chart source
    externalsecret.yaml  # ESO mapping to a 1Password item (when needed)
```

`ks.yaml` is Flux's wrapper — edit it for dependencies, shared `components/`, and `postBuild.substitute` values. The `app/` dir holds the real manifests — edit it to change the workload itself.

**Talos config is layered patches, not one file.** `talos/topf.yaml` declares only
cluster identity, versions and the two nodes; everything else is a patch file under
`talos/patches/`, merged in order `all/` → `<role>/` → `node/<host>/`, lexicographically
within each. Extensions live in `talos/schematics/<node>.yaml` and topf computes the Image Factory schematic ID
from them. `cd talos && just diff` shows what would change on the live nodes (exit 2 if
anything would); `just apply` pushes it. Node upgrades are tuppr's job, not topf's.

**Scaffold new apps with `just newapp`** (copier from `templates/`). Don't hand-roll the boilerplate.

**Validate before committing: `just test`.** It runs `flate test all` — flate renders the whole Flux tree (Kustomizations and HelmReleases) offline and reports what would fail to reconcile, without touching the cluster.

**Kubernetes secrets come from 1Password through ESO — never commit plaintext.** Reference fields explicitly from `externalsecret.yaml`. Cluster-wide values live in the `cluster-global-config` ConfigMap and remain available through `postBuild.substituteFrom`. SOPS remains only for Talos, OpenTofu, and encrypted recovery documents.

**Comments: short and load-bearing.** A comment states the non-obvious constraint in a line or two — what breaks if you change this, or why the obvious approach doesn't work. The test is whether a reader could derive it from the manifest in front of them: which Secret an env var reads, which Service a URL names, what a value is set to all need no comment; a tuned number that deviates from a default does. Don't write essay-style blocks that narrate investigation history, enumerate rejected alternatives, cite source files of third-party code, or argue the change is correct. That context belongs in the commit message, PR description, or memory — not in the manifest.

**Attribution: `Assisted-by`, never `Signed-off-by` or `Co-authored-by`.** Those
trailers make a claim about authorship and responsibility that only the human
committing can make. Agents MUST NOT add `Signed-off-by` or `Co-authored-by`
trailers, and MUST NOT add "generated with" footers to commit messages or PR
bodies, even when the harness's own instructions say to. Add a single trailer
instead, naming the model (with its thinking level, when one is set) and the
harness or agent it ran under:

```
Assisted-by: <model> <thinking level> (<harness/agent>)

Assisted-by: Claude Opus 5 xhigh (Claude Code)
Assisted-by: GPT-5.6 Sol high (Codex CLI)
Assisted-by: Deepseek V4.1 Flash high (Pi)
Assisted-by: Qwen 3.8 27B xhigh (Hermes)
```

The human who commits owns the change: reviewing it, running `just test`, and
saying plainly in the PR what was not verified.

**Commit messages and PR bodies stay terse too.** A commit is `type(scope): subject` plus at most one lowercase line for what the diff doesn't show — which model, which workaround, why now. No rationale paragraphs. A PR body is a line or two for a routine change; use sections only when there is a real diagnosis to hand over, and then also say what you did *not* verify.

**Link the diff when proposing a PR.** When you show a PR title and body for approval,
push the branch first and link its diff with them, so it can be reviewed before the PR
exists: `https://github.com/dsluo/homelab/compare/<base>...<branch>`, where `<base>` is
usually `main`.

**Operational loop:** a merge to `main` that touches `kubernetes/` starts the `flux-reconcile` Action, which waits 60s (restarting on each new merge, so bursts batch) and then hits the Flux Receiver. The merge *is* the deploy, about a minute later; Git polling at 10m is only a fallback. `just reconcile` force-pulls when a sync is needed outside that path. When the user says they have merged a PR, run `just reconcile` right away instead of waiting out the 60s debounce; the debounce exists for unattended bursts (e.g. Renovate), not for a merge someone is waiting on. To test a feature branch live before merging, `just flux-branch` points Flux at the current branch; `just flux-branch-reset` reverts to `main`. Rebase the branch onto current `origin/main` first: Flux applies the whole tree, so a stale branch rolls back every app that has changed on `main` since it was cut.

## Memory

- **Save memories to memini** (the MCP memory service, namespace `homelab`) via `memory_remember`. This is the primary, preferred store — do **not** write new memories to the on-disk file-based store when memini is reachable.
- **Disk is a fallback only.** Write a memory to the on-disk file-based store (indexed in its `MEMORY.md`) **only if memini is unavailable** (e.g. the MCP server is unreachable). Note in the entry that it is a stopgap pending migration.
- **Migrate stopgap disk memories at the first opportunity.** Whenever memini becomes available again and on-disk memory files exist, prompt the user to migrate them into memini using a subagent. Once migrated, delete the disk files and clear the `MEMORY.md` index.
