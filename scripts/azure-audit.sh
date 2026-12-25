#!/usr/bin/env bash
# Read-only Azure review of everything this repo manages (and anything left behind).
# Changes nothing. Every GUID (subscription, tenant, object and client IDs) is masked as <id>.
# Usage: scripts/azure-audit.sh > azure-audit.txt
set -uo pipefail
mask() { sed -E 's/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/<id>/g'; }
h() { printf '\n== %s\n' "$1"; }
q() { az "$@" 2>&1 | mask; }
SA="stved2278tf8842"; SARG="rg-portfolio-tfstate"; PRG="rg-aks-sre-persistent"; CRG="rg-aks-sre-cluster"

h "1. Subscription"
q account show --query "{name:name, state:state, user:user.type}" -o table

h "2. Resource groups (all)"
q group list --query "[].{name:name, location:location, state:properties.provisioningState, tags:to_string(tags)}" -o table

h "3. Every resource in the subscription (spot leftovers)"
q resource list --query "sort_by([].{rg:resourceGroup, resourceType:type, name:name}, &rg)" -o table   # 'type' is reserved in the CLI query

h "4. Unattached, still-billing leftovers (expect none)"
echo "-- public IPs without an attachment:";  q network public-ip list --query "[?ipConfiguration==null].{name:name, rg:resourceGroup, sku:sku.name}" -o table
echo "-- managed disks not attached:";        q resource list --resource-type Microsoft.Compute/disks --query "[?managedBy==null].{name:name, rg:resourceGroup}" -o table
echo "-- NICs not attached:";                 q network nic list --query "[?virtualMachine==null && privateEndpoint==null].{name:name, rg:resourceGroup}" -o table

h "5. Persistent network"
q network vnet list -g $PRG --query "[].{name:name, space:addressSpace.addressPrefixes[0], subnets:length(subnets)}" -o table
q network vnet subnet list -g $PRG --vnet-name vnet-aks-sre --query "[].{name:name, prefix:addressPrefix, nsg:networkSecurityGroup.id, routeTable:routeTable.id}" -o table

h "6. Managed identities, federated credentials, role assignments"
for id in $(az identity list --query "[].name" -o tsv 2>/dev/null); do
  rg=$(az identity list --query "[?name=='$id'].resourceGroup | [0]" -o tsv)
  pid=$(az identity show -g "$rg" -n "$id" --query principalId -o tsv)
  echo "-- $id ($rg)"
  az identity federated-credential list -g "$rg" --identity-name "$id" --query "[].{name:name, subject:subject, issuer:issuer}" -o table 2>/dev/null | mask
  az role assignment list --assignee "$pid" --all --query "[].{role:roleDefinitionName, scope:scope}" -o table 2>/dev/null | mask
done

h "7. Terraform state storage ($SA)"
q storage account show -n $SA -g $SARG --query "{httpsOnly:enableHttpsTrafficOnly, minTls:minimumTlsVersion, blobPublicAccess:allowBlobPublicAccess, sharedKeyAccess:allowSharedKeyAccess || 'not set (enabled)', publicNetwork:publicNetworkAccess || 'not set (enabled)', defaultAction:networkRuleSet.defaultAction, replication:sku.name}" -o table
q storage account blob-service-properties show -n $SA -g $SARG --query "{versioning:isVersioningEnabled, blobSoftDeleteDays:deleteRetentionPolicy.days, blobSoftDelete:deleteRetentionPolicy.enabled, containerSoftDelete:containerDeleteRetentionPolicy.enabled}" -o table
echo "-- locks:"; q lock list -g $SARG --query "[].{name:name, level:level}" -o table

h "8. Budgets"
q consumption budget list --query "[].{name:name, amount:amount, grain:timeGrain, spent:currentSpend.amount, thresholds:to_string(notifications.*.threshold)}" -o table

h "9. AKS cluster (only while a session is running)"
if az aks show -g $CRG -n aks-sre -o none 2>/dev/null; then
  q aks show -g $CRG -n aks-sre --query "{k8s:currentKubernetesVersion, tier:sku.tier, upgrade:autoUpgradeProfile.upgradeChannel, nodeOs:autoUpgradeProfile.nodeOsUpgradeChannel, localAccounts:disableLocalAccounts, azureRbac:aadProfile.enableAzureRbac, oidc:oidcIssuerProfile.enabled, workloadIdentity:securityProfile.workloadIdentity.enabled, netPlugin:networkProfile.networkPlugin, mode:networkProfile.networkPluginMode, dataplane:networkProfile.networkDataplane, policy:networkProfile.networkPolicy, apiAuthorizedIps:to_string(apiServerAccessProfile.authorizedIpRanges), privateCluster:apiServerAccessProfile.enablePrivateCluster, imageCleaner:securityProfile.imageCleaner.enabled, defender:securityProfile.defender.securityMonitoring.enabled}" -o yaml
  q aks nodepool list -g $CRG --cluster-name aks-sre --query "[].{name:name, mode:mode, vm:vmSize, count:count, osDisk:osDiskType, k8s:currentOrchestratorVersion, taints:to_string(nodeTaints), labels:to_string(nodeLabels)}" -o table
else
  echo "No cluster running (expected between sessions)."
fi

h "10. Defender for Cloud plans (Free tier expected on a trial)"
q security pricing list --query "value[?pricingTier=='Standard'].name" -o tsv
echo "(names listed above are on the paid Standard tier; empty = all Free)"

h "11. Policy assignments at subscription scope"
q policy assignment list --query "[].{name:displayName, enforcement:enforcementMode}" -o table
