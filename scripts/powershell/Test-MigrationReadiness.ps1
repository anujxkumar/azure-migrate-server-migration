<#
.SYNOPSIS
  Run on each Windows source server before replication and before cutover.
  Checks OS support, boot mode, disk sizes, static IP use, pending reboots, and services/accounts
  that will need attention in Azure. Writes a JSON report next to the script.

.EXAMPLE
  .\Test-MigrationReadiness.ps1
#>
$os   = Get-CimInstance Win32_OperatingSystem
$nics = Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled = True'
$fw   = (Get-ComputerInfo -Property BiosFirmwareType).BiosFirmwareType

$checks = [ordered]@{
    Server              = $env:COMPUTERNAME
    OS                  = $os.Caption
    Build               = $os.BuildNumber
    OsSupported         = [int]$os.BuildNumber -ge 9600   # 2012 R2+ ; 2012 R2 needs ESU or upgrade
    BootMode            = $fw                             # UEFI -> Gen2 / Trusted Launch candidates
    StaticIp            = [bool]($nics | Where-Object { -not $_.DHCPEnabled })
    IpAddresses         = ($nics.IPAddress -join ', ')
    DisksOver4TB        = [bool](Get-Disk | Where-Object { $_.Size -gt 4TB })
    PendingReboot       = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
    IsDomainController  = (Get-CimInstance Win32_ComputerSystem).DomainRole -ge 4
    SqlInstalled        = [bool](Get-Service -Name 'MSSQL*' -ErrorAction SilentlyContinue)
    ServicesOnDomainAcc = @(Get-CimInstance Win32_Service | Where-Object { $_.StartName -match '\\' -and $_.StartName -notmatch '^NT ' } |
                            Select-Object -ExpandProperty Name)
    FreeSpaceCGB        = [math]::Round((Get-PSDrive C).Free / 1GB, 1)
}

$report = [pscustomobject]$checks
$report | Format-List
if ($report.IsDomainController) { Write-Warning 'Domain controller: build a new DC in Azure instead of migrating this one.' }
if ($report.StaticIp)           { Write-Warning 'Static IP in the guest: set the IP on the Azure NIC and switch the guest to DHCP after migration.' }
if ($report.PendingReboot)      { Write-Warning 'Pending reboot: reboot before replication or cutover.' }
if (-not $report.OsSupported)   { Write-Warning 'OS older than 2012 R2: upgrade before migration.' }

$out = Join-Path $PSScriptRoot ("readiness-" + $env:COMPUTERNAME + ".json")
$report | ConvertTo-Json -Depth 3 | Set-Content $out
"Report written to $out"
