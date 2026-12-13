# Server Health Check (PowerShell)

> **New to this?** Read the [step-by-step PDF guide](Server-Health-Check-PowerShell-Guide.pdf). It is written for beginners.

Read-only health check for Windows servers. It writes one HTML report covering uptime, pending reboot, CPU, memory, disks, automatic services that are not running, and recent System log errors.

## Why this exists
Daily server checks are repetitive. This script gives a quick, consistent report you can run by hand or schedule, without changing anything on the servers.

## Safe by design
- Read-only: it only queries CIM/WMI and the event log.
- No passwords, tokens or keys. It runs as the account you start it with.
- Reports are written to a local `reports/` folder, which is git-ignored.

## Requirements
- Windows PowerShell 5.1 or PowerShell 7 on Windows
- Rights to query the target servers remotely (for example, a member of Remote Management Users or an administrator)

## Usage
```powershell
# Local machine
.\Get-ServerHealth.ps1

# Several servers, warn when a disk has less than 20% free
.\Get-ServerHealth.ps1 -ComputerName SRV01,SRV02 -DiskWarnPercent 20
```

## Output
`reports\ServerHealth-<date>-<time>.html`: one card per server with OS, uptime, CPU, memory, a disk table (OK/WARN), stopped automatic services and the top event-log error sources. Sample output is not committed because it would contain real server names.

## Notes
- Pending-reboot detection works on the local machine only.
- The ignored-services list in the script covers common services that stop by design. Adjust it for your environment.

## License
MIT
