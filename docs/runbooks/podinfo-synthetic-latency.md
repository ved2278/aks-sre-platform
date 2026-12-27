# Runbook: podinfo synthetic probe alerts

**Alerts:** `PodinfoSyntheticLatencyHigh` (critical, pages via Discord), `PodinfoSyntheticProbeMissing` (warning)
**What they measure:** blackbox_exporter probes each ready podinfo pod directly every 5 s, from outside the pod, so the time includes DNS, connect and network. The alert fires when fewer than 90% of one pod's probes in the last minute succeeded under 250 ms, for 30 s.

The server-side latency SLI can look healthy while this alert fires: podinfo times only its own handler, so network delay never reaches it (found in the 27 Dec 2026 Chaos Mesh game day).

## PodinfoSyntheticLatencyHigh

### 1. Which pod, and since when? (2 min)
- The alert names the pod (`pod` label). One pod or all of them?
- Prometheus: `podinfo:synthetic_pod_probe_good:ratio_1m` per pod, and `probe_duration_seconds{job="podinfo-pod-synthetic"}`.
- One pod only usually means its node or network path; all pods usually means podinfo itself or the probe.

### 2. What changed? (3 min)
- A canary in progress? `kubectl -n demo get rollout podinfo` and `kubectl -n demo get pods -L rollouts-pod-template-hash`. The canary's analysis checks only 5xx errors, so a slow but error-free release is promoted unless this alert stops it.
- A chaos experiment running? `kubectl -n demo get podchaos,networkchaos`.
- Recent commits: `git log --since="2 hours ago" --oneline -- gitops/apps/podinfo.yaml gitops/manifests/podinfo-rollout/`.
- The AI incident agent (sre-agent) posts a diagnosis to Discord and may open a revert pull request; review it before merging.

### 3. Mitigate
- Bad release → abort it: `git revert <sha>` and push (or merge the agent's revert PR); Argo CD and Argo Rollouts move traffic back to the stable version.
- Chaos experiment → it removes itself when its duration ends; to stop it now, `kubectl -n demo delete networkchaos --all`.
- One bad pod with no change behind it → `kubectl -n demo delete pod <pod>`; the Rollout replaces it.

## PodinfoSyntheticProbeMissing

The probes produce no data, so `PodinfoSyntheticLatencyHigh` cannot fire.

- `kubectl -n observability get deploy blackbox-exporter`: available?
- `kubectl -n argocd get application blackbox-exporter slo`: both Synced and Healthy?
- Prometheus: `count by (job) (probe_success)` should show `podinfo-synthetic` and `podinfo-pod-synthetic`.
- No ready podinfo pods also means no per-pod probes: check `kubectl -n demo get pods`.

## Afterwards
Note the alert's start and end (`./scripts/alert-timeline.sh 6h`) and write a short postmortem in `docs/postmortems/`.
