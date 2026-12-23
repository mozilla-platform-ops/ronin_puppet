$ErrorActionPreference = 'Stop'
$letter = 'R'
$label = 'FXCI Perf Debug Dev Drive'
$directory = Join-Path $env:ProgramFiles 'FXCI Perf Debug Storage'
$path = Join-Path $directory 'cache-test.vhdx'
$adminOnly = [Security.AccessControl.DirectorySecurity]::new()
$adminOnly.SetSecurityDescriptorSddlForm('D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)')

$defender = Get-MpComputerStatus
if (-not ($defender.RealTimeProtectionEnabled -and $defender.OnAccessProtectionEnabled)) {
    throw 'Defender real-time protection and on-access scanning must both be active.'
}

$occupied = Get-Volume -DriveLetter $letter -ErrorAction SilentlyContinue
$newImage = -not (Test-Path -LiteralPath $path)
if ($newImage) {
    if ($occupied) { throw 'R: is already occupied.' }
    if ((Get-Volume -DriveLetter C).SizeRemaining -lt 84GB) {
        throw 'C: needs 64 GiB for the Dev Drive and 20 GiB of staging headroom.'
    }
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    if ((Get-Item -LiteralPath $directory -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'The Dev Drive backing directory must be a real directory.'
    }
    Set-Acl -LiteralPath $directory -AclObject $adminOnly
    $plan = Join-Path $directory 'create-vhdx.txt'
    try {
        Set-Content -LiteralPath $plan -Encoding ascii -Value "create vdisk file=`"$path`" maximum=65536 type=expandable"
        & diskpart.exe /s $plan
        if ($LASTEXITCODE -or -not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw 'DiskPart did not create the experimental VHDX.'
        }
    } finally {
        Remove-Item -LiteralPath $plan -ErrorAction SilentlyContinue
    }
}

foreach ($itemPath in $directory,$path) {
    if ((Get-Item -LiteralPath $itemPath -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "The Dev Drive path must not be a reparse point: $itemPath"
    }
}
$image = Get-DiskImage -ImagePath $path
if (-not $image.Attached) {
    if ($occupied) { throw 'R: is already occupied.' }
    $image = Mount-DiskImage -ImagePath $path -NoDriveLetter -PassThru
}
$disk = $image | Get-Disk
if (@($disk).Count -ne 1 -or $disk.IsBoot -or $disk.IsSystem) {
    throw 'Expected exactly one data disk for the experimental VHDX.'
}
if ($newImage) {
    if ($disk.PartitionStyle -ne 'RAW') { throw 'Refusing to initialize a non-RAW disk.' }
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT
    $partition = New-Partition -DiskNumber $disk.Number -UseMaximumSize
    Format-Volume -Partition $partition -DevDrive -NewFileSystemLabel $label -Confirm:$false | Out-Null
}

$partition = Get-Partition -DiskNumber $disk.Number | Where-Object Type -eq 'Basic'
if (@($partition).Count -ne 1) { throw 'Expected one data partition on the experimental VHDX.' }
$volume = $partition | Get-Volume
if ($volume.FileSystem -ne 'ReFS' -or $volume.FileSystemLabel -ne $label) {
    throw 'Unexpected filesystem or label on the experimental VHDX.'
}
if ($partition.DriveLetter -ne $letter) {
    if ($occupied) { throw 'R: belongs to another volume.' }
    Set-Partition -InputObject $partition -NewDriveLetter $letter
}
if ($newImage) { Set-Acl -LiteralPath "${letter}:\" -AclObject $adminOnly }
& fsutil.exe devdrv query "${letter}:"
if ($LASTEXITCODE) { throw 'Could not query the experimental Dev Drive.' }
