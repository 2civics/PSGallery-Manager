# PSGallery Manager

[![PowerShell Gallery Version](https://img.shields.io/powershellgallery/v/PSGallery-Manager?logo=powershell&label=PSGallery)](https://www.powershellgallery.com/packages/PSGallery-Manager)
[![PowerShell Gallery Downloads](https://img.shields.io/powershellgallery/dt/PSGallery-Manager?logo=powershell&label=Downloads)](https://www.powershellgallery.com/packages/PSGallery-Manager)
[![GitHub Release](https://img.shields.io/github/v/release/2civics/PSGallery-Manager?logo=github&label=GitHub)](https://github.com/2civics/PSGallery-Manager/releases)
![Platform](https://img.shields.io/badge/Platform-Windows%20%7C%20PowerShell%205.1%2B%20%2F%207%2B-0078D4?logo=windows)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

A standalone Windows desktop GUI for browsing, installing, updating, translating, and publishing PowerShell Gallery scripts and modules—without memorizing cmdlets or manually editing metadata headers.

View the official package listing on **[PowerShell Gallery](https://www.powershellgallery.com/packages/PSGallery-Manager)**.

---
<img width="1306" height="853" alt="Screenshot 2026-12-23 044216" src="https://github.com/user-attachments/assets/efcfc6f1-53b2-4359-9261-dc5a59186e5a" />

## Key Features

### Discover & Install
* **Search & Filter:** Browse the PowerShell Gallery by keyword, category, package type (Scripts or Modules), and sort order (**Most Downloaded**, **Recently Updated**, or **Name A-Z**).
* **Exact Download Counts:** Fetches and caches cumulative multi-version download totals to populate search results, keeping download counts accurate and consistent regardless of how results are sorted.
* **Inspect Source Code:** Preview a script's full source code before downloading or installing anything to your system.
* **On-Demand Translation:** Translate package descriptions and release notes into 12 languages with automatic source-language detection and instant in-memory caching.
* **One-Click Install or Direct Download:** Install packages for `CurrentUser` or `AllUsers`, or save copies directly to your configured `DefaultSavePath`.

### My Gallery & Local Packages
* **Published Package Tracking:** View all scripts and modules published under your PowerShell Gallery username alongside live download counts.
* **Local Package Scanner:** Automatically detects scripts and modules installed on your PC, checks for newer versions on PowerShell Gallery, and lets you update or uninstall in one click.
* **Right-Click Context Menu:** Right-click any installed module or script in the list for instant actions—create a desktop `.lnk` shortcut, inspect source code, update to the latest version, uninstall, open its install folder in File Explorer, or open it in an editor.

### Publish to PowerShell Gallery
* **Scripts & Modules:** Publish standalone `.ps1` scripts or module folders (`.psd1` / `.psm1`) with pre-publish validation and live Gallery version checks.
* **Version Bumping & Metadata Injection:** Bump **Major**, **Minor**, or **Patch** versions in one click and automatically inject `<#PSScriptInfo>` or `.psd1` fields (including saved default Company Name and Copyright values).

### Security, Shortcuts & Interface
* **Windows DPAPI API Key Vault:** Encrypts your PowerShell Gallery API key locally under your Windows user profile (`CurrentUser`) so you never have to re-enter it.
* **Desktop Shortcut Creator:** Built-in `.lnk` generator for any `.ps1` script with custom icons, hidden or normal window styles, execution policy bypass, and optional Administrator elevation.
* **Adaptive Dark / Light Theme:** Automatically matches your Windows theme (with manual override) and runs in both Administrator and Standard user modes.

---

## Requirements

* **OS:** Windows 10 or Windows 11
* **PowerShell:** Windows PowerShell 5.1 or PowerShell 7+
* **Modules:** `PowerShellGet` and `PackageManagement` (included with Windows 10/11)

---

## Installation & Quick Start

### Option 1: Install from PowerShell Gallery
Install directly from your **[PowerShell Gallery listing](https://www.powershellgallery.com/packages/PSGallery-Manager)**:

```powershell
Install-Script -Name PSGallery-Manager -Scope CurrentUser
PSGallery-Manager.ps1
```

### Option 2: Download from GitHub Releases
1. Download `PSGallery-Manager.ps1` (or `PSGallery-Manager-v3.0.2.zip`) from the **[Releases page](https://github.com/2civics/PSGallery-Manager/releases)**.
2. Run the script in PowerShell:

```powershell
.\PSGallery-Manager.ps1
```

To launch without prompting for Administrator elevation via UAC:

```powershell
.\PSGallery-Manager.ps1 -NoElevate
```

## Installation (Windows Installer & Executable)

Download the latest Windows installer (`*-Setup-*.exe`) from the **[Latest Release](https://github.com/2civics/PSGallery-Manager/releases/latest)** page.

- **Native `.exe` launcher:** Installs a standard Windows executable with Start Menu (and optional Desktop) shortcuts—no manual script execution required.
- **Automatic PowerShell 7.x setup:** Requires **PowerShell 7.x**. If it isn't installed on your PC, the installer will prompt to download and install it for you automatically (via `winget` or the official PowerShell GitHub release).
- **Open-source transparency:** The installer also places the original `.ps1` source script (along with `LICENSE` and `README.md`) inside the installation directory (`%LOCALAPPDATA%\Programs\<AppName>`), so you can inspect, audit, or run the script directly anytime.
---

## Command-Line Switches

`PSGallery Manager` supports the following command-line switches whether you run it directly as a `.ps1` script or as a compiled `.exe` (`ps2exe` / `PwshHost-Studio`):

| Switch | Aliases | Alternative Prefix | Description |
| :--- | :--- | :--- | :--- |
| `-ShowConsole` | `-Console`, `-ShowTerminal`, `-VisibleConsole` | `/ShowConsole`, `/Console`, etc. | Keeps the terminal window open (`.ps1` / console EXE) or opens a new console window (GUI `.exe`), mirrors live status and publisher logs to the console, and preserves console visibility across UAC/STA relaunches. |
| `-NoElevate` | *(none)* | `/NoElevate` | Prevents the app from prompting for Administrator (UAC) elevation on startup, even if **Auto-elevate** is enabled in settings. |

> **PowerShell Note:** When running from the current directory in PowerShell, always prefix with `.\` (e.g., `.\PSGallery-Manager.exe` or `.\PSGallery-Manager.ps1`) so PowerShell runs the local file instead of searching `$env:PATH`.

### Examples

#### Running the Compiled `.exe`
```powershell
# Launch normally (auto-elevates if enabled in Settings)
.\PSGallery-Manager.exe
```
```powershell
# Open with a visible console window for live logs and diagnostics
.\PSGallery-Manager.exe -ShowConsole
```
```powershell
# Launch in Standard User mode without triggering a UAC prompt
.\PSGallery-Manager.exe -NoElevate
```
```powershell
# Combine switches (visible console + skip UAC prompt)
.\PSGallery-Manager.exe -ShowConsole -NoElevate
```
```powershell
# Using an alias or slash syntax (also works from Command Prompt / Win+R)
PSGallery-Manager.exe /Console /NoElevate
```
---

## Tips & Keyboard / Mouse Shortcuts

* **Right-Click Installed Packages:** In **My Gallery & Local Packages**, right-click any locally installed script or module to **Create Desktop Shortcut (.lnk)**, **Inspect Code**, **Update**, **Uninstall**, or **Open Install Folder**.
* **Choose a Custom Download Folder on Demand:** Clicking **Download / Save** saves directly to your configured `DefaultSavePath`. Hold **Shift** while clicking **Download / Save** (or **Download Copy**) to pick a one-off destination folder.
* **Toggle Translated Descriptions:** After clicking **Translate** in the Discover details pane, click **Show Original** at any time to switch back, or pick another target language from the dropdown to translate immediately.

---

## Troubleshooting

* **PowerShell Gallery Slowness or Timeouts:** If searches, downloads, or publishes fail unexpectedly, check the official **[PowerShell Gallery Service Status](https://github.com/PowerShell/PowerShellGallery/blob/master/psgallery_status.md)** log for ongoing incidents or maintenance.
* **TLS / NuGet Provider Errors on Older Systems:** Use the **Repair TLS / NuGet** button in the Publish tab to enforce TLS 1.2 and install/update the required NuGet provider for `CurrentUser`.

---

## Release History

### What's New in v3.1.4

- **Code signing:** Now signed with Microsoft Azure Artifact Signing (Authenticode).
- **No functional changes:** Same code and behavior as the previous version—this patch bump is strictly to ship the signed release.

## What's New in v3.1.2

### Fixed
- **Translate Rate-Limit & Bot-Check Errors:** Consolidated package descriptions and release notes into ~1,500-character chunks instead of sending one request per line, drastically reducing HTTP requests and keeping URLs safely under length limits.
- **Browser Headers & Request Pacing:** Added standard browser headers (`User-Agent`, `Accept-Language`, `Referer`) and a short randomized delay between multi-chunk translation requests.
- **Cleaner Error Handling:** Detected HTTP `403`/`429` responses and HTML `"unusual traffic"` / CAPTCHA pages, stripping HTML tags and truncating long error text so users see a clear message instead of garbled markup.

## What's New in v3.1.1

### New Features
- **Visible Terminal Mode (`-ShowConsole`):** Added a `-ShowConsole` command-line switch (also accepts `-Console`, `-ShowTerminal`, or `-VisibleConsole`) that keeps or opens a terminal window so you can see live status updates and publisher logs. Works when running as a `.ps1` script or as a compiled `.exe` (`ps2exe` and `PwshHost-Studio`), even after UAC elevation.
- **Open Project Sites Directly:** Selecting a script or module in **Discover Gallery** now displays a clickable **Project Site** link and a **Project Site** button so you can jump straight to the author's homepage or repository in your browser.
- **Shortcut Prompt After Installing Scripts:** When you click **Install to PC** on a script, you'll now be asked if you'd also like to create a Desktop shortcut. Choose **Yes** to install the script and immediately open the **Desktop Shortcut Creator** already pre-filled with the installed script's path, or **No** to just install the script.

### Improvements & Bug Fixes
- **Windows Terminal & Multi-Tab Preservation:** Fixed an issue where launching from Windows Terminal (especially elevated or with `-NoElevate`) hid the entire `WindowsTerminal.exe` window—including all open tabs—and never restored it on exit. Shared/host terminals (Windows Terminal, VS Code, ConEmu) are no longer hidden, and standalone classic `conhost.exe` windows are automatically restored when the GUI closes.
- **Clean Right-Click `.ps1` Launch:** Right-clicking `PSGallery-Manager.ps1` → **Run with PowerShell** (or launching non-interactively via `-Command` / `-File`) now detaches into a hidden background host so the temporary Explorer-opened terminal tab closes automatically while still keeping interactive terminal sessions untouched (unless `-ShowConsole` is used).
- **Alphabetized Category Dropdown:** Categories in **Discover Gallery** are now sorted alphabetically for faster browsing (with **All Categories** pinned at the top).
- **Flexible Module Publishing (Nested Folders):** Fixed a bug in **Publish to Gallery** where modules couldn't be loaded if the `.psd1` manifest lived inside nested subfolders or if the folder name didn't match the `.psd1` filename. The publisher now searches subfolders for module manifests, lets you pick one if multiple are found, and automatically prepares the module structure when publishing.

## What's New in v3.0.2

- Fixed **Check Gallery Updates** displaying `System.Object[]` across columns due to nested array argument wrapping.
- Fixed **Check Gallery Updates** falsely reporting `1.0.0` scripts and modules as `Not on Gallery` by parsing raw XML across `FindPackagesById`, `items/psscript`, `Packages`, and `Search` endpoints with proper `[version]` comparison (including `Newer Local` detection).
- Fixed live download counts failing to update in the background when browsing **Discover Gallery**.

## What's New in v3.0.0

### Added
- **WPF Fluent Design Interface:** Rebuilt all 4 main views (`Discover Gallery`, `My Gallery & Local`, `Publish to Gallery`, `Settings & Keys`) and modal dialogs (`Desktop Shortcut Creator`, `Code Inspector`) in WPF XAML.
- **Visual Icon Grid Picker:** Browse and filter embedded icons from `.dll`, `.exe`, and `.ico` files with one-click presets for `imageres.dll`, `shell32.dll`, `ddores.dll`, and `pifmgr.dll`.
- **Live System Theme Sync:** `Auto` theme mode now reacts immediately to Windows light/dark preference changes via `SystemEvents.UserPreferenceChanged`.
- **Windows 11 DWM Chrome:** Automatically applies dark title bars and rounded corners (`DwmSetWindowAttribute`) across the main window and all child dialogs.
- **Modern Folder Picker:** Uses `Microsoft.Win32.OpenFolderDialog` on PowerShell 7.4+ with seamless fallback to `FolderBrowserDialog` on Windows PowerShell 5.1.

### Changed
- **Native DPI Scaling:** Replaced WinForms GDI scaling with resolution-independent WPF layout and `GridSplitter` panels.
- **Sorting-Safe Grid Actions:** Replaced row-index lookups with direct `DataGrid.SelectedItem` binding.
- **Non-Blocking Timers:** Replaced `Windows.Forms.Timer` and `DoEvents()` calls with WPF `DispatcherTimer` and async `Invoke-AsyncTask` jobs.
- **Backwards Compatibility:** Existing `%LOCALAPPDATA%\PSGalleryManager\config.json` and DPAPI `apikey.dat` files continue to load without modification.

## What's New in v2.5.2

- **Fixed Toolbar Versioning:** Updated the toolbar version display to properly reflect the current release after it remained on `v2.5.1`, requiring a version bump to `v2.5.2`.

## What's New in v2.5.1

- **Fixed PowerShell 7.x High-DPI & Multi-Resolution Layout:** Configured `DpiUnawareGdiScaled` high-DPI mode, DPI `AutoScale` baselines, dynamic `ComboBox` item heights, and `WorkingArea` screen clamping so the UI renders cleanly across different resolutions and Windows display scales.
- **Responsive Toolbars & Dialogs:** Converted header, filter, and package toolbars to wrapping `FlowLayoutPanel`/`TableLayoutPanel` containers, and rebuilt the Desktop Shortcut Creator with a 3-zone docked layout so the command preview and action buttons never clip or overlap on any screen size.
- **Fixed Cross-Edition Uninstall & Update Errors:** Cleared inherited `PSModulePath` when spawning `powershell.exe` or `pwsh.exe` across editions, and replaced pipeline binding in `Uninstall-Script`/`Uninstall-Module` for full compatibility with inbox `PowerShellGet 1.0.0.1`.
- **Fixed `AllUsers` Elevation Prompt & Grid Sorting Selection:** Bound row data directly to grid row tags, added fallback selection checks, and parented warning dialogs to the main form so non-elevated `AllUsers` uninstall/update attempts reliably prompt to elevate in PowerShell 7.x.

## What's New in 2.5.0

### Fixed Cross-Edition Local Package Management

* Cross-Edition Local Package Management: Fixed updating and uninstalling installed scripts across Windows PowerShell 5.1 and PowerShell 7.x. Operations now automatically execute in the matching host (powershell.exe or pwsh.exe) regardless of which edition launched the GUI, with safe cleanup fallback for orphaned PS 7.x scripts if pwsh.exe is not installed.
* PS Ver Column & Scan Fix: Added a "PS Ver" column (PS 5.1 / PS 7.x) to the Installed on This PC grid and fixed a deduplication bug where installing the same script in both 5.1 and 7.x caused one entry to hide the other.
* Fixed PS 7.x Grid Header Highlight Bug: Explicitly set ColumnHeadersDefaultCellStyle SelectionBackColor and SelectionForeColor in Apply-Theme so the first column header ("Package Name" / "Name") no longer turns blue in PowerShell 7.x.
* Title Bar Version Display: Added the app version beside the title in the main window title bar, backed by an editable $script:AppVersion variable at the top of the script.

## What's New in v2.4.4

### Fixed PowerShell 5.1 Parser Error
* Fixed PowerShell 5.1 Parser Error: Replaced a UTF-8 em-dash (—) in an API key error message on line 4435 with an ASCII hyphen to prevent Windows PowerShell 5.1 from misreading the character as a closing quote (”) and breaking script parsing.

## What's New in v2.4.3

### Dual PowerShell 5.1 & 7.x Runtime Support
* **Full PowerShell 7 (`pwsh.exe`) Compatibility:** Dynamically resolves loaded .NET 8+ assemblies when compiling Win32/DWM helpers (`PSGalWin32`) and applies `-STA` only on Windows PowerShell 5.1.
* **Runtime-Preserving UAC Elevation:** Both startup auto-elevation and the top-bar **Elevate** button detect the active host binary (`pwsh.exe` or `powershell.exe`) so relaunching as Administrator stays on the same PowerShell runtime.

### Runtime-Aware Desktop Shortcut Creator
* **PowerShell 5.1 / 7.x Mode Selector:** Choose whether generated `.lnk` shortcuts target `powershell.exe` or `pwsh.exe`, with live installation status (`Built-in`, `Installed`, or `Not installed`), automatic icon switching, and saved mode preference.
* **Automatic PowerShell 7 Setup:** Offers one-click background installation of PowerShell 7 (using `winget` with an official GitHub MSI fallback) when creating a PowerShell 7.x shortcut on a PC without `pwsh.exe`.
* **Built-In Windows Icon Browser:** Added a dedicated **Windows Icons...** button (`shell32.dll`) alongside **Choose Icon...** for one-click access to standard Windows system icons.

### v2.4.2
* Added on-demand translation in the Discover Gallery details pane with a **Translate / Show Original** toggle button and a 12-language target selector (auto-detecting source language for descriptions and release notes).
* Added in-memory translation caching per package version and target language so switching languages or revisiting packages loads instantly without redundant requests.
* Enabled automatic height sizing on the Discover details action bar so wrapped button rows never clip at any window width or Windows DPI scaling level.

### v2.4.1
* Updated package downloads to save directly to `DefaultSavePath` by default instead of always prompting for a folder (`Shift+Click` still lets you choose a folder on demand).
* Fixed `Import-PubTargetMetadata` so saved default Company Name and Copyright values pre-fill empty fields even when loading existing `.ps1` or `.psd1` files that already contain metadata blocks.
* Fixed Discover Gallery details pane layout by dynamically sizing header labels for wrapped titles and moving Tags into the scrollable details box so the description area is never clipped or crowded out.
* Fixed inconsistent download counts when switching Discover Gallery sort modes (**Most Downloaded**, **Recently Updated**, **Name A-Z**) by caching and hydrating exact `FindPackagesById()` totals across search pages.

---

## License

Licensed under the [MIT License](LICENSE) — Copyright (c) 2026 Danny Wareham (`waresoft` / `2civics`).
