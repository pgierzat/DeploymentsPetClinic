#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DEFAULT_CONFIG="$SCRIPT_DIR/../configs/config1.json"
CONFIG_FILE="${1:-$DEFAULT_CONFIG}"
LOCATION="francecentral"
IMAGE="Ubuntu2404"

retry() {
  local attempts="$1"; shift
  local sleep_s="$1"; shift
  local try=1
  until "$@"; do
    local status=$?
    if (( try >= attempts )); then
      echo "Command failed after $try attempts: $*" >&2
      return $status
    fi
    echo "Retry $try/$attempts in ${sleep_s}s: $*"
    sleep "$sleep_s"
    ((try++))
  done
}

wait_resource_exists() {
  local rid="$1" t="${2:-300}" i="${3:-5}"
  az resource wait --exists --ids "$rid" --timeout "$t" --interval "$i" >/dev/null
}

wait_nsg_created() {
  local rg="$1" nsg="$2"
  az network nsg wait --resource-group "$rg" --name "$nsg" --created --interval 5 --timeout 300 >/dev/null || true
  local sub_id; sub_id="$(az account show --query id -o tsv)"
  local rid="/subscriptions/${sub_id}/resourceGroups/${rg}/providers/Microsoft.Network/networkSecurityGroups/${nsg}"
  wait_resource_exists "$rid" 300 5
}

ensure_vnet() {
  local rg="$1" vnet="$2" cidr="$3"
  for _ in {1..5}; do
    az network vnet create --location "$LOCATION" --resource-group "$rg" --name "$vnet" --address-prefix "$cidr" >/dev/null || true
    az network vnet wait   --resource-group "$rg" --name "$vnet" --created --interval 5 --timeout 300 >/dev/null || true
    if az network vnet show --resource-group "$rg" --name "$vnet" >/dev/null 2>&1; then
      local sub_id; sub_id="$(az account show --query id -o tsv)"
      local rid="/subscriptions/${sub_id}/resourceGroups/${rg}/providers/Microsoft.Network/virtualNetworks/${vnet}"
      wait_resource_exists "$rid" 300 5
      return 0
    fi
    sleep 6
  done
  echo "VNet '$vnet' not visible" >&2
  return 1
}

install_prereqs() {
  sudo apt-get update -y
  sudo apt-get install -y jq ca-certificates curl apt-transport-https lsb-release gnupg
  command -v az >/dev/null 2>&1 || curl -sL https://aka.ms/InstallAzureCLIDeb | sudo bash
}

parse_config() {
  [[ -f "$CONFIG_FILE" ]] || { echo "Missing config: $CONFIG_FILE" >&2; exit 2; }
  RESOURCE_GROUP="$(jq -r '.resource_group' "$CONFIG_FILE")"
  NETWORK_ADDRESS_PREFIX="$(jq -r '.network.address_prefix' "$CONFIG_FILE")"
}

azure_bootstrap() {
  az account show >/dev/null 2>&1 || az login --use-device-code
  az group create --name "$RESOURCE_GROUP" --location "$LOCATION" >/dev/null
  ensure_vnet "$RESOURCE_GROUP" "VNet" "$NETWORK_ADDRESS_PREFIX"
}

create_nsgs_and_rules() {
  mapfile -t NETWORK_SECURITY_GROUPS < <(jq -c '.network_security_group[]' "$CONFIG_FILE")
  for GROUP in "${NETWORK_SECURITY_GROUPS[@]}"; do
    local GROUP_NAME RULES
    GROUP_NAME="$(jq -r '.name' <<<"$GROUP")"
    retry 5 5 az network nsg create --location "$LOCATION" --resource-group "$RESOURCE_GROUP" --name "$GROUP_NAME" >/dev/null
    wait_nsg_created "$RESOURCE_GROUP" "$GROUP_NAME"
    mapfile -t RULES < <(jq -c '.rule[]' <<<"$GROUP")
    for RULE in "${RULES[@]}"; do
      local N P SAP SPR DAP DPR
      N="$(jq -r '.name'      <<<"$RULE")"
      P="$(jq -r '.priority'  <<<"$RULE")"
      SAP="$(jq -r '.source_address_prefixes'      <<<"$RULE")"
      SPR="$(jq -r '.source_port_ranges'           <<<"$RULE")"
      DAP="$(jq -r '.destination_address_prefixes' <<<"$RULE")"
      DPR="$(jq -r '.destination_port_ranges'      <<<"$RULE")"
      retry 12 6 az network nsg rule create \
        --resource-group "$RESOURCE_GROUP" --nsg-name "$GROUP_NAME" --name "$N" \
        --access allow --protocol Tcp --priority "$P" \
        --source-address-prefix "$SAP" --source-port-range "$SPR" \
        --destination-address-prefix "$DAP" --destination-port-range "$DPR" >/dev/null
      retry 6 3 az network nsg rule show --resource-group "$RESOURCE_GROUP" --nsg-name "$GROUP_NAME" --name "$N" >/dev/null
    done
  done
}

create_subnets() {
  mapfile -t SUBNETS < <(jq -c '.subnet[]' "$CONFIG_FILE")
  for S in "${SUBNETS[@]}"; do
    local NAME CIDR NSG
    NAME="$(jq -r '.name'              <<<"$S")"
    CIDR="$(jq -r '.address_prefix'    <<<"$S")"
    NSG="$( jq -r '.network_security_group' <<<"$S")"
    retry 8 5 az network vnet subnet create \
      --resource-group "$RESOURCE_GROUP" --vnet-name VNet \
      --name "$NAME" --address-prefix "$CIDR" --network-security-group "$NSG" >/dev/null
  done
}

create_public_ips() {
  mapfile -t IPS < <(jq -c '.public_ip[]' "$CONFIG_FILE")
  for IP in "${IPS[@]}"; do
    local NAME; NAME="$(jq -r '.name' <<<"$IP")"
    retry 6 5 az network public-ip create --location "$LOCATION" --resource-group "$RESOURCE_GROUP" --name "$NAME" >/dev/null
  done
}

vm_create_or_quota() {
  set +e
  az vm create "$@" 2> >(tee /tmp/az_vm_create_err.log >&2)
  local rc=$?
  set -e
  if (( rc != 0 )) && grep -qi 'QuotaExceeded' /tmp/az_vm_create_err.log; then
    echo "QuotaExceeded for VM size"
    exit 1
  fi
  return $rc
}

resolve_backend_ip() {
  local target="$1"
  local ip=""
  if [[ "$target" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
    ip="$target"
  else
    ip="$(az network public-ip show --resource-group "$RESOURCE_GROUP" --name "$target" --query 'ipAddress' -o tsv 2>/dev/null || true)"
    if [[ -z "$ip" || "$ip" == "None" ]]; then
      ip="$(az vm list-ip-addresses --resource-group "$RESOURCE_GROUP" --name "$target" --query "[0].virtualMachine.network.privateIpAddresses[0]" -o tsv)"
    fi
  fi
  [[ -n "$ip" && "$ip" != "None" ]] || { echo "Cannot resolve backend address: $target" >&2; exit 1; }
  echo "$ip"
}

deploy_services() {
  mapfile -t VMS < <(jq -c '.virtual_machine[]' "$CONFIG_FILE")
  for VM in "${VMS[@]}"; do
    local NAME SIZE SUBNET PIP PRIV
    NAME="$( jq -r '.name'               <<<"$VM")"
    SIZE="$( jq -r '.vm_size // "Standard_B1s"' <<<"$VM")"
    SUBNET="$(jq -r '.subnet'             <<<"$VM")"
    PRIV="$(  jq -r '.private_ip_address' <<<"$VM")"
    PIP="$(   jq -r '.public_ip_address'  <<<"$VM")"
    local PIP_ARGS=(); [[ -n "$PIP" && "$PIP" != "null" && -n "${PIP// }" ]] && PIP_ARGS=(--public-ip-address "$PIP")

    if ! az vm show --resource-group "$RESOURCE_GROUP" --name "$NAME" >/dev/null 2>&1; then
      retry 3 10 vm_create_or_quota \
        --location "$LOCATION" --resource-group "$RESOURCE_GROUP" --vnet-name VNet \
        --name "$NAME" --subnet "$SUBNET" --private-ip-address "$PRIV" "${PIP_ARGS[@]}" \
        --image "$IMAGE" --size "$SIZE" --generate-ssh-keys >/dev/null
    fi

    mapfile -t DEPLOY < <(jq -c '.deploy[]?' <<<"$VM")
    for SVC in "${DEPLOY[@]}"; do
      local TYPE PORT
      TYPE="$(jq -r '.type' <<<"$SVC")"
      PORT="$(jq -r '.port' <<<"$SVC")"
      case "$TYPE" in
        frontend)
          local target port back_ip
          target="$(jq -r '.backend_address' <<<"$SVC")"
          port="$(jq -r '.backend_port'     <<<"$SVC")"
          back_ip="$(resolve_backend_ip "$target")"
          retry 3 10 az vm run-command invoke --resource-group "$RESOURCE_GROUP" --name "$NAME" \
            --command-id RunShellScript --scripts "export FAST_DEV=1" "@${SCRIPT_DIR}/frontend/petclinic_front.sh" \
            --parameters "$back_ip" "$port" "$PORT" >/dev/null
          ;;
        backend)
          local db_ip db_port db_user db_pass
          db_ip="$(jq -r '.database_ip'    <<<"$SVC")"
          db_port="$(jq -r '.database_port'<<<"$SVC")"
          db_user="$(jq -r '.database_user'<<<"$SVC")"
          db_pass="$(jq -r '.database_password'<<<"$SVC")"
          retry 3 10 az vm run-command invoke --resource-group "$RESOURCE_GROUP" --name "$NAME" \
            --command-id RunShellScript --scripts "@${SCRIPT_DIR}/rest/spring.sh" \
            --parameters "$PORT" "$db_ip" "$db_port" "$db_user" "$db_pass" >/dev/null
          ;;
        backend-replicaset)
          local dbm_ip dbm_port dbs_ip dbs_port db_user db_pass
          dbm_ip="$(jq -r '.database_master_ip' <<<"$SVC")"
          dbm_port="$(jq -r '.database_master_port'<<<"$SVC")"
          dbs_ip="$(jq -r '.database_slave_ip'  <<<"$SVC")"
          dbs_port="$(jq -r '.database_slave_port'<<<"$SVC")"
          db_user="$(jq -r '.database_user'     <<<"$SVC")"
          db_pass="$(jq -r '.database_password' <<<"$SVC")"
          retry 3 10 az vm run-command invoke --resource-group "$RESOURCE_GROUP" --name "$NAME" \
            --command-id RunShellScript --scripts "@${SCRIPT_DIR}/rest/spring-replicaset.sh" \
            --parameters "$PORT" "$dbm_ip" "$dbm_port" "$dbs_ip" "$dbs_port" "$db_user" "$db_pass" >/dev/null
          ;;
        database)
          local u p
          u="$(jq -r '.user'     <<<"$SVC")"
          p="$(jq -r '.password' <<<"$SVC")"
          retry 3 10 az vm run-command invoke --resource-group "$RESOURCE_GROUP" --name "$NAME" \
            --command-id RunShellScript --scripts "@${SCRIPT_DIR}/db/sql.sh" \
            --parameters "$PORT" "$u" "$p" >/dev/null
          ;;
        database-slave)
          local u p m_addr m_port
          u="$(jq -r '.user'     <<<"$SVC")"
          p="$(jq -r '.password' <<<"$SVC")"
          m_addr="$(jq -r '.master_address'<<<"$SVC")"
          m_port="$(jq -r '.master_port'   <<<"$SVC")"
          retry 3 10 az vm run-command invoke --resource-group "$RESOURCE_GROUP" --name "$NAME" \
            --command-id RunShellScript --scripts "@${SCRIPT_DIR}/db/sql-slave.sh" \
            --parameters "$PORT" "$u" "$p" "$m_addr" "$m_port" >/dev/null
          ;;
        *) echo "Unknown service: $TYPE" >&2; exit 1;;
      esac
    done
  done
}

print_public_ips() {
  mapfile -t PIPS < <(jq -c '.public_ip[]? // empty' "$CONFIG_FILE")
  if ((${#PIPS[@]} > 0)); then
    echo "Public IPs:"
    for IP in "${PIPS[@]}"; do
      local NAME IPADDR
      NAME="$(jq -r '.name' <<<"$IP")"
      IPADDR="$(az network public-ip show --resource-group "$RESOURCE_GROUP" --name "$NAME" --query 'ipAddress' -o tsv || true)"
      printf "  - %s: %s\n" "$NAME" "${IPADDR:-<none>}"
    done
  fi
}

main() {
  echo "SCRIPT_DIR=$SCRIPT_DIR"
  echo "CONFIG_FILE=$CONFIG_FILE"
  echo "LOCATION=$LOCATION  IMAGE=$IMAGE"
  install_prereqs
  parse_config
  echo "RESOURCE_GROUP=$RESOURCE_GROUP"
  echo "NETWORK_ADDRESS_PREFIX=$NETWORK_ADDRESS_PREFIX"
  azure_bootstrap
  create_nsgs_and_rules
  create_subnets
  create_public_ips
  deploy_services
  print_public_ips
  echo "Deploy done."
}
main
