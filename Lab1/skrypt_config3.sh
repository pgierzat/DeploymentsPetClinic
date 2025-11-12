az login
az group create --name petclinic-rg --location swedencentral

az vm create \
  --resource-group petclinic-rg \
  --name petclinic-vm \
  --image Ubuntu2204 \
  --admin-username azureuser \
  --generate-ssh-keys \
  --size Standard_B2s

VM_ADDRESS=$(az vm show -d -g petclinic-rg -n petclinic-vm --query publicIps -o tsv)

declare -A priorities=([22]=1000 [80]=1010 [9966]=1020 [3306]=1030)

# Open required ports
for port in 22 80 9966 3306; do
  az vm open-port --resource-group petclinic-rg --name petclinic-vm --port $port --priority ${priorities[$port]}
done

az vm open-port --resource-group petclinic-rg --name petclinic-vm --port 8080 --priority 1035


# Run wus.sh for Config 3 on single VM (testing/demo only)
./wus.sh \
  -c 3 \
  --mysql-master-host $VM_ADDRESS \
  --mysql-slave-host $VM_ADDRESS \
  --frontend-host $VM_ADDRESS \
  --nginx-host $VM_ADDRESS \
  --backend-hosts $VM_ADDRESS \
  --user azureuser \
  --key-path ~/.ssh/id_rsa

echo "Deployment finished at $VM_ADDRESS"
