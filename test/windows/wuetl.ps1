# Decode the Windows Update ETL logs and list the API clients that called WU.
# Run only after the tests: it does not use the WU API, but keep it last.
$p = Join-Path $env:TEMP 'wu-etl.log'
Get-WindowsUpdateLog -LogPath $p -ErrorAction SilentlyContinue *> $null
$s = Get-CimInstance Win32_Service -Filter "Name='wuauserv'"
Write-Output "WUDIAG wuetl-after mode=$($s.StartMode) state=$($s.State) lines=$(@(Get-Content $p -ErrorAction SilentlyContinue).Count)"
Get-Content $p -ErrorAction SilentlyContinue | Where-Object { $_ -match 'ClientId|CallerId|Caller =|START  --|\* START \*|API.*(Search|Download|Install)|Calling App|ClientApplicationID' } | Select-Object -Last 120 | ForEach-Object { Write-Output "WUDIAG wuetl $_" }
