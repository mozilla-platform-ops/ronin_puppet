# Summarize a Puppet log written with --evaltrace: time for facts, catalog
# compile, and apply, and the slowest resources and classes. Kitchen CI prints
# this so pull requests can show the effect of a change on Puppet run time.
param (
    [Parameter(Mandatory)][string] $Log,
    [string] $Label = 'puppet'
)
$lines = @(Get-Content -LiteralPath $Log)
function Get-LogTime([string] $Line) {
    if ($Line -match '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)') { [datetime]::ParseExact($matches[1], 'yyyy-MM-dd HH:mm:ss', $null) }
}
$start = Get-LogTime $lines[0]
$compiled = $lines | Select-String 'Compiled catalog for .* in ([\d.]+) seconds' | Select-Object -First 1
$compile = if ($compiled) { [double]$compiled.Matches[0].Groups[1].Value } else { 0 }
$facts = if ($compiled -and $start) { ((Get-LogTime $compiled.Line) - $start).TotalSeconds - $compile } else { 0 }
$appliedLine = $lines | Select-String 'Applied catalog in ([\d.]+) seconds' | Select-Object -Last 1
$applied = if ($appliedLine) { [double]$appliedLine.Matches[0].Groups[1].Value } else { 0 }
$evals = @(foreach ($m in ($lines | Select-String '/Stage\[[^\]]+\]/(.*?) \((?:info|notice)\): Evaluated in ([\d.]+) seconds')) {
        [pscustomobject]@{ Resource = $m.Matches[0].Groups[1].Value; Seconds = [double]$m.Matches[0].Groups[2].Value }
    })
$sum = ($evals | Measure-Object Seconds -Sum).Sum
Write-Host ('PUPPET PROFILE {0}: facts {1:N1} s, compile {2:N1} s, apply {3:N1} s, {4} resources ({5:N1} s)' -f $Label, $facts, $compile, $applied, $evals.Count, $sum)
Write-Host "Slowest resources:"
$evals | Sort-Object Seconds -Descending | Select-Object -First 40 | ForEach-Object { Write-Host ('  {0,8:N2} s  {1}' -f $_.Seconds, $_.Resource) }
Write-Host "Slowest classes:"
$evals | Group-Object { ($_.Resource -split '/')[0] } | ForEach-Object {
    [pscustomobject]@{ Class = $_.Name; Seconds = ($_.Group | Measure-Object Seconds -Sum).Sum; Count = $_.Count }
} | Sort-Object Seconds -Descending | Select-Object -First 30 | ForEach-Object { Write-Host ('  {0,8:N2} s  {1,4}  {2}' -f $_.Seconds, $_.Count, $_.Class) }
# --profile timings (compile phases, functions, lookups). Entries nest, so only
# print the top levels and the slowest entries.
$profile = @(foreach ($m in ($lines | Select-String 'PROFILE \[[^\]]+\] ([\d.]+) (.*?): took ([\d.]+) seconds')) {
        [pscustomobject]@{ Id = $m.Matches[0].Groups[1].Value; What = $m.Matches[0].Groups[2].Value; Seconds = [double]$m.Matches[0].Groups[3].Value }
    })
if ($profile) {
    Write-Host 'Profile, top levels:'
    $profile | Where-Object { ($_.Id -split '\.').Count -le 2 } | Sort-Object Seconds -Descending | Select-Object -First 25 |
        ForEach-Object { Write-Host ('  {0,8:N2} s  {1,-8} {2}' -f $_.Seconds, $_.Id, $_.What) }
    Write-Host 'Profile, slowest compile entries:'
    $profile | Sort-Object Seconds -Descending | Select-Object -First 25 |
        ForEach-Object { Write-Host ('  {0,8:N2} s  {1,-8} {2}' -f $_.Seconds, $_.Id, $_.What) }
}
# OpenVox prints totals per function and compile phase when the run ends.
$aggregate = [array]::IndexOf($lines, ($lines | Where-Object { $_ -match 'AGGREGATE PROFILING RESULTS' } | Select-Object -First 1))
if ($aggregate -ge 0) {
    Write-Host 'Aggregate profile (OpenVox):'
    $lines[($aggregate + 2)..([math]::Min($lines.Count - 1, $aggregate + 60))] | Where-Object { $_ -notmatch '^\S+ \S+ \S+ Puppet \(info\): -+$' } |
        ForEach-Object { Write-Host ('  ' + ($_ -replace '^\S+ \S+ \S+ Puppet \(info\): ', '')) }
}
$summary = [ordered]@{ label = $Label; facts = [math]::Round($facts, 1); compile = $compile; apply = $applied; resources = $evals.Count
    top = @($evals | Sort-Object Seconds -Descending | Select-Object -First 60 | ForEach-Object { @{ r = $_.Resource; s = $_.Seconds } }) }
Write-Host ('PUPPET_PROFILE_JSON ' + ($summary | ConvertTo-Json -Compress -Depth 4))
