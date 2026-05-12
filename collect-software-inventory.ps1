# Collect installed software inventory for security audit preparation.
# Usage:
#   irm https://raw.githubusercontent.com/<owner>/<repo>/main/collect-software-inventory.ps1 | iex
#
# Output:
#   Desktop\software_inventory_<UserName>.csv

$ErrorActionPreference = "SilentlyContinue"

$displayUserName = $null

try {
    $userAccount = Get-CimInstance Win32_UserAccount -Filter "Name='$env:USERNAME'"
    if ($userAccount -and -not [string]::IsNullOrWhiteSpace($userAccount.FullName)) {
        $displayUserName = $userAccount.FullName
    }
} catch {
    $displayUserName = $null
}

if ([string]::IsNullOrWhiteSpace($displayUserName)) {
    $displayUserName = $env:USERNAME
}

$safeUserName = $displayUserName -replace '[\\/:*?"<>|]', '_'
$outputPath = Join-Path $env:USERPROFILE "Desktop\software_inventory_$safeUserName.csv"

$items = @()

$registryPaths = @(
    "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*"
)

foreach ($path in $registryPaths) {
    Get-ItemProperty $path |
        Where-Object { $_.DisplayName } |
        ForEach-Object {
            $items += [PSCustomObject]@{
                UserName        = $displayUserName
                Source          = "Registry"
                Name            = $_.DisplayName
                Version         = $_.DisplayVersion
                Publisher       = $_.Publisher
                InstallLocation = $_.InstallLocation
            }
        }
}

Get-AppxPackage |
    Where-Object {
        $_.Name -notlike "Microsoft.Windows.*" -and
        $_.Name -notlike "Microsoft.UI.*" -and
        $_.Name -notlike "Microsoft.NET.*" -and
        $_.Name -notlike "Microsoft.VCLibs*"
    } |
    ForEach-Object {
        $items += [PSCustomObject]@{
            UserName        = $displayUserName
            Source          = "Appx"
            Name            = $_.Name
            Version         = $_.Version
            Publisher       = $_.Publisher
            InstallLocation = $_.InstallLocation
        }
    }

$items |
    Sort-Object Name, Version, Publisher -Unique |
    Export-Csv -Path $outputPath -NoTypeInformation -Encoding UTF8

Write-Host ""
Write-Host "Software inventory has been exported:"
Write-Host $outputPath
Write-Host ""
Write-Host "Please send this CSV file to the audit document owner."
