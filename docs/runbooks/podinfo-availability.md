# Runbook: podinfo SLO burn-rate alerts

**Alerts:** `PodinfoAvailabilityBudgetFastBurn`, `...MediumBurn`, `...SlowBurn`, `PodinfoLatencyBudgetFastBurn`
**SLOs:** 99.5% of requests non-5xx; 99% of requests under 250 ms (30-day window)

## 1. Confirm impact (2 min)
- Grafana → **podinfo · SLOs & error budget**: which window is burning, and since when?
- `kubectl -n demo get pods` · any restarts, Pending or CrashLoopBackOff?

## 2. What changed? (3 min)
- Argo CD: `kubectl -n argocd get applications`. Was anything synced in the last hour?
- `git log --since="2 hours ago" --oneline` in this repo.

## 3. Where are the errors coming from?
- Grafana → **Explore → Loki**: `{namespace="demo"} |= "500"`
- Prometheus: `sum by (path, status) (rate(http_request_duration_seconds_count{namespace="demo"}[5m]))`

## 4. Mitigate
- Bad deploy → `git revert <sha>` and push; Argo CD rolls back. During a canary, Argo Rollouts aborts by itself when the canary's 5xx ratio is above 1% twice in a row (`kubectl -n demo get rollout podinfo`).
- Capacity → raise `replicas` in `gitops/manifests/podinfo-rollout/rollout.yaml` (the Rollout owns the pods; `replicaCount` in `gitops/apps/podinfo.yaml` no longer sets the pod count).
- Synthetic fault (demo) → set `ERROR_PERCENT`/`SLOW_PERCENT` back to `"0"` in `gitops/manifests/traffic/loadgen.yaml`.

## 5. Afterwards
Write a short postmortem in `docs/postmortems/` (timeline, impact in budget %, root cause, actions).

## Afterwards: exact timeline

For the postmortem, print when each alert fired and resolved (Prometheus keeps 2 days of data):

```bash
./scripts/alert-timeline.sh 6h
```
