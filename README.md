# aks-sre-platform

[![validate](https://github.com/ved2278/aks-sre-platform/actions/workflows/validate.yaml/badge.svg)](https://github.com/ved2278/aks-sre-platform/actions/workflows/validate.yaml) [![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A production-style SRE platform on **Azure Kubernetes Service**, built and operated end to end by one engineer on a ₹18,000 free-trial budget.
Everything is code: the cluster comes up with one command, every change goes through Git, reliability is measured with **SLOs and error budgets**, and the whole thing is destroyed after each session so it costs **₹0 when idle**.

> **Status (Dec 2026):** foundation, GitOps, observability and SLO alerting are done and demonstrated in a real incident ([postmortem](docs/postmortems/2026-12-22-podinfo-error-budget-burn.md)).
> **Also runs [Project 2](https://github.com/ved2278/llm-platform-k8s):** a self-hosted LLM and RAG platform deployed by the same Argo CD onto an optional llm node pool.
> Done since, all verified live: canary releases, OpenCost, k6 load tests, Chaos Mesh game days, synthetic probes, an AI incident agent and signed-image enforcement with deploy PRs ([roadmap](#roadmap)).

---

## What it shows

| Area | How |
|---|---|
| **Infrastructure as Code** | Terraform with remote state in Azure Storage (Entra ID auth, versioning, soft delete, delete lock). Split into a free **persistent** layer and a destroy-every-session **ephemeral** layer. |
| **Secure AKS** | Free tier, Azure CNI Overlay + **Cilium**, **Entra ID + Azure RBAC** sign-in, local accounts disabled, Workload Identity + OIDC, ephemeral OS disks, system pool isolated with `CriticalAddonsOnly`. **Default-deny NetworkPolicies** in the workload namespaces (`demo`, `llm`) and ingress lockdown for the platform namespaces (`observability`, `argocd`), enforced by Cilium. |
| **GitOps** | **Argo CD** app-of-apps. Nothing is `kubectl apply`'d by hand; every change, including breaking and fixing production, is a commit. |
| **Observability** | Prometheus, Alertmanager, Grafana, **Loki** and **Grafana Alloy** (logs), all deployed by Argo CD with pinned chart versions. Critical SLO alerts are sent to **Discord**. |
| **SLOs** | Availability **99.5%** and latency **99% < 250 ms** for the demo service, with **multi-window, multi-burn-rate alerts** (Google SRE Workbook). Rules checked with `promtool`, and unit tests prove each page fires on a 10% error rate (or 50% slow requests) and stays quiet when healthy. |
| **Incident practice** | Fault injection through Git, alert → runbook → `git revert`, and a blameless postmortem. |
| **Cost control** | ~₹37/hour while running, ₹0 when off. Monthly Azure budget with alerts at 50/80/100% and forecast. |

## Architecture

```mermaid
flowchart LR
  dev["Engineer<br/>(Cloud Shell)"] -- "git push" --> gh["GitHub<br/>ved2278/aks-sre-platform"]
  dev -- "scripts/up.sh · down.sh" --> tf["Terraform"]
  tf -- "state (Entra ID auth)" --> st[("Azure Storage<br/>tfstate")]
  tf --> pers["Persistent layer (₹0)<br/>VNet · subnet · identities"]
  tf --> aks["AKS 'aks-sre' (ephemeral)<br/>system: 1× D2ds_v4<br/>apps: 1× D4ds_v4"]
  pers --- aks
  gh -- "pull" --> argo
  gha["GitHub Actions<br/>validate · daily drift"] -- "OIDC, read-only<br/>(no secret)" --> st
  gha -. "terraform plan" .-> pers

  subgraph aks_in["Inside AKS"]
    kyv["Kyverno<br/>5 policies, Enforce"]
    argo["Argo CD<br/>app-of-apps"] --> obs["observability<br/>Prometheus · Alertmanager<br/>Grafana · Loki · Alloy"]
    argo --> demo["demo<br/>podinfo ×2 · loadgen"]
    argo --> slo["SLO rules +<br/>dashboard"]
    argo --> kyv
    demo -- "metrics" --> obs
    demo -- "logs" --> obs
  end
  obs -- "Workload Identity<br/>(no secret)" --> azm["Azure Monitor"]
  obs -- "critical SLO alerts" --> disc["Discord"]
```

## SLOs

| SLO | Objective | Error budget (30 days) | Indicator |
|---|---|---|---|
| Availability | 99.5% of requests are non-5xx | 0.5% of requests | `http_requests_total` by status |
| Latency | 99% of requests finish in < 250 ms | 1% of requests | `http_request_duration_seconds` histogram |

| Alert | Fires when | Severity (label) → where it goes |
|---|---|---|
| `PodinfoAvailabilityBudgetFastBurn` | 1h **and** 5m error ratio > 14.4× budget (2% of the monthly budget in 1 hour) | `critical` → Discord |
| `PodinfoAvailabilityBudgetMediumBurn` | 6h **and** 30m > 6× budget | `critical` → Discord |
| `PodinfoAvailabilityBudgetSlowBurn` | 1d **and** 2h > 3× budget | `warning` → not routed (dashboard only) |
| `PodinfoLatencyBudgetFastBurn` | 1h **and** 5m slow ratio > 14.4× budget | `critical` → Discord |

Rules: [`gitops/manifests/slo/podinfo-slo-rules.yaml`](gitops/manifests/slo/podinfo-slo-rules.yaml) · Runbook: [`docs/runbooks/podinfo-availability.md`](docs/runbooks/podinfo-availability.md)

## Incident demo (22 Dec 2026)

10% errors were injected **through a Git commit**; the fast-burn alert fired; the fault was removed with **`git revert`**.

Dashboard screenshots from the incident were not kept; the measured values below come from Prometheus during the run.

Measured during the incident: availability (1h) **91.378%** against a 99.5% objective, burn rate **17.24×** against a 14.4× page threshold, latency SLO unaffected (100% < 250 ms).
Full write-up: [postmortem](docs/postmortems/2026-12-22-podinfo-error-budget-burn.md).

## Cost

Central India, pay-as-you-go Linux prices (Azure Retail Prices API, Dec 2026):

| Item | While running | When destroyed |
|---|---|---|
| AKS control plane (Free tier) | ₹0 | ₹0 |
| System node, Standard_D2ds_v4 | ₹11.33/h | ₹0 |
| Apps node, Standard_D4ds_v4 | ₹22.67/h | ₹0 |
| Load balancer + outbound public IP | ≈ ₹3/h | ₹0 |
| OS disks (ephemeral, on the VM's local disk) | ₹0 | ₹0 |
| VNet, subnet, managed identity | ₹0 | ₹0 |
| Terraform state + Cloud Shell file share | a few ₹ per month | a few ₹ per month |
| **Total** | **≈ ₹37/hour** | **≈ ₹0** |

Deliberately avoided: ACR (₹460+/month idle, images go to GHCR instead), Log Analytics (₹299/GB, replaced by in-cluster Prometheus/Loki), persistent disks for metrics/logs.

## Run it

Prerequisites: an Azure subscription, Azure Cloud Shell (has Terraform, kubectl, Helm, kubelogin), the state storage account from [`infra/terraform/persistent/versions.tf`](infra/terraform/persistent/versions.tf).

```bash
# once: persistent layer (free)
source scripts/env.sh
terraform -chdir=infra/terraform/persistent init && terraform -chdir=infra/terraform/persistent apply

# every session
./scripts/up.sh                 # AKS + Argo CD + all apps (~12 min)
./scripts/grafana.sh <your-ip>  # temporary Grafana address, reachable only from your IP
./scripts/grafana.sh off
./scripts/uptime.sh             # is the cluster billing, and for how long; warns after 2 hours, says UNKNOWN if it cannot check
./scripts/alert-timeline.sh 6h  # when each alert fired and resolved (for postmortems)
./scripts/netpol-check.sh       # NetworkPolicies: allowed paths work, everything else is blocked
./scripts/policy-report.sh      # Kyverno: which workloads break which admission policy
./scripts/policy-enforce-check.sh  # Kyverno: bad pods refused in all 4 managed namespaces
./scripts/appproject-check.sh   # Argo CD: workload apps confined to demo/llm; a probe aimed at kube-system is rejected
./scripts/deadman-check.sh      # dead-man's switch: Watchdog reaches healthchecks.io and the check is up
./scripts/canary-check.sh       # Argo Rollouts: controller up, podinfo Rollout stable, analysis query has data
./scripts/canary-watch.sh       # follow a canary release until it finishes or rolls back
./scripts/cost-check.sh         # OpenCost: node prices match the Azure list price, cost per namespace adds up
./scripts/grafana-azure-check.sh   # Workload Identity: Grafana -> Azure Monitor without a secret
./scripts/azure-audit.sh > azure-audit.txt   # read-only Azure review, IDs masked
./scripts/down.sh               # drain user nodes, destroy the cluster, verify the state is empty; billing stops
```

### Canary releases with automatic rollback

podinfo is released by **Argo Rollouts** (`gitops/manifests/podinfo-rollout/`): every change to its
pod template in Git goes out as a canary, 25% → 50% → 75% → 100% of the 4 pods with pauses in between.
In the background, an `AnalysisTemplate` asks Prometheus for the 5xx ratio of the **canary pods only**;
above 1% twice in a row, Argo Rollouts aborts and moves all traffic back to the stable version by itself.
The query is unit-tested with promtool in CI (`gitops/tests/prometheus/canary-analysis-test.yaml`).

**Measured on 26 Dec 2026:** bad release → canary 5xx at 9.5% and 14.4% → aborted automatically about
2 minutes after the first canary pod took traffic (1 of 4 pods exposed, no human action). Good release →
all steps passed in 7 minutes, analysis `Successful`, new version promoted to stable.

```bash
./scripts/canary-check.sh                                   # all PASS before starting
# Bad release: the new version fails part of its requests (podinfo's built-in random errors)
sed -i 's/error: false   # canary/error: true   # canary/' gitops/apps/podinfo.yaml
git commit -qam "game day: bad podinfo release" && git push -q
./scripts/canary-watch.sh                                   # expect: analysis Failed, rolled back automatically
git revert --no-edit HEAD && git push -q                    # back to the stable version
# Good release: a harmless change passes every step
sed -i 's/message: ""    # canary/message: "canary v2"    # canary/' gitops/apps/podinfo.yaml
git commit -qam "game day: good podinfo release" && git push -q
./scripts/canary-watch.sh                                   # expect: Release finished (about 7 min)
git revert --no-edit HEAD && git push -q
```

### Cost per namespace (OpenCost)

**OpenCost** (`gitops/apps/opencost.yaml`) turns the platform's own Prometheus data into money: each
container costs what it is allocated (the larger of its request and its usage) times its node's price.
The Grafana dashboard **Cost per namespace (OpenCost, INR)** shows the cluster's hourly cost, the 30-day
cost if left on, cost per namespace, and the idle share (nodes paid for but not allocated).

No Azure credentials are involved. OpenCost's accurate Azure pricing needs a service principal with
Rate Card access, so `gitops/values/opencost.yaml` uses custom pricing instead, filled from Azure's
public Retail Prices API (Central India, Linux pay-as-you-go: D2ds_v4 ₹11.33/h, D4ds_v4 ₹22.67/h) and
split into ₹3.6895 per vCPU-hour and ₹0.49452 per GiB-hour.

**Measured on 26 Dec 2026:** the cluster costs ₹33.69/h for its nodes (within 1% of the list prices;
OpenCost prices the memory a node reports, slightly below the VM's advertised size). Only ₹11.78/h is
allocated to workloads (kube-system ₹6.07, observability ₹2.78, kyverno ₹1.23, argocd ₹0.93, demo ₹0.60),
so about **65% is idle**: the cost of one node per pool. A production cluster would autoscale and
right-size requests. The cost rules are unit-tested with promtool
(`gitops/tests/prometheus/cost-allocation-test.yaml`). Not included: load balancer, public IP, egress.

### Load test (k6)

How much traffic does podinfo handle inside its SLO? `scripts/loadtest.sh` runs
[k6](https://k6.io) as a one-off Job in `demo` (`loadtest/k6-job.yaml`, script `loadtest/k6-script.js`):
one stage per target rate (50, 100, 200, 400, 800 req/s by default, 2 minutes each, constant arrival rate so
a slow server cannot hide by slowing the client down). Each stage is judged against the SLOs themselves, as the
client sees them: 99% of requests under 250 ms, under 0.5% failed, and no dropped requests. The script prints k6's view (client side),
Prometheus' view of the same windows (server side, the metric the SLO rules use, plus podinfo's CPU), the
highest rate that passed, and any alert that fired. The k6 pod passes every Kyverno policy (tested in CI) and
its NetworkPolicy allows only podinfo.

```bash
STAGES=50,100 STAGE_SECONDS=60 ./scripts/loadtest.sh   # quick check (~3 min)
./scripts/loadtest.sh                                  # full run (~11 min)
```

Heavy stages may trip the latency burn-rate alerts in Discord: that is the SLO noticing the overload.

**Measured on 26 Dec 2026** (4 podinfo pods, one D4ds_v4 apps node shared with k6): every stage from
50 to **3200 req/s passed** with 0 failed requests (p95 3.2 ms at 3200 req/s, podinfo using 0.86 CPU cores).
At 6400 req/s the stage failed, but on k6's side, not podinfo's: k6 could not send 2.9% of the requests
(dropped) and its own p95 rose to 69 ms, while Prometheus showed podinfo serving 6210 req/s with every
request under 250 ms and 1.19 cores used. So podinfo's limit is above 6200 req/s on this node; one k6 pod
(500m CPU requested, 400 VUs) on the same node is the bottleneck first. Finding the real ceiling would need
k6 on its own node or several k6 pods. 856,000+ requests across the three runs, none failed.

### Chaos experiments (Chaos Mesh)

[Chaos Mesh](https://chaos-mesh.org) 2.8.10 (`gitops/apps/chaos-mesh.yaml`) injects faults on purpose, to
check that the platform behaves as the SLOs promise. Its blast radius is kept small: only namespaces with
the annotation `chaos-mesh.org/inject=enabled` can be targeted, and only `demo` has it (set by the podinfo
Application); the dashboard, which could create chaos, is not installed. `scripts/chaos.sh` runs an
experiment from `chaos/` in the middle of a k6 run (50 req/s: 100 s baseline, 100 s with the fault, 100 s
recovery) and gives a verdict:

| Experiment | Fault | PASS when |
|---|---|---|
| `pod-kill` | kill 1 of the 4 podinfo pods, no grace period | the replacement pod is Ready and under 0.5% of requests failed during the fault (availability SLO) |
| `network-delay` | +300 ms on everything one pod sends, for 90 s, then removed by Chaos Mesh | k6 sees more requests over 250 ms than in the baseline, the synthetic-probe alert fires, Chaos Mesh removes the fault, and the recovery stage is back inside the SLO |

```bash
./scripts/chaos.sh pod-kill        # ~6 min
./scripts/chaos.sh network-delay   # ~6 min
```

**First live run, 27 Dec 2026:** `pod-kill` killed one pod during 50 req/s and **0 of 5,001 requests failed**
(the other 3 pods kept serving). `network-delay` was injected and removed by Chaos Mesh as planned; k6's p99
during the fault was **300.6 ms**, while Prometheus still showed **100% of requests under 250 ms**. That is a
real blind spot: podinfo times its own handler, so network delay never reaches the server-side SLI, and only a
client-side or ingress measurement (here k6) sees it. Fewer requests were slow than the expected 1 in 4: most
likely because k6 keeps connections open, the Service balances per connection, and a virtual user stuck on the
slow pod gets fewer requests. That first run also showed two flaws in my verdicts, fixed since: they used p95
instead of the SLO's own 99%-under-250 ms test, and pod recovery was read from the Rollout's cached count.

**Second run with the fixed verdicts (same night): both PASS.** `pod-kill`: the replacement pod was Ready
**13 s** after the kill and **0 of 5,001** requests failed. `network-delay`: during the fault only **88.48%**
of requests finished under 250 ms as k6 saw them (the latency SLO needs 99%), while Prometheus reported
**100%**; the recovery stage was back at 100%. How many requests are hit varies by run (about 1-5% the
first time, 11.5% the second), because it depends on how many open connections land on the delayed pod.
The fix for the blind spot is to measure latency where users are, for example at an ingress or with a
synthetic probe, and alert on that as well. Experiments are validated against the
Chaos Mesh CRD schemas before use. The chart generates its own TLS certificates on every render, so the
Application ignores differences in those Secrets and webhook CA bundles (otherwise Argo CD would replace
them on every refresh).

### Synthetic probe (client-side latency)

The game day above showed that the latency SLO cannot see network problems. Synthetic probes now measure
podinfo from outside its pods with [blackbox_exporter](https://github.com/prometheus/blackbox_exporter)
(`gitops/apps/blackbox-exporter.yaml`), so the time includes DNS, connect and network:

- **through the Service** every 5 s, as a new user would arrive (`gitops/manifests/slo/synthetic-probe.yaml`);
- **to each ready pod directly** every 5 s (`synthetic-probe-pods.yaml`, a ScrapeConfig with pod discovery).

`PodinfoSyntheticLatencyHigh` pages via Discord, naming the pod, when fewer than 90% of a pod's probes in the
last minute succeeded under 250 ms, for 30 s (`synthetic-probe-rules.yaml`). With 12 samples a minute a
burn-rate alert over hours is not meaningful, so this is a direct symptom alert.

**Why per pod (measured 27 Dec 2026):** the first version alerted on the Service probe alone. In a live
`chaos.sh network-delay` run k6 saw 7.6% of requests over 250 ms, but the Service probe reached the one
delayed pod (of 4) only **once in 18 probes**; its worst minute was 92% good and the alert stayed silent.
Sampling through a Service is too weak to catch a single bad replica. promtool tests replay that run: the
per-pod alert fires 35 s into the fault and resolves 50 s after it ends, while the Service probe stays at
91.7% (`gitops/tests/prometheus/synthetic-probe-test.yaml`). `chaos.sh network-delay` checks that it fired.

**Verified live 27 Dec 2026:** in a new `chaos.sh network-delay` run k6 saw 84.06% of requests under 250 ms
during the fault while the server-side SLI still showed 100%. The probe sent straight to the delayed pod
measured **0%** under 250 ms, `PodinfoSyntheticLatencyHigh` fired and went to Discord, and the verdict was
PASS. The Service-level probe reached 42% this time against 92% in the earlier run: how often it hits the
bad pod is luck, which is why the alert is per pod.

### AI incident agent (sre-agent)

When a critical SLO alert fires, Alertmanager also sends it to `sre-agent` (`gitops/manifests/sre-agent`,
Python standard library only, on the official python image). The agent:

1. **gathers evidence, read-only:** Prometheus (5xx share and latency per pod, synthetic probes, restarts),
   pods and warning events in `demo` (a Role with `get`/`list` on pods and events, nothing else), error log
   lines from Loki, and GitOps commits from the last 90 minutes;
2. **asks Project 2's self-hosted LLM** ([llm-platform-k8s](https://github.com/ved2278/llm-platform-k8s):
   LiteLLM in front of llama.cpp with Qwen2.5-1.5B on CPU) for a four-part diagnosis: summary, likely cause,
   evidence, next step. No data leaves the cluster for this;
3. **posts the diagnosis to Discord**;
4. **proposes a fix as a pull request** when a fixed playbook matches: a commit to podinfo's GitOps files in
   the last 90 minutes is reverted on a new branch, and a human reviews and merges it.

Guardrails: the LLM only writes text. A PR's content comes from Git history alone (the files as they were
before the suspect commit), only files under `gitops/apps/podinfo.yaml` and `gitops/manifests/podinfo-rollout/`
may change, nothing is reverted if a later commit touched the same file, and log lines are passed to the
model marked as untrusted data. Without the llm pool the agent still posts the raw evidence; without a
GitHub token it only diagnoses. Its NetworkPolicies allow only Alertmanager in, and out only DNS, Prometheus,
Loki, LiteLLM and HTTPS to public addresses (GitHub, Discord, the AKS API). Kyverno's policies now cover
its namespace too. 13 unit tests run it against fake Prometheus, Loki, Kubernetes, GitHub, LLM and Discord
servers in CI (`tests/sre-agent/test_agent.py`). The first live run (27 Dec 2026) diagnosed both latency alerts within 3 minutes but showed two flaws, fixed since: it diagnosed once per pod instead of once per alert, and it did not log GitHub's reason for refusing (a token without Contents: Read and write).

**Verified live 27 Dec 2026 (full demo):** a "bad release" commit turned on podinfo's random delay
(every request waits 0-4 s). The canary's analysis checks only 5xx errors, so it started promoting it.
Timeline: canary pod up 12:44:36, `PodinfoSyntheticLatencyHigh` fired 12:45:10 (the per-pod probe caught
the single canary pod), the agent started 12:45:38 and opened
[PR #26](https://github.com/ved2278/aks-sre-platform/pull/26) at **12:46:13**, about 2 minutes after the bad
version appeared. The PR removed exactly the one bad line and restored `podinfo.yaml` byte for byte.
After it was merged the Rollout went back to Healthy and the alert cleared within about 2 minutes. One
diagnosis, one Discord message, one PR; no human involved until the review.

```bash
# once: a fine-grained GitHub token for ved2278/aks-sre-platform only (Contents and Pull requests: read and write)
read -rsp "GitHub token: " T; echo; printf '%s' "$T" > ~/.secrets/github-agent-token; unset T; chmod 600 ~/.secrets/github-agent-token
~/projects/llm-platform-k8s/scripts/session-up.sh   # cluster + llm pool (~Rs 60/hour)
./scripts/agent-check.sh                           # TEST alert: diagnosis to Discord, never a PR
```

### Signed images (supply chain)

Our own images can only run if our own CI signed them. Project 2's
[rag-api workflow](https://github.com/ved2278/llm-platform-k8s/blob/main/.github/workflows/rag-api.yaml) tests,
builds, scans with Trivy (fails on fixable HIGH/CRITICAL), pushes to GHCR and signs the image keyless with
cosign, using GitHub's OIDC identity (no stored keys or secrets). Kyverno's
`require-signed-images` ImageValidatingPolicy (`gitops/manifests/kyverno-policies/`) then checks every pod in
the managed namespaces: an image under `ghcr.io/ved2278/` must be referenced by digest and carry a signature
from that workflow on `main`, recorded in the public Rekor log, or the pod is refused. Deploys are pull
requests too: after signing, the workflow opens a PR that pins the new digest in Git, and Argo CD rolls it
out once a human merges it, so CI never holds cluster credentials. Third-party images are pinned by digest.
CI checks the policy offline (third-party image not matched, our image by tag refused) and against the
Kyverno CRD schema; `scripts/signed-images-check.sh` tests it live with server-side dry runs: the signed
image admitted, an unsigned image and an image by tag denied, a third-party image admitted.

**Verified live 27 Dec 2026:** the CI run built, scanned, signed and opened deploy PR #5 by itself; after the
merge Argo CD rolled out `rag-api@sha256:25850efb…` and Kyverno admitted it after checking the signature.
`signed-images-check.sh`: **6/6**, including an unsigned image pushed under our name being refused with
"must be signed by the llm-platform-k8s rag-api workflow on main".

### Cost guard

The cluster bills about ₹37/hour while it exists. A forgotten session on 26 Dec 2026 ran 7.5 hours idle
(about ₹275), and `uptime.sh` only warns when someone runs it. So the cluster now warns about itself:
the `ClusterUpTooLong` alert (`gitops/manifests/slo/cost-guard-rules.yaml`) fires once the oldest node is
2 hours old and goes to Discord **every hour** until `down.sh` runs. It can only fire while the cluster
exists, which is exactly when it costs money. promtool tests prove it stays quiet at 1 h 59 min and fires at
2 h 1 min (`gitops/tests/prometheus/cost-guard-test.yaml`).

### Dead-man's switch (optional, free)

Discord only hears about alerts that fire. If Prometheus or Alertmanager itself dies, nothing fires.
The always-firing `Watchdog` alert is therefore routed to a [healthchecks.io](https://healthchecks.io) check
(`gitops/manifests/slo/deadman-alertmanagerconfig.yaml`) about every 5 minutes; when the pings stop,
healthchecks.io emails you. `down.sh` pauses the check before a planned teardown, and the first ping
after `up.sh` resumes it. Without the files below, `up.sh` skips it and Alertmanager runs unchanged.

1. On healthchecks.io (free plan) add a check with **Period 5 minutes** and **Grace 5 minutes**.
2. Under project **Settings → API Access**, create a **read-write** API key (used only to pause, resume-check and read status).
3. In Cloud Shell, store both without echoing them (never in Git):
   ```bash
   mkdir -p ~/.secrets && chmod 700 ~/.secrets
   read -rsp "Ping URL (https://hc-ping.com/<uuid>): " U; echo; printf '%s' "$U" > ~/.secrets/healthchecks-ping-url; unset U
   read -rsp "API key: " K; echo; printf '%s' "$K" > ~/.secrets/healthchecks-api-key; unset K
   chmod 600 ~/.secrets/healthchecks-*
   ```

## Repository layout

```
infra/terraform/persistent   VNet, subnet, control-plane identity (kept)
infra/terraform/ephemeral    AKS cluster + node pools (created/destroyed per session)
gitops/root-app.yaml         Argo CD app-of-apps entry point
gitops/apps/                 One Argo CD Application per component
gitops/values/               Helm values (Prometheus stack, Loki, Alloy)
gitops/manifests/            SLO rules, Grafana dashboard, synthetic traffic
loadtest/                    k6 load-test script and Job (run by scripts/loadtest.sh)
chaos/                       Chaos Mesh experiments (run by scripts/chaos.sh)
tests/sre-agent/             unit tests for the AI incident agent (gitops/manifests/sre-agent)
docs/runbooks/               Alert runbooks
docs/postmortems/            Incident write-ups
scripts/                     up / down / env / grafana / aks-token / alert-secret / uptime / alert-timeline / netpol-check / policy-report / policy-enforce-check / appproject-check / deadman-* / canary-* / cost-check / loadtest / chaos / agent-* / grafana-azure-* / azure-audit
.github/workflows/           validate: terraform fmt + validate, YAML, promtool
```

## Problems solved along the way

- **Loki CrashLoopBackOff**: with persistence disabled, the chart mounted no writable data path and Loki exited on start. Fixed by an `emptyDir` at `/var/loki`, shipped as a Git commit and rolled out by Argo CD.
- **Cloud Shell token timeouts** for the AKS sign-in audience: added `scripts/aks-token.sh` (retry before kubectl) to `up.sh`.
- **Grafana behind Cloud Shell Web preview** breaks on redirects: replaced with `scripts/grafana.sh`, a temporary LoadBalancer restricted to one source IP.
- **Quota**: the trial subscription has 0 vCPU quota for Dv5/Dsv5 and ARM families; chose Dv4 sizes at the same price.
- **Teardown took 25 minutes**: AKS drained the apps node pool slowly during the pool delete (20 min 22 s and 20 min 26 s). A manual `kubectl drain` proved Kyverno was not blocking evictions (the only wait was AKS's own metrics-server PodDisruptionBudget). `down.sh` now drains user nodes first: pool delete **22–24 s**, whole teardown about 6.5 min, verified in 3 sessions on 25 Dec 2026.
- **`uptime.sh` said "nothing is billing" while the cluster ran**: it treated every `az` error (an expired Cloud Shell login, a missing field) as "not found". Now only Azure's own not-found answer counts; anything else prints UNKNOWN and exits 2. Verified live: correct age while up, exit 0 after teardown, login hint when signed out.
- **`canary-watch.sh` reported "Release finished" for a release that had not started**: it was run right after the push, before Argo CD applied the commit, so it saw the old version Healthy and exited. It now waits for a new pod-template hash and only reports success when the stable version has changed.
- **Destroy succeeded but the state save failed (401)**: the Cloud Shell token expired mid-destroy, leaving a stale lock and 7 deleted resources in state. Recovered with `force-unlock` + `state push errored.tfstate`; `down.sh` now refreshes the token first, prints the recovery steps if the save fails, and fails unless the state is empty.

## Roadmap

- [x] Terraform foundation, remote state, one-command lifecycle
- [x] Argo CD GitOps, observability stack
- [x] SLOs, burn-rate alerts, dashboard, runbook, incident + postmortem
- [x] Optional llm node pool and Argo CD app for [llm-platform-k8s](https://github.com/ved2278/llm-platform-k8s) (Project 2)
- [x] Validation CI: terraform fmt/validate, YAML, promtool on every push
- [x] Game-day safety: injected faults stop automatically after `FAULT_MINUTES` (postmortem action 2)
- [x] Uptime reminder: `scripts/uptime.sh` warns after 2 hours (postmortem action 5)
- [x] Alert notifications: critical SLO alerts to a **Discord webhook**, verified live (2 sent, 0 failed) after Gmail SMTP was rejected (postmortem action 1)
- [x] Alert timeline: `scripts/alert-timeline.sh` prints exact firing start/end times from Prometheus (postmortem action 3)
- [x] Default-deny NetworkPolicies for `demo` (and `llm` in llm-platform-k8s) with explicit allow rules; `scripts/netpol-check.sh` tests allowed and blocked paths. **Verified live 24 Dec 2026:** allowed path 200, all 5 intruder paths refused, Prometheus targets still up, RAG eval unchanged
- [x] Ingress lockdown for `observability` and `argocd` (`gitops/manifests/platform-netpol/`): only same-namespace traffic, the operator webhook, the API server proxy (konnectivity) to Prometheus/Alertmanager and external Grafana (one /32) get in; the Argo CD chart's own allow-all policy for argocd-server is turned off; egress stays open because Prometheus, Alloy, Alertmanager and Argo CD need the API server, GitHub and Discord. **Verified live 24 Dec 2026:** `netpol-check.sh` 11/11 (intruders blocked from Prometheus, Grafana and Argo CD; API server proxy and external Grafana still work), all 20 scrape targets up, all platform apps Healthy. Two gaps were found and fixed during that run: the API server proxy was blocked at first, and the Argo CD chart's own allow-all policy left argocd-server open
- [x] **Kyverno** admission policies (`gitops/manifests/kyverno-policies/`): no privileged containers, no host namespaces, CPU/memory requests required, no `:latest` or untagged images, run as non-root. kube-system (managed by AKS) is excluded; node-exporter has a documented PolicyException for host namespaces. 24 Kyverno CLI tests run in CI. **First live run, 24 Dec 2026:** all 5 policies Ready; outside kube-system the baseline was 13 workloads without CPU/memory requests (Argo CD, Prometheus stack, Loki) and 6 running as root (podinfo, Alloy, 4 llm services). Requests are now set for every Argo CD and observability container. **Re-run live, 24 Dec 2026:** 0 workloads fail require-requests or host-namespaces (node-exporter covered by its exception); only the 6 run-as-root workloads remain. podinfo (uid 100) and Alloy (uid 473) now run as their images' own users with all capabilities dropped, and the 4 llm services as uid 1000 (llm-platform-k8s). **Verified live 24 Dec 2026:** `policy-report.sh` shows **0 workloads failing any policy** outside kube-system; Alloy still ships logs from every namespace to Loki; RAG eval unchanged (source hit rate 0.917). **Enforce in `demo` and `llm`**, verified live 25 Dec 2026 (`policy-enforce-check.sh` 4/4, netpol-check 11/11 with compliant probe pods). Extended to **`observability` and `argocd`** after giving the chart hook Jobs (kube-prometheus-stack certgen, Argo CD redis-secret-init) requests; only `default` and the AKS-managed kube-system stay in Audit. **Verified live 25 Dec 2026:** `policy-enforce-check.sh` 6/6, and a forced re-sync of kube-prometheus-stack re-ran its certgen hook Job under Enforce: pod created, Job completed, app Synced/Healthy Migrated from the deprecated `ClusterPolicy` API to CEL-based **`ValidatingPolicy`** (`policies.kyverno.io/v1`): each policy denies in the 4 managed namespaces through a namespaceSelector; the node-exporter exception is a `policies.kyverno.io` PolicyException; 22 CLI tests. **Migration verified live 25 Dec 2026:** 5 ValidatingPolicies Ready, old ClusterPolicies pruned by Argo CD, node-exporter DaemonSet 2/2 under its new exception, `policy-enforce-check.sh` 6/6, policy report clean, netpol-check 11/11
- [x] **Workload Identity in use:** Grafana reads Azure Monitor metrics with no stored secret. Terraform (ephemeral layer) creates a user-assigned identity, a federated credential for `system:serviceaccount:observability:kps-grafana`, and a read-only **Monitoring Reader** role on the cluster resource group; the client and subscription IDs go into a Secret at session start (`scripts/grafana-azure-secret.sh`), never into Git. `scripts/grafana-azure-check.sh` reads the pod spec and queries through Grafana. **Verified live 25 Dec 2026:** webhook-projected token (`azure-identity-token`, `AZURE_FEDERATED_TOKEN_FILE`), no client secret anywhere in the pod spec, Azure Monitor and Resource Graph connected, and a real AKS node-CPU query returned data (4 points, 23%). No Log Analytics workspace is created on purpose (cost)
- [x] **GitHub Actions → Azure with OIDC** (`.github/workflows/drift.yaml`): a daily, read-only `terraform plan` of the persistent layer fails the run if Azure has drifted from the code. GitHub's short-lived token is trusted through a federated credential (`main` branch only; the subject includes GitHub's numeric owner and repo IDs, so a recreated repo with the same name is not trusted); the identity has Reader on the two resource groups and Storage Blob Data Reader on the state container, and plans with `-lock=false`, so it can never change anything. The IDs are GitHub repository variables set by `scripts/github-oidc-setup.sh`. **Verified live 25 Dec 2026:** the run signs in with no secret, reads the state over Entra ID and reports "No drift". Two lessons: GitHub's OIDC subject now includes numeric owner/repo IDs (`repo:owner@id/repo@id:ref:…`), and the Terraform azurerm backend retries a rejected token silently, so the workflow runs `azure/login` plus an access check first to surface errors such as `AADSTS700213`
- [x] **Least-privilege Argo CD project** (`gitops/apps/project-workloads.yaml`): podinfo, traffic and llm-platform may only pull from their 3 sources, deploy into `demo`/`llm` and create no cluster-scoped object but their Namespace. **Verified live 25 Dec 2026:** `appproject-check.sh` 5/5; a probe Application aimed at kube-system was rejected (`InvalidSpecError`)
- [x] **Dead-man's switch** (`gitops/manifests/slo/deadman-alertmanagerconfig.yaml`): the always-firing Watchdog alert pings healthchecks.io every 5 minutes, so a dead Prometheus or Alertmanager is noticed; `down.sh` pauses the check. **Verified live 25 Dec 2026:** `deadman-check.sh` 5/5 (operator merged the route, 0 failed webhooks, check up), then paused after teardown with no false alarm
- [x] **Safe teardown**: `down.sh` pre-drains, checks the state is empty and explains recovery; `uptime.sh` never reports "nothing is billing" when it cannot check (see Problems solved)
- [ ] Egress NetworkPolicies for `observability`/`argocd`: deferred on purpose. They need Discord, healthchecks.io, Azure and GitHub, and plain NetworkPolicy can only allow IP ranges, so the rule would be "443 anywhere" (little gain, real risk to scraping). Domain-based (FQDN) egress on AKS needs Advanced Container Networking Services, a paid per-node-hour add-on
- [x] **Secure CI/CD for workloads** (see "Signed images" above): Trivy + cosign keyless signing in Project 2's CI, Kyverno refuses our images unless that workflow signed them, deploys are digest PRs from CI (no cluster credentials in CI). **Verified live 27 Dec 2026:** deploy PR #5 opened by CI, signed image admitted, unsigned image refused, `signed-images-check.sh` 6/6
- [x] **Argo Rollouts canary with SLO-based automatic rollback** (see "Canary releases" above). **Verified live 26 Dec 2026:** a bad release (podinfo random errors) measured 9.5% and 14.4% 5xx on the canary pod and was rolled back automatically after about 2 minutes with 1 of 4 pods exposed; a good release passed 25% → 50% → 75% → 100% in 7 minutes and was promoted (analysis Successful)
- [x] **k6 load test against the SLO** (see "Load test" above). **Verified live 26 Dec 2026:** 50 → 3200 req/s all inside the SLO with 0 failures (p95 3.2 ms); at 6400 req/s podinfo served 6210 req/s under 250 ms and the load generator itself became the bottleneck. Three script bugs found on the way and fixed (empty Job manifest with default settings, invalid k6 VU config above 4000 req/s, Prometheus window spilling into the previous stage)
- [x] **Chaos Mesh game days** (see "Chaos experiments" above). **Verified live 27 Dec 2026:** pod-kill PASS (replacement Ready in 13 s, 0 of 5,001 requests failed); network-delay PASS (client saw 88.48% under 250 ms, below the 99% SLO, while the server-side SLI showed 100%: a monitoring gap found by the game day)
- [x] **Synthetic probe closing the game-day gap** (see "Synthetic probe" above). First live run showed a Service-level probe misses one bad pod (1 slow probe in 18). Now every pod is probed. **Verified live 27 Dec 2026:** the delayed pod measured 0% under 250 ms and `PodinfoSyntheticLatencyHigh` fired to Discord while the server-side SLI showed 100%
- [ ] Velero backup/restore
- [x] **OpenCost cost per namespace** (see "Cost per namespace" above). **Verified live 26 Dec 2026:** `cost-check.sh` 5/5; node prices within 1% of the Azure list price (D4ds_v4 ₹22.48/h, D2ds_v4 ₹11.21/h); cluster ₹33.69/h, of which ₹11.78/h allocated and **₹21.91/h (65%) idle**
- [x] **AI incident agent** (see "AI incident agent" above). **Verified live 27 Dec 2026:** caught a slow canary release and opened a correct revert PR (#26) about 2 minutes after the bad version appeared; merged by a human, service recovered

---
Built by **Ved Prakash** · [GitHub](https://github.com/ved2278) · [Portfolio](https://ved2278.github.io/ved-portfolio) · [LinkedIn](https://linkedin.com/in/ved2278)
