# Cutover runbook (per wave)

| Field | Value |
|---|---|
| Wave / window | |
| Go / no-go owner | |
| Rollback trigger time | e.g. 02:00 if smoke tests are not green |

## T-1 day
- [ ] Replication healthy, last sync < 1 h, test migration signed off
- [ ] Backups of source servers verified
- [ ] DNS TTLs lowered for records that will change
- [ ] Users notified

## Cutover
| # | Time | Step | Owner | Done |
|---|---|---|---|---|
| 1 | | Stop app services on source (writes stopped) | App | ☐ |
| 2 | | Migrate with "shut down source" | Infra | ☐ |
| 3 | | VM boots; check VM agent and IP | Infra | ☐ |
| 4 | | Update DNS / config strings / firewall rules | Infra | ☐ |
| 5 | | Smoke tests | App | ☐ |
| 6 | | Go / no-go | Owner | ☐ |
| 7 | | Complete migration, enable backup, monitoring, tags | Infra | ☐ |

## Rollback
Shut down the Azure VM → power on the source → revert DNS → confirm the app works → record why.
