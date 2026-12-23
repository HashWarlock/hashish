# On an elevated runner the default object owner can be an administrators
# group. Check the effective trustees on the directory and both files by SID.
$ErrorActionPreference = 'Stop'
$root = New-Item -ItemType Directory -Path (Join-Path $env:RUNNER_TEMP ([guid]::NewGuid().ToString()))
Copy-Item -LiteralPath 'examples/vroom/recovery' -Destination (Join-Path $root.FullName 'original') -Recurse
& ./bin/hashish.exe vroom recover-store original restored --root $root.FullName
if ($LASTEXITCODE -ne 0) { throw 'Could not publish the recovery sample' }

$destination = Get-Item -LiteralPath (Join-Path $root.FullName 'restored')
$files = @(Get-ChildItem -LiteralPath $destination.FullName -Force)
if ($files.Count -ne 2) { throw 'Expected both recovery files' }
$user = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$expected = @($user, 'S-1-5-18') | Sort-Object -Unique
foreach ($item in @($destination) + $files) {
    $acl = Get-Acl -LiteralPath $item.FullName
    $rules = @($acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]))
    $trustees = @($rules | ForEach-Object { $_.IdentityReference.Value } | Sort-Object)
    if (($trustees -join ',') -ne ($expected -join ',')) {
        throw 'Expected only the process user and SYSTEM'
    }
    if ($item.PSIsContainer -and !$acl.AreAccessRulesProtected) {
        throw 'The recovery directory must block inherited parent grants'
    }
    foreach ($rule in $rules) {
        if ($rule.AccessControlType -ne 'Allow' -or $rule.FileSystemRights -ne 'FullControl') {
            throw 'Unexpected recovery access rule'
        }
        if ($item.PSIsContainer -and ($rule.IsInherited -or
                $rule.InheritanceFlags -ne [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit')) {
            throw 'The folder grants must be explicit and inheritable'
        }
    }
}
Write-Output 'Verified private recovery grants on the directory and both files.'
