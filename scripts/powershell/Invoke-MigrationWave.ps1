<#
.SYNOPSIS
  Drive an Azure Migrate (Azure Catalyst) agentless VMware wave from a CSV:
  Replicate -> Status -> Test -> CleanupTest -> Migrate -> Complete.

.DESCRIPTION
  CSV columns: Name,TargetVMName,TargetVMSize,DiskType,LicenseType
    Name          = VM display name as discovered by the appliance
    DiskType      = Standard_LRS | StandardSSD_LRS | Premium_LRS
    LicenseType   = WindowsServer (Azure Hybrid Benefit) | NoLicenseType

.NOTES
  Requires Az.Migrate (Install-Module Az.Migrate). Run Connect-AzAccount and Set-AzContext first.
  Initialize-AzMigrateReplicationInfrastructure only needs to run once per project/region.

.EXAMPLE
  .\Invoke-MigrationWave.ps1 -Action Replicate -Csv .\wave1.csv -ProjectName mig-proj -ProjectRG rg-migrate -TargetRG rg-prod-app -TargetVNetId <vnetResourceId> -TargetSubnet snet-app -TargetRegion eastus
  .\Invoke-MigrationWave.ps1 -Action Status   -Csv .\wave1.csv -ProjectName mig-proj -ProjectRG rg-migrate
  .\Invoke-MigrationWave.ps1 -Action Test     -Csv .\wave1.csv -ProjectName mig-proj -ProjectRG rg-migrate -TestVNetId <testVnetResourceId>
  .\Invoke-MigrationWave.ps1 -Action Migrate  -Csv .\wave1.csv -ProjectName mig-proj -ProjectRG rg-migrate
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [ValidateSet('Init','Replicate','Status','Test','CleanupTest','Migrate','Complete')] [string] $Action,
    [Parameter(Mandatory)] [string] $Csv,
    [Parameter(Mandatory)] [string] $ProjectName,
    [Parameter(Mandatory)] [string] $ProjectRG,
    [string] $TargetRG,
    [string] $TargetVNetId,
    [string] $TargetSubnet,
    [string] $TargetRegion,
    [string] $TestVNetId
)
$ErrorActionPreference = 'Stop'
$rows = Import-Csv $Csv

function Get-Rep($name) {
    Get-AzMigrateServerReplication -ProjectName $ProjectName -ResourceGroupName $ProjectRG -MachineName $name
}

switch ($Action) {
    'Init' {
        Initialize-AzMigrateReplicationInfrastructure -ResourceGroupName $ProjectRG -ProjectName $ProjectName -Scenario agentlessVMware -TargetRegion $TargetRegion
    }
    'Replicate' {
        foreach ($r in $rows) {
            $src = Get-AzMigrateDiscoveredServer -ProjectName $ProjectName -ResourceGroupName $ProjectRG -DisplayName $r.Name
            if (-not $src) { Write-Warning "$($r.Name): not found in discovery"; continue }
            if ($src.Count -gt 1) { Write-Warning "$($r.Name): more than one match, skipping"; continue }
            $params = @{
                InputObject           = $src
                TargetResourceGroupId = (Get-AzResourceGroup -Name $TargetRG).ResourceId
                TargetNetworkId       = $TargetVNetId
                TargetSubnetName      = $TargetSubnet
                TargetVMName          = $r.TargetVMName
                TargetVMSize          = $r.TargetVMSize
                DiskType              = $r.DiskType
                LicenseType           = $r.LicenseType
                OSDiskID              = $src.Disk[0].Uuid
            }
            if ($PSCmdlet.ShouldProcess($r.Name, 'Start replication')) {
                $job = New-AzMigrateServerReplication @params
                Write-Host "$($r.Name): replication job $($job.Name) started" -ForegroundColor Green
            }
        }
    }
    'Status' {
        $rows | ForEach-Object {
            $rep = Get-Rep $_.Name
            [pscustomobject]@{
                Server        = $_.Name
                State         = $rep.MigrationState
                StateDetail   = $rep.MigrationStateDescription
                Health        = $rep.ReplicationHealth
                LastSync      = $rep.ProviderSpecificDetail.LastRecoveryPointReceived
                TestMigration = $rep.TestMigrateState
                AllowedOps    = ($rep.AllowedOperation -join ',')
            }
        } | Format-Table -AutoSize
    }
    'Test' {
        foreach ($r in $rows) {
            $rep = Get-Rep $r.Name
            if ($PSCmdlet.ShouldProcess($r.Name, 'Test migration into isolated VNet')) {
                Start-AzMigrateTestMigration -InputObject $rep -TestNetworkID $TestVNetId | Out-Null
                Write-Host "$($r.Name): test migration started"
            }
        }
    }
    'CleanupTest' {
        foreach ($r in $rows) {
            Start-AzMigrateTestMigrationCleanup -InputObject (Get-Rep $r.Name) | Out-Null
            Write-Host "$($r.Name): test cleanup started"
        }
    }
    'Migrate' {
        foreach ($r in $rows) {
            $rep = Get-Rep $r.Name
            if ($rep.TestMigrateState -notmatch 'Succeeded|Cleanup') {
                Write-Warning "$($r.Name): no successful test migration recorded. Skipping (run Test first)."
                continue
            }
            if ($PSCmdlet.ShouldProcess($r.Name, 'Final migration (source will be shut down)')) {
                Start-AzMigrateServerMigration -InputObject $rep -TurnOffSourceServer | Out-Null
                Write-Host "$($r.Name): migration started, source will shut down" -ForegroundColor Yellow
            }
        }
    }
    'Complete' {
        foreach ($r in $rows) {
            if ($PSCmdlet.ShouldProcess($r.Name, 'Complete migration (stop replication)')) {
                Remove-AzMigrateServerReplication -InputObject (Get-Rep $r.Name) | Out-Null
                Write-Host "$($r.Name): replication removed"
            }
        }
    }
}
