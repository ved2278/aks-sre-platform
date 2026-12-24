# Postmortem: podinfo availability error-budget burn (planned fault injection)

| | |
|---|---|
| **Date** | 22 Dec 2026 |
| **Author** | Ved Prakash |
| **Status** | Complete |
| **Type** | Game day: planned fault injection in a demo environment (no real users) |
| **Service** | `podinfo` (namespace `demo`), cluster `aks-sre`, Central India |
| **SLO affected** | Availability 99.5% (30-day window). Latency SLO not affected. |

## Summary

A Git commit set the synthetic traffic generator to send 10% of requests to an endpoint that returns HTTP 500. Argo CD rolled the change out, availability fell to about 91%, and the fast-burn alert `PodinfoAvailabilityBudgetFastBurn` fired as designed. The fault was removed with `git revert`, rolled out by Argo CD.

The exercise proved the SLO pipeline end to end (metrics → recording rules → burn-rate alert → dashboard). It also exposed two real gaps: **the alert notified nobody**, and the fault stayed active for **about 2 h 35 min**, far longer than intended.

## Impact

| Measure | Value | Source |
|---|---|---|
| Duration of elevated errors | ≈ 2 h 35 min (19:03 → 21:38 IST) | Git commit times |
| Error ratio during the incident | ≈ 9% (10% injected, diluted by other traffic) | Grafana, *Error ratio by window* |
| Availability, 1-hour window (peak) | **91.378%** vs 99.5% objective | Grafana stat panel |
| Burn rate, 1-hour window | **17.24×** vs 14.4× page threshold | Grafana stat panel |
| Latency SLO (< 250 ms) | 100%, unaffected | Grafana stat panel |
| 30-day error budget consumed | **≈ 6.5%** (estimate*) | calculated below |

\*Budget estimate, assuming steady traffic: 9% errors × 155 min ≈ 14 "bad minutes"; the 30-day budget is 0.5% × 43,200 min = 216 bad minutes; 14 / 216 ≈ 6.5%.

## Timeline (IST)

| Time | Event |
|---|---|
| ≈ 18:16 | Cluster created with `scripts/up.sh`. Argo CD installed at ≈ 18:30 (after a Cloud Shell token retry); all 7 applications Synced/Healthy by 19:13. |
| before 19:03 | Baseline: the SLO dashboard shows a 0% error ratio before the fault. |
| **19:03** | Commit `3d92f1a` *chaos: inject 10% errors into podinfo traffic* pushed; Argo CD restarted `loadgen` with `ERROR_PERCENT=10`. |
| 19:04 | 5-minute error ratio reached ≈ 9% on the dashboard. |
| ≈ 19:46 | **Fast-burn alert expected to fire** (estimate, see *Detection*). Exact firing time was not recorded. |
| 21:33 | Dashboard checked: availability 91.378%, burn rate 17.24×. |
| **21:38** | Commit `c9f177f` reverted the fault (`git revert`), followed by `fe8c505` confirming `ERROR_PERCENT: "0"`. Argo CD synced. |
| after 21:38 | Error ratio expected back to 0 within minutes, and the alert to clear once the 5-minute window fell below threshold. Not recorded. |
| by 22:20 | Cluster destroyed with `scripts/down.sh`; leftover-resource check confirmed empty at 22:20. |

## Detection

The fast-burn alert needs **both** the 1-hour and the 5-minute error ratios above 14.4 × 0.5% = 7.2%. The 5-minute window crossed within minutes, but the 1-hour window mixes in the clean traffic from before the fault. At a ~9–10% error rate it crosses 7.2% after roughly 43 minutes, plus the rule's `for: 2m`.

This matches the SRE Workbook trade-off: a 1-hour long window gives few false pages but detects a burn of ~20× only after ~40 minutes. At that point about 2% of the monthly budget has gone, which is the threshold the alert is designed around.

## Root cause

Intentional: `ERROR_PERCENT` in `gitops/manifests/traffic/loadgen.yaml` was changed from `"0"` to `"10"`. The **prolonged duration** has its own root cause: Alertmanager has **no notification receiver configured**, so the firing alert was visible only to someone looking at Prometheus or Grafana.

## Resolution

`git revert` of the chaos commit, pushed to `main`; Argo CD rolled out the restored configuration automatically. No manual `kubectl` changes were made.

## What went well

- The full path worked on first try: Git → Argo CD → workload → Prometheus → recording rules → alert → dashboard.
- Fault injection and recovery were both plain Git commits, so the incident has an exact audit trail.
- The multi-window dashboard made the burn visible immediately, long before the page-level alert.
- Every component was recreated from Git in about 12 minutes after a full teardown.

## What went poorly

- **No one was notified.** Alertmanager had no route, so the alert fired silently.
- **The fault ran ~2.5 hours** instead of the planned ~15 minutes, consuming far more error budget (and ≈ ₹85 more cloud credit) than needed.
- Alert firing and clearing times were not captured; the timeline relies on estimates for those two points.
- Earlier the same day, Cloud Shell token timeouts interrupted `up.sh` after the cluster was created, leaving it billing before Argo CD was installed.

## Action items

| # | Action | Type | Status |
|---|---|---|---|
| 1 | Configure an Alertmanager receiver (email or Teams webhook) for `severity=critical` | Detect | **Done** (24 Dec): critical SLO alerts go to a Discord webhook. Verified with a synthetic alert: `alertmanager_notifications_total{integration="discord"} 2`, 0 failures. A first attempt with Gmail SMTP was rejected (535 BadCredentials) and replaced, because a webhook needs no mailbox credentials |
| 2 | Add an automatic end to game days: `loadgen` reverts to 0% after a set duration, or a `scripts/gameday.sh` that reverts on a timer | Prevent | **Done**: `FAULT_MINUTES` (default 30) in `loadgen` |
| 3 | Record alert state changes (Alertmanager webhook to a log, queryable in Loki) so timelines use real timestamps | Detect | **Done** differently: `scripts/alert-timeline.sh` reads Prometheus' own `ALERTS` series and prints exact start/end times; no new component. Limited to the 2-day retention, so run it on the day |
| 4 | Retry the AKS token before kubectl in `up.sh` | Prevent | **Done** (`b6f3b6e`) |
| 5 | Add a `ResourceGroupStillRunning` reminder: warn if the cluster has been up more than 2 hours | Prevent | **Done**: `scripts/uptime.sh` |

## Lessons

An SLO alert is only as good as its notification route. Burn-rate maths explains *why* a page takes ~40 minutes at this error rate: that's a deliberate trade-off, not a bug. And every game day needs a stop condition.
