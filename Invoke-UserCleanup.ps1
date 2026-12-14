<#
.SYNOPSIS
    "User Clean Up" - resets a shared onboarding workstation between new hires.

.DESCRIPTION
    Run this on a local Windows 11 user account that has local admin rights.
    It does NOT delete the local Windows account itself. It:
      1. Clears saved Windows credentials and cached Microsoft/Work-School account tokens.
      2. Wipes signed-in accounts and all saved data for Edge, Chrome, Firefox, Brave, Opera/Opera GX.
      3. Clears temp files, Explorer history/MRU registry traces, thumbnail cache, jump lists,
         prefetch, and empties the Recycle Bin.
      4. Removes leftover personal files (documents/images) from Desktop, Documents, and
         Pictures, while leaving program icons/shortcuts and a set of protected Documents
         folders untouched.
      5. Rotates the local account password to the value of -PasswordPrefix (default:
         the $PasswordPrefix value set near the top of this script, "ChangeMe").
         Set your own value before deployment.
      6. Shows a single progress window while it works, then a one-time popup with the
         new password at the end.

    LIMITATION: If this Windows account's SIGN-IN itself was converted to a Microsoft
    Account (not just "connected" for Mail/Store/OneDrive), fully detaching that requires
    the interactive Settings UI ("Sign in with a local account instead") - there is no
    supported command-line way to do that safely. This script clears cached tokens for
    any *connected* Microsoft/Work account, which covers the normal onboarding-kiosk case
    of a local account with Mail/OneDrive/Store signed in.
#>

param(
    # Password assigned to the current local account at the end of the cleanup.
    # Change the default below, or pass -PasswordPrefix at launch. Use a value that
    # meets your organization's password policy.
    [string]$PasswordPrefix
)

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# -----------------------------------------------------------------
# Self-elevate if not already running as Administrator
# -----------------------------------------------------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
            ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin) {
    if ($PSCommandPath) {
        Start-Process powershell.exe -ArgumentList (@(
            "-NoProfile", "-STA", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`""
        ) + $(if ($PSBoundParameters.ContainsKey('PasswordPrefix') -and $PSBoundParameters['PasswordPrefix']) {
            @("-PasswordPrefix", "`"$($PSBoundParameters['PasswordPrefix'])`"")
        } else { @() })) -Verb RunAs
    } else {
        Start-Process -FilePath ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName) -Verb RunAs
    }
    exit
}

# Default password used when -PasswordPrefix is not supplied. Replace "ChangeMe"
# with your own value before deployment.
$PasswordPrefix = 'ChangeMe'
if ($PSBoundParameters.ContainsKey('PasswordPrefix') -and $PSBoundParameters['PasswordPrefix']) {
    $PasswordPrefix = $PSBoundParameters['PasswordPrefix']
}

$CurrentUser = $env:USERNAME
$UserProfile = $env:USERPROFILE

# -----------------------------------------------------------------
# Logging (silent to the user, for you to check afterward)
# -----------------------------------------------------------------
$stateDir = "C:\ProgramData\UserCleanup"
if (-not (Test-Path $stateDir)) { New-Item -Path $stateDir -ItemType Directory -Force | Out-Null }
try { (Get-Item $stateDir -Force).Attributes = 'Hidden' } catch {}
$logPath = Join-Path $stateDir "lastrun.log"

function Write-Log {
    param([string]$Message)
    try {
        $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
        Add-Content -Path $logPath -Value $line -Force
    } catch {}
}
Write-Log "===================================================="
Write-Log "Run started for account: $CurrentUser"

# -----------------------------------------------------------------
# Preserve the running tool itself before any cleanup. If this tool was launched from
# inside a OneDrive-redirected Desktop (very likely, since OneDrive Known Folder Move
# silently takes over "Desktop"), the upcoming OneDrive folder removal would otherwise
# delete the tool's own file out from under itself.
# -----------------------------------------------------------------
$selfPath = if ($PSCommandPath) { $PSCommandPath } else { [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName }
$localDesktop = Join-Path $UserProfile 'Desktop'
if (-not (Test-Path $localDesktop)) { New-Item -Path $localDesktop -ItemType Directory -Force | Out-Null }
if ($selfPath -and ((Split-Path $selfPath -Parent) -ne $localDesktop)) {
    try {
        Copy-Item -LiteralPath $selfPath -Destination (Join-Path $localDesktop (Split-Path $selfPath -Leaf)) -Force -ErrorAction SilentlyContinue
        Write-Log "Preserved a copy of the running tool at the true local Desktop: $selfPath -> $localDesktop"
    } catch {}
}

# -----------------------------------------------------------------
# Helper: run a console tool completely hidden, no window flash
# -----------------------------------------------------------------
function Invoke-Hidden {
    param([string]$FilePath, [string]$Arguments)
    try {
        $outFile = [System.IO.Path]::GetTempFileName()
        $errFile = [System.IO.Path]::GetTempFileName()
        Start-Process -FilePath $FilePath -ArgumentList $Arguments -WindowStyle Hidden -Wait `
            -RedirectStandardOutput $outFile -RedirectStandardError $errFile
        $result = Get-Content $outFile -Raw -ErrorAction SilentlyContinue
        Remove-Item $outFile, $errFile -Force -ErrorAction SilentlyContinue
        return $result
    } catch { return $null }
}

# -----------------------------------------------------------------
# Confirm before doing anything destructive
# -----------------------------------------------------------------
$confirm = [System.Windows.Forms.MessageBox]::Show(
    "This will permanently erase saved credentials, browser data, and temp files for '$CurrentUser', " +
    "and reset this account's password. This cannot be undone.`n`nContinue?",
    "User Clean Up - Confirm",
    [System.Windows.Forms.MessageBoxButtons]::YesNo,
    [System.Windows.Forms.MessageBoxIcon]::Warning
)
if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { exit }

# -----------------------------------------------------------------
# Progress window - single window, no close button, updates as it runs
# -----------------------------------------------------------------
$form = New-Object System.Windows.Forms.Form
$form.Text = "User Clean Up"
$form.Size = New-Object System.Drawing.Size(420, 140)
$form.FormBorderStyle = 'FixedDialog'
$form.ControlBox = $false
$form.MaximizeBox = $false
$form.MinimizeBox = $false
$form.StartPosition = 'CenterScreen'
$form.TopMost = $true
try {
    $form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon(
        [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName)
} catch {}

$label = New-Object System.Windows.Forms.Label
$label.Text = "Starting cleanup..."
$label.AutoSize = $false
$label.Size = New-Object System.Drawing.Size(380, 30)
$label.Location = New-Object System.Drawing.Point(20, 20)
$form.Controls.Add($label)

$progressBar = New-Object System.Windows.Forms.ProgressBar
$progressBar.Size = New-Object System.Drawing.Size(380, 25)
$progressBar.Location = New-Object System.Drawing.Point(20, 60)
$progressBar.Minimum = 0
$progressBar.Maximum = 100
$progressBar.Value = 0
$form.Controls.Add($progressBar)

$form.Show()
$form.Refresh()
[System.Windows.Forms.Application]::DoEvents()

function Set-Progress {
    param([string]$Text, [int]$Percent)
    $label.Text = $Text
    $progressBar.Value = [Math]::Min(100, [Math]::Max(0, $Percent))
    $form.Refresh()
    [System.Windows.Forms.Application]::DoEvents()
}

# -----------------------------------------------------------------
# Define the extension-based personal-file cleanup used in stage 4
# -----------------------------------------------------------------
function Remove-PersonalFiles {
    $targetExtensions = @('.pdf', '.xls', '.xlsx', '.xlsm', '.txt', '.doc', '.docx', '.msg',
                           '.png', '.jpg', '.jpeg', '.heic', '.ppt', '.pptx', '.gif', '.jfif',
                           '.rtf', '.aae', '.bmp', '.tif', '.tiff', '.heif', '.webp', '.csv',
                           '.mp4', '.mov', '.eml')

    # Ask Windows for the CURRENT location of these folders rather than assuming the plain
    # profile path - OneDrive Known Folder Move (common on managed/corporate machines)
    # redirects Desktop/Documents/Pictures elsewhere (e.g. "OneDrive - Company\Documents"),
    # leaving the plain %USERPROFILE% folder empty.
    $desktopKnown   = [Environment]::GetFolderPath('Desktop')
    $documentsKnown = [Environment]::GetFolderPath('MyDocuments')
    $picturesKnown  = [Environment]::GetFolderPath('MyPictures')

    # Check both the "known folder" location and the plain profile path, in case files
    # exist in either (covers machines with and without OneDrive redirection).
    $candidateFolders = @(
        $desktopKnown, (Join-Path $UserProfile 'Desktop'),
        $documentsKnown, (Join-Path $UserProfile 'Documents'),
        $picturesKnown, (Join-Path $UserProfile 'Pictures')
    ) | Select-Object -Unique

    $documentsRoots = @($documentsKnown, (Join-Path $UserProfile 'Documents')) | Select-Object -Unique
    $protectedFolderNames = @('Attachmate', 'Copilot', 'Custom Office Templates', 'Outlook Files')
    $protectedPaths = @()
    foreach ($docRoot in $documentsRoots) {
        foreach ($name in $protectedFolderNames) { $protectedPaths += (Join-Path $docRoot $name) }
    }

    function Test-UnderProtectedPath($path) {
        foreach ($p in $protectedPaths) {
            if ($path -ieq $p -or $path -ilike "$p\*") { return $true }
        }
        return $false
    }

    # Remove every user-created top-level folder in these locations (Desktop and Pictures
    # entirely, Documents except the protected folders above). This catches folders the
    # previous user created (project folders, photo backup folders, etc.) that the
    # extension-based file scan below never touched, since it only ever matched files.
    $foldersRemoved = 0
    foreach ($folder in $candidateFolders) {
        if (-not (Test-Path $folder)) { continue }
        Get-ChildItem -Path $folder -Directory -Force -ErrorAction SilentlyContinue |
            Where-Object { -not (Test-UnderProtectedPath $_.FullName) } |
            ForEach-Object {
                try {
                    Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop
                    $foldersRemoved++
                } catch {
                    Write-Log "Failed to remove folder '$($_.FullName)': $($_.Exception.Message)"
                }
            }
    }
    Write-Log "Personal-file cleanup: removed $foldersRemoved top-level folder(s)"

    $totalRemoved = 0
    foreach ($folder in $candidateFolders) {
        if (-not (Test-Path $folder)) {
            Write-Log "Personal-file cleanup: folder not found - $folder"
            continue
        }
        $hits = @(Get-ChildItem -Path $folder -Recurse -File -Force -ErrorAction SilentlyContinue |
            Where-Object { $targetExtensions -contains $_.Extension.ToLower() } |
            Where-Object { -not (Test-UnderProtectedPath $_.FullName) })
        Write-Log "Personal-file cleanup: found $($hits.Count) matching file(s) in $folder"
        foreach ($item in $hits) {
            try {
                Remove-Item -LiteralPath $item.FullName -Force -ErrorAction Stop
                $totalRemoved++
            } catch {
                Write-Log "Failed to remove '$($item.FullName)': $($_.Exception.Message)"
            }
        }
    }
    Write-Log "Personal-file cleanup: removed $totalRemoved file(s) total"
}

# -----------------------------------------------------------------
# Cleanup stages - each wrapped so one failure never surfaces a popup
# and never stops the rest of the run
# -----------------------------------------------------------------
$stages = @(
    @{ Text = "Closing browsers and Office apps..."; Percent = 10; Action = {
        $appProcesses = @('msedge', 'chrome', 'firefox', 'brave', 'opera', 'opera_gx', 'OperaGX',
                           'outlook', 'winword', 'excel', 'powerpnt', 'onenote', 'msaccess',
                           'Teams', 'ms-teams', 'msteams')
        foreach ($p in $appProcesses) {
            Get-Process -Name $p -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        }
        Start-Sleep -Seconds 2
    }},
    @{ Text = "Clearing saved credentials..."; Percent = 25; Action = {
        $listOutput = Invoke-Hidden -FilePath "cmdkey.exe" -Arguments "/list"
        if ($listOutput) {
            $credLines = $listOutput -split "`n" | Select-String "Target:"
            foreach ($line in $credLines) {
                $target = ($line -split "Target:\s*")[1].Trim()
                if ($target) { Invoke-Hidden -FilePath "cmdkey.exe" -Arguments "/delete:$target" | Out-Null }
            }
        }
    }},
    @{ Text = "Removing Microsoft account data..."; Percent = 40; Action = {
        Write-Log "Checking Microsoft account/identity caches..."
        Get-ChildItem "$UserProfile\AppData\Local\Packages" -Directory -Filter "Microsoft.AAD.BrokerPlugin*" -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        Get-ChildItem "$UserProfile\AppData\Local\Packages" -Directory -Filter "Microsoft.AccountsControl*" -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item "HKCU:\Software\Microsoft\IdentityCRL\StoredIdentities" -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item "$UserProfile\AppData\Local\Comms\Unistore\data" -Recurse -Force -ErrorAction SilentlyContinue
        Get-ChildItem "$UserProfile\AppData\Local\Packages" -Directory -Filter "microsoft.windowscommunicationsapps*" -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

        $oneDriveExe = "$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe"
        if (Test-Path $oneDriveExe) {
            Start-Process $oneDriveExe -ArgumentList "/reset" -WindowStyle Hidden -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 3
            Get-Process OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        }
        Remove-Item "HKCU:\Software\Microsoft\OneDrive\Accounts" -Recurse -Force -ErrorAction SilentlyContinue

        # Microsoft 365 / Office apps keep their OWN separate sign-in cache, apart from
        # Windows' Credential Manager and WAM - this is what pre-fills the email on the
        # "Enter password" screen and keeps the taskbar presence flyout signed in.
        $identityPaths = @(
            "$env:LOCALAPPDATA\Microsoft\IdentityCache",
            "$env:LOCALAPPDATA\Microsoft\OneAuth",
            "$env:LOCALAPPDATA\Microsoft\TokenBroker\Cache"
        )
        foreach ($p in $identityPaths) {
            $existed = Test-Path $p
            Remove-Item $p -Recurse -Force -ErrorAction SilentlyContinue
            Write-Log "Identity cache '$p': $(if ($existed) {'found and removed'} else {'not present'})"
        }

        # Office's own "last signed-in identity" registry key (covers Office 2016/2019/2021/365
        # under 16.0, plus legacy 15.0 for Office 2013 if present)
        $officeIdentityKeys = @(
            "HKCU:\Software\Microsoft\Office\16.0\Common\Identity",
            "HKCU:\Software\Microsoft\Office\15.0\Common\Identity"
        )
        foreach ($k in $officeIdentityKeys) {
            $existed = Test-Path $k
            Remove-Item $k -Recurse -Force -ErrorAction SilentlyContinue
            Write-Log "Office identity key '$k': $(if ($existed) {'found and removed'} else {'not present'})"
        }

        # New Teams (packaged/MSIX) and classic Teams cached data
        Get-ChildItem "$UserProfile\AppData\Local\Packages" -Directory -Filter "MSTeams_*" -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item "$env:APPDATA\Microsoft\Teams" -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item "$env:LOCALAPPDATA\Microsoft\TeamsMeetingAddin" -Recurse -Force -ErrorAction SilentlyContinue
    }},
    @{ Text = "Removing OneDrive and restoring local folders..."; Percent = 44; Action = {
        # OneDrive's "Known Folder Move" silently redirects Desktop/Documents/Pictures into
        # its own tree (e.g. "OneDrive - CompanyName\Desktop"). Clearing account caches alone
        # doesn't undo this redirect, which is why File Explorer keeps showing old
        # personal/business OneDrive nodes and old folder paths.

        # Fully uninstall OneDrive for this account (covers personal AND business accounts
        # at once) - this is the supported command-line method. It reinstalls fresh and
        # unconfigured automatically the next time anyone logs into this account.
        Get-Process OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
        $oneDriveSetupPaths = @(
            "$env:SystemRoot\SysWOW64\OneDriveSetup.exe",
            "$env:SystemRoot\System32\OneDriveSetup.exe",
            "$env:LOCALAPPDATA\Microsoft\OneDrive\OneDriveSetup.exe"
        )
        $uninstalled = $false
        foreach ($p in $oneDriveSetupPaths) {
            if (Test-Path $p) {
                Start-Process -FilePath $p -ArgumentList "/uninstall" -WindowStyle Hidden -Wait -ErrorAction SilentlyContinue
                Write-Log "Ran OneDrive uninstall via $p"
                $uninstalled = $true
            }
        }
        if (-not $uninstalled) { Write-Log "OneDriveSetup.exe not found at any known path - skipped uninstall" }

        # Restore Desktop/Documents/Pictures to their normal local paths. Both the
        # "User Shell Folders" (expandable) and "Shell Folders" (literal) keys need to
        # agree, or some apps will still resolve the old redirected path.
        $defaultFolders = @{
            'Desktop'     = "$UserProfile\Desktop"
            'Personal'    = "$UserProfile\Documents"
            'My Pictures' = "$UserProfile\Pictures"
        }
        foreach ($name in $defaultFolders.Keys) {
            Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders" `
                -Name $name -Value $defaultFolders[$name] -Type ExpandString -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders" `
                -Name $name -Value $defaultFolders[$name] -Type String -Force -ErrorAction SilentlyContinue
        }
        Write-Log "Restored Desktop/Documents/Pictures to local paths (undoing OneDrive Known Folder Move)"

        # Remove leftover top-level OneDrive sync folders (personal "OneDrive" and any
        # business "OneDrive - CompanyName" folders) - uninstalling OneDrive does not
        # delete these on its own.
        Get-ChildItem -Path $UserProfile -Directory -Filter "OneDrive*" -Force -ErrorAction SilentlyContinue |
            ForEach-Object {
                Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
                Write-Log "Removed leftover OneDrive folder: $($_.FullName)"
            }

        # Remove OneDrive's File Explorer navigation pane entry. OneDrive's unified client
        # registers its nav-pane root (whichever account it's showing - personal or
        # business) under this same CLSID, so once the account itself is gone this becomes
        # a broken/orphaned shortcut that errors when clicked.
        $oneDriveNamespaceGuid = "{018D5C66-4533-4307-9B53-224DE2ED1FE6}"
        Remove-Item "HKCU:\Software\Classes\CLSID\$oneDriveNamespaceGuid" -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item "HKCU:\Software\Classes\Wow6432Node\CLSID\$oneDriveNamespaceGuid" -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "Removed OneDrive File Explorer navigation pane entry"
    }},
    @{ Text = "Resetting Outlook profile..."; Percent = 48; Action = {
        # Outlook keeps its own account PROFILE (which mailbox is configured) and its own
        # local offline mail cache (.ost file) - both separate from the identity/token
        # caches cleared above. This is why Outlook can still show old mail content while
        # only asking to re-authenticate ("Need Password") rather than a blank sign-in.

        # Wipe Outlook's entire settings/profile registry key - next launch starts with
        # no configured accounts at all.
        $existed = Test-Path "HKCU:\Software\Microsoft\Office\16.0\Outlook"
        Remove-Item "HKCU:\Software\Microsoft\Office\16.0\Outlook" -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "Outlook profile registry key: $(if ($existed) {'found and removed'} else {'not present'})"

        # Delete cached mail data files from Outlook's normal default location.
        # NOTE: everything in this folder is private to Outlook and account-specific
        # (OST/PST files, migration state, offline address books, roaming signature
        # cache) - safe to wipe entirely rather than filter by extension.
        $defaultOutlookData = "$env:LOCALAPPDATA\Microsoft\Outlook"
        if (Test-Path $defaultOutlookData) {
            $items = @(Get-ChildItem -Path $defaultOutlookData -Force -ErrorAction SilentlyContinue)
            foreach ($item in $items) {
                Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction SilentlyContinue
            }
            Write-Log "Cleared Outlook cache folder '$defaultOutlookData': $($items.Count) top-level item(s) removed"
        }

        # IMPORTANT: some environments redirect the .ost/.pst location into
        # Documents\Outlook Files via a ForceOSTPath/ForcePSTPath policy. That folder is
        # on the protected list, so files there are intentionally left alone here -
        # only a warning is logged if any are found.
        $protectedOutlookFilesFolder = Join-Path (Join-Path $UserProfile 'Documents') 'Outlook Files'
        if (Test-Path $protectedOutlookFilesFolder) {
            $protectedDataFiles = @(Get-ChildItem $protectedOutlookFilesFolder -Include "*.ost", "*.pst" -Recurse -File -ErrorAction SilentlyContinue)
            if ($protectedDataFiles.Count -gt 0) {
                Write-Log "WARNING: found $($protectedDataFiles.Count) Outlook data file(s) inside the PROTECTED 'Outlook Files' folder - left untouched. If this is the account's active mailbox cache, old mail will keep showing until this is addressed."
            }
        }
    }},
    @{ Text = "Clearing additional Microsoft app caches..."; Percent = 52; Action = {
        # Windows Credential Vault backing store - cmdkey normally clears these logically,
        # but some WAM/generic credentials only live here as encrypted blob files.
        Remove-Item "$env:LOCALAPPDATA\Microsoft\Vault" -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item "$env:LOCALAPPDATA\Microsoft\Credentials" -Recurse -Force -ErrorAction SilentlyContinue

        # OneDrive's per-account settings (tenant/account IDs) - not the app binaries.
        Remove-Item "$env:LOCALAPPDATA\Microsoft\OneDrive\settings" -Recurse -Force -ErrorAction SilentlyContinue

        # Office web add-in sign-in cache
        Remove-Item "$env:LOCALAPPDATA\Microsoft\Office\16.0\Wef" -Recurse -Force -ErrorAction SilentlyContinue

        # Legacy IE/Edge WebCache database - also used by several Windows components for
        # cached credentials/autocomplete hints, safe to remove (rebuilds automatically)
        Remove-Item "$env:LOCALAPPDATA\Microsoft\Windows\WebCache" -Recurse -Force -ErrorAction SilentlyContinue

        # Connected Devices Platform (Phone Link / nearby share) caches a signed-in
        # Microsoft account for cross-device linking
        Remove-Item "$env:LOCALAPPDATA\ConnectedDevicesPlatform" -Recurse -Force -ErrorAction SilentlyContinue

        # Outlook email signatures (contain the old user's name/contact info),
        # custom dictionary (typed words), and cached OneNote notebook links
        Remove-Item "$env:APPDATA\Microsoft\Signatures" -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item "$env:APPDATA\Microsoft\UProof\CUSTOM.DIC" -Force -ErrorAction SilentlyContinue
        Remove-Item "$env:APPDATA\Microsoft\OneNote" -Recurse -Force -ErrorAction SilentlyContinue

        # Low-integrity browser/cert caches (safe, low-value, rebuilds automatically)
        Remove-Item "$UserProfile\AppData\LocalLow\Microsoft\CryptnetUrlCache" -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item "$UserProfile\AppData\LocalLow\Microsoft\Internet Explorer" -Recurse -Force -ErrorAction SilentlyContinue

        # NOTE: deliberately NOT touching %APPDATA%\Microsoft\Protect - that folder holds
        # this Windows account's DPAPI master keys. Since this same local account gets
        # reused by every new hire (rather than recreated), deleting it risks breaking
        # decryption of anything still relying on DPAPI (saved Wi-Fi passwords, some
        # certificates, etc.) for this account going forward.
    }},
    @{ Text = "Wiping browser profiles..."; Percent = 55; Action = {
        $browserDataPaths = @(
            "$env:LOCALAPPDATA\Microsoft\Edge\User Data",
            "$env:LOCALAPPDATA\Google\Chrome\User Data",
            "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data",
            "$env:APPDATA\Opera Software\Opera Stable",
            "$env:APPDATA\Opera Software\Opera GX Stable",
            "$env:APPDATA\Mozilla\Firefox",
            "$env:LOCALAPPDATA\Mozilla\Firefox"
        )
        foreach ($path in $browserDataPaths) {
            if (Test-Path $path) { Remove-Item -Path $path -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }},
    @{ Text = "Clearing temporary files..."; Percent = 70; Action = {
        $tempPaths = @(
            "$env:TEMP\*",
            "$env:WINDIR\Temp\*",
            "$UserProfile\AppData\Local\Temp\*",
            "$UserProfile\AppData\Local\Microsoft\Windows\INetCache\*",
            "$UserProfile\AppData\Local\Microsoft\Windows\WER\*",
            "$UserProfile\AppData\Local\Microsoft\Windows\Thumbnails\*",
            "$UserProfile\AppData\Local\Microsoft\Windows\History\*",
            "$UserProfile\AppData\Roaming\Microsoft\Windows\Recent\*",
            "$UserProfile\AppData\Roaming\Microsoft\Windows\Recent\AutomaticDestinations\*",
            "$UserProfile\AppData\Roaming\Microsoft\Windows\Recent\CustomDestinations\*",
            "$UserProfile\Downloads\*",
            "$env:WINDIR\Prefetch\*"
        )
        foreach ($path in $tempPaths) {
            Remove-Item -Path $path -Recurse -Force -ErrorAction SilentlyContinue
        }

        Clear-RecycleBin -Force -ErrorAction SilentlyContinue

        $regTraces = @(
            "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\RecentDocs",
            "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\RunMRU",
            "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\TypedPaths",
            "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\ComDlg32\OpenSavePidlMRU",
            "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\ComDlg32\LastVisitedPidlMRU",
            "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search\RecentApps",
            "HKCU:\Software\Microsoft\Internet Explorer\TypedURLs"
        )
        foreach ($key in $regTraces) {
            Remove-Item -Path $key -Recurse -Force -ErrorAction SilentlyContinue
        }

        Remove-Item "$UserProfile\AppData\Roaming\Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt" -Force -ErrorAction SilentlyContinue
    }},
    @{ Text = "Cleaning Desktop, Documents, and Pictures..."; Percent = 85; Action = {
        Remove-PersonalFiles
    }},
    @{ Text = "Resetting desktop background to Windows Spotlight..."; Percent = 90; Action = {
        # Make sure a Spotlight-disabling policy isn't blocking it
        Remove-ItemProperty "HKCU:\Software\Policies\Microsoft\Windows\CloudContent" -Name "DisableSpotlightCollectionOnDesktop" -ErrorAction SilentlyContinue

        # Turn on Windows Spotlight and set it as the active background type
        New-Item -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Settings" -Force | Out-Null
        Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Settings" -Name "EnabledState" -Value 1 -Type DWord -Force

        New-Item -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers" -Force | Out-Null
        Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers" -Name "BackgroundType" -Value 3 -Type DWord -Force

        Write-Log "Desktop background set to Windows Spotlight (registry values match what Windows itself writes; full visual refresh may only appear after the next full sign-in - this is a known Spotlight content-delivery timing behavior, not a script issue)"

        # Restart Explorer so the taskbar/desktop come back (some builds don't visually
        # refresh Spotlight until the next full sign-in - that's expected)
        Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        $waited = 0
        while ((Get-Process explorer -ErrorAction SilentlyContinue) -and $waited -lt 3000) {
            Start-Sleep -Milliseconds 200
            $waited += 200
        }
        Start-Sleep -Milliseconds 800
        Start-Process "explorer.exe"
    }},
    @{ Text = "Resetting local account password..."; Percent = 95; Action = {
        $newPasswordValue = $PasswordPrefix
        $script:newPassword = $newPasswordValue
        $securePwd = ConvertTo-SecureString $newPasswordValue -AsPlainText -Force

        try {
            Set-LocalUser -Name $CurrentUser -Password $securePwd -ErrorAction Stop
        } catch {
            Invoke-Hidden -FilePath "net.exe" -Arguments "user `"$CurrentUser`" `"$newPasswordValue`"" | Out-Null
        }
    }}
)

foreach ($stage in $stages) {
    Set-Progress -Text $stage.Text -Percent $stage.Percent
    Write-Log "Stage: $($stage.Text)"
    try { & $stage.Action } catch { Write-Log "Stage '$($stage.Text)' error: $($_.Exception.Message)" }
}

Set-Progress -Text "Done." -Percent 100
# Security: the new password is deliberately NOT written to the log file. It is
# shown only once, in the completion popup below.
Write-Log "Run complete. New password set (not logged; shown once in the completion popup)."
Start-Sleep -Milliseconds 400
$form.Close()

# -----------------------------------------------------------------
# Close any stray File Explorer folder windows that may have popped open during the run
# (OneDrive's uninstaller is known to sometimes open one) - this doesn't affect the
# desktop/taskbar itself, only actual navigable folder windows.
# -----------------------------------------------------------------
try {
    $shellApp = New-Object -ComObject Shell.Application
    foreach ($window in @($shellApp.Windows())) {
        try { $window.Quit() } catch {}
    }
} catch {}

# -----------------------------------------------------------------
# One-time notice of the new password
# -----------------------------------------------------------------
[System.Windows.Forms.MessageBox]::Show(
    "Clean up complete for account: $CurrentUser`n`nNew password: $newPassword`n`n" +
    "Record this now - it will not be shown again.",
    "User Clean Up - Complete",
    [System.Windows.Forms.MessageBoxButtons]::OK,
    [System.Windows.Forms.MessageBoxIcon]::Information
) | Out-Null

