#!/bin/bash
set -euxo pipefail

require_args() {
  if [ $# -lt 1 ]; then
    echo "$0: not enough arguments" >&2
    echo "Usage: $0 CONFIG_FILE"
    exit 2
  fi
}
read_config() {
  CONFIG_FILE="$1"
  RESOURCE_GROUP="$(jq -r '.resource_group' < "$CONFIG_FILE")"
}
azure_login() { az login; }
azure_delete() {
  az group delete --name "$RESOURCE_GROUP" -y
  az group delete --name NetworkWatcherRG -y || true
}
azure_logout() { az logout; }

main() {
  require_args "$@"
  read_config "$1"
  azure_login
  azure_delete
  azure_logout
}
main "$@"
