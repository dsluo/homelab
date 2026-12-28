# This is my homelab

- Single node kubernetes
- Talos as OS
- Cilium as CNI
- openebs-zfs and openebs-localhostpath as CSI
- fluxcd for GitOps

## Codex MCP credentials

Codex gets the GitHub MCP token from `gh auth token` and `KRITIKA_TOKEN` from the
checkout's `.env`. Run `python3 scripts/test-codex-mcp.py` to check both helpers
with synthetic credentials. The check uses Python 3.11 or later and the repo's
mise-managed `jq`.

## Todo:

- [ ] spegel if adding more nodes
