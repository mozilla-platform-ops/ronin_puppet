function Write-Log {
    param (
        [string] $message,
        [string] $severity = 'INFO',
        [string] $source = 'BootStrap',
        [string] $logName = 'Application'
    )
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
        Write-Host  -object $message -ForegroundColor $fc
    }
}

$SchTasksList = @(
    "AnalyzeSystem",
    "Cellular",
    "Consolidator",
    "Diagnostics",
    "FamilySafetyMonitor",
    "FamilySafetyRefreshTask",
    "MapsToastTask",
    "Microsoft Compatibility Appraiser",
    "Microsoft Compatibility Appraiser Exp",
    "Microsoft-Windows-DiskDiagnosticDataCollector",
    "NotificationTask",
    "ProcessMemoryDiagnosticEvents",
    "Proxy",
    "QueueReporting",
    "RecommendedTroubleshootingScanner",
    "RegIdleBackup",
    "RunFullMemoryDiagnostic",
    "ScheduledDefrag",
    "SpeechModelDownloadTask",
    "Sqm-Tasks",
    "SR",
    "StartComponentCleanup",
    "SmartScreenSpecific",
    "WindowsActionDialog",
    "WinSAT",
    "XblGameSaveTask",
    "UsbCeip",
    "VerifyWinRE",
    "Work Folders Logon Synchronization",
    "Work Folders Maintenance Work",
    "Restore",
    "MsCtfMonitor",
    # Windows 11 25H2 - Recall / WindowsAI tasks run on first boot
    "InitialConfiguration",
    "PolicyConfiguration",
    # Bug 2002658: toast tasks that steal focus from test windows
    "RecoverabilityToastTask",
    "WhesvcToast",
    # The image build compiles .NET native images. Do not compile on workers.
    ".NET Framework NGEN v4.0.30319",
    ".NET Framework NGEN v4.0.30319 64",
    ".NET Framework NGEN v4.0.30319 Critical",
    ".NET Framework NGEN v4.0.30319 64 Critical"
)

# One query is much faster than one Get-ScheduledTask call for each name.
Get-ScheduledTask | Where-Object { $_.TaskName -in $SchTasksList -and $_.State -ne 'Disabled' } | ForEach-Object {
    $task = $_
    Write-Log -Message ("{0} :: Disabling Scheduled Task: {1}" -f $($MyInvocation.MyCommand.Name), $task.TaskName) -severity 'DEBUG'
    try {
        Disable-ScheduledTask -InputObject $task -ErrorAction Stop | Out-Null
    }
    catch {
        Write-Log -Message ("{0} :: Failed to disable {1}: {2}" -f $($MyInvocation.MyCommand.Name), $task.TaskName, $_.Exception.Message) -severity 'WARN'
    }
}
