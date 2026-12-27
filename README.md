# aks-sre-platform

[![validate](https://github.com/ved2278/aks-sre-platform/actions/workflows/validate.yaml/badge.svg)](https://github.com/ved2278/aks-sre-platform/actions/workflows/validate.yaml) [![drift](https://github.com/ved2278/aks-sre-platform/actions/workflows/drift.yaml/badge.svg)](https://github.com/ved2278/aks-sre-platform/actions/workflows/drift.yaml) [![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**A production-style Site Reliability Engineering platform on Azure Kubernetes Service (AKS)**, built and operated end to end by one engineer on a ₹18,000 Azure free-trial budget.

Everything is code. One command creates the cluster, Argo CD deploys everything else from Git, reliability is measured with **SLOs and error budgets**, releases go out as **canaries with automatic rollback**, faults are injected on purpose with **Chaos Mesh**, an **AI incident agent** diagnoses alerts and proposes the fix as a pull request, and the cluster is destroyed after each session so it costs **₹0 when idle**.

> **Status (27 Dec 2026): complete.** Every roadmap item is built, tested in CI and verified on a live cluster; the measured results are in [Live demonstrations](#19-live-demonstrations-and-evidence).
> **Companion project:** [llm-platform-k8s](https://github.com/ved2278/llm-platform-k8s), a self-hosted LLM and RAG platform deployed by this platform's Argo CD onto an optional llm node pool.

## Contents

1. [Overview](#1-overview) · 2. [Business problem](#2-business-problem) · 3. [Objectives](#3-objectives) · 4. [Key features](#4-key-features) · 5. [Technology stack](#5-technology-stack)
6. [Architecture](#6-architecture) · 7. [End-to-end workflow](#7-end-to-end-workflow) · 8. [Repository structure](#8-repository-structure)
9. [Prerequisites](#9-prerequisites) · 10. [Setup](#10-step-by-step-setup) · 11. [Local development](#11-local-development) · 12. [Azure deployment](#12-azure-deployment) · 13. [Kubernetes deployment](#13-kubernetes-deployment)
14. [CI/CD](#14-cicd) · 15. [SLOs](#15-slos) · 16. [Monitoring and observability](#16-monitoring-and-observability) · 17. [Reliability engineering](#17-reliability-engineering) · 18. [Security](#18-security)
19. [Live demonstrations](#19-live-demonstrations-and-evidence) · 20. [Configuration](#20-configuration-and-environment-variables) · 21. [Troubleshooting](#21-troubleshooting) · 22. [Testing](#22-testing) · 23. [Cost](#23-cost) · 24. [Future improvements](#24-future-improvements) · 25. [Links](#25-links)

## 1. Overview

The platform runs a demo web service, [podinfo](https://github.com/stefanprodan/podinfo), the way a small production team would run a real one:

- **Infrastructure:** Terraform creates a hardened AKS cluster in Central India in about 12 minutes and destroys it in about 6.5.
- **Delivery:** Argo CD (app-of-apps) is the only thing that changes the cluster; every change, including breaking and fixing production, is a Git commit.
- **Reliability:** two SLOs with multi-window burn-rate alerts, a dashboard, runbooks, a postmortem, canary releases judged by Prometheus, load tests, chaos experiments and synthetic probes.
- **Operations:** alerts go to Discord, a dead-man's switch watches the monitoring itself, OpenCost shows cost per namespace, and a cost guard pages when a session is left running.
- **AI operations:** on a critical alert, an in-cluster agent gathers evidence, asks a self-hosted LLM (Project 2) for a diagnosis and opens a revert pull request for a human to review.

## 2. Business problem

Small teams running services on Kubernetes typically hit the same problems:

- They **cannot say how reliable the service is**, so alerts are noisy or missing and every incident is a surprise.
- **Bad releases reach every user** before anyone notices.
- **Cloud spend runs away**: clusters are left running, and nobody knows which team or service costs what.
- **Security is applied by hand**: privileged containers, unsigned images and broad network access slip in.
- **Incidents depend on one person's memory**: no runbooks, no timeline and no postmortem.

This project shows one way to solve each of these with open-source tools on a budget of a few hundred rupees a month.

## 3. Objectives

| Objective | How it is met |
|---|---|
| Reproducible infrastructure | Terraform with remote state; the cluster is created and destroyed by script every session |
| Git as the only way to change production | Argo CD app-of-apps; no `kubectl apply` by hand |
| Measured reliability | SLOs with error budgets and burn-rate alerts, unit-tested with promtool |
| Safe releases | Argo Rollouts canary that rolls back by itself on a bad 5xx ratio |
| Proven resilience | k6 load tests and Chaos Mesh game days judged against the SLOs |
| Secure by default | Entra ID sign-in, Workload Identity, default-deny NetworkPolicies, Kyverno admission policies, signed images |
| Cost control | ₹0 when idle, budget alerts, cost per namespace, a cost-guard alert |
| Faster incident response | Runbooks, alert timeline, postmortems and an AI incident agent |

## 4. Key features

- **One-command lifecycle:** `scripts/up.sh` creates AKS, installs Argo CD and waits for the apps; `scripts/down.sh` drains, destroys and checks the Terraform state is empty.
- **Two-layer Terraform:** a free *persistent* layer (network, identities) and an *ephemeral* layer (the cluster) that exists only while working.
- **16 Argo CD Applications** in sync waves, with pinned Helm chart versions and a least-privilege AppProject for workloads.
- **SLOs:** availability 99.5% and latency 99% under 250 ms, with fast, medium and slow burn-rate alerts.
- **Canary releases:** 25% → 50% → 75% → 100%, with Prometheus analysis of the canary pods only and automatic rollback.
- **Load testing (k6)**, **chaos engineering (Chaos Mesh)** and **synthetic probes (blackbox_exporter)**, each with a scripted PASS/FAIL verdict.
- **AI incident agent:** evidence from Prometheus, Kubernetes, Loki and Git, diagnosis by a self-hosted LLM, revert pull request with strict guardrails.
- **Supply chain:** Trivy scan, cosign keyless signing, Kyverno signature verification and deploys as pull requests.
- **Cost:** OpenCost per namespace in INR, Azure budget alerts, and a `ClusterUpTooLong` alert every hour after 2 hours.

## 5. Technology stack

| Layer | Tools (versions as pinned in this repo) |
|---|---|
| Cloud | Microsoft Azure: AKS (Free tier), VNet, managed identities, Storage (Terraform state), Azure Monitor |
| Infrastructure as Code | Terraform ≥ 1.9 with the azurerm provider 4.x |
| Kubernetes networking | Azure CNI Overlay with Cilium (network policy enforcement) |
| GitOps | Argo CD (chart 10.20.12), app-of-apps |
| Progressive delivery | Argo Rollouts (chart 2.44.2, v1.11.0) |
| Metrics and alerts | kube-prometheus-stack (chart 96.9.2): Prometheus, Alertmanager, Grafana |
| Logs | Grafana Loki (chart 7.7.0) and Grafana Alloy (chart 1.17.0) |
| Policy | Kyverno (chart 3.9.2, v1.19.2) with CEL `ValidatingPolicy` and `ImageValidatingPolicy` |
| Cost | OpenCost (chart 2.5.37, v1.122.0) |
| Resilience | k6 2.4.0, Chaos Mesh 2.8.10, blackbox_exporter (chart 13.0.0) |
| AI operations | Python 3.13 (standard library only), LiteLLM + llama.cpp with Qwen2.5-1.5B from [Project 2](https://github.com/ved2278/llm-platform-k8s) |
| Supply chain | GitHub Actions, GHCR, Trivy, cosign (keyless, Sigstore Rekor) |
| Notifications | Discord webhook, healthchecks.io (dead-man's switch) |
| Testing | promtool, Kyverno CLI, Python unittest and doctest, ShellCheck, actionlint-clean workflows |

## 6. Architecture

```mermaid
flowchart LR
  dev["Engineer<br/>(Azure Cloud Shell)"] -- "git push / pull request" --> gh["GitHub<br/>aks-sre-platform"]
  dev -- "scripts/up.sh · down.sh" --> tf["Terraform"]
  tf -- "state over Entra ID" --> st[("Azure Storage<br/>Terraform state")]
  tf --> pers["Persistent layer (free)<br/>VNet · subnet · identities"]
  tf --> aks["AKS 'aks-sre' (per session)"]
  gha["GitHub Actions<br/>validate · daily drift plan"] -- "OIDC, read-only" --> st

  subgraph cluster["AKS cluster"]
    direction TB
    argo["Argo CD<br/>app-of-apps"]
    kyv["Kyverno<br/>admission policies"]
    subgraph obsns["observability"]
      prom["Prometheus · Alertmanager<br/>Grafana · Loki · Alloy<br/>OpenCost · blackbox"]
    end
    subgraph demons["demo"]
      pod["podinfo Rollout ×4<br/>loadgen"]
    end
    agent["sre-agent"]
    llm["llm (Project 2)<br/>LiteLLM · llama.cpp · RAG"]
    chaos["Chaos Mesh"]
  end

  gh -- "pull" --> argo
  argo --> obsns & demons & agent & llm & kyv
  pod -- "metrics, logs" --> prom
  chaos -. "faults" .-> pod
  prom -- "critical alerts" --> disc["Discord"]
  prom -- "critical SLO alerts" --> agent
  agent -- "diagnosis" --> llm
  agent -- "revert PR" --> gh
  agent -- "summary" --> disc
  prom -- "Watchdog" --> hc["healthchecks.io"]
  prom -- "Workload Identity" --> azm["Azure Monitor"]
```

### Architecture explanation

| Part | What it does |
|---|---|
| **Persistent layer** (`infra/terraform/persistent`) | Resource group, VNet and AKS subnet, the control-plane identity, and a GitHub identity with read-only access for the drift check. Free; kept between sessions. |
| **Ephemeral layer** (`infra/terraform/ephemeral`) | The AKS cluster with node pools **system: 1 × Standard_D2ds_v4** (tainted `CriticalAddonsOnly`), **apps: 1 × Standard_D4ds_v4**, and an optional **llm: 1 × Standard_D4ds_v4** (`TF_VAR_enable_llm_pool=true`). Also the Grafana Workload Identity. Created and destroyed every session. |
| **Cluster security** | Entra ID sign-in with Azure RBAC, local accounts disabled, OIDC issuer and Workload Identity, ephemeral OS disks, Cilium network policy. |
| **Argo CD** | Installed once by `up.sh` with Helm, then manages itself and everything else from `gitops/apps/`. Sync waves order the install: CRDs and operators first, then rules and workloads. |
| **observability** | Prometheus scrapes everything; Alertmanager routes critical alerts to Discord and to the AI agent; Grafana shows the SLO and cost dashboards; Grafana Alloy collects pod logs and stores them in Loki. |
| **demo** | podinfo, released by Argo Rollouts, and `loadgen`, which sends steady synthetic traffic and can inject errors or slowness for game days. |
| **sre-agent** | The AI incident agent: receives Alertmanager webhooks, reads evidence, calls Project 2's LLM, posts to Discord and opens revert PRs. |
| **llm** | Project 2's LLM and RAG stack, on its own tainted node pool. Without that pool its pods stay Pending at no cost. |

## 7. End-to-end workflow

The path of a bad release, as demonstrated live on 27 Dec 2026:

```mermaid
sequenceDiagram
  autonumber
  participant Dev as Engineer
  participant Git as GitHub
  participant Argo as Argo CD + Rollouts
  participant Prom as Prometheus / Alertmanager
  participant Agent as sre-agent
  participant LLM as LiteLLM (Project 2)
  participant Disc as Discord
  Dev->>Git: push a change to podinfo
  Git->>Argo: Argo CD syncs the commit
  Argo->>Argo: canary 25% → 50% → 75% → 100%, analysis checks the canary's 5xx ratio
  Prom->>Prom: per-pod synthetic probe sees the slow canary pod
  Prom->>Disc: PodinfoSyntheticLatencyHigh (critical)
  Prom->>Agent: same alert via webhook
  Agent->>Prom: metrics, probes, restarts
  Agent->>Git: commits to podinfo files in the last 90 min
  Agent->>LLM: evidence → summary, cause, evidence, next step
  Agent->>Disc: diagnosis
  Agent->>Git: pull request reverting the suspect commit
  Dev->>Git: review and merge
  Git->>Argo: sync, Rollout back to Healthy, alert resolves
```

A release that raises the 5xx ratio never needs the agent: the canary analysis aborts it automatically (measured: about 2 minutes, 1 of 4 pods exposed).

## 8. Repository structure

```
.github/workflows/      validate.yaml (every push and PR) · drift.yaml (daily read-only terraform plan)
.github/scripts/        CI helpers: YAML check, rule extraction, CRD schema checks
infra/terraform/
  persistent/           VNet, subnet, identities, GitHub OIDC identity (kept, free)
  ephemeral/            AKS cluster, node pools, Grafana Workload Identity (per session)
gitops/
  root-app.yaml         Argo CD app-of-apps entry point
  bootstrap/            Argo CD chart version and values (installed by up.sh)
  apps/                 one Argo CD Application per component (16)
  values/               Helm values for each chart
  manifests/            SLO rules and dashboards, Kyverno policies, NetworkPolicies, Rollout, sre-agent, traffic
  tests/                promtool and Kyverno CLI test cases
loadtest/               k6 script and Job (scripts/loadtest.sh)
chaos/                  Chaos Mesh experiments (scripts/chaos.sh)
tests/sre-agent/        unit tests for the AI incident agent
docs/runbooks/          one runbook per alert group
docs/postmortems/       incident write-ups
scripts/                lifecycle, checks and game days (see section 10)
```

## 9. Prerequisites

| Need | Notes |
|---|---|
| Azure subscription | The free trial is enough. The trial has a 10 vCPU quota and **no Dv5 or ARM quota**, hence Dv4 sizes. |
| [Azure Cloud Shell](https://shell.azure.com) (Bash) | Has `az`, Terraform, kubectl, Helm, kubelogin, jq and git. Any Linux shell with these tools works too. |
| Permissions | Owner or Contributor + User Access Administrator on the subscription (Terraform creates role assignments). |
| GitHub account | To fork the repository. Argo CD pulls from GitHub over HTTPS, so the fork must be public or Argo CD needs credentials. |
| Discord webhook | For alert notifications (Server settings → Integrations → Webhooks). |
| Optional | A free [healthchecks.io](https://healthchecks.io) check (dead-man's switch); a fine-grained GitHub token for the AI agent's pull requests. |

## 10. Step-by-step setup

All commands run in Cloud Shell from the repository root. Secrets are typed at hidden prompts and stored in `~/.secrets` (mode 600), never in Git.

**Step 1: fork and clone.** If you fork, replace `ved2278` with your GitHub owner everywhere it appears (`grep -rl ved2278 --exclude=README.md .`: the Argo CD Applications, the Terraform GitHub OIDC variables and state backend, the sre-agent repository setting, the signed-images policy and its tests). Then set your own numeric owner and repository IDs in `infra/terraform/persistent/variables.tf`.

```bash
mkdir -p ~/projects && cd ~/projects
git clone https://github.com/ved2278/aks-sre-platform.git && cd aks-sre-platform
```

**Step 2: create the Terraform state storage (once).** The backend in `infra/terraform/*/versions.tf` expects resource group `rg-portfolio-tfstate`, storage account `stved2278tf8842` and container `tfstate`. Storage account names are global, so choose your own name and update both `versions.tf` files.

```bash
az login --use-device-code        # if Cloud Shell's session has expired
SA=<your-unique-storage-account-name>
az group create -n rg-portfolio-tfstate -l centralindia
az storage account create -g rg-portfolio-tfstate -n "$SA" --sku Standard_LRS --min-tls-version TLS1_2 --allow-blob-public-access false
az storage account blob-service-properties update -g rg-portfolio-tfstate -n "$SA" --enable-versioning true --enable-delete-retention true --delete-retention-days 7
az role assignment create --assignee "$(az ad signed-in-user show --query id -o tsv)" --role "Storage Blob Data Contributor" \
  --scope "$(az storage account show -g rg-portfolio-tfstate -n "$SA" --query id -o tsv)"
az storage container create --account-name "$SA" -n tfstate --auth-mode login
az lock create -g rg-portfolio-tfstate -n no-delete --lock-type CanNotDelete
```

**Step 3: create the persistent layer (once, free).**

```bash
source scripts/env.sh   # checks the az login and sets ARM_SUBSCRIPTION_ID
terraform -chdir=infra/terraform/persistent init
terraform -chdir=infra/terraform/persistent apply
```

**Step 4 (optional): the daily drift check.** `./scripts/github-oidc-setup.sh` writes the identity IDs as GitHub repository variables so `drift.yaml` can sign in with OIDC (no secret).

**Step 5: start a session.**

```bash
./scripts/up.sh                 # AKS + Argo CD + all apps (~12 min); asks once for the Discord webhook
./scripts/grafana.sh <your-ip>  # temporary Grafana address reachable only from your IP; `off` removes it
./scripts/uptime.sh             # how long the cluster has been billing
```

**Step 6: end the session.** Always.

```bash
./scripts/down.sh               # drain, destroy, check the state is empty (~6.5 min)
./scripts/uptime.sh             # expect: No cluster found: nothing is billing.
```

**Check scripts** (each prints PASS/FAIL lines and exits non-zero on failure):

| Script | Checks |
|---|---|
| `netpol-check.sh` | Allowed network paths work; intruder paths are blocked |
| `policy-report.sh` / `policy-enforce-check.sh` | Which workloads break which Kyverno policy / bad pods are refused in every managed namespace |
| `appproject-check.sh` | Workload apps are confined to their namespaces; a probe aimed at kube-system is rejected |
| `canary-check.sh` / `canary-watch.sh` | Argo Rollouts is ready / follow a release to promotion or rollback |
| `cost-check.sh` | OpenCost node prices match the Azure list price; namespaces add up |
| `deadman-check.sh` | Watchdog reaches healthchecks.io |
| `grafana-azure-check.sh` | Grafana reads Azure Monitor through Workload Identity, with no secret |
| `signed-images-check.sh` | Signed image admitted; unsigned and by-tag images denied |
| `agent-check.sh` | The AI agent answers a TEST alert in Discord (never opens a PR) |
| `azure-audit.sh` | Read-only review of the Azure resources, IDs masked |
| `alert-timeline.sh 6h` | When each alert fired and resolved (for postmortems) |

## 11. Local development

Everything CI checks can run on a laptop or in Cloud Shell, without a cluster:

```bash
python3 -m unittest discover -s tests/sre-agent -v     # AI agent against fake Prometheus, Loki, Kubernetes, GitHub, LLM, Discord
python3 -m doctest scripts/alert_timeline.py
python3 .github/scripts/check_yaml.py                  # every YAML file parses
kyverno test gitops/tests/kyverno                      # Kyverno CLI v1.19.2
python3 .github/scripts/extract_rules.py gitops/manifests /tmp/rules
promtool check rules /tmp/rules/*.yaml                 # Prometheus 3.0.1
cp gitops/tests/prometheus/*-test.yaml /tmp/rules/ && (cd /tmp/rules && promtool test rules *-test.yaml)
shellcheck -S warning scripts/*.sh
terraform -chdir=infra/terraform/ephemeral fmt -check && terraform -chdir=infra/terraform/ephemeral init -backend=false && terraform -chdir=infra/terraform/ephemeral validate
```

The sre-agent is plain Python 3 with no dependencies, so `tests/sre-agent/test_agent.py` is also the easiest place to try changes to its logic.

## 12. Azure deployment

| Resource | Layer | Lifetime | Notes |
|---|---|---|---|
| `rg-portfolio-tfstate`, state storage account | bootstrap (step 2) | permanent | Entra ID auth, versioning, soft delete, delete lock |
| Resource group, VNet, AKS subnet, control-plane identity | persistent | permanent | free |
| GitHub OIDC identity | persistent | permanent | Reader on the two resource groups, Storage Blob Data Reader on the state container |
| AKS cluster `aks-sre` and node pools | ephemeral | per session | Free tier control plane |
| Grafana identity + federated credential + Monitoring Reader | ephemeral | per session | Workload Identity for Azure Monitor |
| Load balancer and outbound public IP | created by AKS | per session | removed with the cluster |

Region: Central India. Not used on purpose (cost): ACR, Log Analytics, persistent disks for metrics or logs, paid AKS tiers or add-ons.

## 13. Kubernetes deployment

`up.sh` installs Argo CD with Helm and applies `gitops/root-app.yaml`; from then on Argo CD reconciles `gitops/apps/`:

| Wave | Applications |
|---|---|
| -1 | `project-workloads` (AppProject for workloads) |
| 0 | `kube-prometheus-stack` |
| 1 | `kyverno`, `loki`, `argo-rollouts`, `chaos-mesh`, `slo`, `platform-netpol` |
| 2 | `kyverno-policies`, `alloy`, `opencost`, `blackbox-exporter`, `traffic`, `podinfo-rollout`, `sre-agent` |
| 3 | `llm-platform` (Project 2, through the `workloads` AppProject) |

`podinfo` itself has no wave annotation; it waits for the Prometheus CRDs. To change anything in the cluster, change the file in Git and push; Argo CD applies it within about 3 minutes (`kubectl -n argocd get applications` shows the sync status).

## 14. CI/CD

| Workflow | Runs on | What it does |
|---|---|---|
| `validate.yaml` | every push and pull request | `terraform fmt` and `validate` for both layers; agent unit tests and script doctests; YAML parse; 32 Kyverno CLI tests; signed-images policy offline cases; Kyverno and Chaos Mesh CRD schema checks; `promtool check rules` and 5 promtool unit-test files; ShellCheck |
| `drift.yaml` | daily and on demand | Signs in to Azure with GitHub OIDC (no secret), reads the state over Entra ID and runs a read-only `terraform plan` of the persistent layer; fails if Azure has drifted from the code |
| Project 2 `rag-api.yaml` | rag-api changes | Test → build → Trivy → push to GHCR → cosign keyless signing → a pull request in Project 2 pinning the new digest, which this platform's Argo CD deploys after the merge |

Delivery is GitOps: CI never holds cluster credentials. A merge to `main` is the deployment, and Argo CD pulls it. All GitHub Actions are pinned to commit SHAs.

## 15. SLOs

| SLO | Objective | Error budget (30 days) | Indicator |
|---|---|---|---|
| Availability | 99.5% of requests are non-5xx | 0.5% of requests | `http_requests_total` by status |
| Latency | 99% of requests finish in < 250 ms | 1% of requests | `http_request_duration_seconds` histogram |

| Alert | Fires when | Severity → destination |
|---|---|---|
| `PodinfoAvailabilityBudgetFastBurn` | 1h **and** 5m error ratio > 14.4× budget (2% of the monthly budget in 1 hour) | `critical` → Discord + AI agent |
| `PodinfoAvailabilityBudgetMediumBurn` | 6h **and** 30m > 6× budget | `critical` → Discord + AI agent |
| `PodinfoAvailabilityBudgetSlowBurn` | 1d **and** 2h > 3× budget | `warning` → dashboard only |
| `PodinfoLatencyBudgetFastBurn` | 1h **and** 5m slow ratio > 14.4× budget | `critical` → Discord + AI agent |
| `PodinfoSyntheticLatencyHigh` | under 90% of one pod's synthetic probes good (< 250 ms) for 30 s | `critical` → Discord + AI agent |
| `PodinfoSyntheticProbeMissing` | no probe data for 5 min | `warning` |
| `ClusterUpTooLong` | the cluster is older than 2 hours | `critical` → Discord, every hour |

Rules: [`gitops/manifests/slo/`](gitops/manifests/slo/) · Runbooks: [SLO burn](docs/runbooks/podinfo-availability.md), [synthetic probes](docs/runbooks/podinfo-synthetic-latency.md), [cost guard](docs/runbooks/cluster-up-too-long.md). Every alert has promtool unit tests that prove it fires on the failure (for example 10% errors or 50% slow requests) and stays quiet when healthy.

## 16. Monitoring and observability

| Signal | Tool | Where |
|---|---|---|
| Metrics | Prometheus (kube-prometheus-stack) | ServiceMonitors, Probes and a pod-discovery ScrapeConfig |
| Logs | Grafana Alloy collects pod logs from every namespace and stores them in Loki | Grafana → Explore → Loki |
| Dashboards | Grafana | **podinfo · SLOs & error budget**, **Cost per namespace (OpenCost, INR)**, plus the chart defaults |
| Client-side latency | blackbox_exporter | through the Service and to each ready pod, every 5 s |
| Alerts | Alertmanager | critical alerts with an `slo` label → Discord and sre-agent |
| Monitoring of the monitoring | `Watchdog` alert → healthchecks.io | an email if Prometheus or Alertmanager dies |
| Azure metrics | Grafana → Azure Monitor with Workload Identity | no stored secret |
| Cost | OpenCost on the platform's own Prometheus | custom pricing from the Azure Retail Prices API |

## 17. Reliability engineering

| Practice | Implementation | Run it |
|---|---|---|
| Canary releases | `gitops/manifests/podinfo-rollout/`: 4 replicas, 25/50/75/100%, analysis of the canary pods' 5xx ratio, abort above 1% twice in a row | `./scripts/canary-check.sh`, then `./scripts/canary-watch.sh` after a push |
| Load test | `loadtest/`: k6 at a constant arrival rate, one stage per target rate, each judged against the SLOs | `./scripts/loadtest.sh` (default 50 → 800 req/s, ~11 min) |
| Chaos experiments | `chaos/`: `pod-kill` and `network-delay` (+300 ms for 90 s), only in namespaces annotated `chaos-mesh.org/inject=enabled` (only `demo`) | `./scripts/chaos.sh pod-kill` · `./scripts/chaos.sh network-delay` (~6 min each) |
| Fault injection through Git | `loadgen` `ERROR_PERCENT` / `SLOW_PERCENT`, auto-stop after `FAULT_MINUTES` | edit `gitops/manifests/traffic/loadgen.yaml`, push |
| AI incident agent | `gitops/manifests/sre-agent/` | `./scripts/agent-check.sh` |
| Incident practice | runbooks, `alert-timeline.sh`, blameless postmortems | [postmortem of 22 Dec 2026](docs/postmortems/2026-12-22-podinfo-error-budget-burn.md) |

**AI agent guardrails.** The LLM only writes text. A pull request's content comes from Git history alone (the files as they were before the suspect commit); only `gitops/apps/podinfo.yaml` and `gitops/manifests/podinfo-rollout/` may change; nothing is reverted if a later commit touched the same file; one diagnosis per alert; log lines are passed to the model marked as untrusted data. The agent's Role can only `get`/`list` pods and events in `demo`. Without the llm pool it posts the raw evidence; without a GitHub token it only diagnoses.

## 18. Security

| Area | Control |
|---|---|
| Identity | Entra ID sign-in with Azure RBAC; local accounts disabled; Workload Identity (Grafana → Azure Monitor); GitHub → Azure with OIDC, read-only, `main` branch only, subject pinned to GitHub's numeric owner and repo IDs |
| Secrets | None in Git. Webhook URLs and tokens are typed at hidden prompts into `~/.secrets` (mode 600) and become Kubernetes Secrets at session start. Repository history scanned with gitleaks: no leaks |
| Network | Default-deny NetworkPolicies in `demo`, `llm` and `sre-agent`; ingress lockdown for `observability` and `argocd`; Grafana exposed only temporarily and only to one /32 |
| Admission | Kyverno denies privileged containers, host namespaces, missing CPU/memory requests, `:latest` or untagged images, and root users in `demo`, `llm`, `observability`, `argocd` and `sre-agent`; one documented exception (node-exporter host namespaces) |
| Supply chain | Images under `ghcr.io/ved2278/` must be referenced by digest and carry a cosign keyless signature from Project 2's `rag-api` workflow on `main`, recorded in Rekor, or the pod is refused |
| GitOps | A least-privilege AppProject: workload apps may only use their own sources and namespaces and create no cluster-scoped objects except their Namespace |
| State | Terraform state over Entra ID, versioning, soft delete and a delete lock |
| CI | Actions pinned to commit SHAs; least-privilege `permissions`; CI has no cluster credentials |

Deliberately not done (cost or scope): egress NetworkPolicies for the platform namespaces (plain NetworkPolicy can only allow IP ranges; FQDN egress on AKS is a paid add-on), a private API server, and Azure Policy.

## 19. Live demonstrations and evidence

The cluster exists only during working sessions, so there is no permanent live demo. Every result below was measured on the real cluster and can be checked in Git history, pull requests and the CI runs.

| Date | Demonstration | Result |
|---|---|---|
| 22 Dec 2026 | 10% errors injected through Git | Fast-burn alert fired; availability (1h) 91.378% against 99.5%; burn rate **17.24×** against the 14.4× threshold; fixed with `git revert` ([postmortem](docs/postmortems/2026-12-22-podinfo-error-budget-burn.md)) |
| 24 Dec 2026 | NetworkPolicies and Kyverno | `netpol-check.sh` 11/11; 0 workloads failing any policy outside kube-system |
| 25 Dec 2026 | Workload Identity, drift check, safe teardown | Azure Monitor query through Grafana with no secret; drift run "No drift"; teardown 25 min → 6.5 min |
| 26 Dec 2026 | Canary releases | Bad release (9.5% and 14.4% 5xx on the canary) rolled back automatically in about 2 minutes, 1 of 4 pods exposed; good release promoted in 7 minutes |
| 26 Dec 2026 | OpenCost | Node prices within 1% of the list price; ₹33.69/h for nodes, **65% idle** (one node per pool) |
| 26 Dec 2026 | k6 load test | 50 → **3,200 req/s** inside the SLO with 0 failures (p95 3.2 ms); at 6,400 req/s the single k6 pod became the bottleneck while podinfo served 6,210 req/s under 250 ms; 856,168 requests, none failed |
| 27 Dec 2026 | Chaos Mesh | `pod-kill`: replacement Ready in 13 s, 0 of 5,001 requests failed. `network-delay`: clients saw 88.48% under 250 ms while the server-side SLI showed 100%, a monitoring blind spot |
| 27 Dec 2026 | Synthetic probe (fixes that blind spot) | The delayed pod measured 0% under 250 ms; `PodinfoSyntheticLatencyHigh` fired to Discord. A Service-level probe alone had missed it (1 slow probe in 18) |
| 27 Dec 2026 | AI incident agent | Slow canary release: alert 12:45:10, revert [PR #26](https://github.com/ved2278/aks-sre-platform/pull/26) opened at 12:46:13, about 2 minutes after the bad pod appeared; merged by a human, service recovered |
| 27 Dec 2026 | Signed images | CI built, scanned, signed and opened [deploy PR #5](https://github.com/ved2278/llm-platform-k8s/pull/5) in Project 2; `signed-images-check.sh` 6/6, unsigned image refused |

**What the game days taught.** The network-delay experiment showed that podinfo's own latency metric cannot see network problems, because podinfo times only its own handler. A probe through the Service then missed the one bad pod, because it reached that pod too rarely. Probing each pod directly closed the gap. The first chaos verdicts used p95 instead of the SLO's own 99%-under-250 ms test, and read pod recovery from a cached count; both were fixed before the passing runs.

Dashboard screenshots are not in the repository: the measured values above come from Prometheus, k6 and the check scripts during the runs.

## 20. Configuration and environment variables

| Setting | Where | Default | Purpose |
|---|---|---|---|
| `TF_VAR_enable_llm_pool` | environment, before `up.sh` | `false` | Adds the llm node pool for Project 2 (cluster ≈ ₹60/h) |
| `system_vm_size` / `user_vm_size` / `llm_vm_size` | `infra/terraform/ephemeral/variables.tf` | D2ds_v4 / D4ds_v4 / D4ds_v4 | Node sizes; system 2 + apps 4 + llm 4 vCPU fits the 10 vCPU trial quota |
| `location`, `prefix` | `infra/terraform/persistent/variables.tf` | `centralindia`, `aks-sre` | Region and names |
| `github_owner`, `github_repo_name`, `github_owner_id`, `github_repo_id` | `infra/terraform/persistent/variables.tf` | this repository | Subject of the GitHub OIDC trust (public numeric IDs) |
| `STAGES`, `STAGE_SECONDS` | environment for `loadtest.sh` | `50,100,200,400,800`, `120` | k6 target rates and stage length |
| `ERROR_PERCENT`, `SLOW_PERCENT`, `FAULT_MINUTES` | `gitops/manifests/traffic/loadgen.yaml` | `0`, `0`, `30` | Game-day fault injection and its automatic stop |
| `GITHUB_REPO`, `LLM_URL`, `LLM_MODEL`, `PROM_URL`, `LOKI_URL`, `DRY_RUN` | sre-agent Deployment | in-cluster addresses | AI agent endpoints |
| `~/.secrets/discord-webhook-url` | Cloud Shell | asked by `up.sh` | Alertmanager → Discord |
| `~/.secrets/healthchecks-ping-url`, `~/.secrets/healthchecks-api-key` | Cloud Shell | optional | Dead-man's switch |
| `~/.secrets/github-agent-token` | Cloud Shell | optional | Fine-grained token, this repository only, Contents and Pull requests: Read and write |

Store a secret without echoing it:

```bash
mkdir -p ~/.secrets && chmod 700 ~/.secrets
read -rsp "Value: " V; echo; printf '%s' "$V" > ~/.secrets/<name>; unset V; chmod 600 ~/.secrets/<name>
```

## 21. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| Loki in CrashLoopBackOff | With persistence disabled the chart mounted no writable data path | An `emptyDir` at `/var/loki` (in `gitops/values/loki.yaml`) |
| `az` or kubectl token errors in Cloud Shell | The Cloud Shell sign-in for the AKS audience timed out | `scripts/aks-token.sh` retries before kubectl (called by `up.sh`); `down.sh` refreshes the storage token before destroying. If `az` itself expired: `az login --use-device-code` |
| `terraform apply` fails with a quota error | Trial subscription: 0 vCPU for Dv5/Dsv5 and ARM families, 10 vCPU in total | Keep the Dv4 defaults; the llm pool uses the last 4 vCPU |
| Teardown takes 20+ minutes | AKS drains the apps pool slowly during the pool delete | `down.sh` drains user nodes first (pool delete 22–24 s) |
| `down.sh` destroyed the cluster but the state save failed (401) | The Cloud Shell token expired mid-destroy | Follow the recovery steps `down.sh` prints (`force-unlock`, `state push errored.tfstate`); `down.sh` fails unless the state is empty |
| `uptime.sh` prints UNKNOWN | It could not check (for example an expired login) | Sign in again; it reports "nothing is billing" only on Azure's own not-found answer |
| `canary-watch.sh` finished at once | Run before Argo CD applied the commit | It now waits for a new pod-template hash |
| Grafana through Cloud Shell Web preview breaks | Redirects | Use `./scripts/grafana.sh <your-ip>` |
| llm pods Pending | The llm pool is off | Start the session with `TF_VAR_enable_llm_pool=true` (or Project 2's `session-up.sh`) |
| Agent opens no PR; Discord shows a GitHub 403 | Token without Contents: Read and write | Recreate the fine-grained token with Contents and Pull requests: Read and write |

## 22. Testing

| Level | What | Where |
|---|---|---|
| Static | `terraform fmt`/`validate`, YAML parse, ShellCheck, CRD schema checks | `validate.yaml` |
| Alert logic | promtool unit tests for SLO burn rates, canary analysis, cost rules, cost guard and synthetic probes | `gitops/tests/prometheus/` |
| Policy | 32 Kyverno CLI tests (each policy, pass and fail cases) + signed-images offline cases | `gitops/tests/kyverno*` |
| Code | 13 unit tests for the AI agent against fake services; doctests for the alert timeline | `tests/sre-agent/`, `scripts/alert_timeline.py` |
| Live | check scripts with PASS/FAIL output; load, chaos and canary game days | `scripts/` (section 10) |

## 23. Cost

Central India, pay-as-you-go Linux prices (Azure Retail Prices API, Dec 2026):

| Item | While running | When destroyed |
|---|---|---|
| AKS control plane (Free tier) | ₹0 | ₹0 |
| System node, Standard_D2ds_v4 | ₹11.33/h | ₹0 |
| Apps node, Standard_D4ds_v4 | ₹22.67/h | ₹0 |
| Load balancer + outbound public IP | ≈ ₹3/h | ₹0 |
| OS disks (ephemeral, on the VM's local disk) | ₹0 | ₹0 |
| VNet, subnet, managed identities | ₹0 | ₹0 |
| Terraform state + Cloud Shell file share | a few ₹ per month | a few ₹ per month |
| **Total** | **≈ ₹37/hour** | **≈ ₹0** |
| With the llm node pool (+1 × D4ds_v4) | ≈ ₹60/hour | ₹0 |

A typical 3-hour session costs about ₹110 (₹180 with the llm pool). Guard rails: a monthly Azure budget with alerts at 50/80/100% and forecast (created in the portal, listed by `azure-audit.sh`), `uptime.sh`, and the `ClusterUpTooLong` alert every hour after 2 hours. Deliberately avoided: ACR (₹460+/month idle; images go to GHCR), Log Analytics (₹299/GB; replaced by in-cluster Prometheus and Loki), persistent disks for metrics and logs.

## 24. Future improvements

- **Backup and restore with Velero** (needs a storage account for backups; nothing stateful runs today).
- **Autoscaling and right-sizing**: cluster autoscaler and requests from measured usage (OpenCost shows 65% idle).
- **Higher availability**: more than one node per pool, zones, and a paid AKS tier with an uptime SLA.
- **Egress control**: FQDN-based egress for the platform namespaces (AKS Advanced Container Networking Services, paid).
- **Private API server** and Azure Policy for AKS.
- **A latency check in the canary analysis**, so a slow release is stopped by Argo Rollouts before the synthetic probe and the agent are needed.
- **Digest pinning for the remaining third-party images** in this repository (`python`, `curlimages/curl`, `grafana/k6` are pinned by tag).
- **Dashboard screenshots** captured during the next live session.

## 25. Links

- Repository: https://github.com/ved2278/aks-sre-platform
- Project 2 (LLM and RAG platform on this cluster): https://github.com/ved2278/llm-platform-k8s
- Live demo: none permanent (the cluster is created per session to keep the cost at ₹0 when idle)

---
Built by **Ved Prakash** · [GitHub](https://github.com/ved2278) · [Portfolio](https://ved2278.github.io/ved-portfolio) · [LinkedIn](https://linkedin.com/in/ved2278)
