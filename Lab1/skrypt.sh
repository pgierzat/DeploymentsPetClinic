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


az vm open-port --resource-group petclinic-rg --name petclinic-vm --port 22 --priority 1000
az vm open-port --resource-group petclinic-rg --name petclinic-vm --port 80 --priority 1010
az vm open-port --resource-group petclinic-rg --name petclinic-vm --port 9966 --priority 1020
az vm open-port --resource-group petclinic-rg --name petclinic-vm --port 3306 --priority 1030


./wus.sh \
  -c 1 \
  -d $VM_ADDRESS \
  --user azureuser \
  --key-path ~/.ssh/id_rsa

echo "KONIEC $VM_ADDRESS"
