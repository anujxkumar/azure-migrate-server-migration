# Wave plan template

| Wave | Window | Servers | Apps | Dependencies resolved? | Test migration signed off | Cutover owner | Status |
|---|---|---|---|---|---|---|---|
| 0 – Pilot | Week 3, Sat 20:00 | FS-TEST01, WEB-TEST01 | Test apps | Yes | ☐ | | |
| 1 – Non-prod | Week 4 | 6 servers | Dev/UAT | Yes | ☐ | | |
| 2 – Prod app A | Week 5 | APP01, SQL01, WEB01 | App A | APP01↔SQL01 same wave | ☐ | | |
| 3 – File & print | Week 6 | FS01, PRN01 | Shares, printing | DFS paths updated | ☐ | | |

## Grouping rules
1. Servers with heavy mutual dependencies move in the **same** wave.
2. A wave should fit in one change window, including smoke tests and the rollback buffer.
3. No production wave before the pilot wave has fully closed.
4. Domain controllers are **not** in any wave: new Azure DCs are built in the landing-zone phase.
