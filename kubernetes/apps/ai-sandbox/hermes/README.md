# hermes

[Hermes Agent](https://github.com/NousResearch/hermes-agent) (Nous Research) —
a self-hosted agent runtime that runs untrusted agent code. It lives in the
isolated `ai-sandbox` namespace, pinned to `talos1`, sandboxed by **gVisor**,
and firewalled by a default-deny egress CiliumNetworkPolicy.

Replaces **openclaw**, which occupied this namespace previously. Hermes is a
different project, not a rename — see [Relationship to openclaw](#relationship-to-openclaw)
for what actually changed.

## Security model

- **gVisor (`runtimeClassName: gvisor`)** is the sandbox boundary: agent code
  runs against runsc's userspace kernel, so a breakout hits gVisor, not the host
  kernel. No privileged container, no host Docker daemon. Note that Hermes'
  `terminal.backend` must stay `local` (the default) — pointing it at the
  `docker` backend would want a Docker socket and defeat the whole arrangement.
- **gVisor is scoped to hermes only** — not forced namespace-wide. The hermes
  pod opts in via `runtimeClassName: gvisor` (the RuntimeClass lives in
  `kube-system/gvisor`, shared with kritika's runners); kopiur
  movers and any other infra in the namespace run on the normal runtime. The
  untrusted workload is sandboxed; trusted backup infra is left alone.
- **Pod hardening (restricted-compliant)**: `runAsNonRoot`,
  `allowPrivilegeEscalation: false`, all caps dropped, `seccompProfile:
  RuntimeDefault`, `readOnlyRootFilesystem: true` (`/opt/data` is the only
  writable persistent path; `/run` and `/dev/shm` are capped memory emptyDirs,
  `/tmp` is a capped *disk-backed* emptyDir — it's the one writable path
  untrusted agent code can fill at will, and on `medium: Memory` filling it
  would OOM-kill the pod instead of just hitting a disk quota).
  The hardening is applied per workload, not via the namespace floor: the
  namespace *enforce* level is `baseline`, because kopiur's movers inline-mount
  the NFS repository and `nfs` volumes aren't allowed under `restricted`.
  gVisor + the pod's own securityContext are the real isolation.
- **No kube-API access**: `automountServiceAccountToken: false`, and egress
  policy denies the API server / other namespaces anyway.
- **SSO at the app**: the Webapp authenticates against Pocket-ID directly.
  See [Authentication](#authentication).
- **Pinned to `talos1`** (worker, has the gVisor extension); never the
  control-plane / GPU host `talos0`.
- **Egress is default-deny** (`app/networkpolicy.yaml`): cluster DNS, three named
  in-cluster services via Cilium `toServices` (`svc/llm-gateway` and `svc/searxng`
  in `ai`, and `svc/pocket-id` in `security` for the Webapp's own OIDC —
  see below), and
  the *public* internet (private / link-local CIDRs excluded). kube-apiserver,
  the rest of the LAN, and every other namespace/service are unreachable — the
  models, memini, and the MCP servers included. Models the agent
  gets, it gets through the LLM gateway; web search and page
  extraction go to Keenable over the public internet. If Keenable fails, Hermes
  can retry the same query or URL through Exa, Parallel, or Firecrawl
  (`web.keyless_rescue`, on by default). SearXNG is reachable but not selected; to
  use it, set `web.search_backend: searxng` in `app/resources/config.yaml`.

  Note the IdP is reached at its *Service*, not through the gateway that fronts
  it. That depends on the cluster-wide CoreDNS rewrite of
  `pocket-id.${DOMAIN}` (`apps/kube-system/coredns`) plus Pocket-ID
  terminating TLS in-pod; without both, this rule resolves to the shared
  envoy-cloudflare VIP and login fails.

### The uid is not a free choice

`runAsUser: 10000` matches the `hermes` user baked into the image
(`useradd -u 10000 -m -d /opt/data hermes`). This is load-bearing: the s6
stage2 hook (`docker/stage2-hook.sh`) **refuses to boot** when the container
starts as a non-root uid that isn't `id -u hermes`, because the bootstrap can
then neither remap the user nor chown the data volume. The only two supported
starts are root (the image default, which drops via `s6-setuidgid`) and uid
10000 exactly. We take the latter so nothing in the pod ever runs as root.

Consequences of not being root: the stage2 hook's `chown` passes become no-ops
(harmless — `fsGroup: 10000` and the uid match already give correct ownership),
and `HERMES_UID`/`PUID` remapping is unavailable (we don't need it).

## Authentication

**This is the main structural change from openclaw.** openclaw had no OIDC of
its own, so it was wrapped in an Envoy forward-auth `SecurityPolicy` (the
`components/oidc/envoy` component) with its own gateway token underneath — two
independent layers. Hermes ships a self-hosted OIDC provider
(`plugins/dashboard_auth/self_hosted`), so it authenticates against Pocket-ID
itself and `ks.yaml` pulls in `components/oidc` — the OIDC *client* only, no
`SecurityPolicy`. One redirect flow instead of two stacked ones.

Three things make this work, and all three are load-bearing:

| Setting | Why |
|---|---|
| `OIDC_CALLBACK_PATH: /auth/callback` | Hermes' callback path. The component defaults to `/oauth2/callback`, which is the *Envoy* filter's path. |
| `OIDC_PKCE_ENABLED: "true"` | The provider sends PKCE (S256) on every exchange, in both public and confidential modes. Pocket-ID must accept it. |
| `webapp.public_url` (`app/resources/config.yaml`) | Fixes the browser-facing origin for the OIDC callback and the Webapp's origin checks. Without it, Hermes rebuilds the callback from each request, trusted-proxy headers included, so it depends on those details. The Webapp does not read the old dashboard's `HERMES_DASHBOARD_PUBLIC_URL`. |

The client id and secret come from the `hermes-oidc-credentials` Secret that
the Pocket-ID operator creates (we use it as a confidential client — PKCE
*and* a client secret).

**This is a reduction in defense-in-depth, and worth being explicit about.**
openclaw had two independent gates: the Envoy forward-auth filter rejected
unauthenticated requests before they reached any app code, and a gateway token
sat behind it. Hermes has one — its own middleware — so the whole Webapp
HTTP surface is now network-reachable by anything that can hit envoy-internal.
That is defensible here (the gate fails closed, and the unauthenticated
allowlist is narrow) but it is one layer, not two, on an app whose whole
premise is running untrusted code. The allowlist lives upstream in
`hermes_cli/dashboard_auth/middleware.py` and `public_paths.py`; as of v1.0.0
it is the sign-in routes (`/auth/*`, `/login`, `/api/auth/providers`), static
assets and `/notification-worker.js`, read-only probes and metadata
(`/api/health`, `/api/status`, config schema, model info, themes, plugin
manifests), and three callers with their own credential: the MCP OAuth
callback, the Webapp's saved-gateway OAuth callback (one-use state), and
`/api/cron/fire` (a short-lived JWT).

### Reaching Pocket-ID

Because the pod authenticates itself, it needs to reach the issuer
server-side, for discovery, the token exchange and the JWKS fetch. The obvious
egress rule does not work: through k8s-gateway, `pocket-id.${DOMAIN}` resolves
to the shared **envoy-cloudflare** LoadBalancer VIP, and with Cilium's
kube-proxy replacement a service VIP is DNAT'd to its backend pod *before* the
destination identity is resolved for policy. A `toFQDNs` or `toCIDR` rule on
that VIP would never match.

Instead a cluster-wide CoreDNS rewrite (`apps/kube-system/coredns`) points
`pocket-id.${DOMAIN}` at `svc/pocket-id`, which terminates TLS for that name
itself, and `app/networkpolicy.yaml` allows that one Service with
`toServices`. Nothing else behind envoy-cloudflare is reachable this way.

**The Webapp fails closed.** A non-loopback bind with no registered auth
provider refuses to listen rather than serving unauthenticated, and there is no
insecure mode. So a missing issuer or client id shows up as a pod that never
becomes ready, not as an exposed Webapp. A wrong client secret does not: the
provider registers without contacting Pocket-ID, so the pod goes ready and the
failure only appears at sign-in, in the token exchange.

**Webapp, not dashboard.** Until v1.0.0 this served the standalone dashboard
(`HERMES_DASHBOARD=1`, an s6 service beside the gateway). Upstream deprecated
it in favour of the Webapp, which the gateway itself serves; it is set in the
managed scope (`webapp.*`) because it has no env overrides, on the dashboard's
old port so the Service and route are unchanged. It reads the same
`HERMES_DASHBOARD_OIDC_*` variables and the same `/auth/callback`, so the
client ID and callback are unchanged.

**Who can sign in.** Only members of the `hermes-users` Pocket-ID group
(`app/usergroup.yaml`; `security/david` is the member managed in Git). The
operator keeps members added to that group in Pocket-ID's UI, and they get the
same owner access, so audit the group in Pocket-ID too, not just in Git.

**No standalone profiles.** Don't mark a profile `gateway.standalone: true`.
The managed `webapp.*` block applies to every profile, so its gateway would
also try to bind 9119. Profiles multiplexed on the default gateway (the
default) share its Webapp and are fine.

## Storage

**`config` PVC (`hermes`, kopiur-backed)**: mounted at `/opt/data`, which is
both `HERMES_HOME` and the `hermes` user's home. Single source of truth for all
state — `config.yaml`, `.env` (provider API keys), `SOUL.md`, sessions,
memories, skills, cron, hooks, logs, and `home/` (the HOME used by tool
subprocesses like `git`, `npm`, and skill CLIs). The install tree at
`/opt/hermes` stays root-owned and immutable at runtime, so this is the only
persistent path that has to be writable.

**Ignore the "WAL-mode database is on a cross-VM filesystem" errors at boot.**
Hermes matches only the filesystem's name, and gVisor calls its mounts `9p`. The
volume is opened directly on the same host by one sandbox, so there is no VM
boundary. Don't convert the databases to `journal_mode: delete` to silence them:
after an unclean exit, Hermes only checks `state.db` for damage if the file is in
WAL mode. A `state.db` created on this volume never is, because Hermes won't
enable WAL on `9p`; check that one with `PRAGMA quick_check` while Hermes is
stopped.

Unlike openclaw, there is **no separate ephemeral cache mount** — see
[Deferred follow-ups](#deferred-follow-ups).

## Node prerequisites

Unchanged from openclaw — `talos/schematics/talos1.yaml` and
`talos/patches/node/talos1/04-sysctls.yaml` already carry both, so if
openclaw ever ran on this cluster there is nothing to do. On a cluster rebuild,
talos1 needs:

1. `siderolabs/gvisor` system extension (provides the `runsc` runtime).
2. `user.max_user_namespaces: "11255"` sysctl — gVisor needs unprivileged user
   namespaces to build its sandbox (Talos defaults this to 0).

```sh
# The extension is a schematic change → talos1 gets a new installer image and
# REBOOTS. The sysctl applies in the same upgrade.
just -f ../../../../talos/justfile apply   # or: cd talos && just apply
talosctl upgrade -n 10.0.42.4 --image <factory-image-from-topf-render>
# verify after reboot:
talosctl -n 10.0.42.4 get extensions | grep -i gvisor
talosctl -n 10.0.42.4 list /usr/local/bin | grep runsc
talosctl -n 10.0.42.4 read /proc/sys/user/max_user_namespaces   # expect 11255
```

## Onboarding

Unlike openclaw, startup is **not** gated on an interactive setup step: the s6
bootstrap seeds `config.yaml`, `.env`, and `SOUL.md` on first boot, and the
Webapp comes up as soon as OIDC is satisfied. There is no `setup`
initContainer.

Model provider API keys are therefore *not* in an ESO-managed Secret (only the
Keenable web search key is, as `hermes-secret`). They live in
`/opt/data/.env` on the PVC, written once via the setup wizard:

```sh
kubectl -n ai-sandbox exec -it deploy/hermes -- hermes setup
```

The Keenable key comes from the `KEENABLE_API_KEY` field of the 1Password item
`k8s-ai-sandbox-hermes-secret`. Without it, Hermes starts anyway and uses
Keenable's keyless tier. A `KEENABLE_API_KEY` line in the PVC's `.env` overrides
the 1Password value, so remove any stale one.

The Webapp (Hermes Desktop in a browser) is at `https://hermes.${DOMAIN}/`,
behind a Pocket-ID login.

The LLM gateway is wired up declaratively: the `llm-key` component mints a
`hermes` key (models listed in `ks.yaml`), reflector mirrors it in as
`hermes-llm-key`, and `app/resources/config.yaml` is mounted at
`/etc/hermes/config.yaml`, Hermes' *managed scope*. That layer is deep-merged over the
PVC's `config.yaml` on every load and stripped on save. Besides the Webapp
listener and search backends, it pins only a named `providers.llm-gateway`
entry, so the main model's provider stays user-selectable:
use `llm-gateway` for the in-cluster models and any other provider (keys via
`hermes setup`, stored in the PVC's `.env`) for the rest.

```sh
kubectl -n ai-sandbox exec -it deploy/hermes -- sh -c '
  hermes config set model.provider llm-gateway
  hermes config set model.default llmkube/mistralai/NemoChonk-Nano-95B
'
```

The base URL is **fully qualified** on purpose. A short form such as
`http://llm-gateway.ai/v1` is a trap here: the pod runs `ndots: 1`, so a name
containing a dot resolves as absolute first, against public DNS.

> **Unattended gateways should enable tool-loop hard stops.**
> `tool_loop_guardrails.hard_stop_enabled` defaults to `false`, which only makes
> sense for interactive sessions where a human sees the repeated-tool-call
> warnings. Set it in `config.yaml` once the agent is in use.

## Relationship to openclaw

Hermes Agent and OpenClaw are **separate projects**, not a rename (OpenClaw's
own lineage is Clawdbot → Moltbot → OpenClaw). They overlap in purpose and are
broadly protocol-compatible, but the deployment shape differs enough that this
is a rewrite rather than an image bump:

| | openclaw | hermes |
|---|---|---|
| Runtime | Node.js | Python 3.13 + Node 26, s6-overlay as PID 1 |
| Data dir | `/home/node` | `/opt/data` (also `$HOME`) |
| uid | 1000 | 10000 (enforced by the image) |
| Exposed port | 18789 (gateway + Control UI) | 9119 (gateway Webapp) |
| Config | `openclaw.json`, patched every boot by an initContainer | `config.yaml`, seeded by the image bootstrap |
| Startup gate | initContainer blocking on interactive setup | none |
| Auth | gateway token + Envoy OIDC forward-auth | native Pocket-ID OIDC |
| Secret | `openclaw-secret` (ESO) | `hermes-secret` (ESO, Keenable key only), operator-issued OIDC creds + `.env` on the PVC |

**This PR does not migrate data.** Upstream ships `hermes claw migrate`, which
imports `~/.openclaw/` (SOUL, memory, skills, MCP servers, model/provider
config), but we're starting clean: openclaw's Kustomization is removed and Flux
prunes its PVC with it. If that turns out to be the wrong call, the migration
path is to restore the openclaw PVC from a kopiur snapshot, mount it into the
hermes pod, and run `hermes claw migrate --source <path>`.

## Deferred follow-ups

- **Ephemeral cache mount.** openclaw kept regenerable toolchain caches (npm,
  pip, go) on an `emptyDir` mounted over `$HOME/.cache` so they stayed out of
  the kopia backups. The equivalent path here is `/opt/data/home/.cache`, which
  is *nested inside* the PVC mount — the kubelet would create the intervening
  `/opt/data/home` as `root:root`, and a non-root pod that can't chown would
  then be unable to write the subprocess HOME it needs. Left out until that can
  be verified on-cluster; the cost meanwhile is that caches get snapshotted
  hourly (kopia dedupes them, so this is waste rather than breakage).
- **Per-domain egress allowlist.** The policy still permits any public host on
  443/80. The tighter model is a `toFQDNs` allowlist of just the provider
  domains the agent needs (`api.anthropic.com`, `*.openrouter.ai`, …). The L7
  DNS half of that is now in place — the CoreDNS rule carries `rules: { dns:
  [{ matchPattern: "*" }] }`, the cluster's first L7 policy — so the proxy is
  learning the mappings and hubble is recording them. What remains is reading
  the domain set off `hubble_dns_queries_total` once it has run long enough to
  be representative, then narrowing the `0.0.0.0/0` rule to it.
- **OpenAI-compatible API server.** Off (upstream default). Enabling it means
  `API_SERVER_ENABLED=true`, `API_SERVER_HOST=0.0.0.0`, an ESO-managed
  `API_SERVER_KEY` (8+ chars), and exposing port 8642 — worth doing only if
  something in-cluster actually wants to drive the agent over `/v1`.

## Runtime validation (after first deploy)

Can't be verified from manifests:

- [ ] **s6-overlay boots as uid 10000 under a read-only rootfs.** Still the
      highest-risk item. `/init` runs unprivileged here (the setuid
      `s6-overlay-suexec` is neutered by `allowPrivilegeEscalation: false`), so
      preinit can't chown `/run` and needs
      `S6_YES_I_WANT_A_WORLD_WRITABLE_RUN_BECAUSE_KUBERNETES=1` to accept the
      emptyDir as-is — see the comment on that env var in `helmrelease.yaml`.
      That was traced against s6-overlay v3.2.3.0's actual `preinit`, but only
      a real boot proves it. Note that relaxing `readOnlyRootFilesystem` alone
      would NOT have fixed it, and neither would running as root while keeping
      `capabilities: drop: [ALL]`.
- [ ] Pod schedules on talos1 under RuntimeClass `gvisor` and passes readiness.
- [ ] **Hermes runs cleanly under gVisor** — watch for syscall-compat issues;
      gVisor trades some compatibility/perf for isolation. Chromium (bundled for
      browser tools) is the most likely thing to complain.
- [ ] **`config` PVC is writable** by uid 10000 at `/opt/data` under
      `fsGroup: 10000` on OpenEBS-ZFS.
- [ ] **OIDC works end-to-end**: `https://hermes.${DOMAIN}/` redirects to
      Pocket-ID and back to `/auth/callback`. A missing issuer or client id is a
      pod that never goes ready (fail-closed), so check pod logs for the specific
      missing-env error before touching Pocket-ID. A wrong client secret instead
      fails the token exchange at sign-in, with the pod ready.
- [ ] **Pocket-ID rejects non-members**: in a separate browser session, try an
      account outside `hermes-users` and confirm it cannot sign in to Hermes.
- [ ] **A chat streams through the Webapp**: sign in at
      `https://hermes.${DOMAIN}`, send a prompt, and watch the reply stream in.
      A page load or a completed sign-in doesn't cover the WebSocket ticket and
      upgrade through Envoy that chat needs.
- [ ] **The pod can reach Pocket-ID.** The failure mode is sneaky: discovery is
      lazy, so the pod goes ready and the browser redirect looks fine, and only
      the server-side token/JWKS calls hang. From the pod, the issuer hostname
      must resolve to `svc/pocket-id`'s ClusterIP (the CoreDNS rewrite), and
      discovery must return the issuer:
      `kubectl -n ai-sandbox exec deploy/hermes -- getent hosts pocket-id.${DOMAIN}`
      (compare with `kubectl -n security get svc pocket-id`), then
      `kubectl -n ai-sandbox exec deploy/hermes -- curl -s https://pocket-id.${DOMAIN}/.well-known/openid-configuration`.
- [ ] **NetworkPolicy selects the pod** (`app.kubernetes.io/name: hermes`).
- [ ] Agent can reach the LLM gateway (`ai` :80) with the minted key, and the public internet.
- [ ] Negative check: from inside the pod, kube-apiserver and a LAN host
      (e.g. 10.0.42.1) are **unreachable**; DNS still resolves; and
      `pocket-id.${DOMAIN}` IS reachable.
- [ ] **Keyed Keenable works**: run `web_search` with a new query and
      `web_extract` on a new public URL. Both must return content without tool
      errors, and `/opt/data/logs` must show `Keenable search:` and
      `Keenable extract:` for those calls, with no `Keenable keyless` or
      `keyless rescue`. The log lines alone prove nothing: they are written
      before the request is sent.
- [ ] **`/dev/shm` is 1Gi** and browser tools work.
