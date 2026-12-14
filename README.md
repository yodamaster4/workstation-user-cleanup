# Workstation User Cleanup

A Windows PowerShell tool that resets a shared onboarding Windows 11 workstation between new hires. It clears the previous user's saved credentials and account tokens, browser profiles, OneDrive and Outlook profiles, temporary files and usage traces, and personal files. It then sets the local account password to a configured value and shows that password once.

## Problem

When several new hires use the same onboarding PC in turn, each person can leave behind signed-in accounts, saved passwords, browser sessions, synced OneDrive files, Outlook profiles and personal documents. Clearing all of that by hand takes time and is easy to do incompletely. This tool runs the reset as one confirmed, repeatable process with a progress window, and records what it did in a log.

## Features

- **Confirmation prompt** before anything is changed, naming the account that will be cleaned.
- **Progress window** that can't be closed while the tool runs, with a status message and progress bar.
- **Self-elevation** through UAC if the tool isn't running as Administrator.
- **Closes applications** that would lock files: browsers, Outlook, Office apps and Teams.
- **Saved credentials.** Deletes every entry in Windows Credential Manager for the current user (`cmdkey`), and removes the Credential Vault and Credentials stores.
- **Microsoft and work/school account data.** Removes cached tokens and identity data, including the AAD Broker and AccountsControl packages, IdentityCRL stored identities, IdentityCache, OneAuth, TokenBroker cache, Office identity keys and Teams caches.
- **OneDrive.** Resets and uninstalls OneDrive for the account, restores Desktop, Documents and Pictures to their local paths (undoing Known Folder Move), deletes leftover `OneDrive*` folders, and removes the OneDrive entry from the File Explorer navigation pane.
- **Outlook.** Removes the Outlook profile registry key and clears Outlook's local data folder. If data files are found in the protected `Documents\Outlook Files` folder, it logs a warning and leaves them alone.
- **Other Microsoft app caches**, such as Office web add-in sign-in data, WebCache, Connected Devices Platform, Outlook signatures, the custom dictionary and OneNote links. The account's DPAPI master keys (`%APPDATA%\Microsoft\Protect`) are deliberately kept.
- **Browser profiles.** Deletes profile data for Microsoft Edge, Google Chrome, Brave, Opera, Opera GX and Mozilla Firefox.
- **Temporary files and traces.** Clears temp folders, Downloads, the thumbnail cache, Recent items, jump lists, Windows Error Reporting files and Prefetch, empties the Recycle Bin, removes Explorer MRU and typed-history registry keys, and deletes PowerShell command history.
- **Personal files.** Removes user-created folders and common document, image, email and video file types from Desktop, Documents and Pictures. It checks both the current known-folder locations and the plain profile paths. Shortcuts and program icons are kept, and so are the protected Documents folders `Attachmate`, `Copilot`, `Custom Office Templates` and `Outlook Files`.
- **Desktop background** is reset to Windows Spotlight.
- **Password reset.** Sets the local account password to the configured value (see [Password configuration](#password-configuration)) and shows it once in a completion popup.
- **Logging** to `C:\ProgramData\UserCleanup\lastrun.log`, which records each stage, removed-item counts and errors.
- **Self-preservation.** Before cleanup, the tool copies itself to the local Desktop if it was launched from somewhere else, such as a OneDrive-redirected Desktop.

## Screenshots

<!-- Add screenshots here, for example: -->
<!-- ![Confirmation prompt](docs/screenshots/confirm.png) -->
<!-- ![Progress window](docs/screenshots/progress.png) -->

_Screenshots to be added._

## Requirements

- Windows 11 with Windows PowerShell 5.1
- A **local** user account with local administrator rights. The tool cleans the account it runs under.
- Permission to approve the UAC prompt

## Safety warnings

> **This tool permanently deletes data.** It removes saved credentials, browser profiles and saved passwords, OneDrive folders and their contents, Outlook profiles and cached mail, Downloads, and personal files and folders on the Desktop, Documents and Pictures. It also changes the local account password. **None of this can be undone.**

- Run it only on a shared or onboarding workstation that is meant to be reset, and only after confirming the previous user no longer needs anything on it.
- Back up or sync any files that must be kept before running it.
- Sign in as the local account to be cleaned. The tool acts on the current user.
- Test it on a spare or virtual machine before using it on production devices.
- Don't run it on a device assigned to one person.
- Review the protected Documents folder list in `Remove-PersonalFiles` (`$protectedFolderNames`) and change it to match the folders your standard build keeps.
- **Limitation:** if the Windows account's sign-in itself was converted to a Microsoft account, switching it back to a local account requires the Settings app ("Sign in with a local account instead"). The tool clears cached tokens for connected Microsoft or work accounts, but it can't detach the sign-in account.

## Password configuration

The password set at the end of the run is configurable:

- Edit the default near the top of `Invoke-UserCleanup.ps1`:

  ```powershell
  $PasswordPrefix = 'ChangeMe'
  ```

- Or pass it when launching:

  ```powershell
  powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\Invoke-UserCleanup.ps1 -PasswordPrefix 'YourOwnValue'
  ```

**Set your own value before deployment, and choose one that meets your organization's password policy.** The new password is shown once in the completion popup.

If the tool has to elevate itself, it passes `-PasswordPrefix` on to the elevated process.

**Security improvement:** earlier versions of this script wrote the new password in plain text to `lastrun.log`. The log now records only that the password was set, and the password appears only in the one-time completion popup. The log folder is still readable by local users, so treat it as sensitive because it can contain file paths and account names.

Note that the password is the same on every run unless you change the setting or pass a different `-PasswordPrefix`. If each reset needs a different password, change it between runs.

## Deployment notes

- **Run in the user's session.** The tool shows dialogs and a progress window, so it must run as the signed-in user, not as SYSTEM in Session 0. If you deploy it through an MDM tool such as IBM MaaS360, use a "run as logged-on user" option, a shortcut on the Desktop, or a self-service action a technician starts.
- The log and state folder is `C:\ProgramData\UserCleanup\` (`$stateDir` in the script). The folder is marked hidden.
- The tool can be packaged as an `.exe` (for example with ps2exe). The elevation logic handles that case, but command-line parameters aren't forwarded in that mode, so set the default in the script instead.

## Usage

1. Sign in to the onboarding workstation with the local account to be reset.
2. Make sure `$PasswordPrefix` is set to your chosen value.
3. Start the tool:

   ```powershell
   powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\Invoke-UserCleanup.ps1
   ```

4. Approve the UAC prompt if asked.
5. Read the confirmation prompt and choose **Yes** to continue.
6. Wait for the progress window to finish.
7. Record the new password from the completion popup. It isn't shown again and isn't written to the log.
8. Optionally review `C:\ProgramData\UserCleanup\lastrun.log` for warnings or errors.

## Project structure

```
.
├── Invoke-UserCleanup.ps1
├── LICENSE
└── README.md
```

## Skills demonstrated

- PowerShell automation for Windows endpoint administration
- Windows Forms dialogs and progress UI in PowerShell
- Windows user profile internals: Credential Manager, WAM/AAD broker caches, Office and Microsoft 365 identity caches, OneDrive Known Folder Move and shell folder registry keys
- Browser profile locations for Edge, Chrome, Brave, Opera and Firefox
- Careful handling of destructive operations: confirmation prompts, protected folders, known-folder redirection, and preserving DPAPI keys
- Local account password management with `Set-LocalUser` and a `net user` fallback
- Secure logging practice: keeping secrets out of log files
- UAC self-elevation

## License

This project is licensed under the MIT License. See [LICENSE](LICENSE).
