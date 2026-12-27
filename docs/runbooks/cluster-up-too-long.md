# Runbook: ClusterUpTooLong (cost guard)

**Alert:** `ClusterUpTooLong` (critical, sent to Discord every hour while it fires)
**Fires when:** the oldest node of the AKS cluster is more than 2 hours old. The cluster costs about ₹37/hour while it exists (about ₹60/hour with the llm pool), so a forgotten session burns the trial credit.

## 1. Is someone still using the cluster? (1 min)
- If a game day, load test or demo is running, finish it first. The alert repeats every hour until the cluster is gone.
- `./scripts/uptime.sh` shows how long the cluster has existed.

## 2. Tear it down
```bash
cd ~/projects/aks-sre-platform
./scripts/down.sh     # drains user nodes, destroys the cluster, checks the Terraform state is empty
./scripts/uptime.sh   # expect: No cluster found: nothing is billing
```
If `down.sh` fails while saving the state, follow the recovery steps it prints; do not delete resources by hand.

## 3. What keeps billing after `down.sh`
Only the persistent layer and the state storage: the VNet, subnet and managed identities (free) and the storage account with the Terraform state and the Cloud Shell file share (a few rupees a month).
