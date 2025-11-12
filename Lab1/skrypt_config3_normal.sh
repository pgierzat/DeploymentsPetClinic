#!/bin/bash
set -e

az login
az group create --name petclinic-rg --location swedencentral

# --- Create 3 VMs ---
for VM in petclinic-master petclinic-slave petclinic-lb; do
  az vm create \
    --resource-group petclinic-rg \
    --name $VM \
    --image Ubuntu2204 \
    --admin-username azureuser \
    --generate-ssh-keys \
    --size Standard_B2s
done

# --- Gather IPs ---
MASTER_IP=$(az vm show -d -g petclinic-rg -n petclinic-master --query publicIps -o tsv)
SLAVE_IP=$(az vm show -d -g petclinic-rg -n petclinic-slave --query publicIps -o tsv)
LB_IP=$(az vm show -d -g petclinic-rg -n petclinic-lb --query publicIps -o tsv)

echo "MASTER_IP=$MASTER_IP"
echo "SLAVE_IP=$SLAVE_IP"
echo "LB_IP=$LB_IP"

# --- Open required ports ---
declare -A priorities=(
  [22]=1000
  [80]=1010
  [9966]=1020
  [3306]=1030
  [8080]=1035
)

for port in 22 80 9966 3306 8080; do
  az vm open-port --resource-group petclinic-rg --name petclinic-master --port $port --priority ${priorities[$port]}
  az vm open-port --resource-group petclinic-rg --name petclinic-slave --port $port --priority $(( ${priorities[$port]} + 10 ))
  az vm open-port --resource-group petclinic-rg --name petclinic-lb --port $port --priority $(( ${priorities[$port]} + 20 ))
done

# --- Run wus.sh on each VM ---

## 1️⃣ Master
./wus.sh \
  -c 3 \
  --mysql-master-host $MASTER_IP \
  --mysql-slave-host $SLAVE_IP \
  --frontend-host $LB_IP \
  --nginx-host $LB_IP \
  --backend-hosts "$MASTER_IP,$SLAVE_IP" \
  --user azureuser \
  --key-path ~/.ssh/id_rsa

## 2️⃣ Slave
./wus.sh \
  -c 3 \
  --mysql-master-host $MASTER_IP \
  --mysql-slave-host $SLAVE_IP \
  --frontend-host $LB_IP \
  --nginx-host $LB_IP \
  --backend-hosts "$MASTER_IP,$SLAVE_IP" \
  --user azureuser \
  --key-path ~/.ssh/id_rsa

## 3️⃣ Load Balancer
./wus.sh \
  -c 3 \
  --mysql-master-host $MASTER_IP \
  --mysql-slave-host $SLAVE_IP \
  --frontend-host $LB_IP \
  --nginx-host $LB_IP \
  --backend-hosts "$MASTER_IP,$SLAVE_IP" \
  --user azureuser \
  --key-path ~/.ssh/id_rsa

echo "=== Deployment complete ==="
echo "Frontend available at: http://$LB_IP:9966"
