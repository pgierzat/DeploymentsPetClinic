az login

echo Setting up frontend

CONFIG_FILE="../configs/config1.json"

# Read top-level variables
RESOURCE_GROUP=$(jq -r '.resource_group' "$CONFIG_FILE")
LOCATION=$(jq -r '.location' "$CONFIG_FILE")

# Get frontend VM info from config
VM_NAME=$(jq -r '.virtual_machine[] | select(.name=="frontendVM") | .name' "$CONFIG_FILE")
VM_SUBNET=$(jq -r '.virtual_machine[] | select(.name=="frontendVM") | .subnet' "$CONFIG_FILE")
VM_PRIVATE_IP_ADDRESS=$(jq -r '.virtual_machine[] | select(.name=="frontendVM") | .private_ip_address' "$CONFIG_FILE")
VM_PUBLIC_IP_ADDRESS=$(jq -r '.virtual_machine[] | select(.name=="frontendVM") | .public_ip_address' "$CONFIG_FILE")

# Get backend service info from config
SERVICE=$(jq -r '.virtual_machine[] | select(.name=="databaseVM") | .deploy[] | select(.type=="database")' "$CONFIG_FILE")
SERVER_IP=$(jq -r '.private_ip_address' <<< "$SERVICE")
SERVER_PORT=$(jq -r '.port' <<< "$SERVICE")
SERVICE_PORT=$SERVER_PORT  # Use same port for frontend script parameters


az vm run-command invoke \
    --resource-group $RESOURCE_GROUP \
    --name $VM_NAME \
    --command-id RunShellScript \
    --scripts "@./frontend/petclinic_front.sh" \
    --parameters "$SERVER_IP" "$SERVER_PORT" "$SERVICE_PORT" \
    --output json > runlog_frontend_$(date +%Y%m%d_%H%M%S).json

