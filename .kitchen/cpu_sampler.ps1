# Sample per-process CPU time and disk I/O every 5 s until the stop file exists,
# so Kitchen can show what else used the machine while Puppet ran (Windows
# servicing, .NET native image compiles, Defender, and so on). svchost
# processes are named by the services they host.
param (
    [Parameter(Mandatory)][string] $Out,
    [Parameter(Mandatory)][string] $StopFile
)
$first = @{}
$last = @{}
$names = @{}
while (-not (Test-Path -LiteralPath $StopFile)) {
    $services = @{}
    foreach ($s in Get-CimInstance Win32_Service -Filter 'ProcessId > 0' -ErrorAction SilentlyContinue) {
        $services[[int]$s.ProcessId] += @($s.Name)
    }
    foreach ($p in Get-CimInstance Win32_Process -ErrorAction SilentlyContinue) {
        $key = '{0}|{1}' -f $p.ProcessId, $p.CreationDate
        $value = @{
            Cpu = ([double]$p.KernelModeTime + [double]$p.UserModeTime) / 1e7
            Io  = ([double]$p.ReadTransferCount + [double]$p.WriteTransferCount) / 1MB
        }
        if (-not $first.ContainsKey($key)) { $first[$key] = $value }
        $last[$key] = $value
        $name = $p.Name -replace '\.exe$', ''
        if ($services.ContainsKey([int]$p.ProcessId) -and $name -eq 'svchost') {
            $name = 'svchost:' + (($services[[int]$p.ProcessId] | Sort-Object) -join ',')
        }
        $names[$key] = $name
    }
    Start-Sleep -Seconds 5
}
$totals = @{}
foreach ($key in $last.Keys) {
    $name = $names[$key]
    if (-not $totals.ContainsKey($name)) { $totals[$name] = @{ Cpu = 0.0; Io = 0.0 } }
    $totals[$name].Cpu += $last[$key].Cpu - $first[$key].Cpu
    $totals[$name].Io += $last[$key].Io - $first[$key].Io
}
$rows = $totals.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Name = $_.Key; Cpu = $_.Value.Cpu; Io = $_.Value.Io } }
@('CPU (s)   I/O (MB)  process') +
@($rows | Sort-Object Cpu -Descending | Select-Object -First 15 | ForEach-Object { '{0,7:N1}  {1,9:N0}  {2}' -f $_.Cpu, $_.Io, $_.Name.Substring(0, [Math]::Min(110, $_.Name.Length)) }) +
@('Top disk I/O:') +
@($rows | Sort-Object Io -Descending | Select-Object -First 8 | ForEach-Object { '{0,7:N1}  {1,9:N0}  {2}' -f $_.Cpu, $_.Io, $_.Name.Substring(0, [Math]::Min(110, $_.Name.Length)) }) |
    Set-Content -LiteralPath $Out
