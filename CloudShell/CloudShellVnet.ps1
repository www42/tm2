# --- Azure Cloud Shell in a virtual network ------------------------------------------
#
# Deploys the infrastructure needed to run Azure Cloud Shell isolated in 'vnet-hybrididentity':
#   - subnet 'cloudshellsubnet'  (delegated to Azure Container Instances, service endpoint Microsoft.Storage)
#   - subnet 'relaysubnet'       (private endpoint for Azure Relay)
#   - subnet 'storagesubnet'     (service endpoint Microsoft.Storage)
#   - network profile            (container NIC config in 'cloudshellsubnet')
#   - Azure Relay namespace      (+ private endpoint + private DNS zone privatelink.servicebus.windows.net)
#   - storage account + file share for the Cloud Shell home drive (firewall: only the two subnets above)
#   - role assignments for the Azure Container Instance service principal
#
# Docs
# [Deploy Cloud Shell in a virtual network | Microsoft Learn](https://learn.microsoft.com/en-us/azure/cloud-shell/vnet/deployment)
# [Cloud Shell in an Azure virtual network | Microsoft Learn](https://learn.microsoft.com/en-us/azure/cloud-shell/vnet/overview)
#
# ---- Attention ---------------------------------------------------------------------
# * Region of all resources must be a region supported by Cloud Shell VNet isolation (westeurope is fine).
# * Subnet address prefixes below must be free in the address space of 'vnet-hybrididentity' (10.1.0.0/16).
# * Script is (mostly) idempotent: existing resources are re-used.


# --- Login --------------------------------------------------------------------------
# Login-AzAccount
# Get-AzContext | Format-List Name,Account,Tenant,Subscription


# --- Parameters ---------------------------------------------------------------------
$rgName                = 'rg-hybrididentity'
$location              = 'westeurope'
$vnetName              = 'vnet-hybrididentity'

$containerSubnetName   = 'cloudshellsubnet'
$containerSubnetPrefix = '10.1.10.0/24'
$relaySubnetName       = 'relaysubnet'
$relaySubnetPrefix     = '10.1.11.0/24'
$storageSubnetName     = 'storagesubnet'
$storageSubnetPrefix   = '10.1.12.0/24'

$suffix                = (Get-AzContext).Subscription.Id.Replace('-','').Substring(0,8)   # globally unique names
$networkProfileName    = 'np-cloudshell'
$relayNamespaceName    = "relay-cloudshell-$suffix"
$privateEndpointName   = 'pep-cloudshell-relay'
$privateDnsZoneName    = 'privatelink.servicebus.windows.net'
$storageAccountName    = "stcloudshell$suffix"
$fileShareName         = 'cloudshellshare'
$fileShareQuotaGiB     = 6

$aciAppId              = '6bb8e274-af5d-4df2-98a3-4fd78b4cafd9'   # Azure Container Instance Service (first party app)


# --- Resource providers -------------------------------------------------------------
'Microsoft.ContainerInstance','Microsoft.Relay','Microsoft.Storage','Microsoft.Network' | ForEach-Object {
    Register-AzResourceProvider -ProviderNamespace $_ | Out-Null
}
Get-AzResourceProvider -ProviderNamespace Microsoft.ContainerInstance,Microsoft.Relay | Select-Object ProviderNamespace,RegistrationState -Unique


# --- Subnets ------------------------------------------------------------------------
$vnet = Get-AzVirtualNetwork -Name $vnetName -ResourceGroupName $rgName
$vnet.Subnets | Format-Table Name,AddressPrefix

if (-not ($vnet.Subnets | Where-Object Name -eq $containerSubnetName)) {
    $delegation = New-AzDelegation -Name 'CloudShellDelegation' -ServiceName 'Microsoft.ContainerInstance/containerGroups'
    $vnet | Add-AzVirtualNetworkSubnetConfig -Name $containerSubnetName -AddressPrefix $containerSubnetPrefix `
        -Delegation $delegation -ServiceEndpoint 'Microsoft.Storage' | Out-Null
}
if (-not ($vnet.Subnets | Where-Object Name -eq $relaySubnetName)) {
    $vnet | Add-AzVirtualNetworkSubnetConfig -Name $relaySubnetName -AddressPrefix $relaySubnetPrefix `
        -PrivateEndpointNetworkPoliciesFlag 'Disabled' | Out-Null
}
if (-not ($vnet.Subnets | Where-Object Name -eq $storageSubnetName)) {
    $vnet | Add-AzVirtualNetworkSubnetConfig -Name $storageSubnetName -AddressPrefix $storageSubnetPrefix `
        -ServiceEndpoint 'Microsoft.Storage' | Out-Null
}
$vnet = $vnet | Set-AzVirtualNetwork

$containerSubnet = $vnet.Subnets | Where-Object Name -eq $containerSubnetName
$relaySubnet     = $vnet.Subnets | Where-Object Name -eq $relaySubnetName
$storageSubnet   = $vnet.Subnets | Where-Object Name -eq $storageSubnetName
$vnet.Subnets | Format-Table Name,AddressPrefix,@{n='Delegation';e={$_.Delegations.ServiceName}},@{n='ServiceEndpoints';e={$_.ServiceEndpoints.Service}}


# --- Network profile ----------------------------------------------------------------
$networkProfile = Get-AzNetworkProfile -Name $networkProfileName -ResourceGroupName $rgName -ErrorAction SilentlyContinue
if (-not $networkProfile) {
    $ipConfig = New-AzContainerNicConfigIpConfig -Name 'ipconfig-cloudshell' -Subnet $containerSubnet
    $nicConfig = New-AzContainerNicConfig -Name 'eth-cloudshell' -IpConfiguration $ipConfig
    $networkProfile = New-AzNetworkProfile -Name $networkProfileName -ResourceGroupName $rgName -Location $location `
        -ContainerNetworkInterfaceConfiguration $nicConfig
}


# --- Relay namespace ----------------------------------------------------------------
$relay = Get-AzRelayNamespace -Name $relayNamespaceName -ResourceGroupName $rgName -ErrorAction SilentlyContinue
if (-not $relay) {
    $relay = New-AzRelayNamespace -Name $relayNamespaceName -ResourceGroupName $rgName -Location $location
}


# --- Role assignments for Azure Container Instance service principal ----------------
$aciSp = Get-AzADServicePrincipal -ApplicationId $aciAppId

if (-not (Get-AzRoleAssignment -ObjectId $aciSp.Id -RoleDefinitionName 'Network Contributor' -Scope $networkProfile.Id -ErrorAction SilentlyContinue)) {
    New-AzRoleAssignment -ObjectId $aciSp.Id -RoleDefinitionName 'Network Contributor' -Scope $networkProfile.Id | Out-Null
}
if (-not (Get-AzRoleAssignment -ObjectId $aciSp.Id -RoleDefinitionName 'Contributor' -Scope $relay.Id -ErrorAction SilentlyContinue)) {
    New-AzRoleAssignment -ObjectId $aciSp.Id -RoleDefinitionName 'Contributor' -Scope $relay.Id | Out-Null
}
Get-AzRoleAssignment -ObjectId $aciSp.Id | Format-Table RoleDefinitionName,Scope


# --- Private endpoint for relay namespace -------------------------------------------
$pep = Get-AzPrivateEndpoint -Name $privateEndpointName -ResourceGroupName $rgName -ErrorAction SilentlyContinue
if (-not $pep) {
    $plsConnection = New-AzPrivateLinkServiceConnection -Name "$privateEndpointName-connection" `
        -PrivateLinkServiceId $relay.Id -GroupId 'namespace'
    $pep = New-AzPrivateEndpoint -Name $privateEndpointName -ResourceGroupName $rgName -Location $location `
        -Subnet $relaySubnet -PrivateLinkServiceConnection $plsConnection
}


# --- Private DNS zone for relay -----------------------------------------------------
$zone = Get-AzPrivateDnsZone -Name $privateDnsZoneName -ResourceGroupName $rgName -ErrorAction SilentlyContinue
if (-not $zone) {
    $zone = New-AzPrivateDnsZone -Name $privateDnsZoneName -ResourceGroupName $rgName
}
if (-not (Get-AzPrivateDnsVirtualNetworkLink -ZoneName $privateDnsZoneName -ResourceGroupName $rgName | Where-Object { $_.VirtualNetworkId -eq $vnet.Id })) {
    New-AzPrivateDnsVirtualNetworkLink -Name "link-$vnetName" -ZoneName $privateDnsZoneName -ResourceGroupName $rgName `
        -VirtualNetworkId $vnet.Id | Out-Null
}
if (-not (Get-AzPrivateDnsZoneGroup -PrivateEndpointName $privateEndpointName -ResourceGroupName $rgName -ErrorAction SilentlyContinue)) {
    $zoneConfig = New-AzPrivateDnsZoneConfig -Name $privateDnsZoneName -PrivateDnsZoneId $zone.ResourceId
    New-AzPrivateDnsZoneGroup -Name 'default' -PrivateEndpointName $privateEndpointName -ResourceGroupName $rgName `
        -PrivateDnsZoneConfig $zoneConfig | Out-Null
}
Get-AzPrivateDnsRecordSet -ZoneName $privateDnsZoneName -ResourceGroupName $rgName -RecordType A | Format-Table Name,@{n='IP';e={$_.Records.Ipv4Address}}


# --- Storage account and file share -------------------------------------------------
$storage = Get-AzStorageAccount -Name $storageAccountName -ResourceGroupName $rgName -ErrorAction SilentlyContinue
if (-not $storage) {
    $storage = New-AzStorageAccount -Name $storageAccountName -ResourceGroupName $rgName -Location $location `
        -SkuName 'Standard_LRS' -Kind 'StorageV2' -MinimumTlsVersion 'TLS1_2' -AllowBlobPublicAccess $false
}

# Firewall: allow only the Cloud Shell subnets
Add-AzStorageAccountNetworkRule -ResourceGroupName $rgName -Name $storageAccountName -VirtualNetworkResourceId $containerSubnet.Id | Out-Null
Add-AzStorageAccountNetworkRule -ResourceGroupName $rgName -Name $storageAccountName -VirtualNetworkResourceId $storageSubnet.Id   | Out-Null
Update-AzStorageAccountNetworkRuleSet -ResourceGroupName $rgName -Name $storageAccountName -DefaultAction Deny -Bypass AzureServices | Out-Null

# File share via management plane (works although storage firewall denies public access)
if (-not (Get-AzRmStorageShare -ResourceGroupName $rgName -StorageAccountName $storageAccountName -Name $fileShareName -ErrorAction SilentlyContinue)) {
    New-AzRmStorageShare -ResourceGroupName $rgName -StorageAccountName $storageAccountName -Name $fileShareName -QuotaGiB $fileShareQuotaGiB | Out-Null
}


# --- Summary ------------------------------------------------------------------------
[PSCustomObject]@{
    Subscription    = (Get-AzContext).Subscription.Name
    Region          = $location
    ResourceGroup   = $rgName
    NetworkProfile  = $networkProfileName
    RelayNamespace  = $relayNamespaceName
    StorageAccount  = $storageAccountName
    FileShare       = $fileShareName
} | Format-List


# --- Configure Cloud Shell (portal) -------------------------------------------------
# Cloud Shell can't be bound to a VNet by PowerShell. Do it once per user in the portal:
#   1. Open Cloud Shell (if already configured: Settings > Reset user settings)
#   2. Choose 'Bash' or 'PowerShell' > Getting started: 'Use an existing private virtual network'
#   3. Fill in the values from the summary above (Subscription, Region, Resource group,
#      Network profile, Relay namespace, Storage account, File share)
#   4. Cloud Shell starts with a private IP in 'cloudshellsubnet' - test e.g.
#        Test-Connection 10.1.0.200 -TcpPort 3389      # DC1 in vnet-hybrididentity (PowerShell 7, Linux)
#        nc -zv 10.1.0.200 3389                        # same in Bash
#      (Test-NetConnection is Windows-only and not available in Cloud Shell)


# --- Cleanup ------------------------------------------------------------------------
# Remove-AzStorageAccount  -Name $storageAccountName  -ResourceGroupName $rgName -Force
# Remove-AzPrivateEndpoint -Name $privateEndpointName -ResourceGroupName $rgName -Force
# Remove-AzRelayNamespace  -Name $relayNamespaceName  -ResourceGroupName $rgName
# Remove-AzNetworkProfile  -Name $networkProfileName  -ResourceGroupName $rgName -Force
# $vnet = Get-AzVirtualNetwork -Name $vnetName -ResourceGroupName $rgName
# $containerSubnetName,$relaySubnetName,$storageSubnetName | % { $vnet | Remove-AzVirtualNetworkSubnetConfig -Name $_ | Out-Null }
# $vnet | Set-AzVirtualNetwork
