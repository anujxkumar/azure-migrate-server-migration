# Migration landing zone: production spoke + ISOLATED test VNet (same address space, no peering),
# Recovery Services vault with a VM backup policy, Log Analytics workspace.

variable "subscription_id" {
  type = string
}
variable "location" {
  type    = string
  default = "eastus"
}
variable "spoke_prefix" {
  type    = string
  default = "10.1.0.0/16"
}
variable "subnets" {
  type = map(string)
  default = {
    web  = "10.1.1.0/24"
    app  = "10.1.2.0/24"
    data = "10.1.3.0/24"
  }
}
variable "dns_servers" {
  type        = list(string)
  default     = []
  description = "Azure DC / DNS IPs in the hub; empty = Azure DNS."
}

resource "azurerm_resource_group" "prod" {
  name     = "rg-migration-prod"
  location = var.location
}

resource "azurerm_resource_group" "test" {
  name     = "rg-migration-test"
  location = var.location
}

resource "azurerm_resource_group" "shared" {
  name     = "rg-migration-shared"
  location = var.location
}

# ---- Production spoke (peer to the hub separately) ----
resource "azurerm_virtual_network" "prod" {
  name                = "vnet-spoke-migrated"
  location            = var.location
  resource_group_name = azurerm_resource_group.prod.name
  address_space       = [var.spoke_prefix]
  dns_servers         = var.dns_servers
}

resource "azurerm_subnet" "prod" {
  for_each             = var.subnets
  name                 = format("snet-%s", each.key)
  resource_group_name  = azurerm_resource_group.prod.name
  virtual_network_name = azurerm_virtual_network.prod.name
  address_prefixes     = [each.value]
}

resource "azurerm_network_security_group" "prod" {
  for_each            = var.subnets
  name                = format("nsg-%s", each.key)
  location            = var.location
  resource_group_name = azurerm_resource_group.prod.name
}

resource "azurerm_subnet_network_security_group_association" "prod" {
  for_each                  = var.subnets
  subnet_id                 = azurerm_subnet.prod[each.key].id
  network_security_group_id = azurerm_network_security_group.prod[each.key].id
}

# ---- Isolated test VNet: same ranges, NO peering, NO gateway ----
resource "azurerm_virtual_network" "test" {
  name                = "vnet-migration-test-isolated"
  location            = var.location
  resource_group_name = azurerm_resource_group.test.name
  address_space       = [var.spoke_prefix]
  tags = {
    purpose = "azure-migrate-test-migration"
    warning = "do-not-peer"
  }
}

resource "azurerm_subnet" "test" {
  for_each             = var.subnets
  name                 = format("snet-%s", each.key)
  resource_group_name  = azurerm_resource_group.test.name
  virtual_network_name = azurerm_virtual_network.test.name
  address_prefixes     = [each.value]
}

resource "azurerm_subnet" "test_bastion" {
  name                 = "AzureBastionSubnet"
  resource_group_name  = azurerm_resource_group.test.name
  virtual_network_name = azurerm_virtual_network.test.name
  address_prefixes     = [cidrsubnet(var.spoke_prefix, 10, 1020)] # a /26 at the end of the /16
}

# ---- Backup and monitoring ----
resource "azurerm_recovery_services_vault" "rsv" {
  name                = "rsv-migrated-vms"
  location            = var.location
  resource_group_name = azurerm_resource_group.shared.name
  sku                 = "Standard"
  soft_delete_enabled = true
}

resource "azurerm_backup_policy_vm" "daily" {
  name                = "pol-daily-30d"
  resource_group_name = azurerm_resource_group.shared.name
  recovery_vault_name = azurerm_recovery_services_vault.rsv.name
  timezone            = "UTC"

  backup {
    frequency = "Daily"
    time      = "22:00"
  }

  retention_daily {
    count = 30
  }

  retention_weekly {
    count    = 12
    weekdays = ["Sunday"]
  }
}

resource "azurerm_log_analytics_workspace" "law" {
  name                = "law-migrated-vms"
  location            = var.location
  resource_group_name = azurerm_resource_group.shared.name
  sku                 = "PerGB2018"
  retention_in_days   = 90
}

output "prod_vnet_id" {
  value = azurerm_virtual_network.prod.id
}

output "test_vnet_id" {
  value       = azurerm_virtual_network.test.id
  description = "Use as -TestVNetId for test migrations."
}

output "vault_name" {
  value = azurerm_recovery_services_vault.rsv.name
}
