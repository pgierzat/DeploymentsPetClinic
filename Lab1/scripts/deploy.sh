#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DEFAULT_CONFIG="$SCRIPT_DIR/../configs/config1.json"

CONFIG_FILE="${1:-$DEFAULT_CONFIG}"
LOCATION="francecentral"
IMAGE="Ubuntu2404"

echo "[i] SCRIPT_DIR=$SCRIPT_DIR"
echo "[i] CONFIG_FILE=$CONFIG_FILE"
echo "[i] LOCATION=$LOCATION  IMAGE=$IMAGE"

retry() {
  local -r attempts="$1"; shift
  local -r sleep_s="$1"; shift
  local try=1
  until "$@"; do
    local status=$?
    if (( try >= attempts )); then
      echo "[!] Command failed after $try attempts: $*" >&2
      return $status
    fi
    echo "[w] Retry $try/$attempts failed. Sleeping ${sleep_s}s... cmd: $*"
    sleep "$sleep_s"
    ((try++))
  done
}

wait_resource_exists() {
  local -r rid="$1"
  local -r timeout="${2:-300}"
  local -r interval="${3:-5}"
  az resource wait --exists --ids "$rid" --timeout "$timeout" --interval "$interval" >/dev/null
}

wait_nsg_created() {
  local -r rg="$1"
  local -r nsg="$2"
  az network nsg wait --resource-group "$rg" --name "$nsg" --created --interval 5 --timeout 300 >/dev/null || true
  local sub_id; sub_id="$(az account show --query id -o tsv)"
  local rid="/subscriptions/${sub_id}/resourceGroups/${rg}/providers/Microsoft.Network/networkSecurityGroups/${nsg}"
  wait_resource_exists "$rid" 300 5
}

ensure_vnet() {
  local -r rg="$1"
  local -r vnet="$2"
  local -r cidr="$3"
  echo "[i] Tworzę/upewniam się, że istnieje VNet '$vnet' ($cidr)..."
  for i in {1..5}; do
    az network vnet create --location "$LOCATION" --resource-group "$rg" --name "$vnet" --address-prefix "$cidr" >/dev/null || true
    az network vnet wait --resource-group "$rg" --name "$vnet" --created --interval 5 --timeout 300 >/dev/null || true
    if az network vnet show --resource-group "$rg" --name "$vnet" >/dev/null 2>&1; then
      local sub_id; sub_id="$(az account show --query id -o tsv)"
      local rid="/subscriptions/${sub_id}/resourceGroups/${rg}/providers/Microsoft.Network/virtualNetworks/${vnet}"
      wait_resource_exists "$rid" 300 5
      echo "[i] VNet '$vnet' jest gotowy."
      return 0
    fi
    echo "[w] VNet jeszcze niewidoczny, próba ${i}/5..."; sleep 6
  done
  echo "[!] Nie udało się potwierdzić istnienia VNet '$vnet'." >&2
  return 1
}

# --- pre-reqs (lekko) ---
sudo apt-get update -y
sudo apt-get install -y jq ca-certificates curl apt-transport-https lsb-release gnupg

command -v az >/dev/null 2>&1 || curl -sL https://aka.ms/InstallAzureCLIDeb | sudo bash

[[ -f "$CONFIG_FILE" ]] || { echo "[!] Brak pliku konfig: $CONFIG_FILE" >&2; exit 2; }

RESOURCE_GROUP="$(jq -r '.resource_group' "$CONFIG_FILE")"
NETWORK_ADDRESS_PREFIX="$(jq -r '.network.address_prefix' "$CONFIG_FILE")"
echo "[i] RESOURCE_GROUP=$RESOURCE_GROUP"
echo "[i] NETWORK_ADDRESS_PREFIX=$NETWORK_ADDRESS_PREFIX"

az account show >/dev/null 2>&1 || az login --use-device-code
az group create --name "$RESOURCE_GROUP" --location "$LOCATION" >/dev/null

ensure_vnet "$RESOURCE_GROUP" "VNet" "$NETWORK_ADDRESS_PREFIX"

# --- NSG + reguły ---
mapfile -t NETWORK_SECURITY_GROUPS < <(jq -c '.network_security_group[]' "$CONFIG_FILE")
for GROUP in "${NETWORK_SECURITY_GROUPS[@]}"; do
  GROUP_NAME="$(jq -r '.name' <<<"$GROUP")"
  echo "[i] Tworzę NSG: $GROUP_NAME"
  retry 5 5 az network nsg create --location "$LOCATION" --resource-group "$RESOURCE_GROUP" --name "$GROUP_NAME" >/dev/null
  echo "[i] Czekam na gotowość NSG $GROUP_NAME..."
  wait_nsg_created "$RESOURCE_GROUP" "$GROUP_NAME"

  mapfile -t RULES < <(jq -c '.rule[]' <<<"$GROUP")
  for RULE in "${RULES[@]}"; do
    RULE_NAME="$(jq -r '.name' <<<"$RULE")"
    RULE_PRIORITY="$(jq -r '.priority' <<<"$RULE")"
    RULE_SOURCE_ADDRESS_PREFIX="$(jq -r '.source_address_prefixes' <<<"$RULE")"
    RULE_SOURCE_PORT_RANGES="$(jq -r '.source_port_ranges' <<<"$RULE")"
    RULE_DESTINATION_ADDRESS_PREFIX="$(jq -r '.destination_address_prefixes' <<<"$RULE")"
    RULE_DESTINATION_PORT_RANGES="$(jq -r '.destination_port_ranges' <<<"$RULE")"
    echo "[i] Tworzę regułę $RULE_NAME na $GROUP_NAME ..."
    retry 12 6 az network nsg rule create \
      --resource-group "$RESOURCE_GROUP" --nsg-name "$GROUP_NAME" --name "$RULE_NAME" \
      --access allow --protocol Tcp --priority "$RULE_PRIORITY" \
      --source-address-prefix "$RULE_SOURCE_ADDRESS_PREFIX" --source-port-range "$RULE_SOURCE_PORT_RANGES" \
      --destination-address-prefix "$RULE_DESTINATION_ADDRESS_PREFIX" --destination-port-range "$RULE_DESTINATION_PORT_RANGES" >/dev/null
    retry 6 3 az network nsg rule show --resource-group "$RESOURCE_GROUP" --nsg-name "$GROUP_NAME" --name "$RULE_NAME" >/dev/null
  done
done

# --- Subnety ---
mapfile -t SUBNETS < <(jq -c '.subnet[]' "$CONFIG_FILE")
for SUBNET in "${SUBNETS[@]}"; do
  SUBNET_NAME="$(jq -r '.name' <<<"$SUBNET")"
  SUBNET_ADDRESS_PREFIX="$(jq -r '.address_prefix' <<<"$SUBNET")"
  SUBNET_NSG="$(jq -r '.network_security_group' <<<"$SUBNET")"
  echo "[i] Tworzę subnet: $SUBNET_NAME ($SUBNET_ADDRESS_PREFIX) z NSG=$SUBNET_NSG"
  retry 8 5 az network vnet subnet create --resource-group "$RESOURCE_GROUP" --vnet-name VNet \
    --name "$SUBNET_NAME" --address-prefix "$SUBNET_ADDRESS_PREFIX" --network-security-group "$SUBNET_NSG" >/dev/null
done

# --- Public IP ---
mapfile -t PUBLIC_IPS < <(jq -c '.public_ip[]' "$CONFIG_FILE")
for PUBLIC_IP in "${PUBLIC_IPS[@]}"; do
  PUBLIC_IP_NAME="$(jq -r '.name' <<<"$PUBLIC_IP")"
  echo "[i] Tworzę Public IP: $PUBLIC_IP_NAME"
  retry 6 5 az network public-ip create --location "$LOCATION" --resource-group "$RESOURCE_GROUP" --name "$PUBLIC_IP_NAME" >/dev/null
done

# --- VM + deploy (rozmiar z configa) ---
mapfile -t VMS < <(jq -c '.virtual_machine[]' "$CONFIG_FILE")

create_vm_or_fail_quota() {
  set +e
  az vm create "$@" 2> >(tee /tmp/az_vm_create_err.log >&2)
  local rc=$?
  set -e
  if (( rc != 0 )) && grep -qi 'QuotaExceeded' /tmp/az_vm_create_err.log; then
    echo "[x] QuotaExceeded dla wybranego rozmiaru. Zmień rozmiary w configs/config1.json albo podnieś limit."
    exit 1
  fi
  return $rc
}

for VM in "${VMS[@]}"; do
  VM_NAME="$(jq -r '.name' <<<"$VM")"
  VM_SIZE="$(jq -r '.vm_size // empty' <<<"$VM")"
  [[ -n "${VM_SIZE:-}" ]] || VM_SIZE="Standard_B1s"

  VM_SUBNET="$(jq -r '.subnet' <<<"$VM")"
  VM_PRIVATE_IP="$(jq -r '.private_ip_address' <<<"$VM")"
  VM_PUBLIC_IP_NAME="$(jq -r '.public_ip_address' <<<"$VM")"

  VM_PUBLIC_IP_ARGS=()
  if [[ -n "$VM_PUBLIC_IP_NAME" && "$VM_PUBLIC_IP_NAME" != "null" && -n "${VM_PUBLIC_IP_NAME// }" ]]; then
    VM_PUBLIC_IP_ARGS+=(--public-ip-address "$VM_PUBLIC_IP_NAME")
  fi

  echo "[i] Tworzę VM: $VM_NAME (size=$VM_SIZE, subnet=$VM_SUBNET, ip=$VM_PRIVATE_IP)"
  if az vm show --resource-group "$RESOURCE_GROUP" --name "$VM_NAME" >/dev/null 2>&1; then
    echo "[i] VM $VM_NAME już istnieje – pomijam tworzenie."
  else
    retry 3 10 create_vm_or_fail_quota \
      --location "$LOCATION" --resource-group "$RESOURCE_GROUP" --vnet-name VNet \
      --name "$VM_NAME" --subnet "$VM_SUBNET" --private-ip-address "$VM_PRIVATE_IP" "${VM_PUBLIC_IP_ARGS[@]}" \
      --image "$IMAGE" --size "$VM_SIZE" --generate-ssh-keys >/dev/null
  fi

  mapfile -t DEPLOY < <(jq -c '.deploy[]' <<<"$VM")
  for SERVICE in "${DEPLOY[@]}"; do
    SERVICE_TYPE="$(jq -r '.type' <<<"$SERVICE")"
    SERVICE_PORT="$(jq -r '.port' <<<"$SERVICE")"

    case "$SERVICE_TYPE" in
      frontend)
        echo "[i] Deploy FRONTEND on $VM_NAME"
        BACK_TARGET="$(jq -r '.backend_address' <<<"$SERVICE")"
        BACK_PORT="$(jq -r '.backend_port' <<<"$SERVICE")"

        # Ustal adres backendu w kolejności: literalny IP -> Public IP o tej nazwie -> prywatny IP VM o tej nazwie
        BACK_IP=""
        if [[ "$BACK_TARGET" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
          BACK_IP="$BACK_TARGET"
        else
          set +e
          BACK_IP="$(az network public-ip show --resource-group "$RESOURCE_GROUP" --name "$BACK_TARGET" --query 'ipAddress' -o tsv 2>/dev/null)"
          set -e
          if [[ -z "$BACK_IP" || "$BACK_IP" == "None" ]]; then
            BACK_IP="$(az vm list-ip-addresses --resource-group "$RESOURCE_GROUP" --name "$BACK_TARGET" --query "[0].virtualMachine.network.privateIpAddresses[0]" -o tsv)"
          fi
        fi

        if [[ -z "$BACK_IP" || "$BACK_IP" == "None" ]]; then
          echo "[x] Nie mogę ustalić adresu backendu z 'backend_address=$BACK_TARGET'. Sprawdź, czy to IP, nazwa Public IP albo nazwa VM."
          exit 1
        fi
        echo "[i] FRONTEND będzie łączył się z backendem pod adresem: $BACK_IP:$BACK_PORT"

        retry 3 10 az vm run-command invoke \
          --resource-group "$RESOURCE_GROUP" \
          --name "$VM_NAME" \
          --command-id RunShellScript \
          --scripts "@${SCRIPT_DIR}/frontend/petclinic_front.sh" \
          --parameters "$BACK_IP" "$BACK_PORT" "$(jq -r '.port' <<<"$SERVICE")" >/dev/null
        ;;
      backend)
        echo "[i] Deploy BACKEND on $VM_NAME"
        DB_ADDR="$(jq -r '.database_ip' <<<"$SERVICE")"
        DB_PORT="$(jq -r '.database_port' <<<"$SERVICE")"
        DB_USER="$(jq -r '.database_user' <<<"$SERVICE")"
        DB_PASS="$(jq -r '.database_password' <<<"$SERVICE")"
        retry 3 10 az vm run-command invoke --resource-group "$RESOURCE_GROUP" --name "$VM_NAME" \
          --command-id RunShellScript --scripts "@${SCRIPT_DIR}/rest/spring.sh" \
          --parameters "$SERVICE_PORT" "$DB_ADDR" "$DB_PORT" "$DB_USER" "$DB_PASS" >/dev/null
        ;;
      backend-replicaset)
        echo "[i] Deploy BACKEND-REPLICASET on $VM_NAME"
        DBM_ADDR="$(jq -r '.database_master_ip' <<<"$SERVICE")"
        DBM_PORT="$(jq -r '.database_master_port' <<<"$SERVICE")"
        DBS_ADDR="$(jq -r '.database_slave_ip' <<<"$SERVICE")"
        DBS_PORT="$(jq -r '.database_slave_port' <<<"$SERVICE")"
        DB_USER="$(jq -r '.database_user' <<<"$SERVICE")"
        DB_PASS="$(jq -r '.database_password' <<<"$SERVICE")"
        retry 3 10 az vm run-command invoke --resource-group "$RESOURCE_GROUP" --name "$VM_NAME" \
          --command-id RunShellScript --scripts "@${SCRIPT_DIR}/rest/spring-replicaset.sh" \
          --parameters "$SERVICE_PORT" "$DBM_ADDR" "$DBM_PORT" "$DBS_ADDR" "$DBS_PORT" "$DB_USER" "$DB_PASS" >/dev/null
        ;;
      database)
        echo "[i] Deploy DATABASE on $VM_NAME"
        DB_USER="$(jq -r '.user' <<<"$SERVICE")"
        DB_PASS="$(jq -r '.password' <<<"$SERVICE")"
        retry 3 10 az vm run-command invoke --resource-group "$RESOURCE_GROUP" --name "$VM_NAME" \
          --command-id RunShellScript --scripts "@${SCRIPT_DIR}/db/sql.sh" \
          --parameters "$SERVICE_PORT" "$DB_USER" "$DB_PASS" >/dev/null
        ;;
      database-slave)
        echo "[i] Deploy DATABASE-SLAVE on $VM_NAME"
        DB_USER="$(jq -r '.user' <<<"$SERVICE")"
        DB_PASS="$(jq -r '.password' <<<"$SERVICE")"
        MASTER_ADDR="$(jq -r '.master_address' <<<"$SERVICE")"
        MASTER_PORT="$(jq -r '.master_port' <<<"$SERVICE")"
        retry 3 10 az vm run-command invoke --resource-group "$RESOURCE_GROUP" --name "$VM_NAME" \
          --command-id RunShellScript --scripts "@${SCRIPT_DIR}/db/sql-slave.sh" \
          --parameters "$SERVICE_PORT" "$DB_USER" "$DB_PASS" "$MASTER_ADDR" "$MASTER_PORT" >/dev/null
        ;;
      *)
        echo "[!] Unknown service type: $SERVICE_TYPE" >&2; exit 1;;
    esac
  done
done

# --- Podsumowanie IP ---
declare -a PUBLIC_IPS=()
mapfile -t PUBLIC_IPS < <(jq -c '.public_ip[]? // empty' "$CONFIG_FILE")

if ((${#PUBLIC_IPS[@]} > 0)); then
  echo "[i] Publiczne adresy IP:"
  for PUBLIC_IP in "${PUBLIC_IPS[@]}"; do
    NAME="$(jq -r '.name' <<<"$PUBLIC_IP")"
    IP="$(az network public-ip show --resource-group "$RESOURCE_GROUP" --name "$NAME" --query 'ipAddress' -o tsv || true)"
    printf "  - %s: %s\n" "$NAME" "${IP:-<brak>}"
  done
fi

echo "[✔] Deploy zakończony."