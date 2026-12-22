#!/usr/bin/env bash
# Cloud Shell sometimes times out getting the AKS sign-in token. Retry before kubectl needs it.
for i in 1 2 3 4 5 6; do
  az account get-access-token --resource 6dae42f8-4368-4678-94ff-3960e28e3630 -o none 2>/dev/null && exit 0
  echo "AKS token not ready (try $i/6). Keep the Azure portal tab in front..."; sleep 10
done
echo "Could not get AKS token. Click Restart in Cloud Shell, then rerun ./scripts/up.sh"; exit 1
