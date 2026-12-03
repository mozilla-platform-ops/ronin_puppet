<#
This Source Code Form is subject to the terms of the Mozilla Public
License, v. 2.0. If a copy of the MPL was not distributed with this
file, You can obtain one at http://mozilla.org/MPL/2.0/.
#>

. (Join-Path $PSScriptRoot 'defender_driver.ps1')

function Write-Log {
    param (
        [string] $message,
        [string] $severity = 'INFO',
        [string] $source = 'MaintainSystem',
        [string] $logName = 'Application'
    )
    $functionStartedUtc = [datetimeoffset]::UtcNow
    $functionTimer = [Diagnostics.Stopwatch]::StartNew()
    $functionInvocationId = [guid]::NewGuid()
    if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
    try {
        if (!([Diagnostics.EventLog]::Exists($logName)) -or !([Diagnostics.EventLog]::SourceExists($source))) {
            New-EventLog -LogName $logName -Source $source
        }
        switch ($severity) {
            'DEBUG' {
                $entryType = 'SuccessAudit'
                $eventId = 2
                break
            }
            'WARN' {
                $entryType = 'Warning'
                $eventId = 3
                break
            }
            'ERROR' {
                $entryType = 'Error'
                $eventId = 4
                break
            }
            default {
                $entryType = 'Information'
                $eventId = 1
                break
            }
        }
        Write-EventLog -LogName $logName -Source $source -EntryType $entryType -Category 0 -EventID $eventId -Message $message
        if ([Environment]::UserInteractive) {
            $fc = @{ 'Information' = 'White'; 'Error' = 'Red'; 'Warning' = 'DarkYellow'; 'SuccessAudit' = 'DarkGray' }[$entryType]
            Write-Host -object $message -ForegroundColor $fc
        }
    }
    finally {
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
    }
}

function Run-MaintainSystem {
    begin {
        $functionStartedUtc = [datetimeoffset]::UtcNow
        $functionTimer = [Diagnostics.Stopwatch]::StartNew()
        $functionInvocationId = [guid]::NewGuid()
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
        Write-Log -message ('{0} :: begin - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
    }
    process {
        #Remove-OldTaskDirectories
        try {
            Get-ChildItem "$env:systemdrive\logs\old" -Recurse -File | Where-Object CreationTime -lt  (Get-Date).AddDays(-7)  | Remove-Item -Force
            # Bug 2096461: mozcrash reports every dump here as a crash of the current task.
            Get-ChildItem "$env:systemdrive\error-dumps" -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
        }
        catch {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
            throw
        }
    }
    end {
        try {
            Write-Log -message ('{0} :: end - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
        }
        finally {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
        }
    }
}
function Invoke-DownloadWithRetryGithub {
    Param(
        [Parameter(Mandatory)] [string] $Url,
        [Alias("Destination")] [string] $Path,
        [string] $PAT
    )
    $functionStartedUtc = [datetimeoffset]::UtcNow
    $functionTimer = [Diagnostics.Stopwatch]::StartNew()
    $functionInvocationId = [guid]::NewGuid()
    if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
    try {
        if (-not $Path) {
            $invalidChars = [IO.Path]::GetInvalidFileNameChars() -join ''
            $re = "[{0}]" -f [RegEx]::Escape($invalidChars)
            $fileName = [IO.Path]::GetFileName($Url) -replace $re
            if ([String]::IsNullOrEmpty($fileName)) { $fileName = [System.IO.Path]::GetRandomFileName() }
            $Path = Join-Path -Path "${env:Temp}" -ChildPath $fileName
        }
        Write-Host "Downloading package from $Url to $Path..."
        $interval = 30
        $downloadStartTime = Get-Date
        for ($retries = 20; $retries -gt 0; $retries--) {
            try {
                $attemptStartTime = Get-Date
                $Headers = @{
                    Accept                 = "application/vnd.github+json"
                    Authorization          = "Bearer $($PAT)"
                    "X-GitHub-Api-Version" = "2022-11-28"
                }
                $response = Invoke-WebRequest -Uri $Url -Headers $Headers -OutFile $Path
                $attemptSeconds = [math]::Round(($(Get-Date) - $attemptStartTime).TotalSeconds, 2)
                Write-Host "Package downloaded in $attemptSeconds seconds"
                Write-Host "Status: $($response.statuscode)"
                break
            } catch {
                $attemptSeconds = [math]::Round(($(Get-Date) - $attemptStartTime).TotalSeconds, 2)
                Write-Warning "Package download failed in $attemptSeconds seconds"
                Write-Host "Status: $($response.statuscode)"
                Write-Warning $_.Exception.Message
                if ($_.Exception.InnerException.Response.StatusCode -eq [System.Net.HttpStatusCode]::NotFound) {
                    Write-Warning "Request returned 404 Not Found. Aborting download."
                    $retries = 0
                }
            }
            if ($retries -eq 0) {
                $totalSeconds = [math]::Round(($(Get-Date) - $downloadStartTime).TotalSeconds, 2)
                throw "Package download failed after $totalSeconds seconds"
            }
            Write-Warning "Waiting $interval seconds before retrying (retries left: $retries)..."
            Start-Sleep -Seconds $interval
        }
        return $Path
    }
    finally {
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
    }
}

function CompareConfigBasic {
    param (
        [string]$yaml_url = "https://raw.githubusercontent.com/mozilla-platform-ops/worker-images/refs/heads/main/provisioners/windows/MDC1Windows/pools.yml",
        [string]$PAT
    )

    begin {
        $functionStartedUtc = [datetimeoffset]::UtcNow
        $functionTimer = [Diagnostics.Stopwatch]::StartNew()
        $functionInvocationId = [guid]::NewGuid()
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
        Write-Log -message ('{0} :: begin - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
    }

    process {

        try {
            $SETPXE = $false
            $yaml = $null
            $yamlHash = $null

            # === Resolve this node's name (no IP/DNS lookup) ===
            #
            # $env:COMPUTERNAME reads ActiveComputerName, which is NOT trustworthy on the first boot
            # of a DISM-applied generalized image. OS-deploy.ps1 offline-sets ComputerName,
            # ActiveComputerName, Tcpip\Hostname and NV Hostname before the OS ever boots, but the
            # first-boot SPECIALIZE pass regenerates a random WIN-xxxxxxxx into ActiveComputerName
            # (the unattend's <ComputerName> does not take effect on this image - see the comment at
            # OS-deploy.ps1:806). The PERSISTENT ComputerName survives correctly.
            #
            # Observed 2026-08-20 on nuc13-158: ComputerName=NUC13-158 but ActiveComputerName=
            # WIN-D81J5HC82S0. Looking the node up under the WIN- name missed, which used to mean
            # Set-PXE -> re-image -> a brand-new random WIN- name -> an unbreakable reimage loop.
            # Prefer the persistent name, and when the two disagree take an ORDINARY reboot (which
            # activates the pending name) instead of ever PXE-ing over it.
            $activeName     = "$($env:COMPUTERNAME)".Trim()
            $persistentName = ''
            try {
                $persistentName = "$((Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName' -ErrorAction Stop).ComputerName)".Trim()
            }
            catch {
                Write-Log -message ('{0} :: could not read persistent ComputerName: {1}' -f $MyInvocation.MyCommand.Name, $_.Exception.Message) -severity 'WARN'
            }

            if ($persistentName -and ($activeName -ne $persistentName)) {
                # A rename is staged but not active. One ordinary reboot activates it. Bound the
                # retries so a name that never activates degrades into "leave it alone and shout",
                # not an endless reboot cycle - and never into a re-image.
                $syncKey      = 'HKLM:\SOFTWARE\Mozilla\ronin_puppet'
                $syncAttempts = 0
                try { $syncAttempts = [int](Get-ItemProperty -Path $syncKey -Name 'name_sync_attempts' -ErrorAction Stop).name_sync_attempts } catch { }

                if ($syncAttempts -lt 2) {
                    Write-Log -message ('{0} :: name not active yet (active={1}, persistent={2}); ordinary reboot {3}/2 to activate it. NOT PXE-ing.' -f $MyInvocation.MyCommand.Name, $activeName, $persistentName, ($syncAttempts + 1)) -severity 'WARN'
                    New-ItemProperty -Path $syncKey -Name 'name_sync_attempts' -Value ($syncAttempts + 1) -PropertyType DWord -Force | Out-Null
                    Start-Sleep -Seconds 30
                    Restart-Computer -Force
                    return
                }

                Write-Log -message ('{0} :: name STILL not active after 2 reboots (active={1}, persistent={2}). Continuing with the persistent name; NOT PXE-ing - a stale ActiveComputerName is not a reason to destroy the node.' -f $MyInvocation.MyCommand.Name, $activeName, $persistentName) -severity 'ERROR'
            }
            elseif ($persistentName) {
                # Names agree - clear any counter left over from a previous boot.
                try { Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Mozilla\ronin_puppet' -Name 'name_sync_attempts' -ErrorAction SilentlyContinue } catch { }
            }

            $worker_node_name = $(if ($persistentName) { $persistentName } else { $activeName }).Trim().ToLower()
            if ([string]::IsNullOrWhiteSpace($worker_node_name)) {
                Write-Log -message ('{0} :: COMPUTERNAME is empty; cannot continue.' -f $MyInvocation.MyCommand.Name) -severity 'ERROR'
                Write-Log -message ('{0} :: Sleeping 30s before reboot to allow logs to flush.' -f $MyInvocation.MyCommand.Name) -severity 'WARN'
                Start-Sleep -Seconds 30
                Restart-Computer -Force
                return
            }

            Write-Log -message ('{0} :: Host name set to: {1}' -f $MyInvocation.MyCommand.Name, $worker_node_name) -severity 'INFO'

            # === Load local ronin puppet values ===
            $localHash = (Get-ItemProperty -Path HKLM:\SOFTWARE\Mozilla\ronin_puppet).GITHASH
            $localPool = (Get-ItemProperty -Path HKLM:\SOFTWARE\Mozilla\ronin_puppet).worker_pool_id

            # === Load PAT for YAML download ===
            $patFile = "D:\Secrets\pat.txt"
            if (-not (Test-Path $patFile)) {
                Write-Log -message ('{0} :: PAT file missing: {1}' -f $MyInvocation.MyCommand.Name, $patFile) -severity 'ERROR'
                Set-PXE
                Write-Log -message ('{0} :: Sleeping 30s before reboot to allow logs to flush.' -f $MyInvocation.MyCommand.Name) -severity 'WARN'
                Start-Sleep -Seconds 30
                Restart-Computer -Force
                return
            }

            $PAT = Get-Content $patFile -ErrorAction Stop

            # === Download YAML using unified retry function ===
            $tempYamlPath = "$env:TEMP\pools.yml"

            $splat = @{
                Url  = $yaml_url
                Path = $tempYamlPath
                PAT  = $PAT
            }

            if (-not (Invoke-DownloadWithRetryGithub @splat)) {
                Write-Log -message ('{0} :: YAML download failed after retries. PXE rebooting.' -f $MyInvocation.MyCommand.Name) -severity 'ERROR'
                Set-PXE
                Write-Log -message ('{0} :: Sleeping 30s before reboot to allow logs to flush.' -f $MyInvocation.MyCommand.Name) -severity 'WARN'
                Start-Sleep -Seconds 30
                Restart-Computer -Force
                return
            }

            # === Parse YAML ===
            try {
                $yaml = Get-Content $tempYamlPath -Raw | ConvertFrom-Yaml
            }
            catch {
                Write-Log -message ('{0} :: YAML parsing failed: {1}' -f $MyInvocation.MyCommand.Name, $_) -severity 'ERROR'
                Set-PXE
                Write-Log -message ('{0} :: Sleeping 30s before reboot to allow logs to flush.' -f $MyInvocation.MyCommand.Name) -severity 'WARN'
                Start-Sleep -Seconds 30
                Restart-Computer -Force
                return
            }

            # === Lookup this worker in pools.yml ===
            $found = $false
            foreach ($pool in $yaml.pools) {
                $nodes = @($pool.nodes | ForEach-Object { "$_".Trim().ToLower() })
                if ($nodes -contains $worker_node_name) {
                    $WorkerPool     = $pool.name
                    $yamlHash       = $pool.hash
                    $yamlImageName  = $pool.image
                    $yamlImageDir   = "D:\" + $yamlImageName
                    $found = $true
                    break
                }
            }

            if (-not $found) {
                # A still-generalized name means "we do not know who this node is yet", NOT "this node
                # is misconfigured". Re-imaging over it just mints another random WIN- name and loops
                # forever (RELOPS-2487, 2026-08-20). Bail out quietly and let the next run retry.
                if ($worker_node_name -match '^win-') {
                    Write-Log -message ('{0} :: Node name "{1}" is still the generalized image name; identity not established yet. EXITING without PXE.' -f $MyInvocation.MyCommand.Name, $worker_node_name) -severity 'ERROR'
                    return
                }
                Write-Log -message ('{0} :: Node "{1}" not found in YAML. PXE rebooting.' -f $MyInvocation.MyCommand.Name, $worker_node_name) -severity 'ERROR'
                Set-PXE
                Write-Log -message ('{0} :: Sleeping 30s before reboot to allow logs to flush.' -f $MyInvocation.MyCommand.Name) -severity 'WARN'
                Start-Sleep -Seconds 30
                Restart-Computer -Force
                return
            }

            Write-Log -message ('{0} :: === Configuration Comparison ===' -f $MyInvocation.MyCommand.Name) -severity 'INFO'

            # === Compare pool ===
            if ($localPool -ne $WorkerPool) {
                Write-Log -message ('{0} :: Worker Pool MISMATCH!' -f $MyInvocation.MyCommand.Name) -severity 'ERROR'
                $SETPXE = $true
            }
            else {
                Write-Log -message ('{0} :: Worker Pool Match: {1}' -f $MyInvocation.MyCommand.Name, $WorkerPool) -severity 'INFO'
            }

            # === Compare puppet githash ===
            if ([string]::IsNullOrWhiteSpace($yamlHash) -or $localHash -ne $yamlHash) {
                Write-Log -message ('{0} :: Git Hash MISMATCH or missing YAML hash!' -f $MyInvocation.MyCommand.Name) -severity 'ERROR'
                Write-Log -message ('{0} :: Local: {1}' -f $MyInvocation.MyCommand.Name, $localHash) -severity 'WARN'
                Write-Log -message ('{0} :: YAML : {1}' -f $MyInvocation.MyCommand.Name, $yamlHash) -severity 'WARN'
                $SETPXE = $true
            }
            else {
                Write-Log -message ('{0} :: Git Hash Match: {1}' -f $MyInvocation.MyCommand.Name, $yamlHash) -severity 'INFO'
            }

            # === Verify local puppet image directory exists ===
            if (!(Test-Path $yamlImageDir)) {
                Write-Log -message ('{0} :: Image directory missing: {1}' -f $MyInvocation.MyCommand.Name, $yamlImageDir) -severity 'ERROR'
                $SETPXE = $true
            }

            # === If anything mismatched, PXE reboot ===
            if ($SETPXE) {
                Write-Log -message ('{0} :: Configuration mismatch — initiating PXE + reboot.' -f $MyInvocation.MyCommand.Name) -severity 'ERROR'
                Set-PXE
                Write-Log -message ('{0} :: Sleeping 30s before reboot to allow logs to flush.' -f $MyInvocation.MyCommand.Name) -severity 'WARN'
                Start-Sleep -Seconds 30
                Restart-Computer -Force
                return
            }

            Write-Log -message ('{0} :: Configuration is correct. No reboot required.' -f $MyInvocation.MyCommand.Name) -severity 'INFO'
        }
        catch {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
            throw
        }
    }

    end {
        try {
            Write-Log -message ('{0} :: end - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
        }
        finally {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
        }
    }
}

function Remove-OldTaskDirectories {
    param (
        [string[]] $targets = @('Z:\task_*', 'C:\Users\task_*')
    )
    begin {
        $functionStartedUtc = [datetimeoffset]::UtcNow
        $functionTimer = [Diagnostics.Stopwatch]::StartNew()
        $functionInvocationId = [guid]::NewGuid()
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
        Write-Log -message ('{0} :: begin - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
    }
    process {
        try {
            foreach ($target in ($targets | Where-Object { (Test-Path -Path ('{0}:\' -f $_[0]) -ErrorAction SilentlyContinue) })) {
                $all_task_paths = @(Get-ChildItem -Path $target | Sort-Object -Property { $_.LastWriteTime })
                if ($all_task_paths.length -gt 1) {
                    Write-Log -message ('{0} :: {1} task directories detected matching pattern: {2}' -f $($MyInvocation.MyCommand.Name), $all_task_paths.length, $target) -severity 'INFO'
                    $old_task_paths = $all_task_paths[0..($all_task_paths.Length - 2)]
                    foreach ($old_task_path in $old_task_paths) {
                        try {
                            & takeown.exe @('/a', '/f', $old_task_path, '/r', '/d', 'Y')
                            & icacls.exe @($old_task_path, '/grant', 'Administrators:F', '/t')
                            Remove-Item -Path $old_task_path -Force -Recurse
                            Write-Log -message ('{0} :: removed task directory: {1}, with last write time: {2}' -f $($MyInvocation.MyCommand.Name), $old_task_path.FullName, $old_task_path.LastWriteTime) -severity 'INFO'
                        }
                        catch {
                            Write-Log -message ('{0} :: failed to remove task directory: {1}, with last write time: {2}. {3}' -f $($MyInvocation.MyCommand.Name), $old_task_path.FullName, $old_task_path.LastWriteTime, $_.Exception.Message) -severity 'ERROR'
                        }
                    }
                }
                elseif ($all_task_paths.length -eq 1) {
                    Write-Log -message ('{0} :: a single task directory was detected at: {1}, with last write time: {2}' -f $($MyInvocation.MyCommand.Name), $all_task_paths[0].FullName, $all_task_paths[0].LastWriteTime) -severity 'DEBUG'
                }
                else {
                    Write-Log -message ('{0} :: no task directories detected matching pattern: {1}' -f $($MyInvocation.MyCommand.Name), $target) -severity 'DEBUG'
                }
            }
        }
        catch {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
            throw
        }
    }
    end {
        try {
            Write-Log -message ('{0} :: end - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
        }
        finally {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
        }
    }
}

$timingScript = 'D:\deployment-timing\Write-DeploymentTiming.ps1'

function Write-DeploymentFunctionTiming {
    param([string]$Name, [datetimeoffset]$StartedUtc, [guid]$InvocationId, [switch]$Start, [Nullable[double]]$DurationSeconds)

    $event = if ($Start) { 'function_start' } else { 'function_end' }
    $timestamp = if ($Start) { $StartedUtc } else { [datetimeoffset]::UtcNow }
    try {
        if (Test-Path -LiteralPath $timingScript -PathType Leaf -ErrorAction Stop) {
            & $timingScript -Event $event -Timestamp $timestamp -FunctionInvocationId $InvocationId -FunctionName $Name -FunctionScript 'maintainsystem-hw.ps1' -FunctionStartedUtc $StartedUtc -DurationSeconds $DurationSeconds
        }
    }
    catch { Write-Warning "Could not write function timing for '$Name': $($_.Exception.Message)" }
}


function Update-WorkerStartupTiming {
    if (-not (Test-Path -LiteralPath $timingScript -PathType Leaf)) { return }
    try {
        $timeline = Get-ChildItem -LiteralPath 'D:\deployment-timing' -Filter '*.jsonl' -File -ErrorAction Stop | Select-Object -First 1
        if (-not $timeline -or (Select-String -LiteralPath $timeline.FullName -SimpleMatch '"event":"generic_worker_start"' -Quiet -ErrorAction Stop)) { return }

        # The watchdog also checks for a running worker if startup takes longer.
        $runner = $null
        for ($attempt = 0; $attempt -lt 30; $attempt++) {
            if (-not $runner) {
                $runner = Get-Process -Name start-worker -ErrorAction SilentlyContinue |
                    Where-Object Path -eq "$env:SystemDrive\worker-runner\start-worker.exe" | Select-Object -First 1
                if ($runner) {
                    & $timingScript -Event worker_runner_start -Timestamp $runner.StartTime -Since bootstrap_end
                }
            }
            $worker = Get-Process -Name generic-worker -ErrorAction SilentlyContinue |
                Where-Object Path -eq "$env:SystemDrive\generic-worker\generic-worker.exe" | Select-Object -First 1
            if ($worker) {
                & $timingScript -Event generic_worker_start -Timestamp $worker.StartTime -Since worker_runner_start
                return
            }
            Start-Sleep -Seconds 1
        }
    }
    catch { Write-Warning "Could not observe worker startup timing: $($_.Exception.Message)" }
}

function StartWorkerRunner {
    param (
    )
    begin {
        $functionStartedUtc = [datetimeoffset]::UtcNow
        $functionTimer = [Diagnostics.Stopwatch]::StartNew()
        $functionInvocationId = [guid]::NewGuid()
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
        Write-Log -message ('{0} :: begin - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
    }
    process {
        ## Checking for issues with the user profile.
        try {
            $lastBootTime = Get-WinEvent -LogName "System" -FilterXPath "<QueryList><Query Id='0' Path='System'><Select Path='System'>*[System[EventID=12]]</Select></Query></QueryList>" |
            Select-Object -First 1 |
            ForEach-Object { $_.TimeCreated }
            $eventIDs = @(1511, 1515)

            $events = Get-WinEvent -LogName "Application" |
            Where-Object { $_.ID -in $eventIDs -and $_.TimeCreated -gt $lastBootTime } |
            Sort-Object TimeCreated -Descending | Select-Object -First 1

            if ($events) {
                Write-Log -message  ('{0} :: Possible User Profile Corruption. Restarting' -f $($MyInvocation.MyCommand.Name)) -severity 'DEBUG'
                Restart-Computer -Force
                exit
            }
            Start-Service -Name worker-runner
            [Environment]::SetEnvironmentVariable('gw_initiated', 'true', 'Machine')
        }
        catch {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
            throw
        }
    }
    end {
        try {
            Write-Log -message ('{0} :: end - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
        }
        finally {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
        }
    }
}

function Get-LoggedInUser {
    [CmdletBinding()]
    param (

    )

    $functionStartedUtc = [datetimeoffset]::UtcNow
    $functionTimer = [Diagnostics.Stopwatch]::StartNew()
    $functionInvocationId = [guid]::NewGuid()
    if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
    try {
        @(((query user) -replace '\s{20,39}', ',,') -replace '\s{2,}', ',' | ConvertFrom-Csv)
    }
    finally {
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
    }
}

function Set-PXE {
    param (
    )
    begin {
        $functionStartedUtc = [datetimeoffset]::UtcNow
        $functionTimer = [Diagnostics.Stopwatch]::StartNew()
        $functionInvocationId = [guid]::NewGuid()
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
        Write-Log -message ('{0} :: begin - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
    }
    process {
        try {
            $temp_dir = "$env:systemdrive\temp\"
            New-Item -ItemType Directory -Force -Path $temp_dir -ErrorAction SilentlyContinue

            bcdedit /enum firmware > $temp_dir\firmware.txt

            $fwbootmgr = Select-String -Path "$temp_dir\firmware.txt" -Pattern "{fwbootmgr}"
            if (!$fwbootmgr) {
                Write-Log -message  ('{0} :: Device is configured for Legacy Boot. Exiting!' -f $($MyInvocation.MyCommand.Name)) -severity 'DEBUG'
                Exit 999
            }
            Try {
                # Get the line of text with the GUID for the PXE boot option.
                # IPV4 = most PXE boot options
                $FullLine = (( Get-Content $temp_dir\firmware.txt | Select-String "IPV4|EFI Network" -Context 1 -ErrorAction Stop ).context.precontext)[0]

                # Remove all text but the GUID
                $GUID = '{' + $FullLine.split('{')[1]

                # Add the PXE boot option to the top of the boot order on next boot
                bcdedit /set "{fwbootmgr}" bootsequence "$GUID"

                Write-Log -message  ('{0} :: Device will PXE boot. Restarting' -f $($MyInvocation.MyCommand.Name)) -severity 'DEBUG'
                Restart-Computer -Force
            }
            Catch {
                Write-Log -message  ('{0} :: Unable to set next boot to PXE. Exiting!' -f $($MyInvocation.MyCommand.Name)) -severity 'DEBUG'
                Exit 888
            }
        }
        catch {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
            throw
        }
    }
    end {
        try {
            Write-Log -message ('{0} :: end - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
        }
        finally {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
        }
    }
}

function Test-ConnectionUntilOnline {
    param (
        [string]$Hostname = "www.google.com",
        [int]$Interval = 5,
        [int]$TotalTime = 120
    )

    $functionStartedUtc = [datetimeoffset]::UtcNow
    $functionTimer = [Diagnostics.Stopwatch]::StartNew()
    $functionInvocationId = [guid]::NewGuid()
    if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
    try {
        $elapsedTime = 0

        while ($elapsedTime -lt $totalTime) {
            if (Test-Connection -ComputerName $hostname -Count 1 -Quiet) {
                Write-Log -message ('{0} :: {1} is online! Continuing.' -f $($MyInvocation.MyCommand.Name), $ENV:COMPUTERNAME) -severity 'DEBUG'
                return
            }
            else {
                Write-Log -message ('{0} :: {1} is not online, checking again in {2}' -f $($MyInvocation.MyCommand.Name), $ENV:COMPUTERNAME, $interval) -severity 'DEBUG'
                Start-Sleep -Seconds $interval
                $elapsedTime += $interval
            }
        }

        Write-Log -message ('{0} :: {1} did not come online within {2} seconds' -f $($MyInvocation.MyCommand.Name), $ENV:COMPUTERNAME, $totalTime) -severity 'DEBUG'
        throw "Connection timeout."
    }
    finally {
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
    }
}
function Wait-ForUserInitReady {
    [CmdletBinding()]
    param(
        [int]$TimeoutSeconds = 600,
        [int]$PollSeconds = 5
    )

    $functionStartedUtc = [datetimeoffset]::UtcNow
    $functionTimer = [Diagnostics.Stopwatch]::StartNew()
    $functionInvocationId = [guid]::NewGuid()
    if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
    try {
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)

        Write-Log -message ("MOZ_GW_UI_READY :: waiting up to {0}s for user-init signal" -f $TimeoutSeconds) -severity 'INFO'

        while ((Get-Date) -lt $deadline) {
            try {
                $v = [Environment]::GetEnvironmentVariable('MOZ_GW_UI_READY', 'Machine')

                if ($v -eq '1') {
                    Write-Log -message "MOZ_GW_UI_READY :: ready (value=1)" -severity 'INFO'
                    return $true
                }

                if ($null -eq $v) {
                    Write-Log -message "MOZ_GW_UI_READY :: not set yet" -severity 'DEBUG'
                } else {
                    Write-Log -message ("MOZ_GW_UI_READY :: present but not ready (value={0})" -f $v) -severity 'DEBUG'
                }
            } catch {
                Write-Log -message ("MOZ_GW_UI_READY :: read failed: {0}" -f $_.Exception.Message) -severity 'WARN'
            }

            Start-Sleep -Seconds $PollSeconds
        }

        Write-Log -message ("MOZ_GW_UI_READY :: timeout after {0}s" -f $TimeoutSeconds) -severity 'WARN'
        return $false
    }
    finally {
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
    }
}

function Get-FleetbenchMetrics {
    # Extract the evaluation metrics from a fleetbench cpu JSON envelope.
    # Returns Ok=$false if the envelope cannot be parsed / has no data.
    param (
        [Parameter(Mandatory)] [string] $Json
    )
    $functionStartedUtc = [datetimeoffset]::UtcNow
    $functionTimer = [Diagnostics.Stopwatch]::StartNew()
    $functionInvocationId = [guid]::NewGuid()
    if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
    try {
        try {
            $d    = $Json | ConvertFrom-Json
            $base = [double]$d.cpu.frequency_mhz
            $freqs = @($d.frequency_series | ForEach-Object { [double]$_.mean_mhz } | Where-Object { $_ -gt 0 })
            $iters = @($d.results.prime_sieve_mt.iterations | ForEach-Object { [double]$_.seconds } | Where-Object { $_ -gt 0 })

            if ($base -le 0 -or $freqs.Count -eq 0 -or $iters.Count -eq 0) {
                return [pscustomobject]@{ Ok = $false }
            }

            $minPct  = ($freqs | Measure-Object -Minimum).Minimum / $base * 100
            $meanPct = ($freqs | Measure-Object -Average).Average / $base * 100
            $avg = ($iters | Measure-Object -Average).Average
            $var = ($iters | ForEach-Object { ($_ - $avg) * ($_ - $avg) } | Measure-Object -Average).Average
            $sd  = [math]::Sqrt($var)
            $tputCV = if ($avg -gt 0) { ($sd / $avg) * 100 } else { 0 }

            return [pscustomobject]@{
                Ok = $true; MinPct = $minPct; MeanPct = $meanPct; TputCV = $tputCV; Iterations = $iters.Count
            }
        }
        catch {
            return [pscustomobject]@{ Ok = $false }
        }
    }
    finally {
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
    }
}

function Get-FleetbenchHardwareBaseline {
    # Identify the hardware type by matching $Model against each entry's model_match
    # glob in the baselines JSON. Returns $null if the file is missing/unparseable or
    # no hardware type matches (caller logs, does NOT error). Scalable: add new hw
    # types by adding entries to fleetbench_baselines.json.
    param (
        [Parameter(Mandatory)] [string] $Model,
        [Parameter(Mandatory)] [string] $BaselinePath
    )
    $functionStartedUtc = [datetimeoffset]::UtcNow
    $functionTimer = [Diagnostics.Stopwatch]::StartNew()
    $functionInvocationId = [guid]::NewGuid()
    if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
    try {
        if ([string]::IsNullOrWhiteSpace($Model) -or -not (Test-Path -LiteralPath $BaselinePath)) { return $null }
        try {
            $cfg = Get-Content -LiteralPath $BaselinePath -Raw | ConvertFrom-Json
        }
        catch {
            return $null
        }
        foreach ($name in $cfg.hardware_types.PSObject.Properties.Name) {
            $entry = $cfg.hardware_types.$name
            if ($Model -like $entry.model_match) {
                return [pscustomobject]@{ Type = $name; Config = $entry }
            }
        }
        return $null
    }
    finally {
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
    }
}

function Get-FleetbenchVerdict {
    # Absolute pass/fail against the matched hardware type's locked known-good range.
    param (
        [Parameter(Mandatory)] $Metrics,
        [Parameter(Mandatory)] $Thresholds
    )
    $functionStartedUtc = [datetimeoffset]::UtcNow
    $functionTimer = [Diagnostics.Stopwatch]::StartNew()
    $functionInvocationId = [guid]::NewGuid()
    if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
    try {
        if (-not $Metrics.Ok) { return 'UNKNOWN' }
        $t = $Thresholds
        if ($Metrics.MinPct  -lt $t.min_floor_pct.bad_below -or
            $Metrics.TputCV  -gt $t.tput_cv_pct.bad_above -or
            $Metrics.MeanPct -lt $t.mean_pct.bad_below) {
            return 'BAD'
        }
        if ($Metrics.MinPct  -ge $t.min_floor_pct.good_min -and
            $Metrics.TputCV  -le $t.tput_cv_pct.good_max -and
            $Metrics.MeanPct -ge $t.mean_pct.good_min) {
            return 'GOOD'
        }
        return 'MARGINAL'
    }
    finally {
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
    }
}

function Get-FleetbenchVariance {
    # Variance / degradation over the node's life: compare the latest run to the FIRST
    # recorded run for this node (its initial post-bootstrap baseline). Flags drift if the
    # latest is worse than the first beyond the hw type's drop_off deltas. Catches gradual
    # decline even when the latest run still passes the absolute GOOD range.
    param (
        [Parameter(Mandatory)] $Current,
        [Parameter(Mandatory)] [string] $ResultsDir,
        [Parameter(Mandatory)] $DropOff,
        [string] $ExcludeFile
    )
    # Oldest envelope = the node's first run (its reference baseline). Match only fleetbench
    # cpu envelopes (`<ts>_<host>_cpu.json`) so siblings like fleetbench_status.json /
    # defender_status.json that share this dir are not picked up as a "first run."
    $functionStartedUtc = [datetimeoffset]::UtcNow
    $functionTimer = [Diagnostics.Stopwatch]::StartNew()
    $functionInvocationId = [guid]::NewGuid()
    if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
    try {
        $first = Get-ChildItem -Path (Join-Path $ResultsDir '*_cpu.json') -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -ne $ExcludeFile } |
            Sort-Object LastWriteTime | Select-Object -First 1
        if (-not $first) {
            return [pscustomobject]@{ Drift = $false; Note = 'no_baseline'; FirstRun = $null }
        }
        $fm = Get-FleetbenchMetrics -Json (Get-Content -LiteralPath $first.FullName -Raw)
        if (-not $fm.Ok) {
            return [pscustomobject]@{ Drift = $false; Note = 'baseline_unparseable'; FirstRun = $first.Name }
        }

        # Deltas (last - first); negative = worse than the node's first run.
        $dMin  = [math]::Round($Current.MinPct - $fm.MinPct, 1)
        $dMean = [math]::Round($Current.MeanPct - $fm.MeanPct, 1)
        $dIterPct = if ($fm.Iterations -gt 0) { [math]::Round((($Current.Iterations - $fm.Iterations) / $fm.Iterations) * 100, 1) } else { 0 }

        # Always-populated variance summary (so it is logged every run, not only on drift).
        $note = ('min%base {0:N0}->{1:N0} ({2:+0.0;-0.0;0}) mean%base {3:N0}->{4:N0} ({5:+0.0;-0.0;0}) iters {6}->{7} ({8:+0.0;-0.0;0}%)' -f `
            $fm.MinPct, $Current.MinPct, $dMin, $fm.MeanPct, $Current.MeanPct, $dMean, $fm.Iterations, $Current.Iterations, $dIterPct)

        $drift = ( (-$dMin) -ge $DropOff.min_floor_pct_drop -or
                   (-$dMean) -ge $DropOff.mean_pct_drop -or
                   (-$dIterPct) -ge $DropOff.iterations_drop_pct )

        return [pscustomobject]@{
            Drift = $drift; Note = $note; FirstRun = $first.Name
            DeltaMin = $dMin; DeltaMean = $dMean; DeltaIterPct = $dIterPct
        }
    }
    finally {
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
    }
}

function Write-FleetbenchStatus {
    # Persist the latest evaluation to a small status file that NSClient++ surfaces
    # to Marlin (read by scripts\check_fleetbench.ps1). Best-effort; never throws.
    param (
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] $Status
    )
    $functionStartedUtc = [datetimeoffset]::UtcNow
    $functionTimer = [Diagnostics.Stopwatch]::StartNew()
    $functionInvocationId = [guid]::NewGuid()
    if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
    try {
        try {
            $Status | ConvertTo-Json -Compress | Out-File -FilePath $Path -Encoding utf8
        }
        catch {
            Write-Log -message ('Write-FleetbenchStatus :: failed: {0}' -f $_.Exception.Message) -severity 'WARN'
        }
    }
    finally {
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
    }
}

function Invoke-FleetbenchCheck {
    # Hardware-health / PSU-degradation benchmark + evaluation (RELOPS-2402). Runs the
    # fleetbench collector to completion and saves the JSON result, BEFORE worker-runner
    # starts. Evaluates against the locked known-good range for this hardware type
    # (fleetbench_baselines.json, deployed next to this script) and against the node's
    # own recent history (drop-off detection). Hardware identification is done here in
    # the maintain script (Win32_ComputerSystem.Model). Never throws / never blocks
    # worker-runner. Cadence: once after bootstrap (no prior result), then at most once
    # per $IntervalHours. Paths match the win_fleetbench module (windows.fleetbench.*).
    param (
        [string] $Model        = '',
        [string] $InstallDir   = 'D:\fleetbench',
        [string] $ResultsDir   = 'D:\fleetbench\results',
        # Baselines are installed alongside the collector by the win_fleetbench module.
        [string] $BaselinePath = $(Join-Path $InstallDir 'fleetbench_baselines.json'),
        [int]    $IntervalHours = 72,       # production: run at most once per 72h (every 3 days).
        [string] $Mode         = 'quick',
        # 900s (15 min): a 120s run at cold boot can pass a degrading node because the
        # PSU/thermal throttle only engages after sustained load. The longer run self-warms
        # the machine into that regime (prior stress work: 180s missed nodes that 900s caught).
        # NOTE: the known-good baselines were measured at 120s; re-baseline at 900s if needed.
        [string] $Duration     = '900s'
    )
    begin {
        $functionStartedUtc = [datetimeoffset]::UtcNow
        $functionTimer = [Diagnostics.Stopwatch]::StartNew()
        $functionInvocationId = [guid]::NewGuid()
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
        Write-Log -message ('{0} :: begin - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
    }
    process {
        try {
            try {
                $roninKey = 'HKLM:\SOFTWARE\Mozilla\ronin_puppet'
                $deployment = Get-ItemProperty -LiteralPath $roninKey -ErrorAction Stop
                $forceDeployment = $deployment.fleetbench_deployment -and
                    $deployment.fleetbench_deployment -ne $deployment.fleetbench_deployment_complete
                # The pin is written by Puppet under HKLM, outside task-writable storage.
                $pin = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Mozilla\fleetbench' -ErrorAction Stop
                $version = [string]$pin.version
                $sha256 = [string]$pin.sha256
                if ($version -notmatch '^[0-9A-Za-z][0-9A-Za-z._-]*$' -or $sha256 -notmatch '^[0-9a-fA-F]{64}$') {
                    throw 'Invalid fleetbench version or SHA-256 pin.'
                }
                $exePath = Join-Path $InstallDir "fleetbench-$version.exe"
                if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
                    Write-Log -message ('{0} :: pinned fleetbench binary not found: {1}; skipping benchmark.' -f $($MyInvocation.MyCommand.Name), $exePath) -severity 'WARN'
                    return
                }
                if ((Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash -ne $sha256) {
                    Write-Log -message ('{0} :: pinned fleetbench binary failed SHA-256 verification: {1}; skipping benchmark.' -f $($MyInvocation.MyCommand.Name), $exePath) -severity 'ERROR'
                    return
                }

                if (-not (Test-Path $ResultsDir)) {
                    New-Item -ItemType Directory -Path $ResultsDir -Force | Out-Null
                }

                # Cadence gate: run if there is no prior result (first run post-bootstrap),
                # otherwise only when the newest result is older than $IntervalHours. Match only
                # fleetbench cpu envelopes (`<ts>_<host>_cpu.json`); the Defender guard and
                # Write-FleetbenchStatus share this dir with `*_status.json` siblings that must
                # not be mistaken for a prior benchmark run.
                $newest = Get-ChildItem -Path (Join-Path $ResultsDir '*_cpu.json') -ErrorAction SilentlyContinue |
                    Sort-Object LastWriteTime -Descending | Select-Object -First 1
                if ($forceDeployment) {
                    Write-Log -message ('{0} :: deployment override; running a fresh benchmark.' -f $MyInvocation.MyCommand.Name) -severity 'INFO'
                }
                elseif ($newest) {
                    $ageHours = ((Get-Date).ToUniversalTime() - $newest.LastWriteTimeUtc).TotalHours
                    if ($ageHours -le $IntervalHours) {
                        Write-Log -message ('{0} :: last benchmark {1:N1}h ago (<= {2}h); skipping.' -f $($MyInvocation.MyCommand.Name), $ageHours, $IntervalHours) -severity 'INFO'
                        return
                    }
                }
                else {
                    Write-Log -message ('{0} :: no prior result; running first post-bootstrap benchmark.' -f $($MyInvocation.MyCommand.Name)) -severity 'INFO'
                }

                # Run the benchmark to completion (blocks ~duration) BEFORE worker-runner starts.
                $stamp      = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH-mm-ssZ')
                $stampIso   = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
                $outFile    = Join-Path $ResultsDir ('{0}_{1}_cpu.json' -f $stamp, $env:COMPUTERNAME)
                $statusFile = Join-Path $ResultsDir 'fleetbench_status.json'
                Write-Log -message ('{0} :: running fleetbench cpu --mode {1} --duration {2} ...' -f $($MyInvocation.MyCommand.Name), $Mode, $Duration) -severity 'INFO'

                # RELOPS-2402: signal gw_exe_check that a benchmark is in progress. This call blocks
                # ~15 min while worker-runner is intentionally not yet started, which can push uptime
                # past gw_exe_check's 15-min grace period and trip its watchdog into a needless
                # reboot/PXE. The marker is the run's UTC start time; gw_exe_check ignores a stale
                # marker so a crash/reboot mid-run cannot disable the watchdog. Written at Machine
                # scope (registry) so the separately-scheduled gw_exe_check process reads it live.
                [Environment]::SetEnvironmentVariable('MOZ_FLEETBENCH_RUNNING', (Get-Date).ToUniversalTime().ToString('o'), 'Machine')
                Write-Log -message ('{0} :: MOZ_FLEETBENCH_RUNNING set (machine)' -f $($MyInvocation.MyCommand.Name)) -severity 'DEBUG'
                $benchmarkExit = $null
                $benchmarkTimer = $null
                try {
                    if (Test-Path -LiteralPath $timingScript -PathType Leaf) {
                        & $timingScript -Event fleetbench_start
                    }
                    $benchmarkTimer = [Diagnostics.Stopwatch]::StartNew()
                    $json = & $exePath cpu --mode $Mode --duration $Duration --json 2>$null | Out-String
                    $benchmarkExit = $LASTEXITCODE
                }
                finally {
                    $benchmarkEnd = [datetimeoffset]::UtcNow
                    $benchmarkDuration = if ($benchmarkTimer) { $benchmarkTimer.Elapsed.TotalSeconds }
                    [Environment]::SetEnvironmentVariable('MOZ_FLEETBENCH_RUNNING', $null, 'Machine')
                    Write-Log -message ('{0} :: MOZ_FLEETBENCH_RUNNING cleared (machine)' -f $($MyInvocation.MyCommand.Name)) -severity 'DEBUG'
                    if (Test-Path -LiteralPath $timingScript -PathType Leaf) {
                        $detail = if ($null -eq $benchmarkExit) { 'interrupted' } else { "exit=$benchmarkExit" }
                        & $timingScript -Event fleetbench_end -Timestamp $benchmarkEnd -Since fleetbench_start -Detail $detail -DurationSeconds $benchmarkDuration
                    }
                }
                if ($benchmarkExit -ne 0 -or [string]::IsNullOrWhiteSpace($json)) {
                    Write-Log -message ('{0} :: fleetbench run failed (exit {1}).' -f $($MyInvocation.MyCommand.Name), $benchmarkExit) -severity 'ERROR'
                    return
                }

                # Publish only complete results so an interrupted write cannot suppress a retry.
                $json | Out-File -FilePath "$outFile.partial" -Encoding utf8 -ErrorAction Stop
                Move-Item -LiteralPath "$outFile.partial" -Destination $outFile -Force -ErrorAction Stop
                if ($forceDeployment) {
                    New-ItemProperty -LiteralPath $roninKey -Name fleetbench_deployment_complete -Value $deployment.fleetbench_deployment -PropertyType String -Force -ErrorAction Stop | Out-Null
                }
                Write-Log -message ('{0} :: result saved to {1}' -f $($MyInvocation.MyCommand.Name), $outFile) -severity 'INFO'

                # ---- Evaluation ----
                $metrics = Get-FleetbenchMetrics -Json $json
                if (-not $metrics.Ok) {
                    Write-Log -message ('{0} :: result saved but metrics could not be parsed; skipping evaluation.' -f $($MyInvocation.MyCommand.Name)) -severity 'WARN'
                    Write-FleetbenchStatus -Path $statusFile -Status ([pscustomobject]@{
                        timestamp_utc = $stampIso; host = $env:COMPUTERNAME; model = $Model
                        hw_type = 'unknown'; verdict = 'UNKNOWN'; min_pct = $null; mean_pct = $null
                        tput_cv = $null; iterations = $null; drift = $false; drift_note = 'unparseable'
                        var_min_delta = $null; var_mean_delta = $null; var_iter_pct = $null; first_run = $null
                    })
                    return
                }

                # Hardware identification (done here in the maintain script).
                if ([string]::IsNullOrWhiteSpace($Model)) {
                    try { $Model = (Get-CimInstance -ClassName Win32_ComputerSystem).Model } catch { $Model = '' }
                }

                $hw = Get-FleetbenchHardwareBaseline -Model $Model -BaselinePath $BaselinePath
                if (-not $hw) {
                    # Unknown / unlisted hardware type: log metrics, do NOT error and do NOT block.
                    Write-Log -message ('{0} :: hardware type for model "{1}" not found in baselines ({2}); logging metrics only (min%base={3:N0} mean%base={4:N0} tputCV={5:N0}% iters={6}). No pass/fail evaluation.' -f $($MyInvocation.MyCommand.Name), $Model, $BaselinePath, $metrics.MinPct, $metrics.MeanPct, $metrics.TputCV, $metrics.Iterations) -severity 'WARN'
                    Write-FleetbenchStatus -Path $statusFile -Status ([pscustomobject]@{
                        timestamp_utc = $stampIso; host = $env:COMPUTERNAME; model = $Model
                        hw_type = 'unknown'; verdict = 'UNEVALUATED'
                        min_pct = [math]::Round($metrics.MinPct, 1); mean_pct = [math]::Round($metrics.MeanPct, 1)
                        tput_cv = [math]::Round($metrics.TputCV, 1); iterations = $metrics.Iterations
                        drift = $false; drift_note = 'hardware_type_not_in_baselines'
                        var_min_delta = $null; var_mean_delta = $null; var_iter_pct = $null; first_run = $null
                    })
                    return
                }

                # Absolute pass/fail against the locked known-good range for this hardware type.
                $verdict = Get-FleetbenchVerdict -Metrics $metrics -Thresholds $hw.Config.thresholds
                $sev = switch ($verdict) { 'BAD' { 'ERROR' } 'GOOD' { 'INFO' } default { 'WARN' } }
                Write-Log -message ('{0} :: hw={1} model={2} verdict={3} min%base={4:N0} mean%base={5:N0} tputCV={6:N0}% iters={7}' -f $($MyInvocation.MyCommand.Name), $hw.Type, $Model, $verdict, $metrics.MinPct, $metrics.MeanPct, $metrics.TputCV, $metrics.Iterations) -severity $sev

                # Variance vs this node's FIRST run (its initial baseline) - catches gradual decline.
                $variance = Get-FleetbenchVariance -Current $metrics -ResultsDir $ResultsDir -DropOff $hw.Config.drop_off -ExcludeFile $outFile
                if ($variance.Drift) {
                    Write-Log -message ('{0} :: VARIANCE vs first run ({1}): {2}' -f $($MyInvocation.MyCommand.Name), $variance.FirstRun, $variance.Note) -severity 'WARN'
                }
                else {
                    Write-Log -message ('{0} :: variance ok ({1})' -f $($MyInvocation.MyCommand.Name), $variance.Note) -severity 'INFO'
                }

                # Persist the latest status for NSClient++ -> Marlin reporting.
                Write-FleetbenchStatus -Path $statusFile -Status ([pscustomobject]@{
                    timestamp_utc = $stampIso; host = $env:COMPUTERNAME; model = $Model
                    hw_type = $hw.Type; verdict = $verdict
                    min_pct = [math]::Round($metrics.MinPct, 1); mean_pct = [math]::Round($metrics.MeanPct, 1)
                    tput_cv = [math]::Round($metrics.TputCV, 1); iterations = $metrics.Iterations
                    drift = $variance.Drift; drift_note = $variance.Note
                    var_min_delta = $variance.DeltaMin; var_mean_delta = $variance.DeltaMean
                    var_iter_pct = $variance.DeltaIterPct; first_run = $variance.FirstRun
                })
            }
            catch {
                # Health check must never block worker-runner from starting.
                Write-Log -message ('{0} :: error: {1}' -f $($MyInvocation.MyCommand.Name), $_.Exception.Message) -severity 'WARN'
            }
        }
        catch {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
            throw
        }
    }
    end {
        try {
            Write-Log -message ('{0} :: end - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
        }
        finally {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
        }
    }
}

function Write-DefenderStatus {
    # Persist guard diagnostics separately from the live NSClient++ check. Best-effort.
    param (
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] $Status
    )
    $functionStartedUtc = [datetimeoffset]::UtcNow
    $functionTimer = [Diagnostics.Stopwatch]::StartNew()
    $functionInvocationId = [guid]::NewGuid()
    if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
    try {
        try {
            $Status | ConvertTo-Json -Compress | Out-File -FilePath $Path -Encoding utf8
        }
        catch {
            Write-Log -message ('Write-DefenderStatus :: failed: {0}' -f $_.Exception.Message) -severity 'WARN'
        }
    }
    finally {
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
    }
}

function Invoke-DefenderRealtimeGuard {
    # Ensure Windows Defender real-time / on-access scanning is OFF before worker-runner.
    #
    # On this fleet Tamper Protection is ENFORCED (cannot be disabled in-OS), so the
    # supported toggles (Set-MpPreference, sc config WdFilter, fltmc unload, the policy
    # registry values) are all blocked or ignored. The only lever that works is renaming
    # the Defender driver binaries (WdFilter/WdBoot/WdNisDrv) - done below Tamper's reach
    # via takeown - which takes effect on the NEXT boot. WdFilter is a BOOT-START
    # minifilter, so a boot that follows a Defender platform update (which restores
    # WdFilter.sys) comes up with on-access scanning ACTIVE for the whole session.
    #
    # This guard runs at boot, before worker-runner. It: (1) re-renames any restored
    # driver so the next boot is clean, (2) tries the supported in-session unload (works
    # only if Tamper happens to be off, e.g. a Tamper-off image), and (3) if the filter is
    # still running under Tamper, reboots ONCE (boot-loop guarded) so the node comes up
    # clean before any CI task runs. Writes defender_status.json for Marlin/Grafana.
    param (
        [string] $StatusDir   = 'D:\fleetbench\results',  # dir NSClient++ already reads
        [int]    $MaxReboots  = 1,                         # max reboots per restore event
        [int]    $CooldownMin = 60                         # suppress re-reboot within this window
    )
    begin {
        $functionStartedUtc = [datetimeoffset]::UtcNow
        $functionTimer = [Diagnostics.Stopwatch]::StartNew()
        $functionInvocationId = [guid]::NewGuid()
        if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -Start }
        Write-Log -message ('{0} :: begin - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
    }
    process {
        try {
            try {
                $drvDir = Join-Path $env:SystemRoot 'System32\drivers'
                # Windows 11 24H2 hardware images load WdFilter from drivers\wd;
                # older layouts may use the top-level path.
                $wdFilterPaths = @(Get-WdFilterDriverPaths -DriverDirectory $drvDir)
                $drivers = @(
                    [pscustomobject]@{ Name = 'WdFilter'; Path = $wdFilterPaths[0] }
                    [pscustomobject]@{ Name = 'WdFilter'; Path = $wdFilterPaths[1] }
                    [pscustomobject]@{ Name = 'WdBoot'; Path = (Join-Path $drvDir 'WdBoot.sys') }
                    [pscustomobject]@{ Name = 'WdNisDrv'; Path = (Join-Path $drvDir 'WdNisDrv.sys') }
                )
                if (-not (Test-Path $StatusDir)) { New-Item -ItemType Directory -Path $StatusDir -Force | Out-Null }
                $statusFile = Join-Path $StatusDir 'defender_status.json'
                $markerFile = Join-Path $StatusDir 'defender_guard.json'

                # (0) Blanket on-access path exclusions for the CI volumes. Unlike the AV
                # engine/services, GP-managed exclusions ARE writable and honored under Tamper
                # Protection, so even on a boot where WdFilter is still loaded (right after a
                # Defender platform update, before the reboot below) on-access scanning of the
                # work volumes is skipped. Re-asserted every boot in case an update clears them.
                try {
                    $exRoot  = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Exclusions'
                    $exPaths = Join-Path $exRoot 'Paths'
                    foreach ($k in @($exRoot, $exPaths)) { if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null } }
                    Set-ItemProperty -Path $exRoot -Name 'Exclusions_Paths' -Value 1 -Type DWord
                    foreach ($p in @('C:\', 'D:\')) {
                        if (Test-Path -LiteralPath $p) {
                            New-ItemProperty -Path $exPaths -Name $p -Value 0 -PropertyType DWord -Force | Out-Null
                        }
                    }
                }
                catch {
                    Write-Log -message ('{0} :: exclusion set partial: {1}' -f $($MyInvocation.MyCommand.Name), $_.Exception.Message) -severity 'WARN'
                }

                # (1) Re-disable persistently: rename any restored driver binaries so the NEXT
                # boot comes up clean. No-op when already renamed (the normal steady state).
                # shortcut: platform-managed drivers can be restaged despite inbox renames; use a Tamper-off image when this occurs.
                $renamed = @()
                foreach ($driver in $drivers) {
                    $d   = $driver.Name
                    $sys = $driver.Path
                    if (Test-Path -LiteralPath $sys) {
                        try {
                            if (Rename-DefenderDriver -Name $d -Path $sys) {
                                $renamed += $sys.Substring($drvDir.Length + 1)
                            }
                        }
                        catch {
                            Write-Log -message ('{0} :: could not rename {1}: {2}' -f $($MyInvocation.MyCommand.Name), $sys, $_.Exception.Message) -severity 'WARN'
                        }
                    }
                }
                $wdfilterSysPresent = $false
                foreach ($path in $wdFilterPaths) {
                    if (Test-Path -LiteralPath $path) { $wdfilterSysPresent = $true; break }
                }
                if ($renamed.Count) {
                    Write-Log -message ('{0} :: renamed restored Defender driver(s): {1} (likely a Defender platform update)' -f $($MyInvocation.MyCommand.Name), ($renamed -join ',')) -severity 'WARN'
                }

                # Is the on-access minifilter running right now?
                $wdfRunning = $false
                try { $wdfRunning = (((& "$env:SystemRoot\System32\sc.exe" query WdFilter 2>$null) | Select-String 'STATE') -match 'RUNNING') } catch { }
                $tamper = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows Defender\Features' -ErrorAction SilentlyContinue).TamperProtection

                $action = if ($renamed.Count) { 'renamed_only' } else { 'none' }

                if ($wdfRunning) {
                    # Try the supported in-session unload first (succeeds only if Tamper is OFF).
                    try {
                        $u = & "$env:SystemRoot\System32\fltMC.exe" unload WdFilter 2>&1
                        if ($LASTEXITCODE -eq 0) {
                            Start-Sleep -Seconds 2
                            $wdfRunning = (((& "$env:SystemRoot\System32\sc.exe" query WdFilter 2>$null) | Select-String 'STATE') -match 'RUNNING')
                            if (-not $wdfRunning) {
                                $action = 'unloaded'
                                Write-Log -message ('{0} :: WdFilter unloaded in-session (Tamper Protection off).' -f $($MyInvocation.MyCommand.Name)) -severity 'WARN'
                            }
                        }
                        else {
                            Write-Log -message ('{0} :: fltmc unload blocked (Tamper Protection on): {1}' -f $($MyInvocation.MyCommand.Name), ($u -join ' ')) -severity 'INFO'
                        }
                    }
                    catch { }
                }

                if ($wdfRunning) {
                    # Cannot unload under Tamper. The .sys is now renamed, so a reboot yields a
                    # clean boot. Reboot once, boot-loop guarded by a marker file.
                    $count = 0; $lastUtc = $null
                    if (Test-Path $markerFile) {
                        try {
                            $m = Get-Content -LiteralPath $markerFile -Raw | ConvertFrom-Json
                            $count = [int]$m.reboot_count
                            $lastUtc = [datetime]$m.last_reboot_utc
                        }
                        catch { }
                    }
                    $now = (Get-Date).ToUniversalTime()
                    $withinCooldown = $false
                    if ($lastUtc) { $withinCooldown = ((($now) - $lastUtc.ToUniversalTime()).TotalMinutes -lt $CooldownMin) }

                    if ($count -ge $MaxReboots -and $withinCooldown) {
                        # Already rebooted recently and it is STILL active -> stop, do not loop.
                        $action = 'degraded'
                        Write-Log -message ('{0} :: WdFilter STILL ACTIVE after {1} reboot(s) within {2}m; proceeding WITHOUT another reboot to avoid a boot loop. On-access scanning may affect this session. Driver renamed for next clean boot.' -f $($MyInvocation.MyCommand.Name), $count, $CooldownMin) -severity 'ERROR'
                    }
                    else {
                        $newCount = if ($withinCooldown) { $count + 1 } else { 1 }
                        ([pscustomobject]@{ reboot_count = $newCount; last_reboot_utc = $now.ToString('o') } | ConvertTo-Json -Compress) | Out-File -FilePath $markerFile -Encoding utf8
                        $action = 'renamed_reboot'
                        Write-DefenderStatus -Path $statusFile -Status ([pscustomobject]@{
                            timestamp_utc     = $now.ToString('yyyy-MM-ddTHH:mm:ssZ'); host = $env:COMPUTERNAME
                            wdfilter_running  = $true; sys_renamed = (-not $wdfilterSysPresent)
                            tamper_protection = $tamper; action = $action; reboot_count = $newCount
                        })
                        Write-Log -message ('{0} :: WdFilter active under Tamper; renamed driver(s) and rebooting (#{1}) to clear on-access scanning before worker-runner.' -f $($MyInvocation.MyCommand.Name), $newCount) -severity 'WARN'
                        Restart-Computer -Force
                        exit
                    }
                }
                else {
                    # Clean: not running. Clear the reboot marker so a future event starts fresh.
                    if (Test-Path $markerFile) { Remove-Item -LiteralPath $markerFile -Force -ErrorAction SilentlyContinue }
                }

                Write-DefenderStatus -Path $statusFile -Status ([pscustomobject]@{
                    timestamp_utc     = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'); host = $env:COMPUTERNAME
                    wdfilter_running  = $wdfRunning; sys_renamed = (-not $wdfilterSysPresent)
                    tamper_protection = $tamper; action = $action; reboot_count = 0
                })
            }
            catch {
                # Must never block worker-runner from starting.
                Write-Log -message ('{0} :: error: {1}' -f $($MyInvocation.MyCommand.Name), $_.Exception.Message) -severity 'WARN'
            }
        }
        catch {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
            throw
        }
    }
    end {
        try {
            Write-Log -message ('{0} :: end - {1:o}' -f $($MyInvocation.MyCommand.Name), (Get-Date).ToUniversalTime()) -severity 'DEBUG'
        }
        finally {
            if (${function:Write-DeploymentFunctionTiming}) { Write-DeploymentFunctionTiming $MyInvocation.MyCommand.Name $functionStartedUtc $functionInvocationId -DurationSeconds $functionTimer.Elapsed.TotalSeconds }
        }
    }
}

Write-Log -message ('{0} :: maintained system started' -f $($MyInvocation.MyCommand.Name)) -severity 'DEBUG'
if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) {
    Write-Log -message ('{0} :: No user logged in (no explorer.exe); sleeping 60s' -f $($MyInvocation.MyCommand.Name)) -severity 'DEBUG'
    Start-Sleep -Seconds 60
}
## Bug https://bugzilla.mozilla.org/show_bug.cgi?id=1910123
## Original heuristic reimaged when CurrentRefreshRate != 60. That is a fragile proxy: these NUCs run
## through a Raritan KVM whose EDID advertises 64 Hz, so a HEALTHY node reports 64 (not 60), while a
## BAD node (Intel GPU driver not loaded -> Microsoft Basic Display Adapter) reports the sentinel 1.
## The REAL signal is the ADAPTER: a node still on the generic Microsoft Basic Display Adapter has no
## working Intel GPU driver and is a bad environment. Check that directly instead of the refresh number.
## This is also KVM-independent - the Intel driver binds the iGPU whether or not a Raritan session is
## open (the KVM is closed during test runs), so the adapter check holds headless; the refresh rate would
## not. 60-vs-64 is intentionally NOT considered - only "is the real Intel GPU in use".
$hardware = Get-CimInstance -ClassName Win32_ComputerSystem | Select-Object -Property Manufacturer, Model
$model = $hardware.Model
$videoControllers = @(Get-CimInstance Win32_VideoController | Select-Object -ExpandProperty Name)
$refresh_rate = (Get-WmiObject win32_videocontroller).CurrentRefreshRate
## "Real" GPU = any present controller that isn't the generic Microsoft fallback (Basic Display Adapter /
## Basic Render) or the Hyper-V ghost. If none, the Intel driver never bound.
$realGpu = $videoControllers | Where-Object { $_ -notmatch 'Basic Display Adapter|Basic Render|Hyper-V Video' }
if (-not $realGpu) {
    ## The node fell back to the generic Microsoft adapter = the Intel GPU driver never bound = a bad
    ## environment. The golden WIM bakes in the Intel graphics driver (RELOPS-2487, proven on nuc13-160:
    ## Intel Iris Xe @ 60), so a healthy node comes up on the real Intel adapter; a generic-adapter node
    ## should reimage to recover.
    Write-Log -message ('{0} :: Display on GENERIC adapter ({1}); Intel GPU driver not loaded (refresh {2}). Reimaging {3}' -f $($MyInvocation.MyCommand.Name), ($videoControllers -join ', '), $refresh_rate, $ENV:COMPUTERNAME) -severity 'DEBUG'
    Set-PXE
}
else {
    Write-Log -message ('{0} :: Display driver OK ({1}), refresh rate {2}' -f $($MyInvocation.MyCommand.Name), ($realGpu -join ', '), $refresh_rate) -severity 'DEBUG'
}

$bootstrap_stage = (Get-ItemProperty -path "HKLM:\SOFTWARE\Mozilla\ronin_puppet").bootstrap_stage
If ($bootstrap_stage -eq 'complete') {
    CompareConfigBasic
    Start-Sleep -Seconds 2
    Run-MaintainSystem
    ## We're getting user profile corruption errors, so let's check that the user is logged in using quser.exe
    for ($i = 0; $i -lt 3; $i++) {
        $loggedInUser = (Get-LoggedInUser).UserName -replace ">"
        if ($loggedInUser -notmatch "task") {
            Write-Log -message  ('{0} :: User logged in: {1}' -f $($MyInvocation.MyCommand.Name), $loggedInUser) -severity 'DEBUG'
            Start-Sleep -Seconds 10
        }
        else {
            Write-Log -message  ('{0} :: User logged in: {1}' -f $($MyInvocation.MyCommand.Name), $loggedInUser) -severity 'DEBUG'
            break
        }
    }
    ## Let's make sure the machine is online before checking the internet
    Test-ConnectionUntilOnline

    # Disabled: driver renames do not reliably stop Defender and cause unnecessary reboots.
    # Invoke-DefenderRealtimeGuard

    # RELOPS-2575: use Google's MSI directly; refresh failures must not trigger PXE.
    $chrome_script = Join-Path $PSScriptRoot 'Update-GoogleChrome.ps1'
    if (Test-Path $chrome_script) {
        try {
            & $chrome_script
        } catch {
            Write-Log -message ('Chrome refresh failed: {0}' -f $_.Exception.Message) -severity 'WARN'
        }
    }
    else {
        Write-Log -message ('{0} :: Update-GoogleChrome.ps1 not found at {1}' -f $($MyInvocation.MyCommand.Name), $chrome_script) -severity 'WARN'
    }
    # Wait for task-user-init (Win11 UI hardening) to complete before starting worker-runner
    $ready = Wait-ForUserInitReady -TimeoutSeconds 1200 -PollSeconds 3

    # Delete the env var either way to avoid it sticking around forever
    try {
        [Environment]::SetEnvironmentVariable('MOZ_GW_UI_READY', $null, 'Machine')
        Write-Log -message "MOZ_GW_UI_READY :: cleared (machine)" -severity 'DEBUG'
    } catch {
        Write-Log -message ("MOZ_GW_UI_READY :: failed to clear: {0}" -f $_.Exception.Message) -severity 'WARN'
    }

    if (-not $ready) {
        # If you prefer fail-closed (PXE) instead, change this behavior.
        Write-Log -message "MOZ_GW_UI_READY :: proceeding despite timeout" -severity 'WARN'
    }
    # RELOPS-2402: run the fleetbench hardware-health benchmark to completion BEFORE
    # starting worker-runner. Hardware-only (this maintainsystem script is datacenter).
    # $model is identified above from Win32_ComputerSystem.Model.
    Invoke-FleetbenchCheck -Model $model
    StartWorkerRunner
    Update-WorkerStartupTiming
    Exit-PSSession
}
else {
    Write-Log -message  ('{0} :: Bootstrap has not completed. EXITING!' -f $($MyInvocation.MyCommand.Name)) -severity 'DEBUG'
    Exit-PSSession
}
