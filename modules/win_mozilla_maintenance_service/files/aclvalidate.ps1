# specify folder
$folder = 'C:\Program Files (x86)\Mozilla Maintenance Service'

# The installer can still be creating the folder. Do not sleep when it exists.
$deadline = (Get-Date).AddMinutes(5)
while (-Not (Test-Path -Path $folder)) {
    if ((Get-Date) -gt $deadline) {
        Write-Host "Unable to find $folder"
        exit 1
    }
    Start-Sleep -Seconds 1
}

# set the new ACL object
$acl = Get-Acl $folder

$everyone = $acl.Access | Where-Object {$PSItem.IdentityReference -eq "Everyone"}

foreach ($access in $everyone) {
    if ($access.IdentityReference -eq "Everyone" -and
        $access.FileSystemRights -eq "FullControl" -and
        $access.InheritanceFlags -eq "ContainerInherit, ObjectInherit" -and
        $access.AccessControlType -eq "Allow") {
        Write-host "Permission set on $folder"
        exit 0
    }
    else {
        Write-host "Permissions not set on $folder"
        exit 1
    }
}

# No "Everyone" ACE found
Write-host "No Everyone permission found on $folder"
exit 1
