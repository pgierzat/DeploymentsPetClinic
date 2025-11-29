terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
      version = "~> 3.0"
    }
  }
}

provider "azurerm" {
    features {}
}

resource "azurerm_resource_group" "rg" {
    name    = "petclinic-RG"
    location = "francecentral"
}

resource "azurerm_virtual_network" "vnet" {
    name    = "petclinic-Vnet"
    address_space = ["10.0.0.0/16"]
    location = azurerm_resource_group.rg.location
    resource_group_name = azurerm_resource_group.rg.name
}


resource "azurerm_subnet" "subnet" {
    name = "petclinic-subnet"
    resource_group_name = azurerm_resource_group.rg.name
    virtual_network_name = azurerm_virtual_network.vnet.name
    address_prefixes = ["10.0.1.0/24"]
}

resource "azurerm_public_ip" "frontend_pip" {
    name = "petclinic-frontend"
    location = azurerm_resource_group.rg.location
    resource_group_name = azurerm_resource_group.rg.name
    allocation_method = "Static"
    sku = "Standard"
}


# NSG

resource "azurerm_network_security_group" "frontend_nsg" {
    name = "frontend-nsg"
    location = azurerm_resource_group.rg.location
    resource_group_name = azurerm_resource_group.rg.name
}

resource "azurerm_network_security_rule" "frontend_ssh" {
    name = "Allow-SSH-Internet"
    priority = 100
    direction = "Inbound"
    access = "Allow"
    protocol = "Tcp"
    source_port_range = "*"
    destination_port_range = "22"
    source_address_prefix = "*"
    destination_address_prefix = "*"
    resource_group_name = azurerm_resource_group.rg.name
    network_security_group_name = azurerm_network_security_group.frontend_nsg.name
}

resource "azurerm_network_security_rule" "frontend_http" {
    name = "Allow-HTTP-Internet"
    priority = 110
    direction = "Inbound"
    access = "Allow"
    protocol = "Tcp"
    source_port_range = "*"
    destination_port_range = "80"
    source_address_prefix = "*"
    destination_address_prefix = "*"
    resource_group_name = azurerm_resource_group.rg.name
    network_security_group_name = azurerm_network_security_group.frontend_nsg.name
}

resource "azurerm_network_security_group" "backend_nsg" {
    name = "backend-nsg"
    location = azurerm_resource_group.rg.location
    resource_group_name = azurerm_resource_group.rg.name
}

resource "azurerm_network_security_rule" "backend_frontend" {
    name = "Allow-App-from-Frontend"
    priority = 100
    direction = "Inbound"
    access = "Allow"
    protocol = "Tcp"
    source_port_range = "*"
    destination_port_range = "8080"

    source_address_prefix = "10.0.1.0/24"
    destination_address_prefix = "*"
    resource_group_name = azurerm_resource_group.rg.name
    network_security_group_name = azurerm_network_security_group.backend_nsg.name
}


resource "azurerm_network_security_group" "db_nsg" {
  name = "database-nsg"
  location = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
}


resource "azurerm_network_security_rule" "db_backend" {
    name = "Allow-db-from-backend"
    priority = 100
    direction = "Inbound"
    access = "Allow"
    protocol = "Tcp"
    source_port_range = "*"
    destination_port_range = "3306"

    source_address_prefix = "10.0.1.0/24"
    destination_address_prefix = "*"
    resource_group_name = azurerm_resource_group.rg.name
    network_security_group_name = azurerm_network_security_group.db_nsg.name
}


# VM's

locals {
    backend_ip = azurerm_network_interface.backend_nic.private_ip_address
    database_ip = azurerm_network_interface.db_nic.private_ip_address
}

resource "azurerm_network_interface" "frontend_nic" {
    name = "frontend-nic"
    location = azurerm_resource_group.rg.location
    resource_group_name = azurerm_resource_group.rg.name

    ip_configuration {
        name = "ipconfig1"
        subnet_id = azurerm_subnet.subnet.id
        private_ip_address_allocation = "Dynamic"
        public_ip_address_id = azurerm_public_ip.frontend_pip.id
    }
}

resource "azurerm_network_interface_security_group_association" "frontend_nsg_assoc" {
  network_interface_id      = azurerm_network_interface.frontend_nic.id
  network_security_group_id = azurerm_network_security_group.frontend_nsg.id
}



resource "azurerm_linux_virtual_machine" "frontend_vm" {
    name = "frontend-vm"
    resource_group_name = azurerm_resource_group.rg.name
    location = azurerm_resource_group.rg.location
    size = "Standard_B1s"
    admin_username = var.admin_username
    network_interface_ids = [azurerm_network_interface.frontend_nic.id]

    admin_ssh_key {
      username = var.admin_username
      public_key = file(var.public_key_path)
    }

    os_disk {
      caching = "ReadWrite"
      storage_account_type = "Standard_LRS"
    }
    source_image_reference {
      publisher = "Canonical"
      offer = "UbuntuServer"
      sku = "18.04-LTS"
      version = "latest"
    }
}

resource "azurerm_network_interface" "backend_nic" {
    name = "backend-nic"
    location = azurerm_resource_group.rg.location
    resource_group_name = azurerm_resource_group.rg.name
    ip_configuration {
      name = "ipconfig1"
      subnet_id = azurerm_subnet.subnet.id
      private_ip_address_allocation = "Dynamic"
    }
}

resource "azurerm_network_interface_security_group_association" "backend_nsg_assoc" {
  network_interface_id      = azurerm_network_interface.backend_nic.id
  network_security_group_id = azurerm_network_security_group.backend_nsg.id
}



resource "azurerm_linux_virtual_machine" "backend_vm" {
    name = "backend-vm"
    resource_group_name = azurerm_resource_group.rg.name
    location =  azurerm_resource_group.rg.location
    size = "Standard_B1s"
    admin_username = var.admin_username
    network_interface_ids = [azurerm_network_interface.backend_nic.id]

    admin_ssh_key {
      username = var.admin_username
      public_key = file(var.public_key_path)
    }

    os_disk {
        caching = "ReadWrite"
        storage_account_type = "Standard_LRS"
    }

    source_image_reference {
      publisher = "Canonical"
      offer = "UbuntuServer"
      sku = "18.04-LTS"
      version = "latest"
    }
}

resource "azurerm_network_interface" "db_nic" {
    name = "db-nic"
    resource_group_name = azurerm_resource_group.rg.name
    location = azurerm_resource_group.rg.location
    ip_configuration {
      name = "ipconfig1"
      subnet_id = azurerm_subnet.subnet.id
      private_ip_address_allocation = "Dynamic"
    }
}

resource "azurerm_network_interface_security_group_association" "db_nsg_assoc" {
  network_interface_id      = azurerm_network_interface.db_nic.id
  network_security_group_id = azurerm_network_security_group.db_nsg.id
}



resource "azurerm_linux_virtual_machine" "database_vm" {
    name = "database-vm"
    resource_group_name = azurerm_resource_group.rg.name
    location = azurerm_resource_group.rg.location
    size = "Standard_B1s"
    admin_username = var.admin_username
    network_interface_ids = [azurerm_network_interface.db_nic.id]

    admin_ssh_key {
      username = var.admin_username
      public_key = file(var.public_key_path)
    }

    os_disk {
      caching = "ReadWrite"
      storage_account_type = "Standard_LRS"
    }

    source_image_reference {
      publisher = "Canonical"
      offer = "UbuntuServer"
      sku = "18.04-LTS"
      version = "latest"
    }
}

output "frontend_public_ip" {
  description = "The public IP address of the Frontend VM"
  value       = azurerm_public_ip.frontend_pip.ip_address
}

# Display the private IP of the backend VM
output "backend_private_ip" {
  description = "The private IP address of the Backend VM"
  value       = azurerm_network_interface.backend_nic.private_ip_address
}

# Display the private IP of the database VM
output "database_private_ip" {
  description = "The private IP address of the Database VM"
  value       = azurerm_network_interface.db_nic.private_ip_address
}