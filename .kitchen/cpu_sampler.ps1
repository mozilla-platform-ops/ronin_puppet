# Sample per-process CPU time every 5 s until the stop file exists, so Kitchen
# can show what else used the CPU while Puppet ran (Windows servicing, .NET
# native image compiles, Defender, and so on).
param (
    [Parameter(Mandatory)][string] $Out,
    [Parameter(Mandatory)][string] $StopFile
)
$first = @{}
$last = @{}
while (-not (Test-Path -LiteralPath $StopFile)) {
    foreach ($p in Get-Process -ErrorAction SilentlyContinue) {
        if ($null -eq $p.CPU) { continue }
        $key = '{0}|{1}' -f $p.Name, $p.Id
        if (-not $first.ContainsKey($key)) { $first[$key] = $p.CPU }
        $last[$key] = $p.CPU
    }
    Start-Sleep -Seconds 5
}
$totals = @{}
foreach ($key in $last.Keys) {
    $name = $key.Split('|')[0]
    $totals[$name] = [double]$totals[$name] + ($last[$key] - $first[$key])
}
$totals.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 25 |
    ForEach-Object { '{0,8:N1} s  {1}' -f $_.Value, $_.Key } | Set-Content -LiteralPath $Out
