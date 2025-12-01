variable "location" {
  description = "The Azure region to create resources in (e.g., eastus, westeurope)."
  type        = string
  default     = "swedencentral"
}

variable "size" {
  type = string
  default = "Standard_B1ms"
}

variable "resource_group_name" {
  description = "The name of the resource group to create."
  type        = string
  default     = "petclinic-RG"
}

variable "admin_username" {
  description = "The username for the VMs (used for SSH)."
  type        = string
  default     = "azureuser"
}

variable "public_key_path" {
  description = "The local file path to your SSH public key (e.g., ~/.ssh/id_rsa.pub)."
  type        = string
  default     = "~/.ssh/id_rsa.pub"
}