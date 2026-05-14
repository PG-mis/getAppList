# 收集目前電腦已安裝的軟體清單，供資安稽核盤點軟體白名單使用。
# 使用方式：
#   irm https://raw.githubusercontent.com/<owner>/<repo>/main/collect-software-inventory.ps1 | iex
#
# 輸出位置：
#   桌面\software_inventory_<員工編號>_<姓名>.csv

# 避免某些電腦缺少欄位或查詢失敗時中斷整個盤點流程。
$ErrorActionPreference = "SilentlyContinue"

# 請員工自行輸入員工編號與姓名。
# 這兩個欄位會輸出到 CSV，方便後續依人員彙整軟體清單。
$employeeId = Read-Host "請輸入員工編號"
$employeeName = Read-Host "請輸入姓名"

# UserName 使用目前登入 Windows 的帳號，不要求員工自行輸入。
# 這可以用來比對實際執行盤點的 Windows 使用者。
$userName = $env:USERNAME

# 記錄電腦名稱，方便後續彙整時知道這份清單來自哪一台電腦。
$computerName = $env:COMPUTERNAME

# 主要 MAC 會優先選乙太網卡，其次 Wi-Fi。
# AllMacAddresses 會保留所有非藍牙的實體網卡 MAC，方便必要時追查。
$primaryMacAddress = ""
$primaryMacType = ""
$allMacAddresses = ""

# 讀取實體網卡資訊，並依名稱/描述判斷是 Ethernet、WiFi、Bluetooth 或其他類型。
try {
    $networkAdapters = Get-CimInstance Win32_NetworkAdapter |
        Where-Object {
            $_.PhysicalAdapter -eq $true -and
            $_.MACAddress
        } |
        ForEach-Object {
            $adapterType = "Other"
            $nameText = "$($_.Name) $($_.NetConnectionID) $($_.Description)"

            if ($nameText -match "(?i)bluetooth") {
                $adapterType = "Bluetooth"
            } elseif ($nameText -match "(?i)wi-?fi|wireless|wlan|802\.11") {
                $adapterType = "WiFi"
            } elseif ($nameText -match "(?i)ethernet|gbe|gigabit|realtek pcie|intel\(r\).*connection|lan") {
                $adapterType = "Ethernet"
            }

            [PSCustomObject]@{
                Name                = $_.Name
                NetConnectionID     = $_.NetConnectionID
                Description         = $_.Description
                MACAddress          = $_.MACAddress
                NetConnectionStatus = $_.NetConnectionStatus
                AdapterType         = $adapterType
                AdapterPriority     = if ($adapterType -eq "Ethernet") { 0 } elseif ($adapterType -eq "WiFi") { 1 } else { 9 }
            }
        }
} catch {
    $networkAdapters = @()
}

# 優先使用目前啟用中的乙太網卡 MAC；如果沒有，再使用啟用中的 Wi-Fi MAC。
$preferredAdapter = $networkAdapters |
    Where-Object { $_.AdapterType -in @("Ethernet", "WiFi") -and $_.NetConnectionStatus -eq 2 } |
    Sort-Object AdapterPriority, Name |
    Select-Object -First 1

# 如果目前沒有啟用中的乙太或 Wi-Fi，仍從實體乙太/Wi-Fi 網卡中挑一張，避免 MAC 欄位空白。
if (-not $preferredAdapter) {
    $preferredAdapter = $networkAdapters |
        Where-Object { $_.AdapterType -in @("Ethernet", "WiFi") } |
        Sort-Object AdapterPriority, Name |
        Select-Object -First 1
}

if ($preferredAdapter) {
    $primaryMacAddress = $preferredAdapter.MACAddress
    $primaryMacType = $preferredAdapter.AdapterType
}

# 彙整所有非藍牙的 MAC。
# 藍牙 MAC 通常不適合用來識別盤點用電腦，因此排除。
$allMacAddresses = ($networkAdapters |
    Where-Object { $_.AdapterType -ne "Bluetooth" } |
    Sort-Object AdapterPriority, MACAddress -Unique |
    ForEach-Object { "$($_.AdapterType):$($_.MACAddress)" }) -join "; "

# 將員工編號與姓名轉成可用於檔名的文字，避免出現 Windows 不允許的檔名字元。
$safeEmployeeId = $employeeId -replace '[\\/:*?"<>|]', "_"
$safeEmployeeName = $employeeName -replace '[\\/:*?"<>|]', "_"

if ([string]::IsNullOrWhiteSpace($safeEmployeeId)) {
    $safeEmployeeId = "UnknownID"
}

if ([string]::IsNullOrWhiteSpace($safeEmployeeName)) {
    $safeEmployeeName = $userName
}

# 取得真正的桌面路徑。
# 有些同仁可能把桌面改到 D 槽或 OneDrive，不能直接假設是 $env:USERPROFILE\Desktop。
try {
    $desktopPath = [Environment]::GetFolderPath("Desktop")
} catch {
    $desktopPath = ""
}

# 如果 Windows API 沒有回傳桌面路徑，才退回使用預設的使用者桌面路徑。
if ([string]::IsNullOrWhiteSpace($desktopPath)) {
    $desktopPath = Join-Path $env:USERPROFILE "Desktop"
}

# 如果桌面資料夾不存在，建立資料夾，避免匯出 CSV 時失敗。
if (-not (Test-Path $desktopPath)) {
    New-Item -Path $desktopPath -ItemType Directory -Force | Out-Null
}

# 輸出到目前使用者桌面，檔名含員工編號與姓名，方便收件後辨識。
$outputPath = Join-Path $desktopPath "software_inventory_${safeEmployeeId}_${safeEmployeeName}.csv"

$items = @()

# 從 Windows 登錄檔讀取傳統桌面程式安裝清單。
# 這是軟體盤點最主要的來源，多數 MSI/EXE 安裝的軟體都會出現在這裡。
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
                ComputerName    = $computerName
                EmployeeID      = $employeeId
                EmployeeName    = $employeeName
                UserName        = $userName
                MacAddress      = $primaryMacAddress
                MacType         = $primaryMacType
                AllMacAddresses = $allMacAddresses
                Source          = "Registry"
                Name            = $_.DisplayName
                Version         = $_.DisplayVersion
                Publisher       = $_.Publisher
                InstallLocation = $_.InstallLocation
            }
        }
}

# 讀取 Microsoft Store / Appx 類型的應用程式。
# 排除部分明顯的 Windows 系統元件，避免清單過度膨脹。
Get-AppxPackage |
    Where-Object {
        $_.Name -notlike "Microsoft.Windows.*" -and
        $_.Name -notlike "Microsoft.UI.*" -and
        $_.Name -notlike "Microsoft.NET.*" -and
        $_.Name -notlike "Microsoft.VCLibs*"
    } |
    ForEach-Object {
        $items += [PSCustomObject]@{
            ComputerName    = $computerName
            EmployeeID      = $employeeId
            EmployeeName    = $employeeName
            UserName        = $userName
            MacAddress      = $primaryMacAddress
            MacType         = $primaryMacType
            AllMacAddresses = $allMacAddresses
            Source          = "Appx"
            Name            = $_.Name
            Version         = $_.Version
            Publisher       = $_.Publisher
            InstallLocation = $_.InstallLocation
        }
    }

# 依軟體名稱、版本、發行者去除重複資料後匯出 CSV。
# 後續可以彙整多台電腦的 CSV，統計出現台數，再決定白名單與需申請軟體。
$items |
    Sort-Object Name, Version, Publisher -Unique |
    Export-Csv -Path $outputPath -NoTypeInformation -Encoding UTF8

# 給使用者明確的完成訊息與檔案位置。
Write-Host ""
Write-Host "軟體清單已經輸出至:"
Write-Host $outputPath
Write-Host ""
Write-Host "請將此檔案上傳至NAS指定路徑內"
