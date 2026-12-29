# Set up task storage before worker-runner starts. Never format an existing volume.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\configure_nvme_disk.ps1"

$workDrive = 'D:'
$volume = @(Get-Volume -FileSystemLabel 'Task Work Volume' -ErrorAction SilentlyContinue)
if ($volume.Count -gt 1) { throw 'More than one task work volume was found.' }

if ($volume.Count -eq 0) {
    $disk = Get-VirtualDisk -FriendlyName $virtualDiskName -ErrorAction SilentlyContinue | Get-Disk
    if (-not $disk) {
        $dataDisks = @(Wait-AzureNvmeDataDisks -WaitSeconds 30 -RetrySeconds 5)
        if ($dataDisks.Count -eq 1) {
            $disk = $dataDisks[0]
        } elseif ($dataDisks.Count -gt 1) {
            $disk = New-AzureNvmeStoragePool -DataDisks $dataDisks -PoolName $poolName -VirtualDiskName $virtualDiskName | Get-Disk
        }
    }

    if ($disk) {
        if ($disk.IsBoot -or $disk.IsSystem) { throw 'The work disk is an OS disk.' }
        if ($disk.IsOffline) { Set-Disk -Number $disk.Number -IsOffline $false }
        if ($disk.IsReadOnly) { Set-Disk -Number $disk.Number -IsReadOnly $false }
        if ($disk.PartitionStyle -eq 'RAW') {
            Initialize-Disk -Number $disk.Number -PartitionStyle GPT | Out-Null
        }
        $partition = @(Get-Partition -DiskNumber $disk.Number | Where-Object Type -eq 'Basic')
        if ($partition.Count -eq 0) {
            $partition = @(New-Partition -DiskNumber $disk.Number -UseMaximumSize)
        }
        if ($partition.Count -ne 1) { throw 'The work disk must have one data partition.' }
        $existing = $partition[0] | Get-Volume
        if ($existing.FileSystem) { throw 'Refusing to format an existing work disk file system.' }
        $format = @{ Partition = $partition[0]; NewFileSystemLabel = 'Task Work Volume'; Confirm = $false }
        if ([Environment]::OSVersion.Version.Build -ge 26100) {
            $format.DevDrive = $true
        } else {
            $format.FileSystem = 'NTFS'
        }
        $volume = @(Format-Volume @format)
    }
}

if ($volume.Count -eq 1) {
    $partition = $volume[0] | Get-Partition
    Move-CdRomFromTemporaryDrive -DriveLetter $driveLetter
    if ($partition.DriveLetter -ne $driveLetter) {
        Set-Partition -InputObject $partition -NewDriveLetter $driveLetter
    }
    if ($volume[0].FileSystem -eq 'ReFS') {
        $devDrive = fsutil.exe devdrv query $workDrive
        if ($LASTEXITCODE -ne 0) { throw 'Cannot query the task Dev Drive.' }
        if ($devDrive -notcontains 'This is a trusted developer volume.') {
            fsutil.exe devdrv trust $workDrive
            if ($LASTEXITCODE -ne 0) { throw 'Cannot trust the task Dev Drive.' }
        }
    }
}

# Older Azure SKUs can keep their existing NTFS temporary volume.
$ready = Get-ReadyTemporaryVolume -DriveLetter $driveLetter
if (-not $ready -or $ready.FileSystem -notin @('NTFS', 'ReFS')) {
    throw 'Task storage requires a fixed NTFS or ReFS volume on D:.'
}
$workDisk = Get-Partition -DriveLetter $driveLetter | Get-Disk
if (-not $workDisk -or $workDisk.IsBoot -or $workDisk.IsSystem) {
    throw 'Task storage on D: must be on a data disk.'
}

# Set an owner and permissions, but only if they differ: Windows also updates
# everything below the directory, which is slow once caches exist.
function Set-DirectorySddl($Path, $Sddl) {
    $sections = [Security.AccessControl.AccessControlSections]'Owner, Access'
    $acl = [Security.AccessControl.DirectorySecurity]::new()
    $acl.SetSecurityDescriptorSddlForm($Sddl, $sections)
    $wanted = $acl.GetSecurityDescriptorSddlForm($sections)
    $current = { (Get-Acl -LiteralPath $Path).GetSecurityDescriptorSddlForm($sections) -replace 'D:PAI', 'D:P' }
    if ((& $current) -ne $wanted) {
        Set-Acl -LiteralPath $Path -AclObject $acl
        if ((& $current) -ne $wanted) { throw "Could not set the permissions of $Path." }
    }
}

# generic-worker refuses to start if anyone other than SYSTEM and
# Administrators can change these directories, or replace them through the
# volume root, or read its caches and downloads.
# The root gets the permissions Windows gives C:\. Users can still create
# directories in it, and read and write what they inherit from it.
Set-DirectorySddl "$workDrive\" 'O:BAD:P(A;;LC;;;AU)(A;OICIIO;SDGXGWGR;;;AU)(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1200a9;;;BU)'
$private = 'O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)'
$permissions = @{
    # Users can list tasks, as they can C:\Users.
    tasks     = "$private(A;;0x1200a9;;;BU)"
    caches    = $private
    downloads = $private
}

foreach ($name in @('tasks', 'caches', 'downloads')) {
    $path = "$workDrive\$name"
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Task storage must be a real directory: $path."
    }
    New-Item -ItemType Directory -Path $path -Force | Out-Null
    Set-DirectorySddl $path $permissions[$name]
}

Write-Output "Task storage is ready on $workDrive."
