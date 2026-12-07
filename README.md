# On-premises servers to Azure with Azure Migrate (Azure Catalyst)

> **Use this when:** you are moving Windows/Linux servers from VMware, Hyper-V or physical hosts to Azure VMs as a lift-and-shift ("rehost"), with replication, test migrations and a controlled cutover.
> **Platforms:** Azure Migrate, renamed **Azure Catalyst** in November 2026 (the portal and docs may show either name), Azure VMs, Recovery Services, VPN/ExpressRoute  ·  **Effort:** 2–6 weeks depending on server count  ·  **Risk:** Medium–High

| What | Path |
|---|---|
| Replication / test / migrate from a CSV (Az.Migrate) | [`scripts/powershell/Invoke-MigrationWave.ps1`](scripts/powershell/Invoke-MigrationWave.ps1) |
| Pre-migration server checks (run on each source server) | [`scripts/powershell/Test-MigrationReadiness.ps1`](scripts/powershell/Test-MigrationReadiness.ps1) |
| Post-migration checks and backup enable (Azure CLI) | [`scripts/cli/post-migration.sh`](scripts/cli/post-migration.sh) |
| Landing zone: prod + isolated test VNets, backup, monitoring (Terraform) | [`terraform/`](terraform/) |
| Wave plan and cutover runbook templates | [`docs/wave-plan.md`](docs/wave-plan.md), [`docs/cutover-runbook.md`](docs/cutover-runbook.md) |

---

## 1. Overview & scope

~~~mermaid
flowchart LR
  subgraph OnPrem["On-premises"]
    VM1["VMware / Hyper-V / physical servers"]
    APP["Azure Migrate appliance<br/>(discovery + agentless replication)"]
  end
  subgraph Azure["Azure"]
    PROJ["Azure Migrate (Catalyst) project<br/>assessments, replication"]
    TEST["Isolated test VNet"]
    PROD["Production spoke VNet"]
  end
  VM1 --> APP
  APP -->|"HTTPS 443 / private endpoints"| PROJ
  PROJ -->|"test migration"| TEST
  PROJ -->|"final migration"| PROD
  OnPrem <-->|"S2S VPN / ExpressRoute"| PROD
~~~

**Phases:** Discover → Assess → Plan waves → Build landing zone → Replicate → Test migrate → Cut over → Optimise and decommission.

**In scope:** discovery appliance, dependency analysis, Azure VM assessments, landing zone, agentless (VMware) / Hyper-V / agent-based (physical) replication, test migrations, cutover, post-migration hardening.
**Out of scope:** PaaS modernisation (App Service, Azure SQL). When the database must change platform, use Azure Database Migration Service instead.

---

## 2. Review / discovery

### 2.1 Deploy the appliance
1. Create the project: portal → **Azure Migrate / Azure Catalyst** → Create project (choose the geography where the metadata will live).
2. Generate the project key and download the appliance (OVA for VMware, VHD for Hyper-V, or the PowerShell installer for physical servers).
3. Appliance requirements: 4 vCPU / 16 GB RAM / 80 GB disk (check current docs), outbound HTTPS to Azure URLs (or private endpoints), and credentials:
   - **vCenter** read-only account (plus the agentless replication privileges if you migrate through it)
   - **Guest credentials** (domain/local admin for Windows, root/sudo for Linux) for software inventory, SQL discovery and dependency analysis
4. Let discovery run for at least **7 days**, ideally 30, before performance-based assessments.

### 2.2 What to capture
| Data | Source | Used for |
|---|---|---|
| CPU/RAM/disk utilisation (95th percentile) | Appliance performance data | Right-sizing |
| OS versions | Inventory | Support status (e.g. 2012 R2 needs ESU or upgrade) |
| Dependencies (agentless) | Dependency analysis | Wave grouping: servers that talk to each other move together |
| Installed software, SQL instances, web apps | Inventory | Licensing, modernisation candidates |
| Business owner, RTO, change windows | Workshops | Wave plan and cutover windows |

### 2.3 Questions for the client
1. Which servers must keep their IP addresses? (Hard-coded IPs, licence-bound IPs, firewall allow-lists.)
2. Domain controllers: build **new DCs in Azure** rather than replicating DCs.
3. Licensing: Windows Server and SQL **Software Assurance** for Azure Hybrid Benefit?
4. Acceptable downtime per application during cutover.
5. Backup and DR expectations in Azure (Azure Backup, Site Recovery to a second region).

---

## 3. Planning

### 3.1 Assessment
1. Create an **Azure VM assessment**: target region, **performance-based** sizing, comfort factor 1.3, reserved instances or savings plan if committed, Azure Hybrid Benefit on.
2. Review **readiness**: Ready / Ready with conditions (e.g. unsupported OS, disk > 32 TB) / Not ready.
3. Export the cost report for the business case.

### 3.2 Landing zone (build before replication)
| Component | Decision |
|---|---|
| Connectivity | S2S VPN or ExpressRoute from on-prem to a hub (see [azure-s2s-vpn-gateway](https://github.com/kumarxanuj/azure-s2s-vpn-gateway)) |
| Production spoke | Subnets per tier (web/app/data), NSGs, route to the hub firewall |
| **Isolated test VNet** | **Same address space as production, no peering, no gateway**. Test VMs boot with production IPs without clashing |
| DNS | Azure DCs/DNS in the hub, or private resolver; DHCP options on the VNet |
| Backup | Recovery Services vault + policy, applied right after cutover |
| Monitoring | Log Analytics + Azure Monitor Agent + VM insights |
| Governance | Tags (owner, app, wave), Azure Policy (allowed SKUs/regions), RBAC |

Terraform for this landing zone: [`terraform/`](terraform/).

### 3.3 Wave planning
Group servers by **dependency** and **business owner**, then order the waves: pilot (low-risk, 2–3 servers) → non-production → production apps → complex/clustered last. Template: [`docs/wave-plan.md`](docs/wave-plan.md).

### 3.4 Method per source
| Source | Method | Notes |
|---|---|---|
| VMware vSphere | **Agentless** (appliance, CBT snapshots) | Recommended; no agent in the guest |
| Hyper-V | Agentless (provider + Recovery Services agent on hosts) | Install on every host/cluster node |
| Physical / other clouds / unsupported VMware | **Agent-based** (replication appliance + Mobility service per server) | Also the fallback when host-level requirements aren't met |

---

## 4. Deployment / configuration

### Phase 1: Landing zone
1. Apply the Terraform in [`terraform/`](terraform/) (or build it by hand): prod spoke, isolated test VNet, vault, workspace.

### Phase 2: Replication
2. Portal: project → **Server replication** → **Start replication** → servers or VMs → target Azure VM → pick an assessment (or from inventory) → discovery method = your appliance → **Agentless**.
3. Per server: target RG, VNet/subnet, VM size (from the assessment), disk type, availability zone, **Trusted Launch** where eligible, Azure Hybrid Benefit.
4. Or script it per wave from a CSV: [`Invoke-MigrationWave.ps1 -Action Replicate`](scripts/powershell/Invoke-MigrationWave.ps1).
5. Wait for **Initial replication** to finish and the status to become **Delta sync**. Large disks can take days, so start early. Replicate at most 10 servers per portal selection.

### Phase 3: Test migration (every server, at least once)
6. **Test migration** into the isolated test VNet. The source keeps running and delta replication continues.
7. Application owners validate: boot, services, app login, data. Use a test DC (or a DC restored from backup) inside the test VNet if the app needs AD.
8. **Clean up test migration** after sign-off (test VMs cost money and block a new test).

### Phase 4: Cutover (per wave, in the change window)
9. Run the source readiness checks ([`Test-MigrationReadiness.ps1`](scripts/powershell/Test-MigrationReadiness.ps1)), confirm backups, and notify users.
10. Stop the application services on the source (for databases, stop writes).
11. **Migrate** with "shut down virtual machines" selected (planned migration, no data loss): a final delta sync, then the Azure VM is created.
12. Post-boot: IP/DNS updates, firewall rules, app config strings, licence re-activation if needed.
13. Smoke tests with the app owner, then go / no-go.
14. **Complete migration** (stops replication and cleans up), enable **Azure Backup**, install monitoring, and tag the VM. Script: [`post-migration.sh`](scripts/cli/post-migration.sh).

### Phase 5: Optimise and decommission
15. After 2–4 weeks of metrics, right-size VMs, apply reservations/savings plans, and shut down then retire the source VMs (keep them powered off for an agreed period first).

---

## 5. Validation & testing
| # | Check | Expected |
|---|---|---|
| 1 | Replication health | Healthy, Delta sync, last sync < 1 h |
| 2 | Test migration | VM boots, RDP/SSH via Bastion, app works in the test VNet |
| 3 | Post-cutover VM agent | Azure VM agent Ready; extensions installed |
| 4 | Network | Correct IP, DNS resolution both ways, on-prem reachability |
| 5 | Backup | First backup job succeeded |
| 6 | Monitoring | Heartbeat in Log Analytics |
| 7 | Licensing | Windows activated (KMS `azkms.core.windows.net`), Azure Hybrid Benefit flag set |

---

## 6. Rollback
- **Before Migrate:** nothing changes on-prem; stop replication.
- **After Migrate (source shut down):** if go/no-go fails, shut down the Azure VM and **power on the on-prem source** (it is untouched). Re-point DNS back. Changes made in Azure after cutover are lost unless you copy them back. Agree that in the runbook.
- Keep source VMs powered off (not deleted) until the decommission date.

---

## 7. Common pitfalls (from Microsoft documentation)
| # | Pitfall | Effect | Prevention |
|---|---|---|---|
| P1 | Test VNet peered to production | IP conflicts, duplicate servers in AD/DNS | Isolated test VNet, no peering, no gateway |
| P2 | Replicating domain controllers | USN rollback / AD issues | Build new DCs in Azure and promote them |
| P3 | Assessing with < 7 days of data | Wrong sizing | Collect 7–30 days before performance-based sizing |
| P4 | Ignoring "Ready with conditions" | Boot failures in Azure | Fix each condition first (unsupported OS, disk size, boot type) |
| P5 | Forgetting the static IP vs Azure DHCP difference | App breaks after cutover | Set the Azure NIC IP statically in Azure; keep the guest on DHCP |
| P6 | No cleanup after test migration | Cost; new test blocked | Clean up immediately after sign-off |
| P7 | VMDK names with non-ASCII characters (agentless VMware) | Replication fails | Rename before replicating |
| P8 | Appliance can't reach Azure URLs through a proxy | Discovery/replication stalls | Allow-list the documented URLs or use private endpoints |

## 8. Lessons learned (apply on every engagement)
1. Start discovery **before** the SOW is final; real data changes the server count and sizing.
2. Dependency analysis is the input to waves, not an extra.
3. Every server gets a test migration and an app-owner sign-off, with no exceptions.
4. The cutover runbook names a go/no-go owner and a rollback trigger time.

## 9. Handover
Assessment and cost report, wave plan with status, per-server cutover records, backup and monitoring confirmation, decommission schedule.

## References
Microsoft Learn: *What is Azure Catalyst (formerly Azure Migrate)?*, *Migrate VMware VMs to Azure (agentless)* (portal and PowerShell), *Migrate Hyper-V VMs*, *Migrate physical servers*, *Test migrate replicating virtual machines*, *Azure VM assessments*.
