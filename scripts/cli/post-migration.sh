#!/usr/bin/env bash
# Post-cutover tasks for a migrated VM: checks, Azure Hybrid Benefit, backup, monitoring agent, tags.
# Usage: RG=rg-prod-app VM=vm-app01 VAULT=rsv-prod VAULT_RG=rg-shared POLICY=DefaultPolicy WAVE=wave1 OWNER=app-team ./post-migration.sh
set -eo pipefail
for v in RG VM VAULT VAULT_RG POLICY; do
  if [ -z "$(printenv $v)" ]; then echo "Set $v first"; exit 1; fi
done

echo "== Power and agent state =="
az vm get-instance-view -g "$RG" -n "$VM" \
  --query "{power:instanceView.statuses[1].displayStatus, agent:instanceView.vmAgent.statuses[0].displayStatus}" -o table

echo "== NIC / IP =="
az vm list-ip-addresses -g "$RG" -n "$VM" -o table

echo "== Azure Hybrid Benefit (Windows) =="
az vm update -g "$RG" -n "$VM" --license-type Windows_Server -o none || echo "Skip (Linux or not eligible)"

echo "== Enable Azure Backup =="
az backup protection enable-for-vm -g "$VAULT_RG" --vault-name "$VAULT" \
  --vm "$(az vm show -g "$RG" -n "$VM" --query id -o tsv)" --policy-name "$POLICY" -o none
echo "Trigger first backup now:"
az backup protection backup-now -g "$VAULT_RG" --vault-name "$VAULT" \
  --container-name "$VM" --item-name "$VM" --backup-management-type AzureIaasVM --workload-type VM -o none || true

echo "== Azure Monitor Agent =="
OSTYPE=$(az vm show -g "$RG" -n "$VM" --query storageProfile.osDisk.osType -o tsv)
if [ "$OSTYPE" = "Windows" ]; then
  az vm extension set -g "$RG" --vm-name "$VM" -n AzureMonitorWindowsAgent --publisher Microsoft.Azure.Monitor --enable-auto-upgrade true -o none
else
  az vm extension set -g "$RG" --vm-name "$VM" -n AzureMonitorLinuxAgent --publisher Microsoft.Azure.Monitor --enable-auto-upgrade true -o none
fi

echo "== Tags =="
az vm update -g "$RG" -n "$VM" --set tags.migrationWave="$WAVE" tags.owner="$OWNER" tags.migratedOn="$(date +%F)" -o none
echo "Done. Associate the VM with your data collection rule for logs/metrics."
