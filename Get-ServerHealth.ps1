<#
.SYNOPSIS
    Read-only health check for one or more Windows servers. Writes an HTML report.
.DESCRIPTION
    Checks uptime, pending reboot, CPU load, memory, fixed disks, automatic services
    that are not running, and recent System log errors. Nothing is changed on the servers.
    Uses the account you run it with. No passwords or keys are stored or required.
.EXAMPLE
    .\Get-ServerHealth.ps1
.EXAMPLE
    .\Get-ServerHealth.ps1 -ComputerName SRV01,SRV02 -OutputPath .\reports -DiskWarnPercent 20
#>
[CmdletBinding()]
param(
    [string[]]$ComputerName = $env:COMPUTERNAME,
    [string]$OutputPath = (Join-Path $PSScriptRoot 'reports'),
    [int]$DiskWarnPercent = 15,
    [int]$MemoryWarnPercent = 90,
    [int]$EventHours = 24
)

$ErrorActionPreference = 'Stop'

function Get-ServerReport {
    param([string]$Computer)

    $result = [ordered]@{ Computer = $Computer; Reachable = $true; Error = $null }
    try {
        $isLocal = $Computer -in @($env:COMPUTERNAME, 'localhost', '.')
        $cim = if ($isLocal) { $null } else { New-CimSession -ComputerName $Computer -ErrorAction Stop }
        $cimArgs = if ($cim) { @{ CimSession = $cim } } else { @{} }

        $os = Get-CimInstance Win32_OperatingSystem @cimArgs
        $result.OS = $os.Caption
        $result.UptimeDays = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalDays, 1)

        $total = [double]$os.TotalVisibleMemorySize
        $free = [double]$os.FreePhysicalMemory
        $result.MemoryUsedPercent = [math]::Round((($total - $free) / $total) * 100, 1)

        $cpu = (Get-CimInstance Win32_Processor @cimArgs | Measure-Object LoadPercentage -Average).Average
        $result.CpuLoadPercent = [math]::Round([double]$cpu, 1)

        $result.Disks = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' @cimArgs | ForEach-Object {
            $freePct = if ($_.Size) { [math]::Round(($_.FreeSpace / $_.Size) * 100, 1) } else { 0 }
            [pscustomobject]@{
                Drive = $_.DeviceID
                SizeGB = [math]::Round($_.Size / 1GB, 1)
                FreeGB = [math]::Round($_.FreeSpace / 1GB, 1)
                FreePercent = $freePct
                Status = if ($freePct -lt $DiskWarnPercent) { 'WARN' } else { 'OK' }
            }
        })

        $result.StoppedServices = @(Get-CimInstance Win32_Service -Filter "StartMode='Auto' AND State<>'Running'" @cimArgs |
            Where-Object { $_.Name -notin 'sppsvc', 'gupdate', 'gupdatem', 'RemoteRegistry', 'edgeupdate', 'edgeupdatem', 'MapsBroker', 'CDPUserSvc', 'WbioSrvc' } |
            Select-Object -ExpandProperty DisplayName)

        $since = (Get-Date).AddHours(-$EventHours)
        $evtParams = @{ FilterHashtable = @{ LogName = 'System'; Level = 1, 2; StartTime = $since }; ErrorAction = 'SilentlyContinue' }
        if (-not $isLocal) { $evtParams.ComputerName = $Computer }
        $events = @(Get-WinEvent @evtParams)
        $result.EventErrors = $events.Count
        $result.TopEventSources = @($events | Group-Object ProviderName | Sort-Object Count -Descending | Select-Object -First 5 |
            ForEach-Object { '{0} ({1})' -f $_.Name, $_.Count })

        $pending = $false
        if ($isLocal) {
            $pending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
                       (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
        }
        $result.PendingReboot = if ($isLocal) { $pending } else { 'n/a (remote)' }

        if ($cim) { Remove-CimSession $cim }
    }
    catch {
        $result.Reachable = $false
        $result.Error = $_.Exception.Message
    }
    [pscustomobject]$result
}

function ConvertTo-Html5 {
    param($Reports)
    $enc = { param($t) [System.Net.WebUtility]::HtmlEncode([string]$t) }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Server Health Report</title>')
    [void]$sb.AppendLine('<style>body{font-family:Segoe UI,Arial,sans-serif;margin:24px;background:#f7f5fb;color:#1b1033}h1{margin:0 0 4px}.card{background:#fff;border:1px solid #d9d2ef;border-radius:12px;padding:16px;margin:16px 0}table{border-collapse:collapse;width:100%}th,td{text-align:left;padding:6px 10px;border-bottom:1px solid #eee}.WARN,.bad{color:#b42318;font-weight:600}.OK,.good{color:#067647}small{color:#667}</style></head><body>')
    [void]$sb.AppendLine("<h1>Server Health Report</h1><small>Generated $(Get-Date -Format 'yyyy-MM-dd HH:mm') - read-only checks</small>")
    foreach ($r in $Reports) {
        [void]$sb.AppendLine("<div class='card'><h2>$(& $enc $r.Computer)</h2>")
        if (-not $r.Reachable) {
            [void]$sb.AppendLine("<p class='bad'>Unreachable: $(& $enc $r.Error)</p></div>"); continue
        }
        $memCls = if ($r.MemoryUsedPercent -ge $MemoryWarnPercent) { 'bad' } else { 'good' }
        [void]$sb.AppendLine("<p>$(& $enc $r.OS) - uptime $($r.UptimeDays) days - CPU $($r.CpuLoadPercent)% - memory <span class='$memCls'>$($r.MemoryUsedPercent)%</span> - pending reboot: $($r.PendingReboot)</p>")
        [void]$sb.AppendLine('<table><tr><th>Drive</th><th>Size GB</th><th>Free GB</th><th>Free %</th><th>Status</th></tr>')
        foreach ($d in $r.Disks) { [void]$sb.AppendLine("<tr><td>$($d.Drive)</td><td>$($d.SizeGB)</td><td>$($d.FreeGB)</td><td>$($d.FreePercent)</td><td class='$($d.Status)'>$($d.Status)</td></tr>") }
        [void]$sb.AppendLine('</table>')
        $svc = if ($r.StoppedServices.Count) { ($r.StoppedServices | ForEach-Object { & $enc $_ }) -join ', ' } else { 'none' }
        [void]$sb.AppendLine("<p><b>Automatic services not running:</b> $svc</p>")
        $src = if ($r.TopEventSources.Count) { ($r.TopEventSources | ForEach-Object { & $enc $_ }) -join ', ' } else { 'none' }
        [void]$sb.AppendLine("<p><b>Critical/Error events (last $EventHours h):</b> $($r.EventErrors). Top sources: $src</p></div>")
    }
    [void]$sb.AppendLine('</body></html>')
    $sb.ToString()
}

$reports = foreach ($c in $ComputerName) { Write-Verbose "Checking $c"; Get-ServerReport -Computer $c }

if (-not (Test-Path $OutputPath)) { New-Item -ItemType Directory -Path $OutputPath | Out-Null }
$stamp = Get-Date -Format 'yyyyMMdd-HHmm'
$htmlFile = Join-Path $OutputPath "ServerHealth-$stamp.html"
ConvertTo-Html5 -Reports $reports | Set-Content -Path $htmlFile -Encoding UTF8
Write-Output "Report written to $htmlFile"
$reports | Select-Object Computer, Reachable, UptimeDays, CpuLoadPercent, MemoryUsedPercent, EventErrors
