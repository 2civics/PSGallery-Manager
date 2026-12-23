<#PSScriptInfo

.VERSION 3.1.4

.GUID 8f4e2b91-6c3a-4d7e-9b12-5a8f0c3d7e91

.AUTHOR waresoft

.COMPANYNAME waresoft

.COPYRIGHT Licensed under the MIT License -- Copyright (c) 2026 Danny Wareham (waresoft / 2civics)

.TAGS PowerShellGallery PSGallery PowerShellGet PackageManagement GUI WPF FluentDesign Windows Desktop Utility Automation DevOps Security Publish Publisher Scripts Modules ShortcutCreator DPAPI DarkMode

.LICENSEURI https://opensource.org/licenses/MIT

.PROJECTURI https://github.com/2civics/PSGallery-Manager

.RELEASENOTES
What's New in v3.1.4
- Now signed with Microsoft Azure Artifact Signing (Authenticode). No functional changes from the previous version.
What's New in v3.1.2:
- Fixed Translate function triggering Google rate-limit/bot-check errors by consolidating text into ~1,500-character chunks instead of sending one request per line (also keeps URLs under length limits).
- Added standard browser headers (User-Agent, Accept-Language, Referer) and randomized delays between multi-chunk translation requests.
- Improved translation error handling to detect HTTP 403/429 and HTML CAPTCHA/bot-check pages, stripping HTML and truncating overly long responses for clean error dialogs.
What's New in v3.1.1:
- Added -ShowConsole CLI switch (aliases: -Console, -ShowTerminal, -VisibleConsole) to keep or open a visible terminal window with live status and log output across .ps1, ps2exe, and PwshHost-Studio builds (including elevated relaunches).
- Fixed Windows Terminal (and all open tabs) disappearing when launching elevated or with -NoElevate; host terminals (Windows Terminal, VS Code, ConEmu) are no longer hidden, and standalone classic consoles are restored automatically on exit.
- Fixed right-click "Run with PowerShell" and non-interactive -Command/-File launches leaving a terminal window open by cleanly detaching into a hidden host (unless -ShowConsole is passed) without affecting interactive terminal sessions.
- Added clickable Project Site link and Project Site button in Discover Gallery to open a selected package's ProjectUrl in your browser.
- Added an optional Desktop Shortcut prompt when installing scripts; choosing Yes installs the script and opens the Desktop Shortcut Creator pre-populated with the installed .ps1 path.
- Alphabetized the Discover Gallery Categories dropdown while keeping "All Categories" at the top.
- Fixed Module publishing for projects with nested folders or mismatched folder/manifest names by discovering nested .psd1 manifests, prompting when multiple exist, and auto-staging on publish when needed.

What's New in v3.0.2:
- Fixed "Check Gallery Updates" displaying "System.Object[]" across columns due to nested array argument wrapping.
- Fixed "Check Gallery Updates" falsely reporting 1.0.0 scripts and modules as "Not on Gallery" by parsing raw XML across FindPackagesById, items/psscript, Packages, and Search endpoints with proper [version] comparison (including "Newer Local" detection).
- Fixed background download-count hydration in Discover Gallery failing on nested package ID array arguments.

#>

#Requires -Version 5.1

<#
.SYNOPSIS
    PSGallery Manager gives you a single desktop window to find, manage, and publish PowerShell Gallery packages without memorizing cmdlets or editing metadata headers by hand.

.DESCRIPTION
    PSGallery Manager gives you a single desktop window to find, manage, and publish PowerShell Gallery packages without memorizing cmdlets or editing metadata headers by hand.

        Key Features:
        - Discover & Install: Search the PowerShell Gallery by keyword, category, or package type, inspect script source code before running anything, download copies straight to your save folder, or install packages for your account or the whole PC.
        - My Gallery & Local Packages: View your published PowerShell Gallery packages with live download totals, scan scripts and modules installed on your PC, check for newer versions, and update or uninstall them in one click.
        - Publish to PowerShell Gallery: Publish standalone .ps1 scripts or module folders (.psd1/.psm1) with one-click Major, Minor, or Patch version bumps, automatic metadata injection, and pre-publish validation.
        - Encrypted API Key Storage: Protect your PowerShell Gallery API key locally with Windows DPAPI encryption so you never have to paste it repeatedly.
        - Desktop Shortcut Creator: Create Windows .lnk shortcuts for any .ps1 script with visual icon grid picking, hidden or normal window modes, execution policy bypass, and optional Administrator elevation.










.PARAMETER NoElevate
    Prevents the application from requesting Administrator elevation via UAC on startup, overriding the saved AutoElevate configuration for the current session.

.PARAMETER ShowConsole
    Keeps the PowerShell terminal window visible on startup, preserves console visibility across STA and UAC elevation relaunches, and mirrors live status and publisher log output to the console.
    Aliases: -Console, -ShowTerminal, -VisibleConsole.

.EXAMPLE
    .\PSGallery-Manager.ps1

    Launches PSGallery Manager using your saved theme, scope, and elevation preferences.

.EXAMPLE
    .\PSGallery-Manager.ps1 -ShowConsole

    Launches PSGallery Manager while keeping the PowerShell console window visible to display startup diagnostics, status updates, and publisher logs.

.EXAMPLE
    .\PSGallery-Manager.ps1 -NoElevate

    Launches PSGallery Manager in Standard User mode without prompting for Administrator (UAC) elevation on startup.

.EXAMPLE
    .\PSGallery-Manager.ps1 -ShowConsole -NoElevate

    Launches PSGallery Manager in Standard User mode with the console window visible.
#>

[CmdletBinding()]
param(
    [switch]$NoElevate,

    [Alias('Console', 'ShowTerminal', 'VisibleConsole')]
    [switch]$ShowConsole
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:AppVersion = '3.1.4'

$script:CmdLineArgs = @()
try { $script:CmdLineArgs = @([Environment]::GetCommandLineArgs()) } catch { $script:CmdLineArgs = @() }

$script:NoElevateFlag = [bool]$NoElevate -or (@($script:CmdLineArgs | Where-Object { $_ -match '^[-/](?i:NoElevate)$' }).Count -gt 0)
$script:ShowConsole   = [bool]$ShowConsole -or (@($script:CmdLineArgs | Where-Object { $_ -match '^[-/](?i:ShowConsole|Console|ShowTerminal|VisibleConsole)$' }).Count -gt 0)

# ==============================================================================
# 1. SAFE PROPERTY ACCESSOR, CONFIG & STARTUP ELEVATION / STA ENFORCEMENT
# ==============================================================================
function Get-SafeProp {
    param(
        $Obj,
        [Parameter(Mandatory)][string]$Name,
        $Default = $null
    )
    if ($null -eq $Obj) { return $Default }

    if ($Obj -is [System.Collections.IDictionary]) {
        if ($Obj.Contains($Name) -and $null -ne $Obj[$Name]) {
            return $Obj[$Name]
        }
        return $Default
    }

    $prop = $Obj.PSObject.Properties[$Name]
    if ($null -ne $prop -and $null -ne $prop.Value) {
        return $prop.Value
    }
    return $Default
}

$script:MaxRecentItems     = 15
$script:AppDataDir         = Join-Path $env:LOCALAPPDATA 'PSGalleryManager'
$script:ConfigPath         = Join-Path $script:AppDataDir 'config.json'
$script:ApiKeyPath         = Join-Path $script:AppDataDir 'apikey.dat'
$script:IsInitializing     = $true
$script:SuppressEvents     = $false
$script:ConfigNeedsUpgrade = $false

if (-not (Test-Path -LiteralPath $script:AppDataDir)) {
    New-Item -ItemType Directory -Path $script:AppDataDir -Force | Out-Null
}

function Get-AppConfig {
    $defaults = [ordered]@{
        Username            = ''
        DefaultSavePath     = (Join-Path $HOME 'Downloads\PSGallery')
        ThemeMode           = 'Auto'
        PreferredScope      = 'Auto'
        AutoElevate         = $true
        PageSize            = 40
        PubPackageType      = 'Script'
        PubLastScriptPath   = ''
        PubLastModulePath   = ''
        PubRecentPackages   = @()
        PubRepository       = 'PSGallery'
        PubAutoInjectMeta   = $true
        PubDefaultCompany   = ''
        PubDefaultCopyright = ''
        PubDefaultTags      = 'PowerShell, Automation'
        PubDefaultProjUri   = ''
        PubDefaultLicUri    = ''
    }

    if (Test-Path -LiteralPath $script:ConfigPath) {
        try {
            $raw = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($key in @($defaults.Keys)) {
                $val = Get-SafeProp -Obj $raw -Name $key -Default $null
                if ($null -ne $val) {
                    if ($key -eq 'PubRecentPackages') {
                        $norm = @()
                        foreach ($entry in @($val)) {
                            $ePath = [string](Get-SafeProp -Obj $entry -Name 'Path' -Default '')
                            if (-not [string]::IsNullOrWhiteSpace($ePath)) {
                                $eType = [string](Get-SafeProp -Obj $entry -Name 'Type' -Default 'Script')
                                $pType = if ($eType -eq 'Module') { 'Module' } else { 'Script' }
                                $eName = [string](Get-SafeProp -Obj $entry -Name 'Name' -Default '')
                                $pName = if (-not [string]::IsNullOrWhiteSpace($eName)) { $eName } else { Split-Path $ePath -Leaf }
                                $norm += [PSCustomObject]@{ Name = $pName; Type = $pType; Path = $ePath.Trim() }
                            }
                        }
                        $defaults[$key] = $norm
                    }
                    else {
                        $defaults[$key] = $val
                    }
                }
                else {
                    $script:ConfigNeedsUpgrade = $true
                }
            }
        }
        catch {
            try {
                Copy-Item -LiteralPath $script:ConfigPath -Destination "$($script:ConfigPath).bak" -Force -ErrorAction SilentlyContinue
            }
            catch { }
        }
    }
    else {
        $script:ConfigNeedsUpgrade = $true
    }

    return [PSCustomObject]$defaults
}

function Save-AppConfig {
    if ($script:IsInitializing) { return }
    try {
        $script:Config | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $script:ConfigPath -Encoding UTF8 -Force
    }
    catch { }
}

$script:Config = Get-AppConfig

function Test-IsAdministrator {
    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-PowerShellHostPath {
    $exeName = if ($PSVersionTable.PSVersion.Major -ge 6 -or $PSVersionTable.PSEdition -eq 'Core') {
        'pwsh.exe'
    }
    else {
        'powershell.exe'
    }

    $psHomeCandidate = Join-Path $PSHOME $exeName
    if (Test-Path -LiteralPath $psHomeCandidate -PathType Leaf) {
        return $psHomeCandidate
    }

    try {
        $procPath = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        if (-not [string]::IsNullOrWhiteSpace($procPath) -and ($procPath -match '\\(pwsh|powershell)\.exe$') -and (Test-Path -LiteralPath $procPath -PathType Leaf)) {
            return $procPath
        }
    }
    catch { }

    return $exeName
}

function Get-SelfExePath {
    # 1. PwshHost-Studio embedded EXE (pwsh.exe runs script from memory, so check host env var first)
    if (([Environment]::GetEnvironmentVariable('PWSHHOST_IS_COMPILED') -eq '1') -and [string]::IsNullOrWhiteSpace($PSCommandPath)) {
        $hostExePath = [Environment]::GetEnvironmentVariable('PWSHHOST_EXE_PATH')
        if (-not [string]::IsNullOrWhiteSpace($hostExePath) -and (Test-Path -LiteralPath $hostExePath -PathType Leaf)) {
            return $hostExePath
        }
    }

    # 2. Fallback for standalone SDK / ps2exe EXEs
    try {
        $p = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        if (-not [string]::IsNullOrWhiteSpace($p) -and (Test-Path -LiteralPath $p -PathType Leaf)) {
            return $p
        }
    }
    catch { }
    return $null
}

function New-PowerShellRelaunchArgs {
    param([Parameter(Mandatory)][string]$ScriptFile)

    $argsList = New-Object System.Collections.Generic.List[string]
    $argsList.Add('-NoProfile')
    $argsList.Add('-ExecutionPolicy')
    $argsList.Add('Bypass')
    if ($PSVersionTable.PSEdition -ne 'Core') {
        $argsList.Add('-STA')
    }
    if ($script:ShowConsole) {
        $argsList.Add('-WindowStyle')
        $argsList.Add('Normal')
    }
    else {
        $argsList.Add('-WindowStyle')
        $argsList.Add('Hidden')
    }
    $argsList.Add('-File')
    $argsList.Add("`"$ScriptFile`"")
    $argsList.Add('-NoElevate')
    if ($script:ShowConsole) {
        $argsList.Add('-ShowConsole')
    }
    return $argsList.ToArray()
}

$script:IsAdmin = Test-IsAdministrator
$script:IsSTA   = ([Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA')
$script:SelfExe = Get-SelfExePath
$script:IsCompiledExe = (-not [string]::IsNullOrWhiteSpace($script:SelfExe)) -and ($script:SelfExe -notmatch '\\(pwsh|powershell)\.exe$')

if ((-not $script:IsAdmin) -and (-not $script:NoElevateFlag) -and $script:Config.AutoElevate) {
    if ($script:IsCompiledExe) {
        # Compiled EXE: relaunch the EXE itself with -Verb RunAs
        try {
            $exeArgs = if ($script:ShowConsole) { @('-NoElevate', '-ShowConsole') } else { '-NoElevate' }
            Start-Process -FilePath $script:SelfExe -ArgumentList $exeArgs -Verb RunAs -ErrorAction Stop
            exit 0
        }
        catch { }
    }
    else {
        # Normal .ps1: relaunch via pwsh.exe / powershell.exe
        $hostExe    = Get-PowerShellHostPath
        $scriptFile = $PSCommandPath
        if ($scriptFile -and (Test-Path -LiteralPath $scriptFile)) {
            $argList = New-PowerShellRelaunchArgs -ScriptFile $scriptFile
            try {
                $startParams = @{
                    FilePath     = $hostExe
                    ArgumentList = $argList
                    Verb         = 'RunAs'
                    ErrorAction  = 'Stop'
                }
                if (-not $script:ShowConsole) {
                    $startParams['WindowStyle'] = 'Hidden'
                }
                Start-Process @startParams
                exit 0
            }
            catch { }
        }
    }
}
if ((-not $script:IsSTA) -and (-not $script:IsCompiledExe)) {
    # Only relaunch for STA when running as a .ps1; compiled EXEs must set STA in the packager
    $hostExe    = Get-PowerShellHostPath
    $scriptFile = $PSCommandPath
    if ($scriptFile -and (Test-Path -LiteralPath $scriptFile)) {
        $argList = New-PowerShellRelaunchArgs -ScriptFile $scriptFile
        $startParams = @{
            FilePath     = $hostExe
            ArgumentList = $argList
        }
        if (-not $script:ShowConsole) {
            $startParams['WindowStyle'] = 'Hidden'
        }
        Start-Process @startParams
        exit 0
    }
}

if ((-not $script:IsCompiledExe) -and (-not $script:ShowConsole) -and ([Environment]::GetEnvironmentVariable('PSGAL_DETACHED') -ne '1')) {
    $hasCmdOrFile = @($script:CmdLineArgs | Where-Object { $_ -match '^[-/](?i:Command|c|File|f)$' }).Count -gt 0
    $hasNoExit    = @($script:CmdLineArgs | Where-Object { $_ -match '^[-/](?i:NoExit|noe)$' }).Count -gt 0
    $alreadyHid   = $false
    for ($i = 0; $i -lt ($script:CmdLineArgs.Count - 1); $i++) {
        if (($script:CmdLineArgs[$i] -match '^[-/](?i:WindowStyle|w)$') -and ($script:CmdLineArgs[$i + 1] -match '^(?i:Hidden|1)$')) {
            $alreadyHid = $true
            break
        }
    }
    if ($hasCmdOrFile -and (-not $hasNoExit) -and (-not $alreadyHid)) {
        $hostExe    = Get-PowerShellHostPath
        $scriptFile = $PSCommandPath
        if ($scriptFile -and (Test-Path -LiteralPath $scriptFile)) {
            $env:PSGAL_DETACHED = '1'
            $argList = New-PowerShellRelaunchArgs -ScriptFile $scriptFile
            Start-Process -FilePath $hostExe -ArgumentList $argList -WindowStyle Hidden
            exit 0
        }
    }
}
$script:IsAdmin = Test-IsAdministrator
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13
}
catch {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Xaml
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Security
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Web

# ==============================================================================
# 2. NATIVE WINDOWS 11 DWM, ICON EXTRACTOR & FLUENT THEME MANAGER (PS 5.1 + 7.x)
# ==============================================================================
if (-not ([System.Management.Automation.PSTypeName]'PSGalSuite.ThemeManager').Type) {
    $wpfRefs = @(
        [System.Windows.Window].Assembly.Location,
        [System.Windows.Media.SolidColorBrush].Assembly.Location,
        [System.Windows.Media.Imaging.BitmapSource].Assembly.Location,
        [System.Windows.Interop.Imaging].Assembly.Location,
        [System.Windows.DependencyObject].Assembly.Location,
        [System.Windows.Markup.IUriContext].Assembly.Location,
        [System.ComponentModel.INotifyPropertyChanged].Assembly.Location,
        [System.ComponentModel.TypeConverter].Assembly.Location
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique

    Add-Type -ReferencedAssemblies $wpfRefs -TypeDefinition @"
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace PSGalSuite {
    public static class NativeMethods {
        [DllImport("dwmapi.dll", PreserveSig = true)]
        public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool DestroyIcon(IntPtr hIcon);

        [DllImport("kernel32.dll")]
        public static extern IntPtr GetConsoleWindow();

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        public static extern IntPtr GetAncestor(IntPtr hWnd, uint gaFlags);

        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetClassNameW(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool AllocConsole();

        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        public static extern uint ExtractIconExW(
            string lpszFile,
            int nIconIndex,
            IntPtr[] phiconLarge,
            IntPtr[] phiconSmall,
            uint nIcons
        );

        private static IntPtr _hiddenConsoleHwnd = IntPtr.Zero;

        private static bool IsSharedOrHostTerminal(IntPtr hwnd, IntPtr root) {
            try {
                if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("WT_SESSION"))) return true;
                if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("VSCODE_PID"))) return true;
                if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("ConEmuPID"))) return true;
                string termProg = Environment.GetEnvironmentVariable("TERM_PROGRAM");
                if (!string.IsNullOrEmpty(termProg) && termProg.Equals("vscode", StringComparison.OrdinalIgnoreCase)) return true;

                StringBuilder cls = new StringBuilder(256);
                if (root != IntPtr.Zero && GetClassNameW(root, cls, cls.Capacity) > 0) {
                    string rc = cls.ToString();
                    if (rc.Equals("CASCADIA_HOSTING_WINDOW_CLASS", StringComparison.OrdinalIgnoreCase) ||
                        rc.Equals("PseudoConsoleWindow", StringComparison.OrdinalIgnoreCase)) return true;
                }
                cls.Clear();
                if (hwnd != IntPtr.Zero && GetClassNameW(hwnd, cls, cls.Capacity) > 0) {
                    string hc = cls.ToString();
                    if (hc.Equals("CASCADIA_HOSTING_WINDOW_CLASS", StringComparison.OrdinalIgnoreCase) ||
                        hc.Equals("PseudoConsoleWindow", StringComparison.OrdinalIgnoreCase)) return true;
                }
            }
            catch { }
            return false;
        }

        public static void HideConsoleWindow() {
            IntPtr hwnd = GetConsoleWindow();
            if (hwnd == IntPtr.Zero) return;
            IntPtr root = GetAncestor(hwnd, 3);
            if (IsSharedOrHostTerminal(hwnd, root)) return;

            IntPtr target = (root != IntPtr.Zero && root != hwnd) ? root : hwnd;
            if (IsWindowVisible(target)) {
                _hiddenConsoleHwnd = target;
                ShowWindow(hwnd, 0);
                if (root != IntPtr.Zero && root != hwnd) {
                    ShowWindow(root, 0);
                }
            }
        }

        public static void RestoreHiddenConsoleWindow() {
            if (_hiddenConsoleHwnd != IntPtr.Zero) {
                ShowWindow(_hiddenConsoleHwnd, 5);
                _hiddenConsoleHwnd = IntPtr.Zero;
            }
        }

        public static bool ShowConsoleWindow() {
            bool allocated = false;
            IntPtr hwnd = GetConsoleWindow();
            if (hwnd == IntPtr.Zero) {
                allocated = AllocConsole();
                hwnd = GetConsoleWindow();
            }
            if (hwnd != IntPtr.Zero) {
                IntPtr root = GetAncestor(hwnd, 3);
                if (root != IntPtr.Zero && root != hwnd) {
                    ShowWindow(root, 5);
                }
                ShowWindow(hwnd, 5);
            }
            return allocated;
        }

        public static void ApplyWindowChromeAttributes(IntPtr hwnd, bool darkMode) {
            if (hwnd == IntPtr.Zero) return;
            int useDark = darkMode ? 1 : 0;
            if (DwmSetWindowAttribute(hwnd, 20, ref useDark, sizeof(int)) != 0) {
                DwmSetWindowAttribute(hwnd, 19, ref useDark, sizeof(int));
            }
            int cornerPref = 2;
            DwmSetWindowAttribute(hwnd, 33, ref cornerPref, sizeof(int));
        }

        public static int GetEmbeddedIconCount(string filePath) {
            if (string.IsNullOrEmpty(filePath) || !File.Exists(filePath)) return 0;
            try {
                return (int)ExtractIconExW(filePath, -1, null, null, 0);
            }
            catch {
                return 0;
            }
        }

        public static BitmapSource ExtractIndexedIcon(string filePath, int index, int size) {
            if (string.IsNullOrEmpty(filePath)) return null;
            string expanded = Environment.ExpandEnvironmentVariables(filePath.Trim().Trim('"'));
            if (!File.Exists(expanded)) return null;

            IntPtr[] large = new IntPtr[1];
            IntPtr[] small = new IntPtr[1];
            try {
                uint extracted = ExtractIconExW(expanded, index, large, small, 1);
                IntPtr hIcon = (large[0] != IntPtr.Zero) ? large[0] : small[0];
                if (extracted > 0 && hIcon != IntPtr.Zero) {
                    BitmapSource bs = Imaging.CreateBitmapSourceFromHIcon(
                        hIcon,
                        Int32Rect.Empty,
                        BitmapSizeOptions.FromWidthAndHeight(size, size)
                    );
                    bs.Freeze();
                    return bs;
                }
            }
            catch { }
            finally {
                if (large[0] != IntPtr.Zero) DestroyIcon(large[0]);
                if (small[0] != IntPtr.Zero) DestroyIcon(small[0]);
            }

            if (expanded.EndsWith(".ico", StringComparison.OrdinalIgnoreCase)) {
                try {
                    BitmapFrame bf = BitmapFrame.Create(new Uri(expanded));
                    bf.Freeze();
                    return bf;
                }
                catch { }
            }
            return null;
        }
    }

    public class ThemeManager : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;

        public SolidColorBrush BgBrush { get; private set; }
        public SolidColorBrush SurfaceBrush { get; private set; }
        public SolidColorBrush CardBrush { get; private set; }
        public SolidColorBrush CardHoverBrush { get; private set; }
        public SolidColorBrush InputBrush { get; private set; }
        public SolidColorBrush LogBrush { get; private set; }
        public SolidColorBrush BorderBrush { get; private set; }
        public SolidColorBrush TextBrush { get; private set; }
        public SolidColorBrush MutedBrush { get; private set; }
        public SolidColorBrush AccentBrush { get; private set; }
        public SolidColorBrush AccentHoverBrush { get; private set; }
        public SolidColorBrush AccentTextBrush { get; private set; }
        public SolidColorBrush SelectedBgBrush { get; private set; }
        public SolidColorBrush SelectedBdBrush { get; private set; }
        public SolidColorBrush ScrollThumbBrush { get; private set; }
        public SolidColorBrush DangerBrush { get; private set; }
        public SolidColorBrush DangerHoverBrush { get; private set; }
        public SolidColorBrush SuccessBrush { get; private set; }
        public SolidColorBrush WarningBrush { get; private set; }
        public SolidColorBrush ElevationBgBrush { get; private set; }
        public SolidColorBrush ElevationFgBrush { get; private set; }

        public ThemeManager() {
            Configure(true, false);
        }

        private static SolidColorBrush MakeBrush(string hex) {
            string h = hex.TrimStart('#');
            byte a = 255;
            int offset = 0;
            if (h.Length == 8) {
                a = Convert.ToByte(h.Substring(0, 2), 16);
                offset = 2;
            }
            byte r = Convert.ToByte(h.Substring(offset, 2), 16);
            byte g = Convert.ToByte(h.Substring(offset + 2, 2), 16);
            byte b = Convert.ToByte(h.Substring(offset + 4, 2), 16);
            SolidColorBrush brush = new SolidColorBrush(Color.FromArgb(a, r, g, b));
            brush.Freeze();
            return brush;
        }

        private void OnPropertyChanged(string name) {
            PropertyChangedEventHandler handler = PropertyChanged;
            if (handler != null) {
                handler(this, new PropertyChangedEventArgs(name));
            }
        }

        public void Configure(bool darkMode, bool isElevated) {
            if (darkMode) {
                BgBrush          = MakeBrush("#121418");
                SurfaceBrush     = MakeBrush("#1A1D24");
                CardBrush        = MakeBrush("#21252E");
                CardHoverBrush   = MakeBrush("#2A2F3B");
                InputBrush       = MakeBrush("#161920");
                LogBrush         = MakeBrush("#0F1116");
                BorderBrush      = MakeBrush("#2E3440");
                TextBrush        = MakeBrush("#F3F4F6");
                MutedBrush       = MakeBrush("#9CA3AF");
                AccentBrush      = MakeBrush("#38BDF8");
                AccentHoverBrush = MakeBrush("#0EA5E9");
                AccentTextBrush  = MakeBrush("#0B1120");
                SelectedBgBrush  = MakeBrush("#1E3A52");
                SelectedBdBrush  = MakeBrush("#38BDF8");
                ScrollThumbBrush = MakeBrush("#3B4252");
                DangerBrush      = MakeBrush("#EF4444");
                DangerHoverBrush = MakeBrush("#DC2626");
                SuccessBrush     = MakeBrush("#22C55E");
                WarningBrush     = MakeBrush("#F59E0B");
                ElevationBgBrush = isElevated ? MakeBrush("#14532D") : MakeBrush("#78350F");
                ElevationFgBrush = isElevated ? MakeBrush("#86EFAC") : MakeBrush("#FDE68A");
            } else {
                BgBrush          = MakeBrush("#F1F5F9");
                SurfaceBrush     = MakeBrush("#FFFFFF");
                CardBrush        = MakeBrush("#FFFFFF");
                CardHoverBrush   = MakeBrush("#F8FAFC");
                InputBrush       = MakeBrush("#F8FAFC");
                LogBrush         = MakeBrush("#F8FAFC");
                BorderBrush      = MakeBrush("#CBD5E1");
                TextBrush        = MakeBrush("#0F172A");
                MutedBrush       = MakeBrush("#64748B");
                AccentBrush      = MakeBrush("#0284C7");
                AccentHoverBrush = MakeBrush("#0369A1");
                AccentTextBrush  = MakeBrush("#FFFFFF");
                SelectedBgBrush  = MakeBrush("#E0F2FE");
                SelectedBdBrush  = MakeBrush("#0284C7");
                ScrollThumbBrush = MakeBrush("#CBD5E1");
                DangerBrush      = MakeBrush("#DC2626");
                DangerHoverBrush = MakeBrush("#B91C1C");
                SuccessBrush     = MakeBrush("#16A34A");
                WarningBrush     = MakeBrush("#D97706");
                ElevationBgBrush = isElevated ? MakeBrush("#DCFCE7") : MakeBrush("#FEF3C7");
                ElevationFgBrush = isElevated ? MakeBrush("#166534") : MakeBrush("#92400E");
            }
            OnPropertyChanged(string.Empty);
        }
    }
}
"@
}

if ($script:ShowConsole) {
    try {
        if ([PSGalSuite.NativeMethods]::ShowConsoleWindow()) {
            $stdOut = New-Object System.IO.StreamWriter([System.Console]::OpenStandardOutput())
            $stdOut.AutoFlush = $true
            [System.Console]::SetOut($stdOut)
            $stdErr = New-Object System.IO.StreamWriter([System.Console]::OpenStandardError())
            $stdErr.AutoFlush = $true
            [System.Console]::SetError($stdErr)
        }
        [Console]::WriteLine("PSGallery Manager v$($script:AppVersion) - Console visible mode enabled.")
    } catch { }
}
else {
    try { [PSGalSuite.NativeMethods]::HideConsoleWindow() } catch { }
}

try {

# ==============================================================================
# 3. DPAPI CREDENTIALS, SYSTEM THEME & FOLDER PICKER HELPERS
# ==============================================================================
function Save-ProtectedApiKey {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$PlainApiKey)

    if ([string]::IsNullOrWhiteSpace($PlainApiKey)) {
        if (Test-Path -LiteralPath $script:ApiKeyPath) {
            Remove-Item -LiteralPath $script:ApiKeyPath -Force
        }
        return
    }

    $bytes     = [System.Text.Encoding]::UTF8.GetBytes($PlainApiKey.Trim())
    $encrypted = [System.Security.Cryptography.ProtectedData]::Protect(
        $bytes,
        $null,
        [System.Security.Cryptography.DataProtectionScope]::CurrentUser
    )
    [System.IO.File]::WriteAllBytes($script:ApiKeyPath, $encrypted)
}

function Get-ProtectedApiKey {
    if (-not (Test-Path -LiteralPath $script:ApiKeyPath)) {
        return ''
    }
    try {
        $encrypted = [System.IO.File]::ReadAllBytes($script:ApiKeyPath)
        $decrypted = [System.Security.Cryptography.ProtectedData]::Unprotect(
            $encrypted,
            $null,
            [System.Security.Cryptography.DataProtectionScope]::CurrentUser
        )
        return [System.Text.Encoding]::UTF8.GetString($decrypted)
    }
    catch {
        return ''
    }
}

function Get-EffectiveScope {
    switch ($script:Config.PreferredScope) {
        'AllUsers'    { if ($script:IsAdmin) { return 'AllUsers' } else { return 'CurrentUser' } }
        'CurrentUser' { return 'CurrentUser' }
        default       { if ($script:IsAdmin) { return 'AllUsers' } else { return 'CurrentUser' } }
    }
}

function Get-WindowsIsDarkMode {
    try {
        $regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
        $val = Get-ItemPropertyValue -Path $regPath -Name 'AppsUseLightTheme' -ErrorAction Stop
        return ($val -eq 0)
    }
    catch {
        return $true
    }
}

function Resolve-UseDarkMode {
    param([string]$Mode)
    switch ($Mode) {
        'Dark'  { return $true }
        'Light' { return $false }
        default { return (Get-WindowsIsDarkMode) }
    }
}

function Select-FolderPathDialog {
    param(
        [string]$Title = 'Select Folder',
        [string]$InitialPath = '',
        [System.Windows.Window]$Owner = $null
    )

    if ([bool]('Microsoft.Win32.OpenFolderDialog' -as [type])) {
        $ofd = New-Object Microsoft.Win32.OpenFolderDialog
        $ofd.Title = $Title
        if (-not [string]::IsNullOrWhiteSpace($InitialPath) -and (Test-Path -LiteralPath $InitialPath -PathType Container)) {
            $ofd.InitialDirectory = $InitialPath
        }
        $res = if ($null -ne $Owner) { $ofd.ShowDialog($Owner) } else { $ofd.ShowDialog() }
        if ($res -eq $true) { return $ofd.FolderName }
        return $null
    }

    $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
    $fbd.Description = $Title
    $fbd.ShowNewFolderButton = $true
    if (-not [string]::IsNullOrWhiteSpace($InitialPath) -and (Test-Path -LiteralPath $InitialPath -PathType Container)) {
        $fbd.SelectedPath = $InitialPath
    }
    $res = $fbd.ShowDialog()
    $fbd.Dispose()
    if ($res -eq [System.Windows.Forms.DialogResult]::OK) {
        return $fbd.SelectedPath
    }
    return $null
}

# ==============================================================================
# 4. NON-BLOCKING BACKGROUND TASK RUNNER (WPF DISPATCHERTIMER)
# ==============================================================================
$script:ActiveTasks = New-Object System.Collections.ArrayList

function Invoke-AsyncTask {
    param(
        [Parameter(Mandatory)][scriptblock]$Work,
        [object[]]$ArgumentList = @(),
        [object]$State = $null,
        [Parameter(Mandatory)][scriptblock]$OnComplete
    )

    $ps = [PowerShell]::Create()
    [void]$ps.AddScript($Work)
    foreach ($arg in $ArgumentList) {
        [void]$ps.AddArgument($arg)
    }

    $asyncResult = $ps.BeginInvoke()

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(85)

    $taskState = [PSCustomObject]@{
        PowerShell  = $ps
        AsyncResult = $asyncResult
        Timer       = $timer
        State       = $State
        OnComplete  = $OnComplete
    }
    [void]$script:ActiveTasks.Add($taskState)

    $timer.Add_Tick({
        param($sender, $e)
        $currentTask = $null
        foreach ($t in @($script:ActiveTasks)) {
            if ($t.Timer -eq $sender) {
                $currentTask = $t
                break
            }
        }
        if ($null -eq $currentTask) { return }

        if ($currentTask.AsyncResult.IsCompleted) {
            $currentTask.Timer.Stop()
            [void]$script:ActiveTasks.Remove($currentTask)

            $output = $null
            $errMsg = $null
            try {
                $output = $currentTask.PowerShell.EndInvoke($currentTask.AsyncResult)
                if ($currentTask.PowerShell.Streams.Error.Count -gt 0) {
                    $errMsg = ($currentTask.PowerShell.Streams.Error | ForEach-Object { $_.ToString() }) -join "`n"
                }
            }
            catch {
                $errMsg = $_.Exception.Message
                if ($_.Exception.InnerException) {
                    $errMsg = $_.Exception.InnerException.Message
                }
            }
            finally {
                $currentTask.PowerShell.Dispose()
            }

            & $currentTask.OnComplete $output $errMsg $currentTask.State
        }
    })

    $timer.Start()
}

# ==============================================================================
# 5. POWERSHELL GALLERY ODATA PARSER HELPERS
# ==============================================================================
$script:GalleryCategories = @('All Categories') + (@(
    'Automation', 'Security', 'Networking', 'ActiveDirectory',
    'Azure', 'FileSystem', 'Windows', 'Utility', 'Reporting', 'Monitoring',
    'DevOps', 'GUI', 'Backup', 'Registry', 'DSC'
) | Sort-Object)

$script:ODataParserBlock = {
    function Get-ODataVal {
        param($Obj, [string]$PropName, $Default = '')
        if ($null -eq $Obj) { return $Default }
        $prop = $Obj.PSObject.Properties[$PropName]
        if ($null -eq $prop -or $null -eq $prop.Value) { return $Default }
        $val = $prop.Value
        if ($val -is [System.Xml.XmlElement]) {
            if ($val.HasAttribute('null', 'http://schemas.microsoft.com/ado/2007/08/dataservices/metadata')) {
                return $Default
            }
            return $val.InnerText
        }
        return [string]$val
    }

    function ConvertFrom-GalleryFeed {
        param($RawResponse)
        $entries = @()
        if ($null -eq $RawResponse) { return $entries }

        if ($RawResponse -is [array]) {
            $entries = $RawResponse
        }
        elseif ($null -ne $RawResponse.PSObject.Properties['d']) {
            if ($null -ne $RawResponse.d.PSObject.Properties['results']) {
                $entries = @($RawResponse.d.results)
            }
            else {
                $entries = @($RawResponse.d)
            }
        }
        elseif ($null -ne $RawResponse.PSObject.Properties['value']) {
            $entries = @($RawResponse.value)
        }
        elseif ($null -ne $RawResponse.PSObject.Properties['properties']) {
            $entries = @($RawResponse)
        }

        $parsed = foreach ($entry in $entries) {
            if ($null -eq $entry) { continue }
            $src = if ($null -ne $entry.PSObject.Properties['properties']) { $entry.properties } else { $entry }
            $id  = [string](Get-ODataVal $src 'Id' '')
            if ([string]::IsNullOrWhiteSpace($id)) { continue }

            $tagsRaw  = [string](Get-ODataVal $src 'Tags' '')
            $isScript = ($tagsRaw -match '(^|\s)PSScript(\s|$)')

            $dlRaw = Get-ODataVal $src 'DownloadCount' '0'
            $dlNum = [long]0
            [void][long]::TryParse([string]$dlRaw, [ref]$dlNum)

            $verDlRaw = Get-ODataVal $src 'VersionDownloadCount' '0'
            $verDlNum = [long]0
            [void][long]::TryParse([string]$verDlRaw, [ref]$verDlNum)

            $pubRaw     = [string](Get-ODataVal $src 'Published' '')
            $pubDisplay = $pubRaw
            $dt         = [datetime]::MinValue
            if ([datetime]::TryParse($pubRaw, [ref]$dt)) {
                $pubDisplay = $dt.ToString('yyyy-MM-dd')
            }

            [PSCustomObject]@{
                Id                = $id
                Version           = [string](Get-ODataVal $src 'NormalizedVersion' (Get-ODataVal $src 'Version' ''))
                Type              = if ($isScript) { 'Script' } else { 'Module' }
                Authors           = [string](Get-ODataVal $src 'Authors' '')
                Owners            = [string](Get-ODataVal $src 'Owners' '')
                Downloads         = [Math]::Max($dlNum, $verDlNum)
                VersionDownloads  = $verDlNum
                Published         = $pubDisplay
                Tags              = $tagsRaw.Trim()
                Description       = [string](Get-ODataVal $src 'Description' (Get-ODataVal $src 'Summary' ''))
                ReleaseNotes      = [string](Get-ODataVal $src 'ReleaseNotes' '')
                ProjectUrl        = [string](Get-ODataVal $src 'ProjectUrl' '')
                LicenseUrl        = [string](Get-ODataVal $src 'LicenseUrl' '')
                GalleryDetailsUrl = [string](Get-ODataVal $src 'GalleryDetailsUrl' "https://www.powershellgallery.com/packages/$id")
            }
        }
        return @($parsed)
    }

    function Get-AccuratePackageDownloads {
        param([Parameter(Mandatory)][string]$PackageId)
        try {
            $escapedId = $PackageId.Replace("'", "''")
            $uri       = "https://www.powershellgallery.com/api/v2/FindPackagesById()?id='$([uri]::EscapeDataString($escapedId))'"
            $headers   = @{ 'Cache-Control' = 'no-cache'; 'Pragma' = 'no-cache' }
            $feed      = Invoke-RestMethod -Uri $uri -Method Get -Headers $headers -TimeoutSec 15 -ErrorAction Stop

            $entries = @()
            if ($feed -is [array]) { $entries = $feed }
            elseif ($null -ne $feed.PSObject.Properties['d']) {
                $entries = if ($null -ne $feed.d.PSObject.Properties['results']) { @($feed.d.results) } else { @($feed.d) }
            }
            elseif ($null -ne $feed.PSObject.Properties['value']) { $entries = @($feed.value) }
            elseif ($null -ne $feed) { $entries = @($feed) }

            $sumVersionDownloads = [long]0
            $maxAggregateCount   = [long]0
            $latestVerDownloads  = [long]0
            $highestVer          = [version]'0.0.0'

            foreach ($entry in $entries) {
                if ($null -eq $entry) { continue }
                $src = if ($null -ne $entry.PSObject.Properties['properties']) { $entry.properties } else { $entry }

                $vDl = [long]0
                [void][long]::TryParse([string](Get-ODataVal $src 'VersionDownloadCount' '0'), [ref]$vDl)
                $sumVersionDownloads += $vDl

                $aggDl = [long]0
                [void][long]::TryParse([string](Get-ODataVal $src 'DownloadCount' '0'), [ref]$aggDl)
                if ($aggDl -gt $maxAggregateCount) { $maxAggregateCount = $aggDl }

                $isLatest = ((Get-ODataVal $src 'IsLatestVersion' '') -ieq 'true')
                $verStr   = [string](Get-ODataVal $src 'NormalizedVersion' (Get-ODataVal $src 'Version' ''))
                if ($isLatest) {
                    $latestVerDownloads = $vDl
                }
                elseif ($verStr -match '^(\d+\.\d+(?:\.\d+)?(?:\.\d+)?)') {
                    $parsedVer = [version]$Matches[1]
                    if ($parsedVer -gt $highestVer -and $latestVerDownloads -eq 0) {
                        $highestVer         = $parsedVer
                        $latestVerDownloads = $vDl
                    }
                }
            }

            return [PSCustomObject]@{
                TotalDownloads         = [Math]::Max($sumVersionDownloads, $maxAggregateCount)
                LatestVersionDownloads = $latestVerDownloads
            }
        }
        catch {
            return $null
        }
    }
}

# ==============================================================================
# 6. MAIN FLUENT WPF WINDOW XAML (MATCHING SHORTCUT STUDIO THEME ARCHITECTURE)
# ==============================================================================
$themeAsm = [PSGalSuite.ThemeManager].Assembly.GetName().Name

$mainXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        xmlns:pm="clr-namespace:PSGalSuite;assembly=$themeAsm"
        Title="PSGallery Manager"
        Width="1320" Height="860" MinWidth="920" MinHeight="600"
        WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="13"
        UseLayoutRounding="True" SnapsToDevicePixels="True">

    <Window.Resources>
        <pm:ThemeManager x:Key="Theme"/>

        <Style TargetType="{x:Type ScrollBar}">
            <Setter Property="Width" Value="8"/>
            <Setter Property="MinWidth" Value="8"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type ScrollBar}">
                        <Grid Background="Transparent" Margin="1,2">
                            <Track x:Name="PART_Track" IsDirectionReversed="True">
                                <Track.Thumb>
                                    <Thumb>
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="{x:Type Thumb}">
                                                <Border Background="{Binding ScrollThumbBrush, Source={StaticResource Theme}}" CornerRadius="4"/>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="Orientation" Value="Horizontal">
                                <Setter Property="Width" Value="Auto"/>
                                <Setter Property="Height" Value="8"/>
                                <Setter Property="MinHeight" Value="8"/>
                                <Setter TargetName="PART_Track" Property="IsDirectionReversed" Value="False"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="PrimaryButton" TargetType="Button">
            <Setter Property="Background" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding AccentTextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="15,7"/>
            <Setter Property="MinHeight" Value="32"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="{Binding AccentHoverBrush, Source={StaticResource Theme}}"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style x:Key="SecondaryButton" TargetType="Button">
            <Setter Property="Background" Value="{Binding CardBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="12,6"/>
            <Setter Property="MinHeight" Value="32"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style x:Key="DangerButton" TargetType="Button">
            <Setter Property="Background" Value="{Binding CardBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding DangerBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding DangerBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="12,6"/>
            <Setter Property="MinHeight" Value="32"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="{Binding DangerBrush, Source={StaticResource Theme}}"/>
                    <Setter Property="Foreground" Value="#FFFFFF"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style x:Key="PillRadio" TargetType="RadioButton">
            <Setter Property="Foreground" Value="{Binding MutedBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="13,6"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RadioButton">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsChecked" Value="True">
                    <Setter Property="Background" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                    <Setter Property="Foreground" Value="{Binding AccentTextBrush, Source={StaticResource Theme}}"/>
                </Trigger>
                <MultiTrigger>
                    <MultiTrigger.Conditions>
                        <Condition Property="IsMouseOver" Value="True"/>
                        <Condition Property="IsChecked" Value="False"/>
                    </MultiTrigger.Conditions>
                    <Setter Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/>
                    <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
                </MultiTrigger>
            </Style.Triggers>
        </Style>

        <Style x:Key="ModernTextBox" TargetType="TextBox">
            <Setter Property="Background" Value="{Binding InputBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="CaretBrush" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="9,6"/>
            <Setter Property="MinHeight" Value="32"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TextBox">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7">
                            <Grid>
                                <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
                                <TextBlock x:Name="Watermark" Text="{TemplateBinding Tag}" Margin="11,6,9,6" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" Opacity="0.7" IsHitTestVisible="False" VerticalAlignment="{TemplateBinding VerticalContentAlignment}" Visibility="Collapsed"/>
                            </Grid>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="Text" Value="">
                                <Setter TargetName="Watermark" Property="Visibility" Value="Visible"/>
                            </Trigger>
                            <Trigger Property="IsKeyboardFocused" Value="True">
                                <Setter TargetName="Bd" Property="BorderBrush" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="ModernPasswordBox" TargetType="PasswordBox">
            <Setter Property="Background" Value="{Binding InputBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="CaretBrush" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="9,6"/>
            <Setter Property="MinHeight" Value="32"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="PasswordBox">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7">
                            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsKeyboardFocused" Value="True">
                                <Setter TargetName="Bd" Property="BorderBrush" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="ModernCheckBox" TargetType="CheckBox">
            <Setter Property="Background" Value="{Binding InputBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Border x:Name="Box" Width="18" Height="18" CornerRadius="5" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1">
                                <TextBlock x:Name="CheckGlyph" Text="&#xE73E;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="11" Foreground="{Binding AccentTextBrush, Source={StaticResource Theme}}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter Margin="9,0,0,0" VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="CheckGlyph" Property="Visibility" Value="Visible"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsChecked" Value="True">
                    <Setter Property="Background" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                    <Setter Property="BorderBrush" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style x:Key="ModernRadioButton" TargetType="RadioButton">
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RadioButton">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Border x:Name="Outer" Width="18" Height="18" CornerRadius="9" Background="{Binding InputBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1.5" Margin="0,0,8,0">
                                <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{Binding AccentTextBrush, Source={StaticResource Theme}}" Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="Outer" Property="Background" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                                <Setter TargetName="Outer" Property="BorderBrush" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/>
                                <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="ModernComboBox" TargetType="ComboBox">
            <Setter Property="Background" Value="{Binding InputBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="MinHeight" Value="32"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <ToggleButton x:Name="ToggleButton" Focusable="False" IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}" ClickMode="Press">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="ToggleButton">
                                        <Border Background="{Binding InputBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="7">
                                            <TextBlock Text="&#xE70D;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="11" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,10,0"/>
                                        </Border>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                            </ToggleButton>
                            <ContentPresenter IsHitTestVisible="False" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" Margin="10,0,26,0" VerticalAlignment="Center" HorizontalAlignment="Left"/>
                            <Popup x:Name="Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                                <Border Background="{Binding CardBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="7" Margin="0,4,0,0" MinWidth="{TemplateBinding ActualWidth}">
                                    <ScrollViewer MaxHeight="260">
                                        <ItemsPresenter/>
                                    </ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="ComboBoxItem">
            <Setter Property="Padding" Value="10,7"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBoxItem">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}" CornerRadius="5" Margin="3,2">
                            <ContentPresenter/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsHighlighted" Value="True">
                    <Setter Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/>
                </Trigger>
                <Trigger Property="IsSelected" Value="True">
                    <Setter Property="Background" Value="{Binding SelectedBgBrush, Source={StaticResource Theme}}"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style TargetType="DataGrid">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="RowBackground" Value="Transparent"/>
            <Setter Property="AlternatingRowBackground" Value="{Binding InputBrush, Source={StaticResource Theme}}"/>
            <Setter Property="HorizontalGridLinesBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="GridLinesVisibility" Value="Horizontal"/>
            <Setter Property="HeadersVisibility" Value="Column"/>
            <Setter Property="AutoGenerateColumns" Value="False"/>
            <Setter Property="IsReadOnly" Value="True"/>
            <Setter Property="SelectionMode" Value="Single"/>
            <Setter Property="SelectionUnit" Value="FullRow"/>
            <Setter Property="CanUserAddRows" Value="False"/>
            <Setter Property="CanUserDeleteRows" Value="False"/>
            <Setter Property="CanUserResizeRows" Value="False"/>
            <Setter Property="RowHeight" Value="34"/>
            <Setter Property="ColumnHeaderHeight" Value="36"/>
        </Style>

        <Style TargetType="DataGridColumnHeader">
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Background" Value="{Binding CardBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="0,0,1,1"/>
            <Setter Property="Padding" Value="10,0"/>
            <Setter Property="HorizontalContentAlignment" Value="Left"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Cursor" Value="Hand"/>
        </Style>

        <Style TargetType="DataGridRow">
            <Setter Property="BorderThickness" Value="0"/>
            <Style.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                    <Setter Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/>
                </Trigger>
                <Trigger Property="IsSelected" Value="True">
                    <Setter Property="Background" Value="{Binding SelectedBgBrush, Source={StaticResource Theme}}"/>
                    <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style TargetType="DataGridCell">
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Padding" Value="9,0"/>
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="DataGridCell">
                        <Border Padding="{TemplateBinding Padding}" Background="Transparent">
                            <ContentPresenter VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
            <Style.Triggers>
                <Trigger Property="IsSelected" Value="True">
                    <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style TargetType="ContextMenu">
            <Setter Property="Background" Value="{Binding CardBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="4"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ContextMenu">
                        <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8" Padding="{TemplateBinding Padding}">
                            <StackPanel IsItemsHost="True"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="MenuItem">
            <Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Padding" Value="10,6"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="MenuItem">
                        <Border x:Name="Bd" Background="Transparent" CornerRadius="5" Padding="{TemplateBinding Padding}">
                            <ContentPresenter ContentSource="Header" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsHighlighted" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Window.Background>
        <Binding Path="BgBrush" Source="{StaticResource Theme}"/>
    </Window.Background>
    <Window.Foreground>
        <Binding Path="TextBrush" Source="{StaticResource Theme}"/>
    </Window.Foreground>

    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- TOP HEADER BAR -->
        <Border Grid.Row="0" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="0,0,0,1" Padding="20,12">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>

                <Grid Grid.Column="0" VerticalAlignment="Center" Margin="0,0,16,0">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <Border Grid.Column="0" Width="38" Height="38" CornerRadius="9" Background="{Binding AccentBrush, Source={StaticResource Theme}}" Margin="0,0,12,0">
                        <TextBlock Text="&#xE756;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="18" Foreground="{Binding AccentTextBrush, Source={StaticResource Theme}}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Border>
                    <StackPanel Grid.Column="1" VerticalAlignment="Center">
                        <TextBlock Text="PSGallery Manager" FontSize="17" FontWeight="SemiBold" Foreground="{Binding TextBrush, Source={StaticResource Theme}}"/>
                        <TextBlock x:Name="TxtHeaderSubtitle" Text="Discover, Manage &amp; Publish PowerShell Gallery Packages" FontSize="12" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" TextTrimming="CharacterEllipsis"/>
                    </StackPanel>
                </Grid>

                <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                    <Border Background="{Binding ElevationBgBrush, Source={StaticResource Theme}}" CornerRadius="6" Padding="10,5" Margin="0,0,8,0" VerticalAlignment="Center">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xEA18;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" Foreground="{Binding ElevationFgBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,6,0"/>
                            <TextBlock x:Name="TxtElevation" Text="Standard User" FontSize="12" FontWeight="SemiBold" Foreground="{Binding ElevationFgBrush, Source={StaticResource Theme}}" VerticalAlignment="Center"/>
                        </StackPanel>
                    </Border>

                    <Button x:Name="btnElevateNow" Style="{StaticResource SecondaryButton}" Margin="0,0,8,0" MinHeight="30" Padding="10,5">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE72E;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" Margin="0,0,6,0"/>
                            <TextBlock Text="Elevate" FontSize="12" VerticalAlignment="Center"/>
                        </StackPanel>
                    </Button>

                    <Button x:Name="btnShortcutDlgTop" Style="{StaticResource SecondaryButton}" Margin="0,0,10,0" MinHeight="30" Padding="11,5">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE71B;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" Foreground="{Binding AccentBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,6,0"/>
                            <TextBlock Text="Desktop Shortcut..." FontSize="12" VerticalAlignment="Center"/>
                        </StackPanel>
                    </Button>

                    <Border Background="{Binding InputBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="7" Padding="3">
                        <StackPanel Orientation="Horizontal">
                            <RadioButton x:Name="rbThemeAuto" Content="Auto" Style="{StaticResource PillRadio}" GroupName="ThemeGroup" IsChecked="True" FontSize="11.5" Padding="10,5"/>
                            <RadioButton x:Name="rbThemeDark" Content="Dark" Style="{StaticResource PillRadio}" GroupName="ThemeGroup" Margin="2,0" FontSize="11.5" Padding="10,5"/>
                            <RadioButton x:Name="rbThemeLight" Content="Light" Style="{StaticResource PillRadio}" GroupName="ThemeGroup" FontSize="11.5" Padding="10,5"/>
                        </StackPanel>
                    </Border>
                </StackPanel>
            </Grid>
        </Border>

        <!-- NAVIGATION BAR -->
        <Border Grid.Row="1" Background="{Binding BgBrush, Source={StaticResource Theme}}" Padding="20,12,20,4">
            <Border HorizontalAlignment="Left" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="8" Padding="4">
                <WrapPanel Orientation="Horizontal">
                    <RadioButton x:Name="rbNavDiscover" Style="{StaticResource PillRadio}" GroupName="MainNavGroup" IsChecked="True" Padding="14,7">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE721;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center" Margin="0,0,7,0"/>
                            <TextBlock Text="Discover Gallery" VerticalAlignment="Center"/>
                        </StackPanel>
                    </RadioButton>
                    <RadioButton x:Name="rbNavMyScripts" Style="{StaticResource PillRadio}" GroupName="MainNavGroup" Margin="4,0,0,0" Padding="14,7">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE8B7;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center" Margin="0,0,7,0"/>
                            <TextBlock Text="My Gallery &amp; Local" VerticalAlignment="Center"/>
                        </StackPanel>
                    </RadioButton>
                    <RadioButton x:Name="rbNavPublish" Style="{StaticResource PillRadio}" GroupName="MainNavGroup" Margin="4,0,0,0" Padding="14,7">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE898;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center" Margin="0,0,7,0"/>
                            <TextBlock Text="Publish to Gallery" VerticalAlignment="Center"/>
                        </StackPanel>
                    </RadioButton>
                    <RadioButton x:Name="rbNavSettings" Style="{StaticResource PillRadio}" GroupName="MainNavGroup" Margin="4,0,0,0" Padding="14,7">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE713;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center" Margin="0,0,7,0"/>
                            <TextBlock Text="Settings &amp; Keys" VerticalAlignment="Center"/>
                        </StackPanel>
                    </RadioButton>
                </WrapPanel>
            </Border>
        </Border>

        <!-- MAIN WORKSPACE -->
        <Grid Grid.Row="2" Margin="20,8,20,12">

            <!-- VIEW 1: DISCOVER GALLERY -->
            <Grid x:Name="viewDiscover" Visibility="Visible">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>

                <Border Grid.Row="0" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="10" Padding="12,10" Margin="0,0,0,10">
                    <WrapPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <TextBlock Text="Category:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,6,0"/>
                        <ComboBox x:Name="cmbCategory" Style="{StaticResource ModernComboBox}" Width="150" Margin="0,2,12,2"/>

                        <TextBlock Text="Type:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,6,0"/>
                        <ComboBox x:Name="cmbItemType" Style="{StaticResource ModernComboBox}" Width="105" Margin="0,2,12,2"/>

                        <TextBlock Text="Sort:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,6,0"/>
                        <ComboBox x:Name="cmbSort" Style="{StaticResource ModernComboBox}" Width="150" Margin="0,2,14,2"/>

                        <TextBox x:Name="txtSearch" Style="{StaticResource ModernTextBox}" Width="245" Tag="Search packages, tags, descriptions..." Margin="0,2,8,2"/>
                        <Button x:Name="btnSearch" Content="Search" Style="{StaticResource PrimaryButton}" Width="88" Margin="0,2,14,2"/>

                        <Button x:Name="btnPrevPage" Content="&lt; Prev" Style="{StaticResource SecondaryButton}" Width="72" IsEnabled="False" Margin="0,2,6,2"/>
                        <TextBlock x:Name="lblPage" Text="Page 1" Width="54" TextAlignment="Center" VerticalAlignment="Center" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" Margin="0,2,6,2"/>
                        <Button x:Name="btnNextPage" Content="Next &gt;" Style="{StaticResource SecondaryButton}" Width="72" Margin="0,2,0,2"/>
                    </WrapPanel>
                </Border>

                <Grid Grid.Row="1">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="1.55*" MinWidth="360"/>
                        <ColumnDefinition Width="10"/>
                        <ColumnDefinition Width="1*" MinWidth="340"/>
                    </Grid.ColumnDefinitions>

                    <Border Grid.Column="0" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="10" Padding="4" ClipToBounds="True">
                        <DataGrid x:Name="dgvGallery">
                            <DataGrid.Columns>
                                <DataGridTextColumn Header="Package Name" Binding="{Binding Id}" Width="2.4*"/>
                                <DataGridTextColumn Header="Type" Binding="{Binding Type}" Width="0.85*"/>
                                <DataGridTextColumn Header="Version" Binding="{Binding Version}" Width="1.0*"/>
                                <DataGridTextColumn Header="Author" Binding="{Binding Authors}" Width="1.3*"/>
                                <DataGridTextColumn Header="Downloads" Binding="{Binding Downloads, StringFormat={}{0:N0}}" SortMemberPath="Downloads" Width="1.0*"/>
                                <DataGridTextColumn Header="Published" Binding="{Binding Published}" Width="1.0*"/>
                            </DataGrid.Columns>
                        </DataGrid>
                    </Border>

                    <GridSplitter Grid.Column="1" Width="10" HorizontalAlignment="Stretch" Background="Transparent" Cursor="SizeWE"/>

                    <Border Grid.Column="2" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="10" Padding="16">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>

                            <TextBlock x:Name="lblDetTitle" Grid.Row="0" Text="Select a package to view details" FontSize="15.5" FontWeight="SemiBold" Foreground="{Binding TextBrush, Source={StaticResource Theme}}" TextWrapping="Wrap" Margin="0,0,0,5"/>
                            <StackPanel Grid.Row="1" Margin="0,0,0,10">
                                <TextBlock x:Name="lblDetMeta" Text="" FontSize="12" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" TextWrapping="Wrap"/>
                                <TextBlock x:Name="lblDetProjectLinkWrap" FontSize="12" Margin="0,4,0,0" TextTrimming="CharacterEllipsis" Visibility="Collapsed">
                                    <Run Text="Project Site: " Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                                    <Hyperlink x:Name="lnkDetProjectUrl" Foreground="{Binding AccentBrush, Source={StaticResource Theme}}">
                                        <Run x:Name="runDetProjectUrl" Text=""/>
                                    </Hyperlink>
                                </TextBlock>
                            </StackPanel>

                            <TextBox x:Name="txtDetBody" Grid.Row="2" Style="{StaticResource ModernTextBox}" IsReadOnly="True" TextWrapping="Wrap" AcceptsReturn="True" VerticalScrollBarVisibility="Auto" VerticalContentAlignment="Top" Padding="10" Background="{Binding LogBrush, Source={StaticResource Theme}}"/>

                            <WrapPanel Grid.Row="3" Orientation="Horizontal" Margin="0,12,0,0">
                                <Button x:Name="btnInstallPkg" Content="Install to PC" Style="{StaticResource PrimaryButton}" IsEnabled="False" Margin="0,3,8,3"/>
                                <Button x:Name="btnDownloadPkg" Content="Download / Save" Style="{StaticResource SecondaryButton}" IsEnabled="False" Margin="0,3,8,3"/>
                                <Button x:Name="btnViewCode" Content="Inspect Code" Style="{StaticResource SecondaryButton}" IsEnabled="False" Margin="0,3,8,3"/>
                                <Button x:Name="btnOpenProjectUrl" Content="Project Site" Style="{StaticResource SecondaryButton}" IsEnabled="False" Margin="0,3,8,3" ToolTip="Open the package's Project Site URL in your browser"/>
                                <Button x:Name="btnTranslate" Content="Translate" Style="{StaticResource SecondaryButton}" IsEnabled="False" Margin="0,3,8,3" ToolTip="Translate package description and release notes (auto-detects source language)"/>
                                <ComboBox x:Name="cmbTargetLang" Style="{StaticResource ModernComboBox}" Width="134" IsEnabled="False" Margin="0,3,0,3"/>
                            </WrapPanel>
                        </Grid>
                    </Border>
                </Grid>
            </Grid>

            <!-- VIEW 2: MY GALLERY & LOCAL -->
            <Grid x:Name="viewMyScripts" Visibility="Collapsed">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>

                <Border Grid.Row="0" HorizontalAlignment="Left" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="8" Padding="4" Margin="0,0,0,10">
                    <StackPanel Orientation="Horizontal">
                        <RadioButton x:Name="rbSubPublished" Content="My Published Gallery Packages" Style="{StaticResource PillRadio}" GroupName="MySubGroup" IsChecked="True"/>
                        <RadioButton x:Name="rbSubLocal" Content="Installed on This PC (Scripts &amp; Modules)" Style="{StaticResource PillRadio}" GroupName="MySubGroup" Margin="4,0,0,0"/>
                    </StackPanel>
                </Border>

                <Grid x:Name="subViewPublished" Grid.Row="1" Visibility="Visible">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>

                    <Border Grid.Row="0" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="10" Padding="12,10" Margin="0,0,0,10">
                        <WrapPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <TextBlock Text="Publisher Username:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                            <TextBox x:Name="txtPubUser" Style="{StaticResource ModernTextBox}" Width="190" Tag="PSGallery handle" Margin="0,2,8,2"/>
                            <Button x:Name="btnRefreshPub" Content="Load My Packages" Style="{StaticResource PrimaryButton}" Margin="0,2,8,2"/>
                            <Button x:Name="btnPubDownload" Content="Download Copy" Style="{StaticResource SecondaryButton}" Margin="0,2,8,2"/>
                            <Button x:Name="btnPubInspect" Content="Inspect Code" Style="{StaticResource SecondaryButton}" Margin="0,2,8,2"/>
                            <Button x:Name="btnPubOpenWeb" Content="Manage on Web" Style="{StaticResource SecondaryButton}" Margin="0,2,8,2"/>
                            <Button x:Name="btnPubUnlist" Content="Unlist Version (API Key)" Style="{StaticResource DangerButton}" Margin="0,2,0,2"/>
                        </WrapPanel>
                    </Border>

                    <Border Grid.Row="1" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="10" Padding="4" ClipToBounds="True">
                        <DataGrid x:Name="dgvPublished">
                            <DataGrid.Columns>
                                <DataGridTextColumn Header="Package Name" Binding="{Binding Id}" Width="2.2*"/>
                                <DataGridTextColumn Header="Type" Binding="{Binding Type}" Width="0.85*"/>
                                <DataGridTextColumn Header="Latest Version" Binding="{Binding Version}" Width="1.1*"/>
                                <DataGridTextColumn Header="Total Downloads" Binding="{Binding Downloads, StringFormat={}{0:N0}}" SortMemberPath="Downloads" Width="1.2*"/>
                                <DataGridTextColumn Header="Last Published" Binding="{Binding Published}" Width="1.1*"/>
                                <DataGridTextColumn Header="Tags" Binding="{Binding Tags}" Width="2.1*"/>
                            </DataGrid.Columns>
                        </DataGrid>
                    </Border>
                </Grid>

                <Grid x:Name="subViewLocal" Grid.Row="1" Visibility="Collapsed">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>

                    <Border Grid.Row="0" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="10" Padding="12,10" Margin="0,0,0,10">
                        <WrapPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Button x:Name="btnScanLocal" Content="Refresh Installed" Style="{StaticResource PrimaryButton}" Margin="0,2,8,2"/>
                            <Button x:Name="btnCheckUpdates" Content="Check Gallery Updates" Style="{StaticResource SecondaryButton}" Margin="0,2,8,2"/>
                            <Button x:Name="btnUpdateLocal" Content="Update Selected" Style="{StaticResource SecondaryButton}" Margin="0,2,8,2"/>
                            <Button x:Name="btnUninstallLocal" Content="Uninstall Selected" Style="{StaticResource DangerButton}" Margin="0,2,8,2"/>
                            <Button x:Name="btnOpenLocalFolder" Content="Open Folder" Style="{StaticResource SecondaryButton}" Margin="0,2,8,2"/>
                            <Button x:Name="btnEditLocal" Content="Open in Editor" Style="{StaticResource SecondaryButton}" Margin="0,2,8,2"/>
                            <Button x:Name="btnLocalShortcut" Content="Desktop Shortcut..." Style="{StaticResource SecondaryButton}" Margin="0,2,0,2" ToolTip="Create a Desktop shortcut (.lnk) for the selected local script"/>
                        </WrapPanel>
                    </Border>

                    <Border Grid.Row="1" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="10" Padding="4" ClipToBounds="True">
                        <DataGrid x:Name="dgvLocal">
                            <DataGrid.ContextMenu>
                                <ContextMenu x:Name="ctxLocalMenu">
                                    <MenuItem x:Name="mnuLocalShortcut" Header="Create Desktop Shortcut (.lnk)..." FontWeight="SemiBold"/>
                                    <Separator/>
                                    <MenuItem x:Name="mnuLocalEdit" Header="Open in Editor"/>
                                    <MenuItem x:Name="mnuLocalFolder" Header="Open Folder"/>
                                    <MenuItem x:Name="mnuLocalUpdate" Header="Update Selected"/>
                                    <MenuItem x:Name="mnuLocalUninstall" Header="Uninstall Selected" Foreground="{Binding DangerBrush, Source={StaticResource Theme}}"/>
                                </ContextMenu>
                            </DataGrid.ContextMenu>
                            <DataGrid.Columns>
                                <DataGridTextColumn Header="Name" Binding="{Binding Name}" Width="1.9*"/>
                                <DataGridTextColumn Header="Type" Binding="{Binding Type}" Width="0.75*"/>
                                <DataGridTextColumn Header="PS Ver" Binding="{Binding Edition}" Width="0.75*"/>
                                <DataGridTextColumn Header="Installed" Binding="{Binding InstalledVersion}" Width="0.9*"/>
                                <DataGridTextColumn Header="Gallery Latest" Binding="{Binding LatestVersion}" Width="1.0*"/>
                                <DataGridTextColumn Header="Status" Binding="{Binding Status}" Width="1.2*"/>
                                <DataGridTextColumn Header="Scope" Binding="{Binding Scope}" Width="0.95*"/>
                                <DataGridTextColumn Header="Install Path" Binding="{Binding Location}" Width="1.8*"/>
                            </DataGrid.Columns>
                        </DataGrid>
                    </Border>
                </Grid>
            </Grid>

            <!-- VIEW 3: PUBLISH TO GALLERY -->
            <Grid x:Name="viewPublish" Visibility="Collapsed">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="695" MinWidth="540"/>
                    <ColumnDefinition Width="12"/>
                    <ColumnDefinition Width="*" MinWidth="280"/>
                </Grid.ColumnDefinitions>

                <ScrollViewer Grid.Column="0" VerticalScrollBarVisibility="Auto" Padding="0,0,6,0">
                    <StackPanel>
                        <Border Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="10" Padding="16" Margin="0,0,0,10">
                            <Grid>
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                </Grid.RowDefinitions>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="108"/>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>

                                <TextBlock Grid.Row="0" Grid.ColumnSpan="3" Text="Package Type, Recent History &amp; Repository" FontWeight="SemiBold" FontSize="13.5" Foreground="{Binding AccentBrush, Source={StaticResource Theme}}" Margin="0,0,0,12"/>

                                <TextBlock Grid.Row="1" Grid.Column="0" Text="Package Type:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,0,10"/>
                                <StackPanel Grid.Row="1" Grid.Column="1" Grid.ColumnSpan="2" Orientation="Horizontal" Margin="0,0,0,10">
                                    <RadioButton x:Name="rbPubScript" Content="Standalone Script (.ps1)" Style="{StaticResource ModernRadioButton}" IsChecked="True" Margin="0,0,20,0"/>
                                    <RadioButton x:Name="rbPubModule" Content="Module Folder (.psd1 / .psm1)" Style="{StaticResource ModernRadioButton}"/>
                                </StackPanel>

                                <TextBlock Grid.Row="2" Grid.Column="0" Text="Recent:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,0,10"/>
                                <ComboBox x:Name="cmbPubRecent" Grid.Row="2" Grid.Column="1" Style="{StaticResource ModernComboBox}" Margin="0,0,8,10"/>
                                <Button x:Name="btnPubClearRecent" Grid.Row="2" Grid.Column="2" Content="Clear" Style="{StaticResource SecondaryButton}" Width="76" Margin="0,0,0,10"/>

                                <TextBlock x:Name="lblPubPath" Grid.Row="3" Grid.Column="0" Text="Script (.ps1):" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,0,10"/>
                                <TextBox x:Name="txtPubPath" Grid.Row="3" Grid.Column="1" Style="{StaticResource ModernTextBox}" Tag="Path to .ps1 script or module folder" Margin="0,0,8,10"/>
                                <Button x:Name="btnPubBrowse" Grid.Row="3" Grid.Column="2" Content="Browse..." Style="{StaticResource SecondaryButton}" Width="88" Margin="0,0,0,10"/>

                                <TextBlock Grid.Row="4" Grid.Column="0" Text="Repository:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center"/>
                                <TextBox x:Name="txtPubRepo" Grid.Row="4" Grid.Column="1" Style="{StaticResource ModernTextBox}" Text="PSGallery" Width="170" HorizontalAlignment="Left"/>
                                <TextBlock x:Name="lblPubVaultBadge" Grid.Row="4" Grid.Column="1" Grid.ColumnSpan="2" HorizontalAlignment="Right" VerticalAlignment="Center" FontSize="11.5" FontWeight="SemiBold" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                            </Grid>
                        </Border>

                        <Border Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="10" Padding="16" Margin="0,0,0,10">
                            <Grid>
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                </Grid.RowDefinitions>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="108"/>
                                    <ColumnDefinition Width="*"/>
                                </Grid.ColumnDefinitions>

                                <TextBlock Grid.Row="0" Grid.ColumnSpan="2" Text="Package Metadata (PSScriptInfo for .ps1 / Manifest .psd1 for Modules)" FontWeight="SemiBold" FontSize="13.5" Foreground="{Binding AccentBrush, Source={StaticResource Theme}}" Margin="0,0,0,12"/>

                                <TextBlock Grid.Row="1" Grid.Column="0" Text="Version *:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,0,8"/>
                                <Grid Grid.Row="1" Grid.Column="1" Margin="0,0,0,8">
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="78"/>
                                        <ColumnDefinition Width="Auto"/>
                                        <ColumnDefinition Width="Auto"/>
                                        <ColumnDefinition Width="Auto"/>
                                        <ColumnDefinition Width="Auto"/>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="Auto"/>
                                    </Grid.ColumnDefinitions>
                                    <TextBox x:Name="txtPubVersion" Grid.Column="0" Style="{StaticResource ModernTextBox}" Text="1.0.0" Margin="0,0,6,0"/>
                                    <Button x:Name="btnPubBumpMajor" Grid.Column="1" Content="Major" Style="{StaticResource SecondaryButton}" Padding="8,4" MinHeight="28" FontSize="11.5" Margin="0,0,4,0"/>
                                    <Button x:Name="btnPubBumpMinor" Grid.Column="2" Content="Minor" Style="{StaticResource SecondaryButton}" Padding="8,4" MinHeight="28" FontSize="11.5" Margin="0,0,4,0"/>
                                    <Button x:Name="btnPubBumpPatch" Grid.Column="3" Content="Patch" Style="{StaticResource SecondaryButton}" Padding="8,4" MinHeight="28" FontSize="11.5" Margin="0,0,12,0"/>
                                    <TextBlock Grid.Column="4" Text="Author *:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                                    <TextBox x:Name="txtPubAuthor" Grid.Column="5" Style="{StaticResource ModernTextBox}" Margin="0,0,6,0"/>
                                    <Button x:Name="btnPubSaveAuthor" Grid.Column="6" Content="Save" Style="{StaticResource SecondaryButton}" Padding="10,4" MinHeight="28" FontSize="11.5"/>
                                </Grid>

                                <TextBlock Grid.Row="2" Grid.Column="0" Text="Company:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,0,8"/>
                                <Grid Grid.Row="2" Grid.Column="1" Margin="0,0,0,8">
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="Auto"/>
                                        <ColumnDefinition Width="*"/>
                                    </Grid.ColumnDefinitions>
                                    <TextBox x:Name="txtPubCompany" Grid.Column="0" Style="{StaticResource ModernTextBox}" Margin="0,0,12,0"/>
                                    <TextBlock Grid.Column="1" Text="Copyright:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                                    <TextBox x:Name="txtPubCopyright" Grid.Column="2" Style="{StaticResource ModernTextBox}"/>
                                </Grid>

                                <TextBlock Grid.Row="3" Grid.Column="0" Text="Description *:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Top" Margin="0,6,0,8"/>
                                <TextBox x:Name="txtPubDesc" Grid.Row="3" Grid.Column="1" Style="{StaticResource ModernTextBox}" Height="64" AcceptsReturn="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" VerticalContentAlignment="Top" Margin="0,0,0,8"/>

                                <TextBlock Grid.Row="4" Grid.Column="0" Text="Tags:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,0,8"/>
                                <TextBox x:Name="txtPubTags" Grid.Row="4" Grid.Column="1" Style="{StaticResource ModernTextBox}" Text="PowerShell, Automation" Margin="0,0,0,8"/>

                                <TextBlock Grid.Row="5" Grid.Column="0" Text="Project URI:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,0,8"/>
                                <TextBox x:Name="txtPubProjUri" Grid.Row="5" Grid.Column="1" Style="{StaticResource ModernTextBox}" Margin="0,0,0,8"/>

                                <TextBlock Grid.Row="6" Grid.Column="0" Text="License URI:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,0,8"/>
                                <TextBox x:Name="txtPubLicUri" Grid.Row="6" Grid.Column="1" Style="{StaticResource ModernTextBox}" Margin="0,0,0,8"/>

                                <TextBlock Grid.Row="7" Grid.Column="0" Text="Release Notes:" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Top" Margin="0,6,0,10"/>
                                <TextBox x:Name="txtPubNotes" Grid.Row="7" Grid.Column="1" Style="{StaticResource ModernTextBox}" Height="56" AcceptsReturn="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" VerticalContentAlignment="Top" Margin="0,0,0,10"/>

                                <Grid Grid.Row="8" Grid.Column="0" Grid.ColumnSpan="2">
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="*"/>
                                        <ColumnDefinition Width="Auto"/>
                                    </Grid.ColumnDefinitions>
                                    <CheckBox x:Name="chkPubAutoMeta" Grid.Column="0" Style="{StaticResource ModernCheckBox}" Content="Auto-inject or update metadata (.ps1 / .psd1) before Validate or Publish" IsChecked="True"/>
                                    <Button x:Name="btnPubSaveMeta" Grid.Column="1" Content="Save Metadata" Style="{StaticResource SecondaryButton}" Padding="12,5" MinHeight="28" FontSize="12"/>
                                </Grid>
                            </Grid>
                        </Border>

                        <WrapPanel Orientation="Horizontal" Margin="0,0,0,10">
                            <Button x:Name="btnPubCheckLive" Content="Check Live Ver" Style="{StaticResource SecondaryButton}" Margin="0,3,8,3"/>
                            <Button x:Name="btnPubValidate" Content="Validate" Style="{StaticResource SecondaryButton}" Width="92" Margin="0,3,8,3"/>
                            <Button x:Name="btnPubRepairTls" Content="Repair TLS / Tools" Style="{StaticResource SecondaryButton}" Margin="0,3,8,3"/>
                            <Button x:Name="btnPubCancel" Content="Cancel" Style="{StaticResource SecondaryButton}" IsEnabled="False" Width="76" Margin="0,3,8,3"/>
                            <Button x:Name="btnPubPublish" Content="Publish to PSGallery" Style="{StaticResource PrimaryButton}" MinWidth="185" Margin="0,3,0,3"/>
                        </WrapPanel>

                        <Border Background="{Binding CardBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="8" Padding="14,10">
                            <Grid>
                                <TextBlock x:Name="lblPubLiveVer" Text="Live Gallery Version: Not checked" FontWeight="SemiBold" FontSize="12" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" HorizontalAlignment="Left" VerticalAlignment="Center"/>
                                <TextBlock x:Name="lblPubUploadState" Text="Status: Idle" FontWeight="SemiBold" FontSize="12" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                            </Grid>
                        </Border>
                    </StackPanel>
                </ScrollViewer>

                <GridSplitter Grid.Column="1" Width="12" HorizontalAlignment="Stretch" Background="Transparent" Cursor="SizeWE"/>

                <Border Grid.Column="2" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="10" Padding="16">
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>

                        <Grid Grid.Row="0" Margin="0,0,0,10">
                            <TextBlock Text="Publisher Output Log" FontSize="14.5" FontWeight="SemiBold" VerticalAlignment="Center" HorizontalAlignment="Left"/>
                            <Button x:Name="btnPubClearLog" Content="Clear Log" Style="{StaticResource SecondaryButton}" Padding="12,4" MinHeight="28" FontSize="12" HorizontalAlignment="Right"/>
                        </Grid>

                        <TextBox x:Name="txtPubLog" Grid.Row="1" Style="{StaticResource ModernTextBox}" IsReadOnly="True" TextWrapping="Wrap" AcceptsReturn="True" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" VerticalContentAlignment="Top" FontFamily="Consolas" FontSize="12" Background="{Binding LogBrush, Source={StaticResource Theme}}" Padding="10"/>
                    </Grid>
                </Border>
            </Grid>

            <!-- VIEW 4: SETTINGS & DPAPI KEYS -->
            <ScrollViewer x:Name="viewSettings" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
                <Border Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="10" MaxWidth="820" HorizontalAlignment="Left" VerticalAlignment="Top" Padding="24" Margin="2">
                    <StackPanel Width="740">
                        <TextBlock Text="Application Configuration, DPAPI Credentials &amp; Shortcuts" FontSize="17" FontWeight="SemiBold" Margin="0,0,0,18"/>

                        <TextBlock Text="PowerShell Gallery Username (shared across My Gallery &amp; Publisher):" FontWeight="SemiBold" Margin="0,0,0,6"/>
                        <TextBox x:Name="txtSetUser" Style="{StaticResource ModernTextBox}" Width="360" HorizontalAlignment="Left" Margin="0,0,0,16" Tag="e.g., waresoft"/>

                        <TextBlock Text="PowerShell Gallery API Key (encrypted via Windows DPAPI CurrentUser):" FontWeight="SemiBold" Margin="0,0,0,6"/>
                        <StackPanel Orientation="Horizontal" Margin="0,0,0,6">
                            <Grid Width="360" Margin="0,0,8,0">
                                <PasswordBox x:Name="pwdSetApiKey" Style="{StaticResource ModernPasswordBox}"/>
                                <TextBox x:Name="txtSetApiKeyPlain" Style="{StaticResource ModernTextBox}" Visibility="Collapsed"/>
                            </Grid>
                            <Button x:Name="btnToggleApi" Content="Show" Style="{StaticResource SecondaryButton}" Width="70" Margin="0,0,8,0"/>
                            <Button x:Name="btnClearApi" Content="Delete Key" Style="{StaticResource DangerButton}" Margin="0,0,8,0"/>
                            <Button x:Name="btnOpenApiKeysPage" Content="PSGallery API Keys..." Style="{StaticResource SecondaryButton}"/>
                        </StackPanel>
                        <TextBlock x:Name="lblApiStatus" Text="" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" FontSize="12" Margin="0,0,0,16"/>

                        <TextBlock Text="Default Download / Save Folder:" FontWeight="SemiBold" Margin="0,0,0,6"/>
                        <Grid Margin="0,0,0,16">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <TextBox x:Name="txtSetSavePath" Grid.Column="0" Style="{StaticResource ModernTextBox}" Margin="0,0,8,0"/>
                            <Button x:Name="btnBrowseSave" Grid.Column="1" Content="Browse..." Style="{StaticResource SecondaryButton}" Width="96"/>
                        </Grid>

                        <TextBlock Text="Preferred Install Scope:" FontWeight="SemiBold" Margin="0,0,0,6"/>
                        <ComboBox x:Name="cmbSetScope" Style="{StaticResource ModernComboBox}" Width="360" HorizontalAlignment="Left" Margin="0,0,0,16"/>

                        <Grid Margin="0,0,0,16">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="16"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>
                            <StackPanel Grid.Column="0">
                                <TextBlock Text="Default Company Name (for new packages):" FontWeight="SemiBold" Margin="0,0,0,6"/>
                                <TextBox x:Name="txtSetDefaultCompany" Style="{StaticResource ModernTextBox}"/>
                            </StackPanel>
                            <StackPanel Grid.Column="2">
                                <TextBlock Text="Default Copyright (for new packages):" FontWeight="SemiBold" Margin="0,0,0,6"/>
                                <TextBox x:Name="txtSetDefaultCopyright" Style="{StaticResource ModernTextBox}"/>
                            </StackPanel>
                        </Grid>

                        <CheckBox x:Name="chkAutoElevate" Style="{StaticResource ModernCheckBox}" Content="Auto-elevate via UAC on startup (fall back to Standard mode if UAC is declined)" Margin="0,4,0,16"/>

                        <Border Background="{Binding CardBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="7" Padding="12" Margin="0,0,0,18">
                            <TextBlock x:Name="lblPathsInfo" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" FontSize="11.5" TextWrapping="Wrap"/>
                        </Border>

                        <StackPanel Orientation="Horizontal">
                            <Button x:Name="btnSaveSettings" Content="Save Configuration &amp; Encrypt API Key" Style="{StaticResource PrimaryButton}" MinWidth="260" Height="38" Margin="0,0,12,0"/>
                            <Button x:Name="btnOpenShortcutTool" Content="Create Desktop Shortcut (.lnk)..." Style="{StaticResource SecondaryButton}" MinWidth="230" Height="38"/>
                        </StackPanel>
                    </StackPanel>
                </Border>
            </ScrollViewer>
        </Grid>

        <!-- STATUS FOOTER -->
        <Border Grid.Row="3" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="0,1,0,0" Padding="20,8">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <Ellipse x:Name="StatusDot" Grid.Column="0" Width="8" Height="8" Fill="#38BDF8" VerticalAlignment="Center" Margin="0,0,9,0"/>
                <TextBlock x:Name="lblStatus" Grid.Column="1" Text="Ready." FontSize="12" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="lblUserBadge" Grid.Column="2" Text="" FontSize="12" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="16,0,0,0"/>
            </Grid>
        </Border>
    </Grid>
</Window>
"@

[xml]$xmlDoc = $mainXaml
$nodeReader = New-Object System.Xml.XmlNodeReader($xmlDoc)
$window = [System.Windows.Markup.XamlReader]::Load($nodeReader)
$themeMgr = $window.Resources['Theme']

foreach ($ctrlName in @(
    'TxtHeaderSubtitle', 'TxtElevation', 'btnElevateNow', 'btnShortcutDlgTop', 'rbThemeAuto', 'rbThemeDark', 'rbThemeLight',
    'rbNavDiscover', 'rbNavMyScripts', 'rbNavPublish', 'rbNavSettings',
    'viewDiscover', 'cmbCategory', 'cmbItemType', 'cmbSort', 'txtSearch', 'btnSearch', 'btnPrevPage', 'lblPage', 'btnNextPage',
    'dgvGallery', 'lblDetTitle', 'lblDetMeta', 'lblDetProjectLinkWrap', 'lnkDetProjectUrl', 'runDetProjectUrl', 'txtDetBody', 'btnInstallPkg', 'btnDownloadPkg', 'btnViewCode', 'btnOpenProjectUrl', 'btnTranslate', 'cmbTargetLang',
    'viewMyScripts', 'rbSubPublished', 'rbSubLocal', 'subViewPublished', 'txtPubUser', 'btnRefreshPub', 'btnPubDownload', 'btnPubInspect', 'btnPubOpenWeb', 'btnPubUnlist', 'dgvPublished',
    'subViewLocal', 'btnScanLocal', 'btnCheckUpdates', 'btnUpdateLocal', 'btnUninstallLocal', 'btnOpenLocalFolder', 'btnEditLocal', 'btnLocalShortcut', 'dgvLocal',
    'ctxLocalMenu', 'mnuLocalShortcut', 'mnuLocalEdit', 'mnuLocalFolder', 'mnuLocalUpdate', 'mnuLocalUninstall',
    'viewPublish', 'rbPubScript', 'rbPubModule', 'cmbPubRecent', 'btnPubClearRecent', 'lblPubPath', 'txtPubPath', 'btnPubBrowse', 'txtPubRepo', 'lblPubVaultBadge',
    'txtPubVersion', 'btnPubBumpMajor', 'btnPubBumpMinor', 'btnPubBumpPatch', 'txtPubAuthor', 'btnPubSaveAuthor', 'txtPubCompany', 'txtPubCopyright',
    'txtPubDesc', 'txtPubTags', 'txtPubProjUri', 'txtPubLicUri', 'txtPubNotes', 'chkPubAutoMeta', 'btnPubSaveMeta',
    'btnPubCheckLive', 'btnPubValidate', 'btnPubRepairTls', 'btnPubCancel', 'btnPubPublish', 'lblPubLiveVer', 'lblPubUploadState', 'btnPubClearLog', 'txtPubLog',
    'viewSettings', 'txtSetUser', 'pwdSetApiKey', 'txtSetApiKeyPlain', 'btnToggleApi', 'btnClearApi', 'btnOpenApiKeysPage', 'lblApiStatus',
    'txtSetSavePath', 'btnBrowseSave', 'cmbSetScope', 'txtSetDefaultCompany', 'txtSetDefaultCopyright', 'chkAutoElevate', 'lblPathsInfo', 'btnSaveSettings', 'btnOpenShortcutTool',
    'StatusDot', 'lblStatus', 'lblUserBadge'
)) {
    Set-Variable -Name $ctrlName -Value ($window.FindName($ctrlName)) -Scope Script
}


# ==============================================================================
# 7. INITIALIZE CONTROLS, THEME SYNC & NAVIGATION HELPERS
# ==============================================================================
$window.Title = "PSGallery Manager v$($script:AppVersion)"
$psVerStr = "$($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor)"
$TxtHeaderSubtitle.Text = "Discover, Manage & Publish PowerShell Gallery Packages  -  v$($script:AppVersion) (PS $psVerStr $($PSVersionTable.PSEdition))"

foreach ($cat in $script:GalleryCategories) { [void]$cmbCategory.Items.Add($cat) }
$cmbCategory.SelectedIndex = 0
foreach ($tp in @('Scripts', 'All', 'Modules')) { [void]$cmbItemType.Items.Add($tp) }
$cmbItemType.SelectedIndex = 0
foreach ($st in @('Most Downloaded', 'Recently Updated', 'Name (A-Z)')) { [void]$cmbSort.Items.Add($st) }
$cmbSort.SelectedIndex = 0
foreach ($lg in @(
    'English (en)', 'Spanish (es)', 'German (de)', 'French (fr)', 'Portuguese (pt)',
    'Italian (it)', 'Dutch (nl)', 'Polish (pl)', 'Russian (ru)', 'Japanese (ja)',
    'Korean (ko)', 'Chinese (zh-CN)'
)) { [void]$cmbTargetLang.Items.Add($lg) }
$cmbTargetLang.SelectedIndex = 0
foreach ($sc in @('Auto', 'AllUsers', 'CurrentUser')) { [void]$cmbSetScope.Items.Add($sc) }
$cmbSetScope.SelectedItem = if ($script:Config.PreferredScope -in @('Auto', 'AllUsers', 'CurrentUser')) { $script:Config.PreferredScope } else { 'Auto' }

$TxtElevation.Text = if ($script:IsAdmin) { 'Administrator' } else { 'Standard User' }
$btnElevateNow.Visibility = if ($script:IsAdmin) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }

switch ($script:Config.ThemeMode) {
    'Dark'  { $rbThemeDark.IsChecked  = $true }
    'Light' { $rbThemeLight.IsChecked = $true }
    default { $rbThemeAuto.IsChecked  = $true }
}

$txtPubUser.Text             = $script:Config.Username
$txtSetUser.Text             = $script:Config.Username
$pwdSetApiKey.Password       = (Get-ProtectedApiKey)
$txtSetSavePath.Text         = $script:Config.DefaultSavePath
$txtSetDefaultCompany.Text   = $script:Config.PubDefaultCompany
$txtSetDefaultCopyright.Text = $script:Config.PubDefaultCopyright
$chkAutoElevate.IsChecked    = [bool]$script:Config.AutoElevate
$lblPathsInfo.Text           = "Config File: $script:ConfigPath`nDPAPI Key File: $script:ApiKeyPath"

$script:CurrentPage             = 0
$script:CurrentGalleryResults   = @()
$script:CurrentPublishedResults = @()
$script:CurrentLocalResults     = @()
$script:ActiveMainTab           = 'Discover'
$script:ActiveMySubTab          = 'Published'
$script:PublishJob              = $null

function Get-SettingsApiKeyValue {
    if ($txtSetApiKeyPlain.Visibility -eq [System.Windows.Visibility]::Visible) { return $txtSetApiKeyPlain.Text }
    return $pwdSetApiKey.Password
}

function Set-Status {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('Info', 'Success', 'Error')][string]$Level = 'Info'
    )
    $lblStatus.Text = $Message
    $hex = switch ($Level) { 'Success' { '#22C55E' } 'Error' { '#EF4444' } default { '#38BDF8' } }
    $brush = New-Object System.Windows.Media.SolidColorBrush(([System.Windows.Media.ColorConverter]::ConvertFromString($hex)))
    $brush.Freeze()
    $StatusDot.Fill = $brush
    if ($script:ShowConsole) {
        try { [Console]::WriteLine("[Status][$Level] $Message") } catch { }
    }
}

function Update-HeaderStatusBadges {
    $userDisplay = if ([string]::IsNullOrWhiteSpace($script:Config.Username)) { 'User: (Not Set)' } else { "User: $($script:Config.Username)" }
    $hasKey      = (Test-Path -LiteralPath $script:ApiKeyPath)
    $keyDisplay  = if ($hasKey) { 'DPAPI Key: Saved' } else { 'DPAPI Key: None' }
    $lblUserBadge.Text = "$userDisplay  |  $keyDisplay"

    if ($hasKey) {
        $lblApiStatus.Text     = 'Status: Encrypted API key is saved on disk via Windows DPAPI.'
        $lblPubVaultBadge.Text = 'DPAPI Vault: Encrypted key active'
    }
    else {
        $lblApiStatus.Text     = 'Status: No API key stored on disk.'
        $lblPubVaultBadge.Text = 'DPAPI Vault: No saved key (set in Settings)'
    }
}

function Apply-Theme {
    $useDark = Resolve-UseDarkMode -Mode $script:Config.ThemeMode
    $themeMgr.Configure($useDark, $script:IsAdmin)
    $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($window)).Handle
    if ($hwnd -ne [IntPtr]::Zero) {
        [PSGalSuite.NativeMethods]::ApplyWindowChromeAttributes($hwnd, $useDark)
    }
    Update-HeaderStatusBadges
}

function Switch-MainTab {
    param([ValidateSet('Discover', 'MyScripts', 'Publish', 'Settings')][string]$TabName)
    $script:ActiveMainTab = $TabName
    $viewDiscover.Visibility  = if ($TabName -eq 'Discover')  { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $viewMyScripts.Visibility = if ($TabName -eq 'MyScripts') { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $viewPublish.Visibility   = if ($TabName -eq 'Publish')   { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $viewSettings.Visibility  = if ($TabName -eq 'Settings')  { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    switch ($TabName) {
        'Discover'  { $rbNavDiscover.IsChecked  = $true }
        'MyScripts' { $rbNavMyScripts.IsChecked = $true }
        'Publish'   { $rbNavPublish.IsChecked   = $true }
        'Settings'  { $rbNavSettings.IsChecked  = $true }
    }
}

function Switch-MySubTab {
    param([ValidateSet('Published', 'Local')][string]$SubName)
    $script:ActiveMySubTab = $SubName
    $subViewPublished.Visibility = if ($SubName -eq 'Published') { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $subViewLocal.Visibility     = if ($SubName -eq 'Local')     { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    if ($SubName -eq 'Published') { $rbSubPublished.IsChecked = $true } else { $rbSubLocal.IsChecked = $true }
}

# ==============================================================================
# 8. VISUAL ICON GRID PICKER & DESKTOP SHORTCUT CREATOR (FLUENT WPF)
# ==============================================================================
function Show-IconPickerDialog {
    param(
        [Parameter(Mandatory)][System.Windows.Window]$OwnerWindow,
        [string]$InitialIconSpec = ''
    )

    $useDark = Resolve-UseDarkMode -Mode $script:Config.ThemeMode
    $pickerXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        xmlns:pm="clr-namespace:PSGalSuite;assembly=$themeAsm"
        Title="Visual Icon Picker" Width="780" Height="560" MinWidth="660" MinHeight="440"
        WindowStartupLocation="CenterOwner" FontFamily="Segoe UI" FontSize="13" UseLayoutRounding="True" SnapsToDevicePixels="True">
    <Window.Resources>
        <pm:ThemeManager x:Key="Theme"/>
        <Style TargetType="{x:Type ScrollBar}">
            <Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/><Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="{x:Type ScrollBar}"><Grid Background="Transparent" Margin="1,2"><Track x:Name="PART_Track" IsDirectionReversed="True"><Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="{x:Type Thumb}"><Border Background="{Binding ScrollThumbBrush, Source={StaticResource Theme}}" CornerRadius="4"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb></Track></Grid></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="PPrimaryBtn" TargetType="Button">
            <Setter Property="Background" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/><Setter Property="Foreground" Value="{Binding AccentTextBrush, Source={StaticResource Theme}}"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Padding" Value="16,8"/><Setter Property="Cursor" Value="Hand"/><Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></ControlTemplate></Setter.Value></Setter>
            <Style.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{Binding AccentHoverBrush, Source={StaticResource Theme}}"/></Trigger></Style.Triggers>
        </Style>
        <Style x:Key="PSecondaryBtn" TargetType="Button">
            <Setter Property="Background" Value="{Binding CardBrush, Source={StaticResource Theme}}"/><Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/><Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="Padding" Value="11,6"/><Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></ControlTemplate></Setter.Value></Setter>
            <Style.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/></Trigger></Style.Triggers>
        </Style>
        <Style x:Key="PTextBox" TargetType="TextBox">
            <Setter Property="Background" Value="{Binding InputBrush, Source={StaticResource Theme}}"/><Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/><Setter Property="CaretBrush" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/><Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="Padding" Value="10,6"/><Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox"><Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7"><ScrollViewer x:Name="PART_ContentHost" Margin="2,0" VerticalAlignment="Center"/></Border></ControlTemplate></Setter.Value></Setter>
        </Style>
    </Window.Resources>
    <Window.Background><Binding Path="BgBrush" Source="{StaticResource Theme}"/></Window.Background>
    <Window.Foreground><Binding Path="TextBrush" Source="{StaticResource Theme}"/></Window.Foreground>
    <Grid Margin="18">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <Grid Grid.Row="0" Margin="0,0,0,10">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <TextBox x:Name="TxtIconFile" Grid.Column="0" Style="{StaticResource PTextBox}" Margin="0,0,8,0"/>
            <Button x:Name="BtnBrowseLib" Grid.Column="1" Content="Browse .exe / .dll / .ico..." Style="{StaticResource PSecondaryBtn}"/>
        </Grid>
        <Grid Grid.Row="1" Margin="0,0,0,12">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="150"/></Grid.ColumnDefinitions>
            <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center">
                <TextBlock Text="Presets:" FontSize="12" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                <Button x:Name="BtnPresetImageres" Content="imageres.dll" Style="{StaticResource PSecondaryBtn}" FontSize="11.5" Margin="0,0,6,0"/>
                <Button x:Name="BtnPresetShell32" Content="shell32.dll" Style="{StaticResource PSecondaryBtn}" FontSize="11.5" Margin="0,0,6,0"/>
                <Button x:Name="BtnPresetDdores" Content="ddores.dll" Style="{StaticResource PSecondaryBtn}" FontSize="11.5" Margin="0,0,6,0"/>
                <Button x:Name="BtnPresetPifmgr" Content="pifmgr.dll" Style="{StaticResource PSecondaryBtn}" FontSize="11.5"/>
            </StackPanel>
            <TextBox x:Name="TxtIndexFilter" Grid.Column="1" Style="{StaticResource PTextBox}" ToolTip="Filter by icon index (e.g. 15)"/>
        </Grid>
        <Border Grid.Row="2" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="10" Padding="6">
            <ListBox x:Name="LstIcons" Background="Transparent" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel IsItemsHost="True" Orientation="Horizontal"/></ItemsPanelTemplate></ListBox.ItemsPanel>
                <ListBox.ItemContainerStyle>
                    <Style TargetType="ListBoxItem">
                        <Setter Property="Background" Value="{Binding CardBrush, Source={StaticResource Theme}}"/><Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/><Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="5"/>
                        <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem"><Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8" Width="78" Height="78" Cursor="Hand"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></ControlTemplate></Setter.Value></Setter>
                        <Style.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/></Trigger>
                            <Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="{Binding SelectedBgBrush, Source={StaticResource Theme}}"/><Setter Property="BorderBrush" Value="{Binding SelectedBdBrush, Source={StaticResource Theme}}"/></Trigger>
                        </Style.Triggers>
                    </Style>
                </ListBox.ItemContainerStyle>
                <ListBox.ItemTemplate>
                    <DataTemplate>
                        <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center">
                            <Image Source="{Binding Image}" Width="36" Height="36" RenderOptions.BitmapScalingMode="HighQuality" Margin="0,2,0,5"/>
                            <TextBlock Text="{Binding Label}" FontSize="11" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" HorizontalAlignment="Center"/>
                        </StackPanel>
                    </DataTemplate>
                </ListBox.ItemTemplate>
            </ListBox>
        </Border>
        <Grid Grid.Row="3" Margin="0,12,0,0">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <TextBlock x:Name="TxtPickerStatus" Grid.Column="0" Text="Select an icon tile..." FontSize="12" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center"/>
            <Button x:Name="BtnPickerCancel" Grid.Column="1" Content="Cancel" Style="{StaticResource PSecondaryBtn}" Margin="0,0,8,0"/>
            <Button x:Name="BtnPickerUse" Grid.Column="2" Content="Use Selected Icon" Style="{StaticResource PPrimaryBtn}"/>
        </Grid>
    </Grid>
</Window>
"@

    [xml]$pxml = $pickerXaml
    $pickerWin = [System.Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader($pxml)))
    $pickerWin.Owner = $OwnerWindow
    $pickerWin.Resources['Theme'].Configure($useDark, $script:IsAdmin)

    $pickerWin.Add_SourceInitialized({
        $phwnd = (New-Object System.Windows.Interop.WindowInteropHelper($pickerWin)).Handle
        if ($phwnd -ne [IntPtr]::Zero) { [PSGalSuite.NativeMethods]::ApplyWindowChromeAttributes($phwnd, $useDark) }
    })

    $txtIconFile       = $pickerWin.FindName('TxtIconFile')
    $btnBrowseLib      = $pickerWin.FindName('BtnBrowseLib')
    $btnPresetImageres = $pickerWin.FindName('BtnPresetImageres')
    $btnPresetShell32  = $pickerWin.FindName('BtnPresetShell32')
    $btnPresetDdores   = $pickerWin.FindName('BtnPresetDdores')
    $btnPresetPifmgr   = $pickerWin.FindName('BtnPresetPifmgr')
    $txtIndexFilter    = $pickerWin.FindName('TxtIndexFilter')
    $lstIcons          = $pickerWin.FindName('LstIcons')
    $txtPickerStatus   = $pickerWin.FindName('TxtPickerStatus')
    $btnPickerCancel   = $pickerWin.FindName('BtnPickerCancel')
    $btnPickerUse      = $pickerWin.FindName('BtnPickerUse')

    $script:PickerAllTiles = @()
    $script:PickerResult   = $null

    $loadLib = {
        param([string]$LibPath, [int]$SelectIdx = 0)
        $cleanPath = [Environment]::ExpandEnvironmentVariables($LibPath.Trim().Trim('"'))
        if (-not (Test-Path -LiteralPath $cleanPath -PathType Leaf)) {
            $txtPickerStatus.Text = "File not found: $cleanPath"
            $lstIcons.ItemsSource = @()
            return
        }
        $txtIconFile.Text = $cleanPath
        $total = [PSGalSuite.NativeMethods]::GetEmbeddedIconCount($cleanPath)
        if ($total -le 0) {
            $single = [PSGalSuite.NativeMethods]::ExtractIndexedIcon($cleanPath, 0, 48)
            if ($single) {
                $script:PickerAllTiles = @([PSCustomObject]@{ Index = 0; Label = '#0'; Image = $single })
                $lstIcons.ItemsSource = $script:PickerAllTiles
                $lstIcons.SelectedIndex = 0
                $txtPickerStatus.Text = "Loaded icon from $(Split-Path -Path $cleanPath -Leaf)"
            }
            else {
                $txtPickerStatus.Text = 'No embedded icons found in this file.'
                $lstIcons.ItemsSource = @()
            }
            return
        }
        $limit = [Math]::Min($total, 450)
        $tiles = New-Object 'System.Collections.Generic.List[PSObject]'
        for ($i = 0; $i -lt $limit; $i++) {
            $bmp = [PSGalSuite.NativeMethods]::ExtractIndexedIcon($cleanPath, $i, 48)
            if ($bmp) { $tiles.Add([PSCustomObject]@{ Index = $i; Label = "#$i"; Image = $bmp }) }
        }
        $script:PickerAllTiles = @($tiles)
        $lstIcons.ItemsSource = $script:PickerAllTiles
        $txtPickerStatus.Text = "Loaded $($script:PickerAllTiles.Count) of $total icons from $(Split-Path -Path $cleanPath -Leaf)"
        $match = $script:PickerAllTiles | Where-Object { $_.Index -eq $SelectIdx } | Select-Object -First 1
        if ($match) { $lstIcons.SelectedItem = $match; $lstIcons.ScrollIntoView($match) }
    }

    $txtIndexFilter.Add_TextChanged({
        $q = $txtIndexFilter.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($q)) { $lstIcons.ItemsSource = $script:PickerAllTiles }
        else { $lstIcons.ItemsSource = @($script:PickerAllTiles | Where-Object { $_.Label -like "*$q*" }) }
    })

    $btnPresetImageres.Add_Click({ & $loadLib "$env:WINDIR\System32\imageres.dll" 0 })
    $btnPresetShell32.Add_Click({ & $loadLib "$env:WINDIR\System32\shell32.dll" 0 })
    $btnPresetDdores.Add_Click({ & $loadLib "$env:WINDIR\System32\ddores.dll" 0 })
    $btnPresetPifmgr.Add_Click({ & $loadLib "$env:WINDIR\System32\pifmgr.dll" 0 })

    $btnBrowseLib.Add_Click({
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Select Icon Library or Executable'
        $dlg.Filter = 'Icon Sources (*.dll;*.exe;*.ico)|*.dll;*.exe;*.ico|All Files (*.*)|*.*'
        if ($dlg.ShowDialog($pickerWin) -eq $true) { & $loadLib $dlg.FileName 0 }
    })

    $lstIcons.Add_SelectionChanged({
        $sel = $lstIcons.SelectedItem
        if ($sel) { $txtPickerStatus.Text = "Selected: $($txtIconFile.Text),$($sel.Index)" }
    })
    $lstIcons.Add_MouseDoubleClick({
        $sel = $lstIcons.SelectedItem
        if ($sel) { $script:PickerResult = "$($txtIconFile.Text),$($sel.Index)"; $pickerWin.DialogResult = $true; $pickerWin.Close() }
    })
    $btnPickerUse.Add_Click({
        $sel = $lstIcons.SelectedItem
        if ($sel) { $script:PickerResult = "$($txtIconFile.Text),$($sel.Index)"; $pickerWin.DialogResult = $true; $pickerWin.Close() }
    })
    $btnPickerCancel.Add_Click({ $pickerWin.DialogResult = $false; $pickerWin.Close() })

    $startLib = "$env:WINDIR\System32\imageres.dll"; $startIdx = 0
    if (-not [string]::IsNullOrWhiteSpace($InitialIconSpec)) {
        $parts = $InitialIconSpec -split ','
        $cand = [Environment]::ExpandEnvironmentVariables($parts[0].Trim().Trim('"'))
        if (Test-Path -LiteralPath $cand -PathType Leaf) {
            $startLib = $cand
            if ($parts.Count -gt 1 -and ($parts[1].Trim() -match '^\d+$')) { $startIdx = [int]$parts[1].Trim() }
        }
    }
    & $loadLib $startLib $startIdx
    [void]$pickerWin.ShowDialog()
    return $script:PickerResult
}

function Get-Pwsh7Info {
    $exePath = $null; $iconPath = $null
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($p in @(
        (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'PowerShell\7\pwsh.exe'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\PowerShell\pwsh.exe'),
        (Join-Path $env:ProgramFiles 'PowerShell\7-preview\pwsh.exe'),
        (Join-Path $env:USERPROFILE '.dotnet\tools\pwsh.exe'),
        (Join-Path $env:USERPROFILE 'scoop\apps\powershell\current\pwsh.exe')
    )) { if (-not [string]::IsNullOrWhiteSpace($p)) { $candidates.Add($p) } }

    foreach ($rk in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\pwsh.exe', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\pwsh.exe')) {
        try { $rv = (Get-ItemProperty -LiteralPath $rk -ErrorAction SilentlyContinue).'(default)'; if (-not [string]::IsNullOrWhiteSpace($rv)) { $candidates.Add($rv.Trim('"')) } } catch { }
    }
    try {
        Get-ChildItem -Path 'HKLM:\SOFTWARE\Microsoft\PowerShellCore\InstalledVersions\*' -ErrorAction SilentlyContinue | ForEach-Object {
            $dir = (Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue).InstallLocation
            if (-not [string]::IsNullOrWhiteSpace($dir)) { $candidates.Add((Join-Path $dir 'pwsh.exe')) }
        }
    } catch { }

    foreach ($cand in $candidates) {
        if (-not [string]::IsNullOrWhiteSpace($cand) -and (Test-Path -LiteralPath $cand -PathType Leaf)) { $exePath = $cand; $iconPath = $cand; break }
    }

    if ([string]::IsNullOrWhiteSpace($exePath)) {
        $cmd = Get-Command -Name 'pwsh.exe' -ErrorAction SilentlyContinue
        if ($null -eq $cmd) { $cmd = Get-Command -Name 'pwsh' -CommandType Application -ErrorAction SilentlyContinue }
        if ($null -ne $cmd -and -not [string]::IsNullOrWhiteSpace($cmd.Source)) {
            if ($cmd.Source -like '*\WindowsApps\*') {
                $appx = Get-AppxPackage -Name 'Microsoft.PowerShell*' -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($null -ne $appx -and -not [string]::IsNullOrWhiteSpace($appx.InstallLocation)) {
                    $exePath = $cmd.Source
                    $realBin = Join-Path $appx.InstallLocation 'pwsh.exe'
                    $iconPath = if (Test-Path -LiteralPath $realBin -PathType Leaf) { $realBin } else { $cmd.Source }
                }
            }
            elseif (Test-Path -LiteralPath $cmd.Source -PathType Leaf) { $exePath = $cmd.Source; $iconPath = $cmd.Source }
        }
    }

    if ([string]::IsNullOrWhiteSpace($exePath)) { return $null }
    return [PSCustomObject]@{ ExePath = $exePath; IconPath = $iconPath }
}

function Show-DesktopShortcutDialog {
    param([string]$DefaultScriptPath = $PSCommandPath)

    $useDark     = Resolve-UseDarkMode -Mode $script:Config.ThemeMode
    $ps5ExePath  = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $ps5IconSpec = "$ps5ExePath,0"
    $desktopPath = [Environment]::GetFolderPath('Desktop')

    $scXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        xmlns:pm="clr-namespace:PSGalSuite;assembly=$themeAsm"
        Title="PowerShell Desktop Shortcut Creator"
        Width="650" Height="640" MinWidth="500" MinHeight="460"
        WindowStartupLocation="CenterOwner" FontFamily="Segoe UI" FontSize="13" UseLayoutRounding="True" SnapsToDevicePixels="True">
    <Window.Resources>
        <pm:ThemeManager x:Key="Theme"/>
        <Style TargetType="{x:Type ScrollBar}">
            <Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/><Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="{x:Type ScrollBar}"><Grid Background="Transparent" Margin="1,2"><Track x:Name="PART_Track" IsDirectionReversed="True"><Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="{x:Type Thumb}"><Border Background="{Binding ScrollThumbBrush, Source={StaticResource Theme}}" CornerRadius="4"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb></Track></Grid></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="SPrimaryBtn" TargetType="Button">
            <Setter Property="Background" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/><Setter Property="Foreground" Value="{Binding AccentTextBrush, Source={StaticResource Theme}}"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Padding" Value="15,7"/><Setter Property="MinHeight" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.45"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
            <Style.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{Binding AccentHoverBrush, Source={StaticResource Theme}}"/></Trigger></Style.Triggers>
        </Style>
        <Style x:Key="SSecondaryBtn" TargetType="Button">
            <Setter Property="Background" Value="{Binding CardBrush, Source={StaticResource Theme}}"/><Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/><Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="Padding" Value="11,6"/><Setter Property="MinHeight" Value="32"/><Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.45"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
            <Style.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/></Trigger></Style.Triggers>
        </Style>
        <Style x:Key="STextBox" TargetType="TextBox">
            <Setter Property="Background" Value="{Binding InputBrush, Source={StaticResource Theme}}"/><Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/><Setter Property="CaretBrush" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/><Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="Padding" Value="9,6"/><Setter Property="MinHeight" Value="32"/><Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox"><Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7"><ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="SCheckBox" TargetType="CheckBox">
            <Setter Property="Background" Value="{Binding InputBrush, Source={StaticResource Theme}}"/><Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/><Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/><Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox"><StackPanel Orientation="Horizontal" VerticalAlignment="Center"><Border Width="18" Height="18" CornerRadius="5" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1"><TextBlock x:Name="G" Text="&#xE73E;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="11" Foreground="{Binding AccentTextBrush, Source={StaticResource Theme}}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/></Border><ContentPresenter Margin="9,0,0,0" VerticalAlignment="Center"/></StackPanel><ControlTemplate.Triggers><Trigger Property="IsChecked" Value="True"><Setter TargetName="G" Property="Visibility" Value="Visible"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
            <Style.Triggers><Trigger Property="IsChecked" Value="True"><Setter Property="Background" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/><Setter Property="BorderBrush" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger></Style.Triggers>
        </Style>
        <Style x:Key="SComboBox" TargetType="ComboBox">
            <Setter Property="Background" Value="{Binding InputBrush, Source={StaticResource Theme}}"/><Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/><Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/><Setter Property="MinHeight" Value="32"/><Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox"><Grid><ToggleButton Focusable="False" IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}" ClickMode="Press"><ToggleButton.Template><ControlTemplate TargetType="ToggleButton"><Border Background="{Binding InputBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="7"><TextBlock Text="&#xE70D;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="11" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,10,0"/></Border></ControlTemplate></ToggleButton.Template></ToggleButton><ContentPresenter IsHitTestVisible="False" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" Margin="10,0,26,0" VerticalAlignment="Center" HorizontalAlignment="Left"/><Popup Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False"><Border Background="{Binding CardBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="7" Margin="0,4,0,0" MinWidth="{TemplateBinding ActualWidth}"><ScrollViewer MaxHeight="200"><ItemsPresenter/></ScrollViewer></Border></Popup></Grid></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style TargetType="ComboBoxItem">
            <Setter Property="Padding" Value="10,7"/><Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem"><Border x:Name="Bd" Background="Transparent" Padding="{TemplateBinding Padding}" CornerRadius="5" Margin="3,2"><ContentPresenter/></Border><ControlTemplate.Triggers><Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
        </Style>
    </Window.Resources>
    <Window.Background><Binding Path="BgBrush" Source="{StaticResource Theme}"/></Window.Background>
    <Window.Foreground><Binding Path="TextBrush" Source="{StaticResource Theme}"/></Window.Foreground>
    <Grid Margin="18">
        <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <ScrollViewer Grid.Row="0" VerticalScrollBarVisibility="Auto" Padding="0,0,4,0">
            <StackPanel>
                <TextBlock Text="PowerShell Script (.ps1):" FontWeight="SemiBold" Margin="0,0,0,5"/>
                <Grid Margin="0,0,0,10">
                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <TextBox x:Name="scTxtScript" Grid.Column="0" Style="{StaticResource STextBox}" Margin="0,0,8,0"/>
                    <Button x:Name="scBtnBrowse" Grid.Column="1" Content="Browse..." Style="{StaticResource SSecondaryBtn}" Width="92"/>
                </Grid>

                <TextBlock Text="Desktop Shortcut Name:" FontWeight="SemiBold" Margin="0,0,0,5"/>
                <TextBox x:Name="scTxtName" Style="{StaticResource STextBox}" Margin="0,0,0,10"/>

                <TextBlock Text="Shortcut Icon (.ico, .exe, .dll):" FontWeight="SemiBold" Margin="0,0,0,5"/>
                <Grid Margin="0,0,0,12">
                    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <Border Grid.Column="0" Width="44" Height="44" CornerRadius="8" Background="{Binding CardBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" Margin="0,0,10,0">
                        <Image x:Name="scImgIcon" Width="32" Height="32" RenderOptions.BitmapScalingMode="HighQuality"/>
                    </Border>
                    <TextBox x:Name="scTxtIcon" Grid.Column="1" Style="{StaticResource STextBox}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                    <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                        <Button x:Name="scBtnIconGrid" Content="Pick Icon Grid..." Style="{StaticResource SSecondaryBtn}" Margin="0,0,6,0"/>
                        <Button x:Name="scBtnIconBrowse" Content="Browse..." Style="{StaticResource SSecondaryBtn}" Margin="0,0,6,0"/>
                        <Button x:Name="scBtnResetIcon" Content="Reset" Style="{StaticResource SSecondaryBtn}"/>
                    </StackPanel>
                </Grid>

                <Border Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="10" Padding="14" Margin="0,0,0,4">
                    <StackPanel>
                        <TextBlock Text="PowerShell Launch Options" FontWeight="SemiBold" FontSize="13.5" Foreground="{Binding AccentBrush, Source={StaticResource Theme}}" Margin="0,0,0,10"/>
                        <WrapPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,0,10">
                            <TextBlock Text="PowerShell Mode:" VerticalAlignment="Center" Margin="0,0,8,0"/>
                            <ComboBox x:Name="scCmbMode" Style="{StaticResource SComboBox}" Width="230" Margin="0,0,12,0"/>
                            <TextBlock x:Name="scLblModeStatus" Text="" VerticalAlignment="Center" FontSize="12"/>
                        </WrapPanel>
                        <WrapPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,0,8">
                            <CheckBox x:Name="scChkRunAs" Style="{StaticResource SCheckBox}" Content="Run as Administrator (UAC prompt on launch)" Margin="0,2,18,2"/>
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,2,0,2">
                                <TextBlock Text="Window:" VerticalAlignment="Center" Margin="0,0,8,0"/>
                                <ComboBox x:Name="scCmbWin" Style="{StaticResource SComboBox}" Width="118"/>
                            </StackPanel>
                        </WrapPanel>
                        <CheckBox x:Name="scChkNoExit" Style="{StaticResource SCheckBox}" Content="Keep PowerShell window open after script finishes (-NoExit)" Margin="0,0,0,6"/>
                        <CheckBox x:Name="scChkBypass" Style="{StaticResource SCheckBox}" Content="Bypass Execution Policy (-ExecutionPolicy Bypass)" IsChecked="True" Margin="0,0,0,10"/>
                        <Grid>
                            <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                            <TextBlock Grid.Column="0" Text="Script Arguments (optional):" VerticalAlignment="Center" Margin="0,0,10,0"/>
                            <TextBox x:Name="scTxtArgs" Grid.Column="1" Style="{StaticResource STextBox}"/>
                        </Grid>
                    </StackPanel>
                </Border>
            </StackPanel>
        </ScrollViewer>

        <StackPanel Grid.Row="1" Margin="0,10,0,12">
            <TextBlock Text="Shortcut Target Command Preview:" FontSize="12" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" Margin="0,0,0,4"/>
            <TextBox x:Name="scTxtPreview" Style="{StaticResource STextBox}" Height="64" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" VerticalContentAlignment="Top" FontFamily="Consolas" FontSize="11.5" Background="{Binding LogBrush, Source={StaticResource Theme}}" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
        </StackPanel>

        <Grid Grid.Row="2">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <TextBlock x:Name="scLblStatus" Grid.Column="0" Text="Ready to create Desktop shortcut." Foreground="{Binding MutedBrush, Source={StaticResource Theme}}" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
            <StackPanel Grid.Column="1" Orientation="Horizontal">
                <Button x:Name="scBtnCreate" Content="Create Shortcut" Style="{StaticResource SPrimaryBtn}" Width="136" Margin="0,0,8,0"/>
                <Button x:Name="scBtnClose" Content="Close" Style="{StaticResource SSecondaryBtn}" Width="82"/>
            </StackPanel>
        </Grid>
    </Grid>
</Window>
"@

    [xml]$sxml = $scXaml
    $scWin = [System.Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader($sxml)))
    $scWin.Owner = $window
    $scWin.Resources['Theme'].Configure($useDark, $script:IsAdmin)

    $scTxtScript     = $scWin.FindName('scTxtScript')
    $scBtnBrowse     = $scWin.FindName('scBtnBrowse')
    $scTxtName       = $scWin.FindName('scTxtName')
    $scImgIcon       = $scWin.FindName('scImgIcon')
    $scTxtIcon       = $scWin.FindName('scTxtIcon')
    $scBtnIconGrid   = $scWin.FindName('scBtnIconGrid')
    $scBtnIconBrowse = $scWin.FindName('scBtnIconBrowse')
    $scBtnResetIcon  = $scWin.FindName('scBtnResetIcon')
    $scCmbMode       = $scWin.FindName('scCmbMode')
    $scLblModeStatus = $scWin.FindName('scLblModeStatus')
    $scChkRunAs      = $scWin.FindName('scChkRunAs')
    $scCmbWin        = $scWin.FindName('scCmbWin')
    $scChkNoExit     = $scWin.FindName('scChkNoExit')
    $scChkBypass     = $scWin.FindName('scChkBypass')
    $scTxtArgs       = $scWin.FindName('scTxtArgs')
    $scTxtPreview    = $scWin.FindName('scTxtPreview')
    $scLblStatus     = $scWin.FindName('scLblStatus')
    $scBtnCreate     = $scWin.FindName('scBtnCreate')
    $scBtnClose      = $scWin.FindName('scBtnClose')

    foreach ($m in @('PowerShell 5.1 (powershell.exe)', 'PowerShell 7.x (pwsh.exe)')) { [void]$scCmbMode.Items.Add($m) }
    $savedMode = if ($null -ne $script:Config -and ($script:Config.PSObject.Properties.Name -contains 'DefaultShortcutPsMode')) { [string]$script:Config.DefaultShortcutPsMode } else { '5.1' }
    $scCmbMode.SelectedIndex = if ($savedMode -eq '7.x') { 1 } else { 0 }
    foreach ($w in @('Normal', 'Minimized', 'Maximized', 'Hidden')) { [void]$scCmbWin.Items.Add($w) }
    $scCmbWin.SelectedIndex = 3
    $scTxtIcon.Text = $ps5IconSpec

    $scWin.Add_SourceInitialized({
        $shwnd = (New-Object System.Windows.Interop.WindowInteropHelper($scWin)).Handle
        if ($shwnd -ne [IntPtr]::Zero) { [PSGalSuite.NativeMethods]::ApplyWindowChromeAttributes($shwnd, $useDark) }
        $wa = [System.Windows.SystemParameters]::WorkArea
        $scWin.MaxWidth  = [Math]::Max(460, $wa.Width - 20)
        $scWin.MaxHeight = [Math]::Max(380, $wa.Height - 20)
        if ($scWin.Height -gt $scWin.MaxHeight) { $scWin.Height = $scWin.MaxHeight }
        if ($scWin.Width -gt $scWin.MaxWidth)   { $scWin.Width = $scWin.MaxWidth }
    })

    $getDefaultIconForMode = {
        if ($scCmbMode.SelectedIndex -eq 1) {
            $info = Get-Pwsh7Info
            if ($null -ne $info -and -not [string]::IsNullOrWhiteSpace($info.IconPath)) { return "$($info.IconPath),0" }
        }
        return $ps5IconSpec
    }

    $resolveIcon = {
        param([string]$Spec)
        $fallback = & $getDefaultIconForMode
        $raw = if ([string]::IsNullOrWhiteSpace($Spec)) { $fallback } else { $Spec.Trim() }
        $file = $raw; $index = 0
        if ($raw -match '^(.*),\s*(-?\d+)$') { $file = $Matches[1].Trim().Trim('"'); $index = [int]$Matches[2] }
        else { $file = $raw.Trim('"') }
        $expanded = [Environment]::ExpandEnvironmentVariables($file)
        [PSCustomObject]@{ File = $expanded; Index = $index; Spec = "$expanded,$index" }
    }

    $refreshIcon = {
        $parsed = & $resolveIcon $scTxtIcon.Text
        $scImgIcon.Source = [PSGalSuite.NativeMethods]::ExtractIndexedIcon($parsed.File, $parsed.Index, 32)
    }

    $buildArgs = {
        $parts = New-Object System.Collections.Generic.List[string]
        $parts.Add('-NoProfile'); $parts.Add('-STA')
        if ([bool]$scChkBypass.IsChecked) { $parts.Add('-ExecutionPolicy Bypass') }
        if ([string]$scCmbWin.SelectedItem -eq 'Hidden') { $parts.Add('-WindowStyle Hidden') }
        if ([bool]$scChkNoExit.IsChecked) { $parts.Add('-NoExit') }
        $target = $scTxtScript.Text.Trim()
        if (-not [string]::IsNullOrWhiteSpace($target)) { $parts.Add("-File `"$target`"") }
        if (-not [string]::IsNullOrWhiteSpace($scTxtArgs.Text)) { $parts.Add($scTxtArgs.Text.Trim()) }
        return ($parts -join ' ')
    }

    $refreshModeStatus = {
        if ($scCmbMode.SelectedIndex -eq 0) {
            $scLblModeStatus.Foreground = $scWin.Resources['Theme'].MutedBrush
            $scLblModeStatus.Text = 'Built-in (Windows)'
        }
        else {
            $info = Get-Pwsh7Info
            if ($null -ne $info) { $scLblModeStatus.Foreground = $scWin.Resources['Theme'].SuccessBrush; $scLblModeStatus.Text = 'Installed (Ready)' }
            else { $scLblModeStatus.Foreground = $scWin.Resources['Theme'].WarningBrush; $scLblModeStatus.Text = 'Not installed' }
        }
    }

    $refreshState = {
        $path = $scTxtScript.Text.Trim()
        $valid = (-not [string]::IsNullOrWhiteSpace($path)) -and (Test-Path -LiteralPath $path -PathType Leaf)
        $scBtnCreate.IsEnabled = $valid
        $previewExe = if ($scCmbMode.SelectedIndex -eq 1) {
            $info = Get-Pwsh7Info
            if ($null -ne $info) { $info.ExePath } else { 'pwsh.exe' }
        } else { $ps5ExePath }
        $scTxtPreview.Text = if ($valid) { "`"$previewExe`" $(& $buildArgs)" } else { '' }
    }

    $writeShortcutFile = {
        param([string]$TargetExePath, [string]$ShortcutFilePath, [string]$ScriptFilePath, [string]$IconSpec, [string]$ModeLabel)
        $wsh = New-Object -ComObject WScript.Shell
        try {
            $lnk = $wsh.CreateShortcut($ShortcutFilePath)
            $lnk.TargetPath       = $TargetExePath
            $lnk.Arguments        = (& $buildArgs)
            $lnk.WorkingDirectory = Split-Path -Path $ScriptFilePath -Parent
            $lnk.IconLocation     = $IconSpec
            $lnk.WindowStyle      = switch ([string]$scCmbWin.SelectedItem) { 'Minimized' { 7 } 'Maximized' { 3 } 'Hidden' { 7 } default { 1 } }
            $lnk.Description      = "Run $(Split-Path -Path $ScriptFilePath -Leaf) via $ModeLabel"
            $lnk.Save()
        }
        finally { if ($null -ne $wsh) { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) } }
        if ([bool]$scChkRunAs.IsChecked) {
            $bytes = [System.IO.File]::ReadAllBytes($ShortcutFilePath)
            $bytes[21] = $bytes[21] -bor 0x20
            [System.IO.File]::WriteAllBytes($ShortcutFilePath, $bytes)
        }
    }

    $startPwsh7Install = {
        param([bool]$CreateAfterInstall, [string]$ShortcutPath, [string]$ScriptPath, [string]$CleanName, [string]$IconSpec)
        $scBtnCreate.IsEnabled = $false; $scBtnClose.IsEnabled = $false; $scBtnBrowse.IsEnabled = $false; $scCmbMode.IsEnabled = $false
        $scLblStatus.Foreground = $scWin.Resources['Theme'].AccentBrush
        $scLblStatus.Text = 'Installing PowerShell 7.x... Please wait.'

        $installWork = {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $wingetCmd = Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue
            if ($null -ne $wingetCmd) {
                $proc = Start-Process -FilePath $wingetCmd.Source -ArgumentList 'install --id Microsoft.PowerShell --source winget --accept-package-agreements --accept-source-agreements --silent' -Wait -PassThru -WindowStyle Hidden
                if ($proc.ExitCode -eq 0) { return 'winget' }
            }
            $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'win-arm64.msi' } else { 'win-x64.msi' }
            $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/PowerShell/PowerShell/releases/latest' -Headers @{ 'User-Agent' = 'PSGallery-Manager' } -TimeoutSec 25 -ErrorAction Stop
            $asset = $release.assets | Where-Object { $_.name -like "*$arch" } | Select-Object -First 1
            if ($null -eq $asset) { throw "No matching PowerShell 7 installer ($arch) was found on GitHub." }
            $msiPath = Join-Path $env:TEMP $asset.name
            Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $msiPath -UseBasicParsing -TimeoutSec 120 -ErrorAction Stop
            $msiProc = Start-Process -FilePath 'msiexec.exe' -ArgumentList "/i `"$msiPath`" /passive ADD_EXPLORER_CONTEXT_MENU_OPENPOWERSHELL=1 ADD_FILE_CONTEXT_MENU_RUNPOWERSHELL=1 USE_MU=1 ENABLE_MU=1" -Wait -PassThru
            Remove-Item -LiteralPath $msiPath -Force -ErrorAction SilentlyContinue
            if ($msiProc.ExitCode -ne 0 -and $msiProc.ExitCode -ne 3010) { throw "PowerShell 7 installer exited with code $($msiProc.ExitCode)." }
            return 'msi'
        }

        $state = @{ CreateAfterInstall = $CreateAfterInstall; ShortcutPath = $ShortcutPath; ScriptPath = $ScriptPath; CleanName = $CleanName; IconSpec = $IconSpec }
        Invoke-AsyncTask -Work $installWork -State $state -OnComplete {
            param($res, $err, $st)
            if (-not $scWin.IsLoaded) { return }
            $scBtnClose.IsEnabled = $true; $scBtnBrowse.IsEnabled = $true; $scCmbMode.IsEnabled = $true
            & $refreshState
            if ($err) {
                & $refreshModeStatus
                $scLblStatus.Foreground = $scWin.Resources['Theme'].DangerBrush
                $scLblStatus.Text = "Install failed: $err"
                [System.Windows.MessageBox]::Show($scWin, "PowerShell 7 installation failed:`n$err", 'Installation Error', 'OK', 'Error') | Out-Null
                return
            }
            $installedInfo = Get-Pwsh7Info
            if ($null -eq $installedInfo) {
                & $refreshModeStatus
                $scLblStatus.Foreground = $scWin.Resources['Theme'].DangerBrush
                $scLblStatus.Text = 'PowerShell 7 installed, but pwsh.exe was not found.'
                return
            }
            $finalIconSpec = $st.IconSpec
            if ([string]::IsNullOrWhiteSpace($finalIconSpec) -or ($finalIconSpec -ieq $ps5IconSpec)) {
                $finalIconSpec = "$($installedInfo.IconPath),0"; $scTxtIcon.Text = $finalIconSpec
            }
            & $refreshModeStatus; & $refreshState
            if ($st.CreateAfterInstall) {
                try {
                    & $writeShortcutFile $installedInfo.ExePath $st.ShortcutPath $st.ScriptPath $finalIconSpec 'PowerShell 7.x'
                    $scLblStatus.Foreground = $scWin.Resources['Theme'].SuccessBrush
                    $scLblStatus.Text = "Installed PowerShell 7.x and created '$($st.CleanName).lnk'."
                }
                catch {
                    $scLblStatus.Foreground = $scWin.Resources['Theme'].DangerBrush
                    $scLblStatus.Text = "Installed PS 7, but shortcut failed: $($_.Exception.Message)"
                }
            }
            else {
                $scLblStatus.Foreground = $scWin.Resources['Theme'].SuccessBrush
                $scLblStatus.Text = 'PowerShell 7.x installed. Ready to create shortcut.'
            }
        }
    }

    $scCmbMode.Add_SelectionChanged({
        $isPs7 = ($scCmbMode.SelectedIndex -eq 1)
        if ($null -ne $script:Config) {
            $modeVal = if ($isPs7) { '7.x' } else { '5.1' }
            $script:Config | Add-Member -NotePropertyName 'DefaultShortcutPsMode' -NotePropertyValue $modeVal -Force
            Save-AppConfig
        }
        $curIcon = $scTxtIcon.Text.Trim()
        if ($isPs7) {
            $info = Get-Pwsh7Info
            if ($null -ne $info) {
                if ([string]::IsNullOrWhiteSpace($curIcon) -or ($curIcon -ieq $ps5IconSpec)) { $scTxtIcon.Text = "$($info.IconPath),0" }
            }
            else {
                & $refreshModeStatus; & $refreshState
                if ([System.Windows.MessageBox]::Show($scWin, "PowerShell 7.x (pwsh.exe) is not currently installed on this PC.`n`nDownload and install PowerShell 7 now?", 'PowerShell 7.x Not Installed', 'YesNo', 'Question') -eq 'Yes') {
                    & $startPwsh7Install $false '' '' '' $scTxtIcon.Text
                }
                return
            }
        }
        elseif ([string]::IsNullOrWhiteSpace($curIcon) -or ($curIcon -match '\\pwsh\.exe,0$')) {
            $scTxtIcon.Text = $ps5IconSpec
        }
        & $refreshModeStatus; & $refreshState
    })

    $scBtnBrowse.Add_Click({
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Select a PowerShell Script (.ps1)'; $dlg.Filter = 'PowerShell Scripts (*.ps1)|*.ps1|All Files (*.*)|*.*'; $dlg.CheckFileExists = $true
        if ($dlg.ShowDialog($scWin) -eq $true) {
            $scTxtScript.Text = $dlg.FileName
            $scTxtName.Text   = [System.IO.Path]::GetFileNameWithoutExtension($dlg.FileName)
            & $refreshState
        }
    })
    $scBtnIconGrid.Add_Click({
        $picked = Show-IconPickerDialog -OwnerWindow $scWin -InitialIconSpec $scTxtIcon.Text.Trim()
        if ($picked) { $scTxtIcon.Text = $picked }
    })
    $scBtnIconBrowse.Add_Click({
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Select Icon File'; $dlg.Filter = 'Icon Sources (*.ico;*.exe;*.dll)|*.ico;*.exe;*.dll|All Files (*.*)|*.*'
        if ($dlg.ShowDialog($scWin) -eq $true) { $scTxtIcon.Text = "$($dlg.FileName),0" }
    })
    $scBtnResetIcon.Add_Click({ $scTxtIcon.Text = (& $getDefaultIconForMode) })
    $scTxtIcon.Add_TextChanged({ & $refreshIcon })
    $scTxtScript.Add_TextChanged({ & $refreshState })
    $scChkBypass.Add_Click({ & $refreshState })
    $scChkNoExit.Add_Click({ & $refreshState })
    $scTxtArgs.Add_TextChanged({ & $refreshState })
    $scCmbWin.Add_SelectionChanged({
        if ([string]$scCmbWin.SelectedItem -eq 'Hidden') { $scChkNoExit.IsChecked = $false; $scChkNoExit.IsEnabled = $false }
        else { $scChkNoExit.IsEnabled = $true }
        & $refreshState
    })

    $scBtnCreate.Add_Click({
        try {
            $scriptPath = $scTxtScript.Text.Trim()
            if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
                $scLblStatus.Foreground = $scWin.Resources['Theme'].DangerBrush; $scLblStatus.Text = 'Error: The selected script file does not exist.'; return
            }
            $iconInfo = & $resolveIcon $scTxtIcon.Text
            if (-not (Test-Path -LiteralPath $iconInfo.File -PathType Leaf)) {
                $scLblStatus.Foreground = $scWin.Resources['Theme'].DangerBrush; $scLblStatus.Text = 'Error: The selected icon file does not exist.'; return
            }
            $rawName = if ([string]::IsNullOrWhiteSpace($scTxtName.Text)) { [System.IO.Path]::GetFileNameWithoutExtension($scriptPath) } else { $scTxtName.Text.Trim() }
            $invalidRegex = [Regex]::Escape(([System.IO.Path]::GetInvalidFileNameChars() -join ''))
            $cleanName = ($rawName -replace "[$invalidRegex]", '').Trim()
            if ([string]::IsNullOrWhiteSpace($cleanName)) { $cleanName = [System.IO.Path]::GetFileNameWithoutExtension($scriptPath) }
            $scTxtName.Text = $cleanName
            $shortcutPath = Join-Path $desktopPath "$cleanName.lnk"
            if (Test-Path -LiteralPath $shortcutPath) {
                if ([System.Windows.MessageBox]::Show($scWin, "Overwrite existing '$cleanName.lnk' on Desktop?", 'Confirm Overwrite', 'YesNo', 'Question') -ne 'Yes') { return }
            }
            if ($scCmbMode.SelectedIndex -eq 0) {
                & $writeShortcutFile $ps5ExePath $shortcutPath $scriptPath $iconInfo.Spec 'PowerShell 5.1'
                $scLblStatus.Foreground = $scWin.Resources['Theme'].SuccessBrush
                $scLblStatus.Text = "Created '$cleanName.lnk' (PowerShell 5.1) on your Desktop."
                return
            }
            $pwsh7Info = Get-Pwsh7Info
            if ($null -ne $pwsh7Info) {
                & $writeShortcutFile $pwsh7Info.ExePath $shortcutPath $scriptPath $iconInfo.Spec 'PowerShell 7.x'
                $scLblStatus.Foreground = $scWin.Resources['Theme'].SuccessBrush
                $scLblStatus.Text = "Created '$cleanName.lnk' (PowerShell 7.x) on your Desktop."
                return
            }
            if ([System.Windows.MessageBox]::Show($scWin, "PowerShell 7.x (pwsh.exe) is not currently installed on this PC.`n`nDownload and install PowerShell 7 now, and then create '$cleanName.lnk'?", 'PowerShell 7.x Not Installed', 'YesNo', 'Question') -ne 'Yes') {
                $scLblStatus.Foreground = $scWin.Resources['Theme'].MutedBrush; $scLblStatus.Text = 'Canceled: PowerShell 7.x is not installed.'; return
            }
            & $startPwsh7Install $true $shortcutPath $scriptPath $cleanName $iconInfo.Spec
        }
        catch {
            $scLblStatus.Foreground = $scWin.Resources['Theme'].DangerBrush
            $scLblStatus.Text = "Failed: $($_.Exception.Message)"
        }
    })
    $scBtnClose.Add_Click({ $scWin.Close() })

    if (-not [string]::IsNullOrWhiteSpace($DefaultScriptPath) -and (Test-Path -LiteralPath $DefaultScriptPath -PathType Leaf)) {
        $scTxtScript.Text = $DefaultScriptPath
        $scTxtName.Text   = [System.IO.Path]::GetFileNameWithoutExtension($DefaultScriptPath)
    }
    if ($scCmbMode.SelectedIndex -eq 1) {
        $initialInfo = Get-Pwsh7Info
        if ($null -ne $initialInfo) { $scTxtIcon.Text = "$($initialInfo.IconPath),0" }
    }
    $scChkNoExit.IsChecked = $false; $scChkNoExit.IsEnabled = $false
    & $refreshModeStatus; & $refreshIcon; & $refreshState
    [void]$scWin.ShowDialog()
}

# ==============================================================================
# 9. PUBLISHER LOGIC (AST PARSER HEADER TOKENIZER & LOSSLESS WRITER)
# ==============================================================================
function Write-PubLog {
    param([string]$Message, [string]$Level = 'INFO')
    $ts = (Get-Date).ToString('HH:mm:ss')
    $txtPubLog.AppendText("[$ts] [$Level] $Message`r`n")
    $txtPubLog.ScrollToEnd()
    if ($script:ShowConsole) {
        try { [Console]::WriteLine("[$ts] [$Level] $Message") } catch { }
    }
}

$script:PubSelectedManifestPath = ''
$script:PubSelectedBasePath     = ''

function Find-ModuleManifestCandidates {
    param([Parameter(Mandatory)][string]$RootFolder)

    if (-not (Test-Path -LiteralPath $RootFolder -PathType Container)) {
        return @()
    }

    $rootNorm = $RootFolder.TrimEnd('\', '/')
    $rootLeaf = Split-Path $rootNorm -Leaf
    $candidates = New-Object 'System.Collections.Generic.List[PSObject]'

    $allPsd1 = @(Get-ChildItem -LiteralPath $rootNorm -Filter '*.psd1' -Recurse -File -ErrorAction SilentlyContinue | Where-Object {
        $_.FullName -notmatch '\\(\.git|\.vs|\.vscode|node_modules|packages|TestResults|Tests?)\\'
    })

    foreach ($file in $allPsd1) {
        $isModuleManifest = $false
        $parsedVer = ''
        try {
            $data = Import-PowerShellDataFile -Path $file.FullName -ErrorAction Stop
            if ($null -ne $data -and ($data.ContainsKey('ModuleVersion') -or $data.ContainsKey('RootModule') -or $data.ContainsKey('FunctionsToExport') -or $data.ContainsKey('GUID'))) {
                $isModuleManifest = $true
                if ($data.ContainsKey('ModuleVersion') -and $null -ne $data.ModuleVersion) {
                    $parsedVer = [string]$data.ModuleVersion
                }
            }
        }
        catch {
            try {
                $raw = Get-Content -LiteralPath $file.FullName -Raw -ErrorAction Stop
                if ($raw -match '(?m)^\s*ModuleVersion\s*=') {
                    $isModuleManifest = $true
                }
            }
            catch { }
        }

        if (-not $isModuleManifest) { continue }

        $parentDir  = Split-Path $file.FullName -Parent
        $parentLeaf = Split-Path $parentDir -Leaf
        $baseName   = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)

        $rel = $file.FullName.Substring($rootNorm.Length).TrimStart('\', '/')
        $depth = @($rel -split '[\\/]').Count - 1

        $priority = 3
        if (($parentDir -ieq $rootNorm) -and ($baseName -ieq $rootLeaf)) { $priority = 0 }
        elseif ($parentDir -ieq $rootNorm) { $priority = 1 }
        elseif ($baseName -ieq $parentLeaf) { $priority = 2 }

        $candidates.Add([PSCustomObject]@{
            ManifestPath      = $file.FullName
            ModuleFolder      = $parentDir
            ModuleName        = $baseName
            Version           = $parsedVer
            RelativePath      = $rel
            Depth             = $depth
            Priority          = $priority
            NameMatchesFolder = ($baseName -ieq $parentLeaf)
            Exists            = $true
        })
    }

    return @($candidates | Sort-Object Priority, Depth, RelativePath)
}

function Show-ManifestPickerDialog {
    param([Parameter(Mandatory)][object[]]$Candidates)

    $useDark = Resolve-UseDarkMode -Mode $script:Config.ThemeMode
    $mpXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        xmlns:pm="clr-namespace:PSGalSuite;assembly=$themeAsm"
        Title="Select Module Manifest (.psd1)" Width="640" Height="380" MinWidth="480" MinHeight="280"
        WindowStartupLocation="CenterOwner" FontFamily="Segoe UI" FontSize="13" UseLayoutRounding="True" SnapsToDevicePixels="True">
    <Window.Resources>
        <pm:ThemeManager x:Key="Theme"/>
        <Style x:Key="MPrimaryBtn" TargetType="Button">
            <Setter Property="Background" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/><Setter Property="Foreground" Value="{Binding AccentTextBrush, Source={StaticResource Theme}}"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Padding" Value="16,7"/><Setter Property="Cursor" Value="Hand"/><Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="MSecondaryBtn" TargetType="Button">
            <Setter Property="Background" Value="{Binding CardBrush, Source={StaticResource Theme}}"/><Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/><Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="Padding" Value="12,6"/><Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></ControlTemplate></Setter.Value></Setter>
        </Style>
    </Window.Resources>
    <Window.Background><Binding Path="BgBrush" Source="{StaticResource Theme}"/></Window.Background>
    <Window.Foreground><Binding Path="TextBrush" Source="{StaticResource Theme}"/></Window.Foreground>
    <Grid Margin="16">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <TextBlock Grid.Row="0" Text="Multiple module manifests were found in this folder tree. Select the manifest to load:" TextWrapping="Wrap" Margin="0,0,0,10"/>
        <Border Grid.Row="1" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" CornerRadius="8" Padding="4">
            <ListBox x:Name="LstManifests" Background="Transparent" BorderThickness="0" Foreground="{Binding TextBrush, Source={StaticResource Theme}}">
                <ListBox.ItemTemplate>
                    <DataTemplate>
                        <StackPanel Margin="4,3">
                            <TextBlock Text="{Binding ModuleName}" FontWeight="SemiBold"/>
                            <TextBlock Text="{Binding RelativePath}" FontSize="11.5" Foreground="{Binding MutedBrush, Source={StaticResource Theme}}"/>
                        </StackPanel>
                    </DataTemplate>
                </ListBox.ItemTemplate>
            </ListBox>
        </Border>
        <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0">
            <Button x:Name="BtnCancelManifest" Content="Cancel" Style="{StaticResource MSecondaryBtn}" Margin="0,0,8,0"/>
            <Button x:Name="BtnUseManifest" Content="Use Selected Manifest" Style="{StaticResource MPrimaryBtn}"/>
        </StackPanel>
    </Grid>
</Window>
"@

    [xml]$mxml = $mpXaml
    $mpWin = [System.Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader($mxml)))
    $mpWin.Owner = $window
    $mpWin.Resources['Theme'].Configure($useDark, $script:IsAdmin)
    $mpWin.Add_SourceInitialized({
        $mhwnd = (New-Object System.Windows.Interop.WindowInteropHelper($mpWin)).Handle
        if ($mhwnd -ne [IntPtr]::Zero) { [PSGalSuite.NativeMethods]::ApplyWindowChromeAttributes($mhwnd, $useDark) }
    })

    $lst    = $mpWin.FindName('LstManifests')
    $btnUse = $mpWin.FindName('BtnUseManifest')
    $btnCan = $mpWin.FindName('BtnCancelManifest')

    $lst.ItemsSource = $Candidates
    $lst.SelectedIndex = 0

    $script:PickedManifestCandidate = $null
    $btnUse.Add_Click({
        if ($null -ne $lst.SelectedItem) { $script:PickedManifestCandidate = $lst.SelectedItem; $mpWin.DialogResult = $true; $mpWin.Close() }
    })
    $lst.Add_MouseDoubleClick({
        if ($null -ne $lst.SelectedItem) { $script:PickedManifestCandidate = $lst.SelectedItem; $mpWin.DialogResult = $true; $mpWin.Close() }
    })
    $btnCan.Add_Click({ $mpWin.DialogResult = $false; $mpWin.Close() })

    [void]$mpWin.ShowDialog()
    return $script:PickedManifestCandidate
}

function Resolve-PubModuleTarget {
    param(
        [Parameter(Mandatory)][string]$InputPath,
        [bool]$AllowPrompt = $false
    )

    $clean = $InputPath.Trim().Trim('"')
    if ([string]::IsNullOrWhiteSpace($clean)) { return $null }

    if ((Test-Path -LiteralPath $clean -PathType Leaf) -and ($clean -match '\.psd1$')) {
        $parentDir  = Split-Path $clean -Parent
        $parentLeaf = Split-Path $parentDir -Leaf
        $baseName   = [System.IO.Path]::GetFileNameWithoutExtension($clean)
        return [PSCustomObject]@{
            ManifestPath      = $clean
            ModuleFolder      = $parentDir
            ModuleName        = $baseName
            NameMatchesFolder = ($baseName -ieq $parentLeaf)
            Exists            = $true
        }
    }

    if (-not (Test-Path -LiteralPath $clean -PathType Container)) {
        $leaf = Split-Path $clean -Leaf
        return [PSCustomObject]@{
            ManifestPath      = (Join-Path $clean "$leaf.psd1")
            ModuleFolder      = $clean
            ModuleName        = $leaf
            NameMatchesFolder = $true
            Exists            = $false
        }
    }

    $cleanNorm = $clean.TrimEnd('\', '/')
    if (($script:PubSelectedBasePath -ieq $cleanNorm) -and (-not [string]::IsNullOrWhiteSpace($script:PubSelectedManifestPath)) -and (Test-Path -LiteralPath $script:PubSelectedManifestPath -PathType Leaf)) {
        $pDir  = Split-Path $script:PubSelectedManifestPath -Parent
        $pLeaf = Split-Path $pDir -Leaf
        $bName = [System.IO.Path]::GetFileNameWithoutExtension($script:PubSelectedManifestPath)
        return [PSCustomObject]@{
            ManifestPath      = $script:PubSelectedManifestPath
            ModuleFolder      = $pDir
            ModuleName        = $bName
            NameMatchesFolder = ($bName -ieq $pLeaf)
            Exists            = $true
        }
    }

    $candidates = @(Find-ModuleManifestCandidates -RootFolder $cleanNorm)
    if ($candidates.Count -eq 1) {
        return $candidates[0]
    }
    elseif ($candidates.Count -gt 1) {
        if ($candidates[0].Priority -eq 0) {
            return $candidates[0]
        }
        if ($AllowPrompt) {
            $picked = Show-ManifestPickerDialog -Candidates $candidates
            if ($null -ne $picked) { return $picked }
        }
        return $candidates[0]
    }

    $leaf = Split-Path $cleanNorm -Leaf
    return [PSCustomObject]@{
        ManifestPath      = (Join-Path $cleanNorm "$leaf.psd1")
        ModuleFolder      = $cleanNorm
        ModuleName        = $leaf
        NameMatchesFolder = $true
        Exists            = $false
    }
}

function Enable-DotNetStrongCrypto {
    param([switch]$VerboseOutput)
    if (-not $script:IsAdmin) {
        if ($VerboseOutput) { Write-PubLog 'Not running as Administrator; cannot update system .NET TLS registry keys.' 'WARN' }
        return $false
    }
    $updated = $false
    foreach ($path in @('HKLM:\SOFTWARE\Microsoft\.NETFramework\v4.0.30319', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\.NETFramework\v4.0.30319')) {
        if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
        $props  = Get-ItemProperty -Path $path -ErrorAction SilentlyContinue
        $strong = Get-SafeProp -Obj $props -Name 'SchUseStrongCrypto' -Default 0
        $sysTls = Get-SafeProp -Obj $props -Name 'SystemDefaultTlsVersions' -Default 0
        if ($strong -ne 1) { Set-ItemProperty -Path $path -Name 'SchUseStrongCrypto' -Value 1 -Type DWord -Force; $updated = $true }
        if ($sysTls -ne 1) { Set-ItemProperty -Path $path -Name 'SystemDefaultTlsVersions' -Value 1 -Type DWord -Force; $updated = $true }
    }
    if ($updated) { Write-PubLog 'Enabled .NET Framework Strong Cryptography (TLS 1.2+) in Registry.' 'SUCCESS' }
    elseif ($VerboseOutput) { Write-PubLog '.NET Framework Strong Cryptography (SchUseStrongCrypto) is already enabled.' 'INFO' }
    return $true
}

function Refresh-PubRecentDropdown {
    param([string]$SelectPath = '')
    $prev = $script:SuppressEvents; $script:SuppressEvents = $true
    try {
        $cmbPubRecent.Items.Clear()
        $items = @($script:Config.PubRecentPackages)
        if ($items.Count -eq 0) {
            [void]$cmbPubRecent.Items.Add('(No recent packages yet)')
            $cmbPubRecent.SelectedIndex = 0; $cmbPubRecent.IsEnabled = $false; $btnPubClearRecent.IsEnabled = $false
            return
        }
        $cmbPubRecent.IsEnabled = $true; $btnPubClearRecent.IsEnabled = $true
        $matchIdx = -1
        for ($i = 0; $i -lt $items.Count; $i++) {
            $e = $items[$i]
            [void]$cmbPubRecent.Items.Add("[$($e.Type)] $($e.Name)  -  $($e.Path)")
            if (-not [string]::IsNullOrWhiteSpace($SelectPath) -and ($e.Path -ieq $SelectPath)) { $matchIdx = $i }
        }
        $cmbPubRecent.SelectedIndex = $matchIdx
    }
    finally { $script:SuppressEvents = $prev }
}

function Save-PubStateToConfig {
    if ($script:IsInitializing) { return }
    $isScript = [bool]$rbPubScript.IsChecked
    $curPath  = $txtPubPath.Text.Trim()
    $script:Config.PubPackageType = if ($isScript) { 'Script' } else { 'Module' }
    if ($isScript) { $script:Config.PubLastScriptPath = $curPath } else { $script:Config.PubLastModulePath = $curPath }
    $script:Config.PubRepository     = if ([string]::IsNullOrWhiteSpace($txtPubRepo.Text)) { 'PSGallery' } else { $txtPubRepo.Text.Trim() }
    $script:Config.PubAutoInjectMeta = [bool]$chkPubAutoMeta.IsChecked
    Save-AppConfig
}

function Add-PubRecentPackage {
    param([string]$Path, [ValidateSet('Script', 'Module')][string]$Type)
    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    $cleanPath = $Path.Trim()
    $newEntry  = [PSCustomObject]@{ Name = (Split-Path $cleanPath -Leaf); Type = $Type; Path = $cleanPath }
    $updated   = @($newEntry)
    foreach ($ex in @($script:Config.PubRecentPackages)) {
        if ($ex.Path -ine $cleanPath) { $updated += $ex }
        if ($updated.Count -ge $script:MaxRecentItems) { break }
    }
    $script:Config.PubRecentPackages = $updated
    Refresh-PubRecentDropdown -SelectPath $cleanPath
    Save-PubStateToConfig
}

function Get-LeadingHeaderTokens {
    param([string]$SourceText)
    $tokens = $null; $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($SourceText, [ref]$tokens, [ref]$errors)
    $headerComments = New-Object System.Collections.Generic.List[System.Management.Automation.Language.Token]
    $headerEndOffset = 0
    if ($null -ne $tokens) {
        foreach ($tok in $tokens) {
            if ($tok.Kind -eq [System.Management.Automation.Language.TokenKind]::EndOfInput) { break }
            if ($tok.Kind -eq [System.Management.Automation.Language.TokenKind]::NewLine) { $headerEndOffset = $tok.Extent.EndOffset; continue }
            if ($tok.Kind -eq [System.Management.Automation.Language.TokenKind]::Comment) { [void]$headerComments.Add($tok); $headerEndOffset = $tok.Extent.EndOffset; continue }
            break
        }
    }
    return [PSCustomObject]@{ Comments = @($headerComments); HeaderEndOffset = $headerEndOffset }
}

function Get-ParsedScriptMetadata {
    param([string]$FilePath)
    $rawContent = (Get-Content -Path $FilePath -Raw -Encoding UTF8 -ErrorAction Stop) -replace "`r`n", "`n" -replace "`n", "`r`n"
    $rawTags = [ordered]@{}
    $meta = @{
        HasScriptInfo = $false; HasHelpBlock = $false; Version = ''; Guid = ''; Author = ''; CompanyName = ''
        Copyright = ''; Tags = @(); LicenseUri = ''; ProjectUri = ''; ReleaseNotes = ''; Description = ''; RawScriptInfoTags = $rawTags
    }
    $header = Get-LeadingHeaderTokens -SourceText $rawContent
    $openTag = '<#' + 'PSScriptInfo'; $closeTag = '#' + '>'

    foreach ($tok in $header.Comments) {
        $text = $tok.Text
        if ($text.StartsWith($openTag, [System.StringComparison]::OrdinalIgnoreCase) -and $text.EndsWith($closeTag)) {
            $meta.HasScriptInfo = $true
            $infoBody = $text.Substring($openTag.Length, $text.Length - $openTag.Length - $closeTag.Length)
            $tagMatches = [regex]::Matches($infoBody, '(?ms)^\s*\.([A-Z]+)\b([^\r\n]*)(.*?)(?=(?:^\s*\.[A-Z]+\b|\z))')
            foreach ($m in $tagMatches) {
                $key = $m.Groups[1].Value.ToUpperInvariant()
                $inlineVal = $m.Groups[2].Value.Trim()
                $blockVal  = ($m.Groups[3].Value -replace '^(?:\s*\r?\n)+', '').TrimEnd()
                $combined  = if ($inlineVal -and $blockVal) { "$inlineVal`r`n$blockVal" } elseif ($inlineVal) { $inlineVal } else { $blockVal }
                $trimmedVal = $combined.Trim(); $rawTags[$key] = $trimmedVal
                switch ($key) {
                    'VERSION'      { $meta.Version      = $trimmedVal }
                    'GUID'         { $meta.Guid         = $trimmedVal }
                    'AUTHOR'       { $meta.Author       = $trimmedVal }
                    'COMPANYNAME'  { $meta.CompanyName  = $trimmedVal }
                    'COPYRIGHT'    { $meta.Copyright    = $trimmedVal }
                    'TAGS'         { if (-not [string]::IsNullOrWhiteSpace($trimmedVal)) { $meta.Tags = @($trimmedVal -split '[,\s]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }) } }
                    'LICENSEURI'   { $meta.LicenseUri   = $trimmedVal }
                    'PROJECTURI'   { $meta.ProjectUri   = $trimmedVal }
                    'RELEASENOTES' { $meta.ReleaseNotes = $trimmedVal }
                    'DESCRIPTION'  { if ([string]::IsNullOrWhiteSpace($meta.Description)) { $meta.Description = $trimmedVal } }
                }
            }
            break
        }
    }

    foreach ($tok in $header.Comments) {
        $text = $tok.Text
        if ($text.StartsWith('<#') -and (-not $text.StartsWith($openTag, [System.StringComparison]::OrdinalIgnoreCase)) -and $text.EndsWith($closeTag)) {
            $meta.HasHelpBlock = $true
            $helpBody = $text.Substring(2, $text.Length - 4)
            if ($helpBody -match '(?ms)^\s*\.DESCRIPTION\b[^\r\n]*\r?\n(.*?)(?=(?:^\s*\.[A-Z]+\b|\z))') {
                $descRaw = ($Matches[1] -replace '^(?:\s*\r?\n)+', '').TrimEnd()
                if (-not [string]::IsNullOrWhiteSpace($descRaw)) {
                    $lines = $descRaw -split '\r?\n'
                    $nonEmpty = @($lines | Where-Object { $_.Trim() -ne '' })
                    $minIndent = 0
                    if ($nonEmpty.Count -gt 0) {
                        $minIndent = ($nonEmpty | ForEach-Object { if ($_ -match '^(\s+)') { $Matches[1].Length } else { 0 } } | Measure-Object -Minimum).Minimum
                    }
                    if ($minIndent -gt 0) {
                        $lines = $lines | ForEach-Object { if ($_.Length -ge $minIndent) { $_.Substring($minIndent) } else { $_.TrimStart() } }
                    }
                    $meta.Description = ($lines -join "`r`n").Trim()
                    break
                }
            }
        }
    }
    return $meta
}

function Clear-PubMetadataFields {
    param([bool]$ApplyShareableDefaults = $false)
    $txtPubVersion.Text   = '1.0.0'
    $txtPubAuthor.Text    = if (-not [string]::IsNullOrWhiteSpace($script:Config.Username)) { $script:Config.Username } else { '' }
    $txtPubCompany.Text   = if ($ApplyShareableDefaults) { $script:Config.PubDefaultCompany } else { '' }
    $txtPubCopyright.Text = if ($ApplyShareableDefaults) { $script:Config.PubDefaultCopyright } else { '' }
    $txtPubDesc.Text      = ''
    $txtPubTags.Text      = if ($ApplyShareableDefaults) { $script:Config.PubDefaultTags } else { '' }
    $txtPubProjUri.Text   = if ($ApplyShareableDefaults) { $script:Config.PubDefaultProjUri } else { '' }
    $txtPubLicUri.Text    = if ($ApplyShareableDefaults) { $script:Config.PubDefaultLicUri } else { '' }
    $txtPubNotes.Text     = ''
}

function Import-PubTargetMetadata {
    param([string]$TargetPath, [bool]$IsScript, [switch]$QuietMissing, [object]$ResolvedModule = $null)
    $lblPubLiveVer.Text = 'Live Gallery Version: Not checked'
    Clear-PubMetadataFields -ApplyShareableDefaults $false
    if ([string]::IsNullOrWhiteSpace($TargetPath)) { Clear-PubMetadataFields -ApplyShareableDefaults $true; return }

    if ($IsScript) {
        if (-not (Test-Path -LiteralPath $TargetPath -PathType Leaf)) {
            if (-not $QuietMissing) { Write-PubLog "Path no longer exists on disk: $TargetPath" 'WARN' }
            return
        }
        try {
            $parsedMeta = Get-ParsedScriptMetadata -FilePath $TargetPath
            $foundAny   = $parsedMeta.HasScriptInfo -or $parsedMeta.HasHelpBlock -or (-not [string]::IsNullOrWhiteSpace($parsedMeta.Description))
            $cmdletInfo = $null
            try {
                $cmdletInfo = if (Get-Command Test-PSScriptFileInfo -ErrorAction SilentlyContinue) { Test-PSScriptFileInfo -Path $TargetPath -ErrorAction Stop }
                elseif (Get-Command Test-ScriptFileInfo -ErrorAction SilentlyContinue) { Test-ScriptFileInfo -Path $TargetPath -ErrorAction Stop }
                else { $null }
            } catch { $cmdletInfo = $null }

            if ($foundAny -or ($null -ne $cmdletInfo)) {
                $cmdVer   = [string](Get-SafeProp -Obj $cmdletInfo -Name 'Version' -Default '')
                $cmdAuth  = [string](Get-SafeProp -Obj $cmdletInfo -Name 'Author' -Default '')
                $cmdComp  = [string](Get-SafeProp -Obj $cmdletInfo -Name 'CompanyName' -Default '')
                $cmdCopy  = [string](Get-SafeProp -Obj $cmdletInfo -Name 'Copyright' -Default '')
                $cmdDesc  = [string](Get-SafeProp -Obj $cmdletInfo -Name 'Description' -Default '')
                $cmdTags  = @(Get-SafeProp -Obj $cmdletInfo -Name 'Tags' -Default @())
                $cmdProj  = [string](Get-SafeProp -Obj $cmdletInfo -Name 'ProjectUri' -Default '')
                $cmdLic   = [string](Get-SafeProp -Obj $cmdletInfo -Name 'LicenseUri' -Default '')
                $cmdNotes = @(Get-SafeProp -Obj $cmdletInfo -Name 'ReleaseNotes' -Default @())

                $txtPubVersion.Text   = if ($parsedMeta.Version) { $parsedMeta.Version } elseif ($cmdVer) { $cmdVer } else { '1.0.0' }
                $txtPubAuthor.Text    = if ($parsedMeta.Author) { $parsedMeta.Author } elseif ($cmdAuth) { $cmdAuth } else { $script:Config.Username }
                $txtPubCompany.Text   = if (-not [string]::IsNullOrWhiteSpace($parsedMeta.CompanyName)) { $parsedMeta.CompanyName } elseif (-not [string]::IsNullOrWhiteSpace($cmdComp)) { $cmdComp } else { $script:Config.PubDefaultCompany }
                $txtPubCopyright.Text = if (-not [string]::IsNullOrWhiteSpace($parsedMeta.Copyright)) { $parsedMeta.Copyright } elseif (-not [string]::IsNullOrWhiteSpace($cmdCopy)) { $cmdCopy } else { $script:Config.PubDefaultCopyright }
                $txtPubDesc.Text      = if ($parsedMeta.Description) { $parsedMeta.Description } elseif ($cmdDesc) { ($cmdDesc -replace '\r?\n', "`r`n").Trim() } else { '' }
                $tagsArr              = if (@($parsedMeta.Tags).Count -gt 0) { @($parsedMeta.Tags) } elseif ($cmdTags.Count -gt 0) { $cmdTags } else { @() }
                $txtPubTags.Text      = ($tagsArr -join ', ')
                $txtPubProjUri.Text   = if ($parsedMeta.ProjectUri) { $parsedMeta.ProjectUri } elseif ($cmdProj) { $cmdProj } else { '' }
                $txtPubLicUri.Text    = if ($parsedMeta.LicenseUri) { $parsedMeta.LicenseUri } elseif ($cmdLic) { $cmdLic } else { '' }
                $txtPubNotes.Text     = if ($parsedMeta.ReleaseNotes) { $parsedMeta.ReleaseNotes } elseif ($cmdNotes.Count -gt 0) { ($cmdNotes -join "`r`n").Trim() } else { '' }
                Write-PubLog "Loaded metadata from '$(Split-Path $TargetPath -Leaf)'."
            } else {
                Clear-PubMetadataFields -ApplyShareableDefaults $true
                Write-PubLog "No PSScriptInfo detected yet in '$(Split-Path $TargetPath -Leaf)'. Fill in required (*) fields to generate it." 'WARN'
            }
        } catch {
            Clear-PubMetadataFields -ApplyShareableDefaults $true
            Write-PubLog "Could not read metadata from '$(Split-Path $TargetPath -Leaf)': $($_.Exception.Message)" 'WARN'
        }
    }
    else {
        $isFolder = Test-Path -LiteralPath $TargetPath -PathType Container
        $isPsd1   = (Test-Path -LiteralPath $TargetPath -PathType Leaf) -and ($TargetPath -match '\.psd1$')
        if (-not $isFolder -and -not $isPsd1) {
            if (-not $QuietMissing) { Write-PubLog "Folder no longer exists on disk: $TargetPath" 'WARN' }
            return
        }
        $modTarget    = if ($null -ne $ResolvedModule) { $ResolvedModule } else { Resolve-PubModuleTarget -InputPath $TargetPath -AllowPrompt:$false }
        $moduleName   = $modTarget.ModuleName
        $manifestPath = $modTarget.ManifestPath
        if ($modTarget.Exists -and (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
            $script:PubSelectedBasePath     = $TargetPath.Trim().Trim('"').TrimEnd('\', '/')
            $script:PubSelectedManifestPath = $manifestPath
            try {
                $modData = $null; try { $modData = Import-PowerShellDataFile -Path $manifestPath -ErrorAction Stop } catch { }
                $modInfo = $null; try { $modInfo = Test-ModuleManifest -Path $manifestPath -ErrorAction Stop } catch { }
                if (($null -ne $modData) -or ($null -ne $modInfo)) {
                    $dVer = [string](Get-SafeProp $modData 'ModuleVersion' ''); $iVer = [string](Get-SafeProp $modInfo 'Version' '')
                    $dAuth = [string](Get-SafeProp $modData 'Author' ''); $iAuth = [string](Get-SafeProp $modInfo 'Author' '')
                    $dComp = [string](Get-SafeProp $modData 'CompanyName' ''); $iComp = [string](Get-SafeProp $modInfo 'CompanyName' '')
                    $dCopy = [string](Get-SafeProp $modData 'Copyright' ''); $iCopy = [string](Get-SafeProp $modInfo 'Copyright' '')
                    $dDesc = [string](Get-SafeProp $modData 'Description' ''); $iDesc = [string](Get-SafeProp $modInfo 'Description' '')
                    $psData = Get-SafeProp (Get-SafeProp $modData 'PrivateData' $null) 'PSData' (Get-SafeProp (Get-SafeProp $modInfo 'PrivateData' $null) 'PSData' $null)
                    $psTags = @(Get-SafeProp $psData 'Tags' @())

                    $txtPubVersion.Text   = if ($dVer) { $dVer } elseif ($iVer) { $iVer } else { '1.0.0' }
                    $txtPubAuthor.Text    = if ($dAuth) { $dAuth } elseif ($iAuth) { $iAuth } else { $script:Config.Username }
                    $txtPubCompany.Text   = if (-not [string]::IsNullOrWhiteSpace($dComp)) { $dComp } elseif (-not [string]::IsNullOrWhiteSpace($iComp) -and $iComp -ne 'Unknown') { $iComp } else { $script:Config.PubDefaultCompany }
                    $txtPubCopyright.Text = if (-not [string]::IsNullOrWhiteSpace($dCopy)) { $dCopy } elseif (-not [string]::IsNullOrWhiteSpace($iCopy)) { $iCopy } else { $script:Config.PubDefaultCopyright }
                    $txtPubDesc.Text      = if ($dDesc) { ($dDesc -replace '\r?\n', "`r`n").Trim() } elseif ($iDesc) { ($iDesc -replace '\r?\n', "`r`n").Trim() } else { '' }
                    $txtPubTags.Text      = if ($psTags.Count -gt 0) { ($psTags -join ', ') } else { '' }
                    $txtPubProjUri.Text   = [string](Get-SafeProp $psData 'ProjectUri' '')
                    $txtPubLicUri.Text    = [string](Get-SafeProp $psData 'LicenseUri' '')
                    $psNotes              = @(Get-SafeProp $psData 'ReleaseNotes' @())
                    $txtPubNotes.Text     = if ($psNotes.Count -gt 0) { ($psNotes -join "`r`n").Trim() } else { '' }
                    Write-PubLog "Loaded metadata from '$manifestPath'."
                } else {
                    Clear-PubMetadataFields -ApplyShareableDefaults $true
                    Write-PubLog "Found '$moduleName.psd1' but could not parse its fields." 'WARN'
                }
            } catch {
                Clear-PubMetadataFields -ApplyShareableDefaults $true
                Write-PubLog "Error reading '$moduleName.psd1': $($_.Exception.Message)" 'WARN'
            }
        } else {
            Clear-PubMetadataFields -ApplyShareableDefaults $true
            Write-PubLog "No module manifest (.psd1) found in '$TargetPath' or its subfolders. Fill in required (*) fields to generate '$moduleName.psd1' automatically." 'WARN'
        }
    }
}

function Get-PubParsedTags {
    if ([string]::IsNullOrWhiteSpace($txtPubTags.Text)) { return @() }
    return @($txtPubTags.Text -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
}

function Build-TopScriptInfoBlock {
    param([Parameter(Mandatory)][System.Collections.Specialized.OrderedDictionary]$OrderedTags)
    $openTag = '<#' + 'PSScriptInfo'; $closeTag = '#' + '>'
    $lines = New-Object System.Collections.Generic.List[string]
    [void]$lines.Add($openTag)
    foreach ($key in $OrderedTags.Keys) {
        $val = [string]$OrderedTags[$key]
        if ([string]::IsNullOrWhiteSpace($val)) { continue }
        [void]$lines.Add('')
        if ($val -match "`r?`n") { [void]$lines.Add(".$key`r`n$($val.Trim())") }
        else { [void]$lines.Add(".$key $($val.Trim())") }
    }
    [void]$lines.Add(''); [void]$lines.Add($closeTag)
    return ($lines -join "`r`n")
}

function Update-CommentHelpBlockText {
    param([string]$ExistingBlockText, [string]$IndentedDescription)
    $closeTag = '#' + '>'
    if ([string]::IsNullOrWhiteSpace($ExistingBlockText)) { return "<#`r`n.DESCRIPTION`r`n$IndentedDescription`r`n$closeTag" }
    $body = $ExistingBlockText.Substring(2, $ExistingBlockText.Length - 4)
    if ($body -match '(?ms)^\s*\.DESCRIPTION\b') {
        $updatedBody = [regex]::Replace($body, '(?ms)(^\s*\.DESCRIPTION\b[^\r\n]*\r?\n)(.*?)(?=(?:^\s*\.[A-Z]+\b|\z))',
            [System.Text.RegularExpressions.MatchEvaluator]{ param($dm) $dm.Groups[1].Value + $IndentedDescription + "`r`n`r`n" }, 1)
        return "<#$($updatedBody.TrimEnd())`r`n$closeTag"
    }
    return "<#$($body.TrimEnd())`r`n`r`n.DESCRIPTION`r`n$IndentedDescription`r`n$closeTag"
}

function Sync-PubScriptMetadata {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($txtPubDesc.Text)) { throw 'Description cannot be empty.' }
    $rawContent = (Get-Content -Path $FilePath -Raw -Encoding UTF8) -replace "`r`n", "`n" -replace "`n", "`r`n"
    $existing   = Get-ParsedScriptMetadata -FilePath $FilePath
    $header     = Get-LeadingHeaderTokens -SourceText $rawContent

    $verText = if ([string]::IsNullOrWhiteSpace($txtPubVersion.Text)) { '1.0.0' } else { $txtPubVersion.Text.Trim() }
    $authorText = $txtPubAuthor.Text.Trim(); $companyText = $txtPubCompany.Text.Trim(); $copyText = $txtPubCopyright.Text.Trim()
    $descText = ($txtPubDesc.Text.Trim() -replace '\r?\n', "`r`n")
    $tagsText = ((Get-PubParsedTags) -join ' ')
    $projUriText = $txtPubProjUri.Text.Trim(); $licUriText = $txtPubLicUri.Text.Trim()
    $notesText = ($txtPubNotes.Text.Trim() -replace '\r?\n', "`r`n")
    $guidText = if (-not [string]::IsNullOrWhiteSpace($existing.Guid)) { $existing.Guid } else { [Guid]::NewGuid().ToString() }

    $mergedTags = [ordered]@{ 'VERSION' = $verText; 'GUID' = $guidText; 'AUTHOR' = $authorText }
    foreach ($oldKey in $existing.RawScriptInfoTags.Keys) {
        if ($oldKey -notin @('VERSION', 'GUID', 'AUTHOR', 'COMPANYNAME', 'COPYRIGHT', 'TAGS', 'LICENSEURI', 'PROJECTURI', 'RELEASENOTES', 'DESCRIPTION')) {
            $mergedTags[$oldKey] = $existing.RawScriptInfoTags[$oldKey]
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($companyText)) { $mergedTags['COMPANYNAME']  = $companyText }
    if (-not [string]::IsNullOrWhiteSpace($copyText))    { $mergedTags['COPYRIGHT']    = $copyText }
    if (-not [string]::IsNullOrWhiteSpace($tagsText))    { $mergedTags['TAGS']         = $tagsText }
    if (-not [string]::IsNullOrWhiteSpace($licUriText))  { $mergedTags['LICENSEURI']   = $licUriText }
    if (-not [string]::IsNullOrWhiteSpace($projUriText)) { $mergedTags['PROJECTURI']   = $projUriText }
    if (-not [string]::IsNullOrWhiteSpace($notesText))   { $mergedTags['RELEASENOTES'] = $notesText }

    $topBlock = Build-TopScriptInfoBlock -OrderedTags $mergedTags
    $indentedDesc = ((($descText -split '\r?\n') | ForEach-Object { if ([string]::IsNullOrWhiteSpace($_)) { '' } else { "    $_" } }) -join "`r`n").TrimEnd()

    $openTag = '<#' + 'PSScriptInfo'; $closeTag = '#' + '>'; $existingHelpBlock = ''
    foreach ($tok in $header.Comments) {
        $t = $tok.Text
        if ($t.StartsWith('<#') -and (-not $t.StartsWith($openTag, [System.StringComparison]::OrdinalIgnoreCase)) -and $t.EndsWith($closeTag) -and ($t -match '(?m)^\s*\.(SYNOPSIS|DESCRIPTION|PARAMETER|EXAMPLE|INPUTS|OUTPUTS|NOTES|LINK)\b')) {
            $existingHelpBlock = $t; break
        }
    }
    if ([string]::IsNullOrEmpty($existingHelpBlock)) {
        foreach ($tok in $header.Comments) {
            $t = $tok.Text
            if ($t.StartsWith('<#') -and (-not $t.StartsWith($openTag, [System.StringComparison]::OrdinalIgnoreCase)) -and $t.EndsWith($closeTag)) {
                $existingHelpBlock = $t; break
            }
        }
    }

    $otherHeaderComments = New-Object System.Collections.Generic.List[string]
    foreach ($tok in $header.Comments) {
        $t = $tok.Text
        if ($t.StartsWith($openTag, [System.StringComparison]::OrdinalIgnoreCase) -or ($t -eq $existingHelpBlock)) { continue }
        [void]$otherHeaderComments.Add($t.TrimEnd())
    }

    $helpBlock = Update-CommentHelpBlockText -ExistingBlockText $existingHelpBlock -IndentedDescription $indentedDesc
    $bodyCode  = $rawContent.Substring($header.HeaderEndOffset).TrimStart("`r", "`n")
    $headerParts = New-Object System.Collections.Generic.List[string]
    [void]$headerParts.Add($topBlock)
    if ($otherHeaderComments.Count -gt 0) { [void]$headerParts.Add(($otherHeaderComments -join "`r`n`r`n")) }
    [void]$headerParts.Add($helpBlock)

    $final = ($headerParts -join "`r`n`r`n") + "`r`n`r`n" + $bodyCode
    Set-Content -LiteralPath $FilePath -Value ($final.TrimEnd() + "`r`n") -Encoding UTF8
}

function Sync-PubModuleMetadata {
    param([string]$FolderPath)
    if ([string]::IsNullOrWhiteSpace($txtPubDesc.Text)) { throw 'Description cannot be empty.' }
    $modTarget    = Resolve-PubModuleTarget -InputPath $FolderPath -AllowPrompt:$false
    $moduleName   = $modTarget.ModuleName
    $manifestPath = $modTarget.ManifestPath
    $moduleFolder = $modTarget.ModuleFolder
    $psm1Path     = Join-Path $moduleFolder "$moduleName.psm1"
    $manifestParams = @{ Path = $manifestPath; ModuleVersion = $txtPubVersion.Text.Trim(); Author = $txtPubAuthor.Text.Trim(); Description = $txtPubDesc.Text.Trim() }
    if (-not [string]::IsNullOrWhiteSpace($txtPubCompany.Text))   { $manifestParams['CompanyName']  = $txtPubCompany.Text.Trim() }
    if (-not [string]::IsNullOrWhiteSpace($txtPubCopyright.Text)) { $manifestParams['Copyright']    = $txtPubCopyright.Text.Trim() }
    $tagArray = Get-PubParsedTags
    if ($tagArray.Count -gt 0) { $manifestParams['Tags'] = [string[]]$tagArray }
    if (-not [string]::IsNullOrWhiteSpace($txtPubProjUri.Text)) { $manifestParams['ProjectUri']   = $txtPubProjUri.Text.Trim() }
    if (-not [string]::IsNullOrWhiteSpace($txtPubLicUri.Text))  { $manifestParams['LicenseUri']   = $txtPubLicUri.Text.Trim() }
    if (-not [string]::IsNullOrWhiteSpace($txtPubNotes.Text))   { $manifestParams['ReleaseNotes'] = $txtPubNotes.Text.Trim() }

    if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
        Write-PubLog "Updating existing module manifest '$moduleName.psd1'..."
        try {
            $existingData = Import-PowerShellDataFile -Path $manifestPath -ErrorAction Stop
            foreach ($expKey in @('FunctionsToExport', 'CmdletsToExport', 'AliasesToExport', 'VariablesToExport')) {
                if ($existingData.ContainsKey($expKey) -and $null -ne $existingData[$expKey]) { $manifestParams[$expKey] = @($existingData[$expKey]) }
            }
        } catch { }
        Update-ModuleManifest @manifestParams -ErrorAction Stop
    } else {
        Write-PubLog "No '$moduleName.psd1' found. Creating new module manifest..."
        if (Test-Path -LiteralPath $psm1Path -PathType Leaf) {
            $manifestParams['RootModule'] = "$moduleName.psm1"
        }
        else {
            $anyPsm1 = Get-ChildItem -LiteralPath $moduleFolder -Filter '*.psm1' -File -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($null -ne $anyPsm1) { $manifestParams['RootModule'] = $anyPsm1.Name }
            else { Write-PubLog "Warning: '$moduleName.psm1' not found in folder. Ensure RootModule is configured if needed." 'WARN' }
        }
        New-ModuleManifest @manifestParams -ErrorAction Stop
    }
    return $modTarget
}

function Set-PubUiBusyState {
    param([bool]$IsBusy, [bool]$AllowCancel = $false)
    foreach ($ctrl in @($btnPubPublish, $btnPubValidate, $btnPubRepairTls, $btnPubCheckLive, $btnPubBrowse, $btnPubSaveAuthor, $btnPubSaveMeta, $btnPubBumpMajor, $btnPubBumpMinor, $btnPubBumpPatch, $rbPubScript, $rbPubModule)) {
        $ctrl.IsEnabled = -not $IsBusy
    }
    $cmbPubRecent.IsEnabled      = (-not $IsBusy) -and (@($script:Config.PubRecentPackages).Count -gt 0)
    $btnPubClearRecent.IsEnabled = (-not $IsBusy) -and (@($script:Config.PubRecentPackages).Count -gt 0)
    $btnPubCancel.IsEnabled      = $IsBusy -and $AllowCancel
}

# ==============================================================================
# 10. GALLERY DISCOVERY, INSPECT, INSTALL, DOWNLOAD & LOCAL OPERATIONS
# ==============================================================================
function Show-CodeInspectorDialog {
    param([string]$PackageId, [string]$Version, [string]$CodeText)
    $useDark = Resolve-UseDarkMode -Mode $script:Config.ThemeMode

    $inspXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        xmlns:pm="clr-namespace:PSGalSuite;assembly=$themeAsm"
        Title="Code Inspector" Width="940" Height="700" MinWidth="560" MinHeight="420"
        WindowStartupLocation="CenterOwner" FontFamily="Segoe UI" FontSize="13" UseLayoutRounding="True" SnapsToDevicePixels="True">
    <Window.Resources>
        <pm:ThemeManager x:Key="Theme"/>
        <Style TargetType="{x:Type ScrollBar}">
            <Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/><Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="{x:Type ScrollBar}"><Grid Background="Transparent" Margin="1,2"><Track x:Name="PART_Track" IsDirectionReversed="True"><Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="{x:Type Thumb}"><Border Background="{Binding ScrollThumbBrush, Source={StaticResource Theme}}" CornerRadius="4"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb></Track></Grid></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="CPrimaryBtn" TargetType="Button">
            <Setter Property="Background" Value="{Binding AccentBrush, Source={StaticResource Theme}}"/><Setter Property="Foreground" Value="{Binding AccentTextBrush, Source={StaticResource Theme}}"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Padding" Value="15,7"/><Setter Property="Cursor" Value="Hand"/><Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></ControlTemplate></Setter.Value></Setter>
            <Style.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{Binding AccentHoverBrush, Source={StaticResource Theme}}"/></Trigger></Style.Triggers>
        </Style>
        <Style x:Key="CSecondaryBtn" TargetType="Button">
            <Setter Property="Background" Value="{Binding CardBrush, Source={StaticResource Theme}}"/><Setter Property="Foreground" Value="{Binding TextBrush, Source={StaticResource Theme}}"/><Setter Property="BorderBrush" Value="{Binding BorderBrush, Source={StaticResource Theme}}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="Padding" Value="12,6"/><Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></ControlTemplate></Setter.Value></Setter>
            <Style.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{Binding CardHoverBrush, Source={StaticResource Theme}}"/></Trigger></Style.Triggers>
        </Style>
    </Window.Resources>
    <Window.Background><Binding Path="BgBrush" Source="{StaticResource Theme}"/></Window.Background>
    <Window.Foreground><Binding Path="TextBrush" Source="{StaticResource Theme}"/></Window.Foreground>
    <Grid>
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
        <Border Grid.Row="0" Background="{Binding SurfaceBrush, Source={StaticResource Theme}}" BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="0,0,0,1" Padding="14,10">
            <StackPanel Orientation="Horizontal">
                <Button x:Name="btnCopyCode" Content="Copy All Code" Style="{StaticResource CPrimaryBtn}" Width="130" Margin="0,0,10,0"/>
                <Button x:Name="btnSaveCodeAs" Content="Save As .ps1..." Style="{StaticResource CSecondaryBtn}" Width="125"/>
            </StackPanel>
        </Border>
        <TextBox x:Name="txtCode" Grid.Row="1" Margin="14" IsReadOnly="True" AcceptsReturn="True" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                 FontFamily="Consolas" FontSize="12.5" Background="{Binding LogBrush, Source={StaticResource Theme}}" Foreground="{Binding TextBrush, Source={StaticResource Theme}}"
                 BorderBrush="{Binding BorderBrush, Source={StaticResource Theme}}" BorderThickness="1" Padding="12"/>
    </Grid>
</Window>
"@

    [xml]$ixml = $inspXaml
    $dlg = [System.Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader($ixml)))
    $dlg.Owner = $window
    $dlg.Title = "Code Inspector - $PackageId v$Version"
    $dlg.Resources['Theme'].Configure($useDark, $script:IsAdmin)

    $txtCode = $dlg.FindName('txtCode'); $btnCopyCode = $dlg.FindName('btnCopyCode'); $btnSaveCodeAs = $dlg.FindName('btnSaveCodeAs')
    $txtCode.Text = $CodeText

    $dlg.Add_SourceInitialized({
        $ihwnd = (New-Object System.Windows.Interop.WindowInteropHelper($dlg)).Handle
        if ($ihwnd -ne [IntPtr]::Zero) { [PSGalSuite.NativeMethods]::ApplyWindowChromeAttributes($ihwnd, $useDark) }
        $wa = [System.Windows.SystemParameters]::WorkArea
        $dlg.MaxWidth = [Math]::Max(560, $wa.Width - 20); $dlg.MaxHeight = [Math]::Max(420, $wa.Height - 20)
        if ($dlg.Height -gt $dlg.MaxHeight) { $dlg.Height = $dlg.MaxHeight }
        if ($dlg.Width -gt $dlg.MaxWidth)   { $dlg.Width = $dlg.MaxWidth }
    })

    $btnCopyCode.Add_Click({
        [System.Windows.Clipboard]::SetText($txtCode.Text)
        [System.Windows.MessageBox]::Show($dlg, 'Code copied to clipboard.', 'Copied', 'OK', 'Information') | Out-Null
    })
    $btnSaveCodeAs.Add_Click({
        $sfd = New-Object Microsoft.Win32.SaveFileDialog
        $sfd.Filter = 'PowerShell Script (*.ps1)|*.ps1|All Files (*.*)|*.*'; $sfd.FileName = "$PackageId.ps1"
        if ($sfd.ShowDialog($dlg) -eq $true) {
            Set-Content -LiteralPath $sfd.FileName -Value $txtCode.Text -Encoding UTF8
            [System.Windows.MessageBox]::Show($dlg, "Saved to $($sfd.FileName)", 'Saved', 'OK', 'Information') | Out-Null
        }
    })
    [void]$dlg.ShowDialog()
}

function Invoke-InspectPackageCode {
    param([PSCustomObject]$Pkg)
    if ($null -eq $Pkg) { return }
    Set-Status -Message "Downloading package archive to inspect $($Pkg.Id) v$($Pkg.Version)..." -Level 'Info'
    $work = {
        param($id, $ver)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("PSGalInspect_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        $nupkgFile = Join-Path $tmpDir "$id.zip"
        try {
            Invoke-WebRequest -Uri "https://www.powershellgallery.com/api/v2/package/$id/$ver" -OutFile $nupkgFile -UseBasicParsing -ErrorAction Stop
            $extractDir = Join-Path $tmpDir 'extracted'
            [System.IO.Compression.ZipFile]::ExtractToDirectory($nupkgFile, $extractDir)
            $psFiles = @(Get-ChildItem -LiteralPath $extractDir -Recurse -Include '*.ps1', '*.psm1', '*.psd1' -File)
            if ($psFiles.Count -eq 0) { return 'No .ps1, .psm1, or .psd1 files were found inside this package.' }
            $sb = New-Object System.Text.StringBuilder
            foreach ($f in $psFiles) {
                if ($psFiles.Count -gt 1) { [void]$sb.AppendLine("# === FILE: $($f.Name) ===") }
                [void]$sb.AppendLine((Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8))
                [void]$sb.AppendLine('')
            }
            return $sb.ToString()
        }
        finally { if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue } }
    }
    Invoke-AsyncTask -Work $work -ArgumentList @($Pkg.Id, $Pkg.Version) -State @{ Pkg = $Pkg } -OnComplete {
        param($res, $err, $state)
        if ($err) {
            Set-Status -Message "Inspection failed: $err" -Level 'Error'
            [System.Windows.MessageBox]::Show($window, "Could not inspect package code:`n$err", 'Error', 'OK', 'Error') | Out-Null
            return
        }
        Set-Status -Message "Loaded source code for $($state.Pkg.Id) v$($state.Pkg.Version)." -Level 'Success'
        Show-CodeInspectorDialog -PackageId $state.Pkg.Id -Version $state.Pkg.Version -CodeText ($res | Out-String)
    }
}

$script:SelectedGalleryPkgId = ''

function Invoke-InstallPackage {
    param([PSCustomObject]$Pkg)
    if ($null -eq $Pkg) { return }
    $scope = Get-EffectiveScope
    if ([System.Windows.MessageBox]::Show($window, "Install $($Pkg.Type) '$($Pkg.Id)' (v$($Pkg.Version)) to your computer?`n`nTarget Scope: $scope", 'Confirm Installation', 'YesNo', 'Question') -ne 'Yes') { return }

    $wantShortcut = $false
    if ($Pkg.Type -eq 'Script') {
        $scReply = [System.Windows.MessageBox]::Show(
            $window,
            "Would you like to create a Desktop shortcut (.lnk) for '$($Pkg.Id)' once installation finishes?`n`n- Yes: Install the script, then open the Desktop Shortcut Creator`n- No: Just install the script",
            'Create Desktop Shortcut?',
            'YesNo',
            'Question'
        )
        $wantShortcut = ($scReply -eq 'Yes')
    }

    Set-Status -Message "Installing $($Pkg.Type) '$($Pkg.Id)' ($scope)..." -Level 'Info'
    $btnInstallPkg.IsEnabled = $false
    $work = {
        param($id, $type, $targetScope)
        $ConfirmPreference = 'None'; $ProgressPreference = 'SilentlyContinue'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        if (-not (Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' })) {
            Install-PackageProvider -Name NuGet -MinimumVersion '2.8.5.201' -Force -Scope CurrentUser -ErrorAction Stop | Out-Null
        }
        $installedScriptPath = ''
        if ($type -eq 'Script') {
            $p = @{ Name = $id; Scope = $targetScope; Force = $true; ErrorAction = 'Stop' }
            $m = Get-Command Install-Script -ErrorAction SilentlyContinue
            if ($null -ne $m -and $m.Parameters.ContainsKey('AcceptLicense')) { $p['AcceptLicense'] = $true }
            Install-Script @p

            $inst = Get-InstalledScript -Name $id -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($null -ne $inst -and $null -ne $inst.PSObject.Properties['InstalledLocation'] -and -not [string]::IsNullOrWhiteSpace($inst.InstalledLocation)) {
                $cand = Join-Path $inst.InstalledLocation "$id.ps1"
                if (Test-Path -LiteralPath $cand -PathType Leaf) {
                    $installedScriptPath = $cand
                }
            }
            if ([string]::IsNullOrWhiteSpace($installedScriptPath)) {
                $isCore = ($PSVersionTable.PSEdition -eq 'Core')
                $scriptDirs = if ($targetScope -eq 'AllUsers') {
                    if ($isCore) {
                        @((Join-Path $env:ProgramFiles 'PowerShell\Scripts'), (Join-Path $env:ProgramFiles 'WindowsPowerShell\Scripts'))
                    }
                    else {
                        @((Join-Path $env:ProgramFiles 'WindowsPowerShell\Scripts'), (Join-Path $env:ProgramFiles 'PowerShell\Scripts'))
                    }
                }
                else {
                    $docs = [Environment]::GetFolderPath('MyDocuments')
                    if ($isCore) {
                        @((Join-Path $docs 'PowerShell\Scripts'), (Join-Path $docs 'WindowsPowerShell\Scripts'))
                    }
                    else {
                        @((Join-Path $docs 'WindowsPowerShell\Scripts'), (Join-Path $docs 'PowerShell\Scripts'))
                    }
                }
                foreach ($sd in $scriptDirs) {
                    $cand = Join-Path $sd "$id.ps1"
                    if (Test-Path -LiteralPath $cand -PathType Leaf) {
                        $installedScriptPath = $cand
                        break
                    }
                }
            }
        }
        else {
            $p = @{ Name = $id; Scope = $targetScope; Force = $true; AllowClobber = $true; ErrorAction = 'Stop' }
            $m = Get-Command Install-Module -ErrorAction SilentlyContinue
            if ($null -ne $m -and $m.Parameters.ContainsKey('AcceptLicense')) { $p['AcceptLicense'] = $true }
            Install-Module @p
        }
        return [PSCustomObject]@{
            Message             = "Successfully installed $type '$id' ($targetScope)."
            InstalledScriptPath = $installedScriptPath
        }
    }
    Invoke-AsyncTask -Work $work -ArgumentList @($Pkg.Id, $Pkg.Type, $scope) -State @{ Pkg = $Pkg; WantShortcut = $wantShortcut } -OnComplete {
        param($res, $err, $state)
        $btnInstallPkg.IsEnabled = ($null -ne $dgvGallery.SelectedItem)
        if ($err) {
            Set-Status -Message "Install failed: $err" -Level 'Error'
            [System.Windows.MessageBox]::Show($window, "Installation failed:`n$err", 'Install Error', 'OK', 'Error') | Out-Null
        }
        else {
            $resObj = $res | Select-Object -First 1
            $msg = if ($null -ne $resObj -and $null -ne $resObj.PSObject.Properties['Message']) { [string]$resObj.Message } else { ($res | Out-String).Trim() }
            $installedScriptPath = if ($null -ne $resObj -and $null -ne $resObj.PSObject.Properties['InstalledScriptPath']) { [string]$resObj.InstalledScriptPath } else { '' }
            Set-Status -Message $msg -Level 'Success'
            $script:CurrentLocalResults = @()
            if ($script:ActiveMainTab -eq 'MyScripts' -and $script:ActiveMySubTab -eq 'Local') { Invoke-ScanLocalPackages }

            if ($state.WantShortcut) {
                if (-not [string]::IsNullOrWhiteSpace($installedScriptPath) -and (Test-Path -LiteralPath $installedScriptPath -PathType Leaf)) {
                    Show-DesktopShortcutDialog -DefaultScriptPath $installedScriptPath
                }
                else {
                    [System.Windows.MessageBox]::Show($window, "$msg`n`nCould not locate the installed .ps1 file automatically; please browse for it in the Desktop Shortcut Creator.", 'Installation Complete', 'OK', 'Information') | Out-Null
                    Show-DesktopShortcutDialog -DefaultScriptPath ''
                }
            }
            else {
                [System.Windows.MessageBox]::Show($window, $msg, 'Installation Complete', 'OK', 'Information') | Out-Null
            }
        }
    }
}

function Invoke-DownloadPackage {
    param([PSCustomObject]$Pkg, [switch]$ChooseFolder)
    if ($null -eq $Pkg) { return }
    $rawDefault = if ([string]::IsNullOrWhiteSpace($script:Config.DefaultSavePath)) { Join-Path $HOME 'Downloads\PSGallery' } else { [Environment]::ExpandEnvironmentVariables($script:Config.DefaultSavePath.Trim()) }
    $dest = $rawDefault
    $shiftDown = ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Shift) -eq [System.Windows.Input.ModifierKeys]::Shift
    if ($ChooseFolder -or $shiftDown -or [string]::IsNullOrWhiteSpace($dest)) {
        $chosen = Select-FolderPathDialog -Title "Choose destination folder to download $($Pkg.Id)" -InitialPath $dest -Owner $window
        if ([string]::IsNullOrWhiteSpace($chosen)) { return }
        $dest = $chosen
    }

    Set-Status -Message "Downloading $($Pkg.Type) '$($Pkg.Id)' to $dest..." -Level 'Info'
    $btnDownloadPkg.IsEnabled = $false; $btnPubDownload.IsEnabled = $false
    $work = {
        param($id, $type, $saveDir)
        $ConfirmPreference = 'None'; $ProgressPreference = 'SilentlyContinue'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        if (-not (Test-Path -LiteralPath $saveDir)) { New-Item -ItemType Directory -Path $saveDir -Force | Out-Null }
        if (-not (Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' })) {
            Install-PackageProvider -Name NuGet -MinimumVersion '2.8.5.201' -Force -Scope CurrentUser -ErrorAction Stop | Out-Null
        }
        if ($type -eq 'Script') {
            $p = @{ Name = $id; Path = $saveDir; Force = $true; ErrorAction = 'Stop' }
            $m = Get-Command Save-Script -ErrorAction SilentlyContinue
            if ($null -ne $m -and $m.Parameters.ContainsKey('AcceptLicense')) { $p['AcceptLicense'] = $true }
            Save-Script @p
            return (Join-Path $saveDir "$id.ps1")
        }
        else {
            $p = @{ Name = $id; Path = $saveDir; Force = $true; ErrorAction = 'Stop' }
            $m = Get-Command Save-Module -ErrorAction SilentlyContinue
            if ($null -ne $m -and $m.Parameters.ContainsKey('AcceptLicense')) { $p['AcceptLicense'] = $true }
            Save-Module @p
            return (Join-Path $saveDir $id)
        }
    }
    Invoke-AsyncTask -Work $work -ArgumentList @($Pkg.Id, $Pkg.Type, $dest) -State @{ Pkg = $Pkg; Dest = $dest } -OnComplete {
        param($res, $err, $state)
        $btnDownloadPkg.IsEnabled = ($null -ne $dgvGallery.SelectedItem); $btnPubDownload.IsEnabled = $true
        if ($err) {
            Set-Status -Message "Download failed: $err" -Level 'Error'
            [System.Windows.MessageBox]::Show($window, "Download failed:`n$err", 'Download Error', 'OK', 'Error') | Out-Null
        }
        else {
            $savedLoc = ($res | Out-String).Trim()
            Set-Status -Message "Downloaded to $savedLoc" -Level 'Success'
            if ([System.Windows.MessageBox]::Show($window, "Downloaded '$($state.Pkg.Id)' to:`n$savedLoc`n`nOpen folder in File Explorer?", 'Download Complete', 'YesNo', 'Information') -eq 'Yes') {
                Start-Process explorer.exe -ArgumentList "`"$($state.Dest)`""
            }
        }
    }
}

$script:DownloadCountCache = @{}
$script:SearchGeneration   = 0

function Invoke-GallerySearch {
    param([int]$PageIndex = 0)
    $script:CurrentPage = [Math]::Max(0, $PageIndex)
    $script:SearchGeneration++
    $currentGen = $script:SearchGeneration

    $category = [string]$cmbCategory.SelectedItem
    $itemType = [string]$cmbItemType.SelectedItem
    $sortMode = [string]$cmbSort.SelectedItem
    $queryTxt = $txtSearch.Text.Trim()
    $pageSize = [int]$script:Config.PageSize
    $skip     = $script:CurrentPage * $pageSize

    Set-Status -Message "Searching PowerShell Gallery ($category | $itemType | Page $($script:CurrentPage + 1))..." -Level 'Info'
    $btnSearch.IsEnabled = $false; $btnPrevPage.IsEnabled = $false; $btnNextPage.IsEnabled = $false
    $parserCode = $script:ODataParserBlock.ToString()

    $work = {
        param($cat, $type, $sort, $search, $top, $skipCount, $parserScript)
        . ([scriptblock]::Create($parserScript))
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $filters = New-Object System.Collections.Generic.List[string]
        $filters.Add('IsLatestVersion eq true')
        if ($type -eq 'Scripts') { $filters.Add("substringof('PSScript', Tags)") }
        elseif ($type -eq 'Modules') { $filters.Add("not substringof('PSScript', Tags)") }
        if ($cat -and $cat -ne 'All Categories') {
            $safeCat = $cat.ToLowerInvariant().Replace("'", "''")
            $filters.Add("substringof('$safeCat', tolower(Tags))")
        }
        if (-not [string]::IsNullOrWhiteSpace($search)) {
            $safeQ = $search.ToLowerInvariant().Replace("'", "''")
            $filters.Add("(substringof('$safeQ', tolower(Id)) or substringof('$safeQ', tolower(Description)) or substringof('$safeQ', tolower(Tags)))")
        }
        $orderBy = switch ($sort) { 'Recently Updated' { 'Published desc' } 'Name (A-Z)' { 'Id asc' } default { 'DownloadCount desc' } }
        $uri     = "https://www.powershellgallery.com/api/v2/Packages()?`$filter=$([uri]::EscapeDataString($filters -join ' and '))&`$orderby=$([uri]::EscapeDataString($orderBy))&`$top=$top&`$skip=$skipCount"
        $resp    = Invoke-RestMethod -Uri $uri -Method Get -Headers @{ 'Cache-Control' = 'no-cache'; 'Pragma' = 'no-cache' } -TimeoutSec 25 -ErrorAction Stop
        return @(ConvertFrom-GalleryFeed -RawResponse $resp)
    }

    Invoke-AsyncTask -Work $work -ArgumentList @($category, $itemType, $sortMode, $queryTxt, $pageSize, $skip, $parserCode) -State @{ PageSize = $pageSize; Gen = $currentGen; ParserCode = $parserCode } -OnComplete {
        param($res, $err, $state)
        if ($state.Gen -ne $script:SearchGeneration) { return }
        $btnSearch.IsEnabled = $true
        $lblPage.Text = "Page $($script:CurrentPage + 1)"
        $btnPrevPage.IsEnabled = ($script:CurrentPage -gt 0)

        if ($err) {
            Set-Status -Message "Search error: $err" -Level 'Error'
            [System.Windows.MessageBox]::Show($window, "Failed to query PowerShell Gallery:`n$err", 'Gallery Error', 'OK', 'Error') | Out-Null
            return
        }

        $items = @($res | Where-Object { $null -ne $_ })
        $uncachedIds = New-Object System.Collections.Generic.List[string]
        foreach ($item in $items) {
            if ($script:DownloadCountCache.ContainsKey($item.Id)) {
                $cached = $script:DownloadCountCache[$item.Id]
                $item.Downloads        = [long]$cached.TotalDownloads
                $item.VersionDownloads = [long]$cached.LatestVersionDownloads
            }
            else { [void]$uncachedIds.Add($item.Id) }
        }

        $script:CurrentGalleryResults = $items
        $btnNextPage.IsEnabled = ($items.Count -ge $state.PageSize)
        $dgvGallery.ItemsSource = $items
        Set-Status -Message "Found $($items.Count) package(s) on Page $($script:CurrentPage + 1)." -Level 'Success'
        if ($items.Count -gt 0) { $dgvGallery.SelectedIndex = 0; Update-GalleryDetailsPane -Pkg $items[0] }
        else { Update-GalleryDetailsPane -Pkg $null }

        if ($uncachedIds.Count -gt 0) {
            $idBatch = @($uncachedIds)
            $hydrateWork = {
                param($ids, $parserScript)
                . ([scriptblock]::Create($parserScript))
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $out = New-Object System.Collections.Generic.List[object]
                $i = 0
                foreach ($pkgId in $ids) {
                    $stats = Get-AccuratePackageDownloads -PackageId $pkgId
                    if ($null -ne $stats) { $out.Add([PSCustomObject]@{ Id = $pkgId; Stats = $stats }) }
                    $i++; if (($i % 5) -eq 0) { Start-Sleep -Milliseconds 60 }
                }
                return @($out)
            }
            Invoke-AsyncTask -Work $hydrateWork -ArgumentList @($idBatch, $state.ParserCode) -State @{ Gen = $state.Gen } -OnComplete {
                param($hRes, $hErr, $hState)
                if ($hErr -or $null -eq $hRes -or ($hState.Gen -ne $script:SearchGeneration)) { return }
                $byId = @{}
                foreach ($entry in @($hRes | Where-Object { $null -ne $_ })) {
                    if ($null -ne $entry.Stats) { $script:DownloadCountCache[$entry.Id] = $entry.Stats; $byId[$entry.Id] = $entry.Stats }
                }
                foreach ($pkgObj in @($script:CurrentGalleryResults)) {
                    if ($byId.ContainsKey($pkgObj.Id)) {
                        $pkgObj.Downloads        = [long]$byId[$pkgObj.Id].TotalDownloads
                        $pkgObj.VersionDownloads = [long]$byId[$pkgObj.Id].LatestVersionDownloads
                    }
                }
                $dgvGallery.Items.Refresh()
                if (-not [string]::IsNullOrWhiteSpace($script:SelectedGalleryPkgId) -and $byId.ContainsKey($script:SelectedGalleryPkgId)) {
                    $selPkg = $script:CurrentGalleryResults | Where-Object { $_.Id -eq $script:SelectedGalleryPkgId } | Select-Object -First 1
                    if ($null -ne $selPkg) {
                        $verPart = if ($selPkg.VersionDownloads -gt 0) { " (v$($selPkg.Version): $($selPkg.VersionDownloads.ToString('N0')))" } else { '' }
                        $lblDetMeta.Text = "Type: $($selPkg.Type)   |   Author: $($selPkg.Authors)`r`nDownloads: $($selPkg.Downloads.ToString('N0'))$verPart   |   Published: $($selPkg.Published)"
                    }
                }
            }
        }
    }
}

$script:TranslationCache     = @{}
$script:IsShowingTranslation = $false
$script:CurrentDetailsPkg    = $null

function Format-PackageDetailsBody {
    param([Parameter(Mandatory)][PSCustomObject]$Pkg, [string]$DescriptionText = $Pkg.Description, [string]$ReleaseNotesText = $Pkg.ReleaseNotes, [string]$TranslatedBanner = '')
    $body = New-Object System.Text.StringBuilder
    if (-not [string]::IsNullOrWhiteSpace($TranslatedBanner)) { [void]$body.AppendLine("[$TranslatedBanner]`r`n") }
    [void]$body.AppendLine("DESCRIPTION:`r`n$DescriptionText")
    if (-not [string]::IsNullOrWhiteSpace($ReleaseNotesText)) { [void]$body.AppendLine("`r`nRELEASE NOTES:`r`n$ReleaseNotesText") }
    if (-not [string]::IsNullOrWhiteSpace($Pkg.ProjectUrl)) { [void]$body.AppendLine("`r`nPROJECT URL: $($Pkg.ProjectUrl)") }
    if (-not [string]::IsNullOrWhiteSpace($Pkg.Tags)) { [void]$body.AppendLine("`r`nTAGS:`r`n$($Pkg.Tags)") }
    return $body.ToString()
}

function Get-SelectedTargetLangCode {
    $sel = [string]$cmbTargetLang.SelectedItem
    if ($sel -match '\(([a-zA-Z\-]+)\)$') { return $Matches[1] }
    return 'en'
}

function Get-ValidHttpUrl {
    param([string]$Url)
    if ([string]::IsNullOrWhiteSpace($Url)) { return $null }
    $trimmed = $Url.Trim()
    $uri = $null
    if ([uri]::TryCreate($trimmed, [System.UriKind]::Absolute, [ref]$uri)) {
        if ($uri.Scheme -in @('http', 'https')) {
            return $uri.AbsoluteUri
        }
    }
    return $null
}

function Update-GalleryDetailsPane {
    param([PSCustomObject]$Pkg)
    $script:CurrentDetailsPkg = $Pkg; $script:IsShowingTranslation = $false; $btnTranslate.Content = 'Translate'
    if ($null -eq $Pkg) {
        $script:SelectedGalleryPkgId = ''; $lblDetTitle.Text = 'No package selected'; $lblDetMeta.Text = ''; $txtDetBody.Text = ''
        $runDetProjectUrl.Text = ''; $lblDetProjectLinkWrap.Visibility = [System.Windows.Visibility]::Collapsed
        $btnOpenProjectUrl.IsEnabled = $false; $btnOpenProjectUrl.Tag = $null
        foreach ($b in @($btnInstallPkg, $btnDownloadPkg, $btnViewCode, $btnTranslate, $cmbTargetLang)) { $b.IsEnabled = $false }
        return
    }
    $script:SelectedGalleryPkgId = $Pkg.Id
    $isCached = $script:DownloadCountCache.ContainsKey($Pkg.Id)
    if ($isCached) {
        $cached = $script:DownloadCountCache[$Pkg.Id]
        $Pkg.Downloads = [long]$cached.TotalDownloads; $Pkg.VersionDownloads = [long]$cached.LatestVersionDownloads
    }
    $lblDetTitle.Text = "$($Pkg.Id)  (v$($Pkg.Version))"
    if ($isCached) {
        $verPart = if ($Pkg.VersionDownloads -gt 0) { " (v$($Pkg.Version): $($Pkg.VersionDownloads.ToString('N0')))" } else { '' }
        $lblDetMeta.Text = "Type: $($Pkg.Type)   |   Author: $($Pkg.Authors)`r`nDownloads: $($Pkg.Downloads.ToString('N0'))$verPart   |   Published: $($Pkg.Published)"
    }
    else {
        $lblDetMeta.Text = "Type: $($Pkg.Type)   |   Author: $($Pkg.Authors)`r`nDownloads: $($Pkg.Downloads.ToString('N0')) (loading exact...)   |   Published: $($Pkg.Published)"
    }

    $validProjUrl = Get-ValidHttpUrl -Url $Pkg.ProjectUrl
    if ($validProjUrl) {
        $runDetProjectUrl.Text = $validProjUrl
        $lnkDetProjectUrl.ToolTip = "Open $validProjUrl"
        $lblDetProjectLinkWrap.Visibility = [System.Windows.Visibility]::Visible
        $btnOpenProjectUrl.IsEnabled = $true
        $btnOpenProjectUrl.Tag = $validProjUrl
        $btnOpenProjectUrl.ToolTip = "Open Project Site: $validProjUrl"
    }
    else {
        $runDetProjectUrl.Text = ''
        $lblDetProjectLinkWrap.Visibility = [System.Windows.Visibility]::Collapsed
        $btnOpenProjectUrl.IsEnabled = $false
        $btnOpenProjectUrl.Tag = $null
        $btnOpenProjectUrl.ToolTip = 'No Project Site URL listed for this package'
    }

    $txtDetBody.Text = Format-PackageDetailsBody -Pkg $Pkg
    foreach ($b in @($btnInstallPkg, $btnDownloadPkg, $btnViewCode, $btnTranslate, $cmbTargetLang)) { $b.IsEnabled = $true }
    if ($isCached) { return }

    $parserCode = $script:ODataParserBlock.ToString()
    $work = {
        param($pkgId, $parserScript)
        . ([scriptblock]::Create($parserScript))
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        return (Get-AccuratePackageDownloads -PackageId $pkgId)
    }
    Invoke-AsyncTask -Work $work -ArgumentList @($Pkg.Id, $parserCode) -State @{ Pkg = $Pkg } -OnComplete {
        param($res, $err, $state)
        if ($err -or $null -eq $res) { return }
        $stats = $res | Select-Object -First 1
        if ($null -eq $stats) { return }
        $script:DownloadCountCache[$state.Pkg.Id] = $stats
        $state.Pkg.Downloads = [long]$stats.TotalDownloads; $state.Pkg.VersionDownloads = [long]$stats.LatestVersionDownloads
        $dgvGallery.Items.Refresh()
        if ($script:SelectedGalleryPkgId -eq $state.Pkg.Id) {
            $verPart = if ($state.Pkg.VersionDownloads -gt 0) { " (v$($state.Pkg.Version): $($state.Pkg.VersionDownloads.ToString('N0')))" } else { '' }
            $lblDetMeta.Text = "Type: $($state.Pkg.Type)   |   Author: $($state.Pkg.Authors)`r`nDownloads: $($state.Pkg.Downloads.ToString('N0'))$verPart   |   Published: $($state.Pkg.Published)"
        }
    }
}

function Invoke-TranslatePackageDetails {
    param([switch]$ForceTranslate)
    $pkg = $script:CurrentDetailsPkg
    if ($null -eq $pkg) { return }
    if ($script:IsShowingTranslation -and (-not $ForceTranslate)) {
        $script:IsShowingTranslation = $false; $btnTranslate.Content = 'Translate'
        $txtDetBody.Text = Format-PackageDetailsBody -Pkg $pkg
        Set-Status -Message "Showing original description for '$($pkg.Id)'." -Level 'Info'
        return
    }
    $langCode = Get-SelectedTargetLangCode; $langLabel = [string]$cmbTargetLang.SelectedItem
    $cacheKey = "$($pkg.Id)|$($pkg.Version)|$langCode"
    if ($script:TranslationCache.ContainsKey($cacheKey)) {
        $entry = $script:TranslationCache[$cacheKey]
        $script:IsShowingTranslation = $true; $btnTranslate.Content = 'Show Original'
        $txtDetBody.Text = Format-PackageDetailsBody -Pkg $pkg -DescriptionText $entry.Description -ReleaseNotesText $entry.ReleaseNotes -TranslatedBanner "Translated to $langLabel"
        Set-Status -Message "Translated '$($pkg.Id)' to $langLabel (cached)." -Level 'Success'
        return
    }
    Set-Status -Message "Translating '$($pkg.Id)' to $langLabel..." -Level 'Info'
    $btnTranslate.IsEnabled = $false

    $work = {
        param($descText, $notesText, $targetLang)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

        function ConvertTo-TranslatedBlock {
            param([string]$InputText, [string]$Lang)
            if ([string]::IsNullOrWhiteSpace($InputText)) { return '' }

            # Consolidate lines into larger chunks (~1500 chars) to cut request count drastically
            # while staying safely under URL length limits after URI encoding.
            $chunks = New-Object System.Collections.Generic.List[string]
            $currentChunk = New-Object System.Text.StringBuilder

            foreach ($line in ($InputText -split "`r?`n")) {
                if (($currentChunk.Length -gt 0) -and (($currentChunk.Length + $line.Length + 2) -gt 1500)) {
                    $chunks.Add($currentChunk.ToString().TrimEnd("`r", "`n"))
                    [void]$currentChunk.Clear()
                }
                if ($line.Length -gt 1500) {
                    $remaining = $line
                    while ($remaining.Length -gt 1500) {
                        $splitAt = $remaining.LastIndexOf(' ', 1500)
                        if ($splitAt -lt 200) { $splitAt = 1500 }
                        $chunks.Add($remaining.Substring(0, $splitAt))
                        $remaining = $remaining.Substring($splitAt).TrimStart()
                    }
                    if ($remaining.Length -gt 0) {
                        [void]$currentChunk.AppendLine($remaining)
                    }
                }
                else {
                    [void]$currentChunk.AppendLine($line)
                }
            }
            if ($currentChunk.Length -gt 0) {
                $chunks.Add($currentChunk.ToString().TrimEnd("`r", "`n"))
            }

            $headers = @{
                'User-Agent'      = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
                'Accept'          = '*/*'
                'Accept-Language' = 'en-US,en;q=0.9'
                'Referer'         = 'https://translate.google.com/'
            }

            $outParts = New-Object System.Collections.Generic.List[string]
            for ($i = 0; $i -lt $chunks.Count; $i++) {
                $chunk = $chunks[$i]
                if ([string]::IsNullOrWhiteSpace($chunk)) {
                    $outParts.Add('')
                    continue
                }
                $uri = "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=$Lang&dt=t&q=$([uri]::EscapeDataString($chunk))"
                try {
                    $resp = Invoke-RestMethod -Uri $uri -Method Get -Headers $headers -TimeoutSec 15 -ErrorAction Stop
                    if ($resp -is [string] -and $resp -match '(?i)<html|<!DOCTYPE|unusual traffic|sorry/index') {
                        throw 'Google Translate blocked the request (bot/CAPTCHA check). Please wait a while and try again.'
                    }
                    $lb = New-Object System.Text.StringBuilder
                    if ($null -ne $resp -and $resp.Count -gt 0 -and $null -ne $resp[0]) {
                        foreach ($seg in $resp[0]) {
                            if ($null -ne $seg -and $seg.Count -gt 0 -and $null -ne $seg[0]) {
                                [void]$lb.Append([string]$seg[0])
                            }
                        }
                    }
                    $outParts.Add($lb.ToString())
                    if ($i -lt ($chunks.Count - 1)) {
                        Start-Sleep -Milliseconds (Get-Random -Minimum 350 -Maximum 750)
                    }
                }
                catch {
                    $errText = $_.Exception.Message
                    if ($errText -match '(?i)429|Too Many Requests|403|Forbidden|unusual traffic|CAPTCHA|bot') {
                        throw 'Google Translate rate limit or bot check triggered. Wait a few minutes and try again.'
                    }
                    throw "Translation request failed: $errText"
                }
            }
            return ($outParts -join "`r`n")
        }

        return [PSCustomObject]@{
            Description  = (ConvertTo-TranslatedBlock -InputText $descText  -Lang $targetLang)
            ReleaseNotes = (ConvertTo-TranslatedBlock -InputText $notesText -Lang $targetLang)
        }
    }

    Invoke-AsyncTask -Work $work -ArgumentList @($pkg.Description, $pkg.ReleaseNotes, $langCode) -State @{ Pkg = $pkg; CacheKey = $cacheKey; LangLabel = $langLabel } -OnComplete {
        param($res, $err, $st)
        $btnTranslate.IsEnabled = ($null -ne $script:CurrentDetailsPkg)
        if ($err -or $null -eq $res) {
            $cleanedErr = if ($err) { ($err -replace '<[^>]+>', ' ').Trim() } else { 'Unknown translation error.' }
            if ($cleanedErr.Length -gt 350) { $cleanedErr = $cleanedErr.Substring(0, 350) + '...' }
            Set-Status -Message "Translation failed: $cleanedErr" -Level 'Error'
            [System.Windows.MessageBox]::Show($window, "Could not translate package details:`n`n$cleanedErr", 'Translation Error', 'OK', 'Warning') | Out-Null
            return
        }
        $translated = $res | Select-Object -First 1
        if ($null -eq $translated) { return }
        $script:TranslationCache[$st.CacheKey] = $translated
        if ($script:SelectedGalleryPkgId -eq $st.Pkg.Id) {
            $script:IsShowingTranslation = $true; $btnTranslate.Content = 'Show Original'
            $txtDetBody.Text = Format-PackageDetailsBody -Pkg $st.Pkg -DescriptionText $translated.Description -ReleaseNotesText $translated.ReleaseNotes -TranslatedBanner "Translated to $($st.LangLabel)"
            Set-Status -Message "Translated '$($st.Pkg.Id)' to $($st.LangLabel)." -Level 'Success'
        }
    }
}

function Invoke-LoadPublishedPackages {
    $user = $txtPubUser.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($user)) {
        [System.Windows.MessageBox]::Show($window, 'Enter your PowerShell Gallery username first (or save it in Settings).', 'Username Required', 'OK', 'Information') | Out-Null
        return
    }
    Set-Status -Message "Loading published PowerShell Gallery packages and live download counts for '$user'..." -Level 'Info'
    $btnRefreshPub.IsEnabled = $false
    $parserCode = $script:ODataParserBlock.ToString()

    $work = {
        param($ownerName, $parserScript)
        . ([scriptblock]::Create($parserScript))
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $safeUser = $ownerName.ToLowerInvariant().Replace("'", "''"); $pattern = [regex]::Escape($ownerName); $byId = @{}
        $uri = "https://www.powershellgallery.com/api/v2/Packages()?`$filter=$([uri]::EscapeDataString("IsLatestVersion eq true and substringof('$safeUser', tolower(Authors))"))&`$orderby=$([uri]::EscapeDataString('DownloadCount desc'))&`$top=100"
        $resp = Invoke-RestMethod -Uri $uri -Method Get -TimeoutSec 25 -ErrorAction Stop
        foreach ($pkg in @(ConvertFrom-GalleryFeed -RawResponse $resp)) { if ($null -ne $pkg -and -not [string]::IsNullOrWhiteSpace($pkg.Id)) { $byId[$pkg.Id] = $pkg } }
        try {
            $searchUri = "https://www.powershellgallery.com/api/v2/Search()?`$filter=IsLatestVersion&searchTerm=$([uri]::EscapeDataString("'$safeUser'"))&targetFramework=''&includePrerelease=false&`$top=100"
            foreach ($pkg in @(ConvertFrom-GalleryFeed -RawResponse (Invoke-RestMethod -Uri $searchUri -Method Get -TimeoutSec 25 -ErrorAction Stop))) {
                if ($null -ne $pkg -and -not $byId.ContainsKey($pkg.Id) -and (($pkg.Owners -match $pattern) -or ($pkg.Authors -match $pattern))) { $byId[$pkg.Id] = $pkg }
            }
        } catch { }
        foreach ($pkg in @($byId.Values)) {
            $exactStats = Get-AccuratePackageDownloads -PackageId $pkg.Id
            if ($null -ne $exactStats -and $exactStats.TotalDownloads -gt 0) {
                $pkg.Downloads = [long]$exactStats.TotalDownloads; $pkg.VersionDownloads = [long]$exactStats.LatestVersionDownloads
            }
        }
        return @($byId.Values | Sort-Object Downloads -Descending)
    }

    Invoke-AsyncTask -Work $work -ArgumentList @($user, $parserCode) -State @{ User = $user } -OnComplete {
        param($res, $err, $state)
        $btnRefreshPub.IsEnabled = $true
        if ($err) {
            Set-Status -Message "Failed to load published packages: $err" -Level 'Error'
            [System.Windows.MessageBox]::Show($window, "Could not retrieve published packages:`n$err", 'Error', 'OK', 'Error') | Out-Null
            return
        }
        $items = @($res | Where-Object { $null -ne $_ })
        $script:CurrentPublishedResults = $items
        $dgvPublished.ItemsSource = $items
        $totalDl = [long]0; foreach ($item in $items) { $totalDl += [long]$item.Downloads }
        Set-Status -Message "Loaded $($items.Count) published package(s) for '$($state.User)' (Total Downloads: $($totalDl.ToString('N0')))." -Level 'Success'
    }
}

function Get-PSPackageEditionFromPath {
    param([string]$Path, [string]$DefaultEdition = $(if ($PSVersionTable.PSEdition -eq 'Core') { 'PS 7.x' } else { 'PS 5.1' }))
    if ($Path -match '(^|\\)WindowsPowerShell(\\Scripts|\\Modules|$)') { return 'PS 5.1' }
    if ($Path -match '(^|\\)PowerShell(\\Scripts|\\Modules|$)') { return 'PS 7.x' }
    return $DefaultEdition
}

function Get-TargetHostExecutableForEdition {
    param([Parameter(Mandatory)][string]$Edition)
    if ($Edition -eq 'PS 5.1') { return (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') }
    $pwshInfo = Get-Pwsh7Info
    if ($null -ne $pwshInfo -and -not [string]::IsNullOrWhiteSpace($pwshInfo.ExePath)) { return $pwshInfo.ExePath }
    return $null
}

function Invoke-ScanLocalPackages {
    Set-Status -Message 'Scanning locally installed PowerShell scripts and modules...' -Level 'Info'
    $btnScanLocal.IsEnabled = $false

    $work = {
        $ErrorActionPreference = 'SilentlyContinue'
        Import-Module PowerShellGet -Force -ErrorAction SilentlyContinue
        $currentEd = if ($PSVersionTable.PSEdition -eq 'Core') { 'PS 7.x' } else { 'PS 5.1' }
        function Get-EditionFromLoc {
            param([string]$Loc)
            if ($Loc -match '(^|\\)WindowsPowerShell(\\Scripts|\\Modules|$)') { return 'PS 5.1' }
            if ($Loc -match '(^|\\)PowerShell(\\Scripts|\\Modules|$)') { return 'PS 7.x' }
            return $currentEd
        }
        $results = New-Object System.Collections.Generic.List[object]; $seen = @{}

        if (Get-Command Get-InstalledScript -ErrorAction SilentlyContinue) {
            foreach ($s in @(Get-InstalledScript -ErrorAction SilentlyContinue)) {
                if ($null -eq $s -or [string]::IsNullOrWhiteSpace($s.Name)) { continue }
                $scope = if ($s.InstalledLocation -like "$env:ProgramFiles*") { 'AllUsers' } else { 'CurrentUser' }
                $edition = Get-EditionFromLoc -Loc $s.InstalledLocation
                $key = "Script|$edition|$($s.Name.ToLowerInvariant())|$scope"
                if (-not $seen.ContainsKey($key)) {
                    $seen[$key] = $true
                    $results.Add([PSCustomObject]@{ Name = $s.Name; Type = 'Script'; Edition = $edition; InstalledVersion = [string]$s.Version; LatestVersion = ''; Status = 'Installed'; Scope = $scope; Location = $s.InstalledLocation })
                }
            }
        }
        foreach ($root in @(
            @{ Path = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell\Scripts'); Scope = 'CurrentUser'; Edition = 'PS 5.1' },
            @{ Path = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Scripts');        Scope = 'CurrentUser'; Edition = 'PS 7.x' },
            @{ Path = (Join-Path $env:ProgramFiles 'WindowsPowerShell\Scripts');                             Scope = 'AllUsers';    Edition = 'PS 5.1' },
            @{ Path = (Join-Path $env:ProgramFiles 'PowerShell\Scripts');                                    Scope = 'AllUsers';    Edition = 'PS 7.x' }
        )) {
            $infoDir = Join-Path $root.Path 'InstalledScriptInfos'
            if (Test-Path -LiteralPath $infoDir -PathType Container) {
                foreach ($xmlFile in @(Get-ChildItem -LiteralPath $infoDir -Filter '*_InstalledScriptInfo.xml' -File -ErrorAction SilentlyContinue)) {
                    try {
                        $infoObj = Import-Clixml -LiteralPath $xmlFile.FullName -ErrorAction Stop
                        $sName = [string]$infoObj.Name; $sVer = [string]$infoObj.Version
                        $sLoc = if ($infoObj.InstalledLocation) { [string]$infoObj.InstalledLocation } else { $root.Path }
                        if ([string]::IsNullOrWhiteSpace($sName)) { continue }
                        $key = "Script|$($root.Edition)|$($sName.ToLowerInvariant())|$($root.Scope)"
                        if (-not $seen.ContainsKey($key) -and (Test-Path -LiteralPath (Join-Path $sLoc "$sName.ps1") -PathType Leaf)) {
                            $seen[$key] = $true
                            $results.Add([PSCustomObject]@{ Name = $sName; Type = 'Script'; Edition = $root.Edition; InstalledVersion = $sVer; LatestVersion = ''; Status = 'Installed'; Scope = $root.Scope; Location = $sLoc })
                        }
                    } catch { }
                }
            }
        }
        if (Get-Command Get-InstalledModule -ErrorAction SilentlyContinue) {
            foreach ($m in @(Get-InstalledModule -ErrorAction SilentlyContinue)) {
                if ($null -eq $m -or [string]::IsNullOrWhiteSpace($m.Name)) { continue }
                $scope = if ($m.InstalledLocation -like "$env:ProgramFiles*") { 'AllUsers' } else { 'CurrentUser' }
                $edition = Get-EditionFromLoc -Loc $m.InstalledLocation
                $key = "Module|$edition|$($m.Name.ToLowerInvariant())|$scope"
                if (-not $seen.ContainsKey($key)) {
                    $seen[$key] = $true
                    $results.Add([PSCustomObject]@{ Name = $m.Name; Type = 'Module'; Edition = $edition; InstalledVersion = [string]$m.Version; LatestVersion = ''; Status = 'Installed'; Scope = $scope; Location = $m.InstalledLocation })
                }
            }
        }
        return @($results | Sort-Object Type, Name, Edition)
    }

    Invoke-AsyncTask -Work $work -OnComplete {
        param($res, $err, $state)
        $btnScanLocal.IsEnabled = $true
        $items = @($res | Where-Object { $null -ne $_ })
        $script:CurrentLocalResults = $items
        $dgvLocal.ItemsSource = $items
        Set-Status -Message "Found $($items.Count) installed PowerShellGet script(s)/module(s) on this PC." -Level 'Success'
    }
}

function Invoke-LocalCreateShortcut {
    $item = $dgvLocal.SelectedItem
    if ($null -eq $item) {
        [System.Windows.MessageBox]::Show($window, 'Select an installed script from the list first.', 'No Item Selected', 'OK', 'Information') | Out-Null
        return
    }
    if ($item.Type -eq 'Script') {
        $targetFile = Join-Path $item.Location "$($item.Name).ps1"
        if (Test-Path -LiteralPath $targetFile -PathType Leaf) { Show-DesktopShortcutDialog -DefaultScriptPath $targetFile }
        else { [System.Windows.MessageBox]::Show($window, "Could not locate the installed script file at:`n$targetFile", 'Script File Not Found', 'OK', 'Warning') | Out-Null }
    }
    else {
        if ([System.Windows.MessageBox]::Show($window, "'$($item.Name)' is an installed Module rather than a standalone .ps1 script.`n`nOpen the Desktop Shortcut Creator anyway to browse for a .ps1 script?", 'Module Selected', 'YesNo', 'Information') -eq 'Yes') {
            Show-DesktopShortcutDialog -DefaultScriptPath ''
        }
    }
}

# ==============================================================================
# 11. EVENT HANDLERS (THEME, NAVIGATION, GALLERY, LOCAL, PUBLISHER, SETTINGS)
# ==============================================================================
$rbNavDiscover.Add_Checked({ Switch-MainTab 'Discover' })
$rbNavMyScripts.Add_Checked({
    Switch-MainTab 'MyScripts'
    if ($script:ActiveMySubTab -eq 'Published' -and $script:CurrentPublishedResults.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($txtPubUser.Text)) {
        Invoke-LoadPublishedPackages
    }
    elseif ($script:ActiveMySubTab -eq 'Local') { Invoke-ScanLocalPackages }
})
$rbNavPublish.Add_Checked({ Switch-MainTab 'Publish' })
$rbNavSettings.Add_Checked({ Switch-MainTab 'Settings' })

$rbSubPublished.Add_Checked({
    Switch-MySubTab 'Published'
    if ($script:CurrentPublishedResults.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($txtPubUser.Text)) { Invoke-LoadPublishedPackages }
})
$rbSubLocal.Add_Checked({
    Switch-MySubTab 'Local'
    Invoke-ScanLocalPackages
})

$rbThemeAuto.Add_Checked({ if (-not $script:IsInitializing) { $script:Config.ThemeMode = 'Auto'; Save-AppConfig; Apply-Theme } })
$rbThemeDark.Add_Checked({ if (-not $script:IsInitializing) { $script:Config.ThemeMode = 'Dark'; Save-AppConfig; Apply-Theme } })
$rbThemeLight.Add_Checked({ if (-not $script:IsInitializing) { $script:Config.ThemeMode = 'Light'; Save-AppConfig; Apply-Theme } })

$prefChangedHandler = [Microsoft.Win32.UserPreferenceChangedEventHandler]{
    param($s, $e)
    if ($script:Config.ThemeMode -eq 'Auto' -and $window.IsLoaded) {
        $window.Dispatcher.Invoke([Action]{ Apply-Theme })
    }
}
[Microsoft.Win32.SystemEvents]::add_UserPreferenceChanged($prefChangedHandler)

$btnShortcutDlgTop.Add_Click({ Show-DesktopShortcutDialog -DefaultScriptPath $PSCommandPath })
$btnOpenShortcutTool.Add_Click({ Show-DesktopShortcutDialog -DefaultScriptPath $PSCommandPath })
$btnOpenApiKeysPage.Add_Click({ Start-Process 'https://www.powershellgallery.com/account/apikeys' })

$btnElevateNow.Add_Click({
    try {
        if ($script:IsCompiledExe) {
            $exeArgs = if ($script:ShowConsole) { @('-NoElevate', '-ShowConsole') } else { '-NoElevate' }
            Start-Process -FilePath $script:SelfExe -ArgumentList $exeArgs -Verb RunAs -ErrorAction Stop
            $window.Close()
        }
        else {
            $hostExe    = Get-PowerShellHostPath
            $scriptFile = $PSCommandPath
            if ($scriptFile -and (Test-Path -LiteralPath $scriptFile -PathType Leaf)) {
                $argString = (New-PowerShellRelaunchArgs -ScriptFile $scriptFile) -join ' '
                $startParams = @{
                    FilePath     = $hostExe
                    ArgumentList = $argString
                    Verb         = 'RunAs'
                    ErrorAction  = 'Stop'
                }
                if (-not $script:ShowConsole) {
                    $startParams['WindowStyle'] = 'Hidden'
                }
                Start-Process @startParams
                $window.Close()
            }
            else {
                Set-Status -Message 'Unable to determine script path for elevation.' -Level 'Error'
            }
        }
    }
    catch {
        $ex = $_.Exception
        if (($ex -is [System.ComponentModel.Win32Exception] -and $ex.NativeErrorCode -eq 1223) -or
            ($ex.InnerException -is [System.ComponentModel.Win32Exception] -and $ex.InnerException.NativeErrorCode -eq 1223) -or
            ($ex.Message -match 'canceled by the user|cancelled by the user')) {
            Set-Status -Message 'UAC elevation cancelled; remaining in Standard mode.' -Level 'Error'
        }
        else {
            Set-Status -Message "Elevation failed: $($ex.Message)" -Level 'Error'
        }
    }
})

# Discover Events
$btnSearch.Add_Click({ Invoke-GallerySearch -PageIndex 0 })
$cmbCategory.Add_SelectionChanged({ if ($window.IsLoaded -and -not $script:SuppressEvents) { Invoke-GallerySearch -PageIndex 0 } })
$cmbItemType.Add_SelectionChanged({ if ($window.IsLoaded -and -not $script:SuppressEvents) { Invoke-GallerySearch -PageIndex 0 } })
$cmbSort.Add_SelectionChanged({ if ($window.IsLoaded -and -not $script:SuppressEvents) { Invoke-GallerySearch -PageIndex 0 } })
$txtSearch.Add_KeyDown({ param($s, $e) if ($e.Key -eq [System.Windows.Input.Key]::Enter) { $e.Handled = $true; Invoke-GallerySearch -PageIndex 0 } })
$btnPrevPage.Add_Click({ Invoke-GallerySearch -PageIndex ($script:CurrentPage - 1) })
$btnNextPage.Add_Click({ Invoke-GallerySearch -PageIndex ($script:CurrentPage + 1) })
$dgvGallery.Add_SelectionChanged({ if ($null -ne $dgvGallery.SelectedItem) { Update-GalleryDetailsPane -Pkg $dgvGallery.SelectedItem } })
$btnInstallPkg.Add_Click({ if ($null -ne $dgvGallery.SelectedItem) { Invoke-InstallPackage -Pkg $dgvGallery.SelectedItem } })
$btnDownloadPkg.Add_Click({ if ($null -ne $dgvGallery.SelectedItem) { Invoke-DownloadPackage -Pkg $dgvGallery.SelectedItem } })
$btnViewCode.Add_Click({ if ($null -ne $dgvGallery.SelectedItem) { Invoke-InspectPackageCode -Pkg $dgvGallery.SelectedItem } })

$openProjectSite = {
    $pkg = $script:CurrentDetailsPkg
    $url = if ($null -ne $btnOpenProjectUrl.Tag) { [string]$btnOpenProjectUrl.Tag } elseif ($null -ne $pkg) { Get-ValidHttpUrl -Url $pkg.ProjectUrl } else { $null }
    if ([string]::IsNullOrWhiteSpace($url)) {
        Set-Status -Message 'This package does not list a valid Project Site URL.' -Level 'Info'
        return
    }
    try {
        Start-Process $url
        Set-Status -Message "Opened Project Site: $url" -Level 'Info'
    }
    catch {
        Set-Status -Message "Could not open Project Site: $($_.Exception.Message)" -Level 'Error'
        [System.Windows.MessageBox]::Show($window, "Could not open Project Site URL:`n$($_.Exception.Message)", 'Open URL Error', 'OK', 'Error') | Out-Null
    }
}
$btnOpenProjectUrl.Add_Click($openProjectSite)
$lnkDetProjectUrl.Add_Click($openProjectSite)

$btnTranslate.Add_Click({ Invoke-TranslatePackageDetails })
$cmbTargetLang.Add_SelectionChanged({ if ($script:IsShowingTranslation -and ($null -ne $script:CurrentDetailsPkg)) { Invoke-TranslatePackageDetails -ForceTranslate } })

# My Gallery & Local Events
$btnRefreshPub.Add_Click({ Invoke-LoadPublishedPackages })
$txtPubUser.Add_KeyDown({ param($s, $e) if ($e.Key -eq [System.Windows.Input.Key]::Enter) { $e.Handled = $true; Invoke-LoadPublishedPackages } })
$btnPubDownload.Add_Click({ if ($null -ne $dgvPublished.SelectedItem) { Invoke-DownloadPackage -Pkg $dgvPublished.SelectedItem } })
$btnPubInspect.Add_Click({ if ($null -ne $dgvPublished.SelectedItem) { Invoke-InspectPackageCode -Pkg $dgvPublished.SelectedItem } })
$btnPubOpenWeb.Add_Click({ if ($null -ne $dgvPublished.SelectedItem) { Start-Process $dgvPublished.SelectedItem.GalleryDetailsUrl } })

$btnPubUnlist.Add_Click({
    $pkg = $dgvPublished.SelectedItem
    if ($null -eq $pkg) { return }
    $apiKey = Get-ProtectedApiKey
    if ([string]::IsNullOrWhiteSpace($apiKey)) {
        [System.Windows.MessageBox]::Show($window, 'No DPAPI-encrypted API key found. Please add and save your API key in Settings first.', 'API Key Missing', 'OK', 'Warning') | Out-Null
        Switch-MainTab 'Settings'; return
    }
    if ([System.Windows.MessageBox]::Show($window, "Unlist $($pkg.Type) '$($pkg.Id)' v$($pkg.Version) on PowerShell Gallery?", 'Confirm Unlist', 'YesNo', 'Warning') -ne 'Yes') { return }
    Set-Status -Message "Unlisting $($pkg.Id) v$($pkg.Version)..." -Level 'Info'
    $work = {
        param($id, $ver, $key)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-RestMethod -Uri "https://www.powershellgallery.com/api/v2/package/$id/$ver" -Method Delete -Headers @{ 'X-NuGet-ApiKey' = $key } -TimeoutSec 25 -ErrorAction Stop
        return "Successfully unlisted $id v$ver."
    }
    Invoke-AsyncTask -Work $work -ArgumentList @($pkg.Id, $pkg.Version, $apiKey) -State @{ PkgId = $pkg.Id; Ver = $pkg.Version } -OnComplete {
        param($res, $err, $state)
        if ($err) {
            Set-Status -Message "Unlist failed: $err" -Level 'Error'
            if ($err -match '403|Forbidden|invalid, has expire|does not have permission|not authorized') {
                $detailMsg = "Failed to unlist '$($state.PkgId)' v$($state.Ver):`n$err`n`nCommon Causes:`n1. API key lacks 'Unlist packages' scope.`n2. Glob Pattern excludes this package or key expired.`n`nOpen PowerShellGallery.com API Keys page now?"
                if ([System.Windows.MessageBox]::Show($window, $detailMsg, 'API Key Permission Error (403)', 'YesNo', 'Warning') -eq 'Yes') {
                    Start-Process 'https://www.powershellgallery.com/account/apikeys'
                }
            }
            else { [System.Windows.MessageBox]::Show($window, "Failed to unlist:`n$err", 'API Error', 'OK', 'Error') | Out-Null }
        }
        else { Set-Status -Message ($res | Out-String).Trim() -Level 'Success'; Invoke-LoadPublishedPackages }
    }
})

$btnScanLocal.Add_Click({ Invoke-ScanLocalPackages })
$btnCheckUpdates.Add_Click({
    if ($script:CurrentLocalResults.Count -eq 0) { return }
    Set-Status -Message 'Checking PowerShell Gallery for updates...' -Level 'Info'
    $btnCheckUpdates.IsEnabled = $false
    $snapshot = @($script:CurrentLocalResults)

    $work = {
        param($localItems, $unused)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $headers = @{ 'Cache-Control' = 'no-cache'; 'Pragma' = 'no-cache' }

        function Get-GalleryXmlField {
            param([System.Xml.XmlElement]$Root, [string]$LocalName)
            if ($null -eq $Root) { return '' }
            $nodes = $Root.GetElementsByTagName($LocalName, '*')
            if ($nodes.Count -gt 0) {
                $n = $nodes[0]
                if ($n.GetAttribute('null', 'http://schemas.microsoft.com/ado/2007/08/dataservices/metadata') -eq 'true') {
                    return ''
                }
                return [string]$n.InnerText
            }
            return ''
        }

        function Get-GalleryEntriesFromUrl {
            param([string]$Uri)
            $resp = Invoke-WebRequest -Uri $Uri -Method Get -Headers $headers -UseBasicParsing -TimeoutSec 15 -ErrorAction Stop
            $rawText = if ($resp.Content -is [byte[]]) {
                [System.Text.Encoding]::UTF8.GetString($resp.Content)
            }
            else {
                [string]$resp.Content
            }
            $rawText = $rawText.Trim().TrimStart([char]0xFEFF)
            if ([string]::IsNullOrWhiteSpace($rawText)) { return @() }

            $xml = New-Object System.Xml.XmlDocument
            $xml.LoadXml($rawText)
            $nodes = $xml.GetElementsByTagName('entry', '*')
            $list = New-Object System.Collections.Generic.List[object]
            foreach ($n in $nodes) { [void]$list.Add($n) }
            return $list.ToArray()
        }

        foreach ($item in $localItems) {
            if ($null -eq $item -or [string]::IsNullOrWhiteSpace($item.Name)) { continue }
            $pkgName   = $item.Name.Trim()
            $escapedId = $pkgName.Replace("'", "''")
            $escUriId  = [uri]::EscapeDataString($escapedId)
            $latest    = ''
            $status    = 'Not on Gallery'

            try {
                $candidateUris = New-Object System.Collections.Generic.List[string]
                $candidateUris.Add("https://www.powershellgallery.com/api/v2/FindPackagesById()?id='$escUriId'&semVerLevel=2.0.0")
                if ($item.Type -eq 'Script') {
                    $candidateUris.Add("https://www.powershellgallery.com/api/v2/items/psscript/FindPackagesById()?id='$escUriId'&semVerLevel=2.0.0")
                }
                $candidateUris.Add("https://www.powershellgallery.com/api/v2/Packages()?`$filter=$([uri]::EscapeDataString("Id eq '$escapedId'"))&semVerLevel=2.0.0")
                $candidateUris.Add("https://www.powershellgallery.com/api/v2/Search()?`$filter=IsLatestVersion&searchTerm=$([uri]::EscapeDataString("'$escapedId'"))&targetFramework=''&includePrerelease=true&`$top=25&semVerLevel=2.0.0")

                $entries = @()
                foreach ($u in $candidateUris) {
                    try {
                        $rawEntries = @(Get-GalleryEntriesFromUrl -Uri $u)
                        $matched = New-Object System.Collections.Generic.List[object]
                        foreach ($e in $rawEntries) {
                            if ($null -eq $e) { continue }
                            $propsNodes = $e.GetElementsByTagName('properties', '*')
                            $pRoot = if ($propsNodes.Count -gt 0) { $propsNodes[0] } else { $e }
                            $eId = Get-GalleryXmlField -Root $pRoot -LocalName 'Id'
                            if ([string]::IsNullOrWhiteSpace($eId) -or ($eId -ieq $pkgName)) {
                                [void]$matched.Add($e)
                            }
                        }
                        if ($matched.Count -gt 0) {
                            $entries = $matched.ToArray()
                            break
                        }
                    }
                    catch { }
                }

                $latestEntry = $null
                $absLatest   = $null
                $bestVer     = $null
                $bestEntry   = $null
                $anyEntry    = $null

                foreach ($entry in $entries) {
                    if ($null -eq $entry) { continue }
                    $propsNodes = $entry.GetElementsByTagName('properties', '*')
                    $pRoot = if ($propsNodes.Count -gt 0) { $propsNodes[0] } else { $entry }

                    $verStr = Get-GalleryXmlField -Root $pRoot -LocalName 'NormalizedVersion'
                    if ([string]::IsNullOrWhiteSpace($verStr)) {
                        $verStr = Get-GalleryXmlField -Root $pRoot -LocalName 'Version'
                    }
                    if ([string]::IsNullOrWhiteSpace($verStr)) { continue }
                    if ($null -eq $anyEntry) { $anyEntry = $verStr }

                    if ((Get-GalleryXmlField -Root $pRoot -LocalName 'IsLatestVersion') -ieq 'true') {
                        $latestEntry = $verStr
                        break
                    }
                    if ((Get-GalleryXmlField -Root $pRoot -LocalName 'IsAbsoluteLatestVersion') -ieq 'true') {
                        $absLatest = $verStr
                    }

                    $parsedV = $null
                    if ([version]::TryParse($verStr, [ref]$parsedV)) {
                        if ($null -eq $bestVer -or $parsedV -gt $bestVer) {
                            $bestVer   = $parsedV
                            $bestEntry = $verStr
                        }
                    }
                }

                $latest = if (-not [string]::IsNullOrWhiteSpace($latestEntry)) { $latestEntry }
                elseif (-not [string]::IsNullOrWhiteSpace($bestEntry)) { $bestEntry }
                elseif (-not [string]::IsNullOrWhiteSpace($absLatest)) { $absLatest }
                else { [string]$anyEntry }

                if (-not [string]::IsNullOrWhiteSpace($latest)) {
                    $lv = $null; $iv = $null
                    if ([version]::TryParse($latest, [ref]$lv) -and [version]::TryParse([string]$item.InstalledVersion, [ref]$iv)) {
                        if ($lv -gt $iv) { $status = 'Update Available' }
                        elseif ($iv -gt $lv) { $status = 'Newer Local' }
                        else { $status = 'Up to Date' }
                    }
                    elseif ($latest -ne [string]$item.InstalledVersion) {
                        $status = 'Update Available'
                    }
                    else {
                        $status = 'Up to Date'
                    }
                }
            }
            catch {
                $status = 'Check Failed'
            }

            $ed = if ($item.PSObject.Properties.Name -contains 'Edition') { $item.Edition } else { '' }
            [PSCustomObject]@{
                Name             = $item.Name
                Type             = $item.Type
                Edition          = $ed
                InstalledVersion = $item.InstalledVersion
                LatestVersion    = $latest
                Status           = $status
                Scope            = $item.Scope
                Location         = $item.Location
            }
        }
    }

    Invoke-AsyncTask -Work $work -ArgumentList @($snapshot, $null) -OnComplete {
        param($res, $err, $state)
        $btnCheckUpdates.IsEnabled = $true
        if ($err) {
            Set-Status -Message "Update check failed: $err" -Level 'Error'
            return
        }
        $items = @($res | Where-Object { $null -ne $_ })
        if ($items.Count -gt 0) {
            $script:CurrentLocalResults = $items
            $dgvLocal.ItemsSource = $items
        }
        Set-Status -Message "Update check complete: $(@($items | Where-Object { $_.Status -eq 'Update Available' }).Count) update(s) available." -Level 'Success'
    }
})

$invokeLocalUpdate = {
    $item = $dgvLocal.SelectedItem
    if ($null -eq $item) { [System.Windows.MessageBox]::Show($window, 'Select an installed script or module from the list first.', 'No Item Selected', 'OK', 'Information') | Out-Null; return }
    $isAllUsers = ($item.Scope -eq 'AllUsers') -or ($item.Location -like "$env:ProgramFiles*") -or (-not [string]::IsNullOrWhiteSpace(${env:ProgramFiles(x86)}) -and ($item.Location -like "${env:ProgramFiles(x86)}*"))
    if ($isAllUsers -and (-not $script:IsAdmin)) { [System.Windows.MessageBox]::Show($window, "'$($item.Name)' is installed in AllUsers scope. Click 'Elevate' in the top bar first.", 'Admin Required', 'OK', 'Warning') | Out-Null; return }
    $currentEdition = if ($PSVersionTable.PSEdition -eq 'Core') { 'PS 7.x' } else { 'PS 5.1' }
    $targetEdition  = if (($item.PSObject.Properties.Name -contains 'Edition') -and (-not [string]::IsNullOrWhiteSpace($item.Edition))) { [string]$item.Edition } else { Get-PSPackageEditionFromPath -Path $item.Location -DefaultEdition $currentEdition }
    $targetExe = ''
    if ($targetEdition -ne $currentEdition) {
        $targetExe = Get-TargetHostExecutableForEdition -Edition $targetEdition
        if ([string]::IsNullOrWhiteSpace($targetExe) -or -not (Test-Path -LiteralPath $targetExe -PathType Leaf)) {
            [System.Windows.MessageBox]::Show($window, "Cannot update '$($item.Name)' because it is installed for $targetEdition, and the $targetEdition executable was not found on this PC.", "$targetEdition Not Found", 'OK', 'Warning') | Out-Null
            return
        }
    }
    Set-Status -Message "Updating $($item.Type) '$($item.Name)' ($targetEdition)..." -Level 'Info'
    $work = {
        param($name, $type, $scope, $location, $edition, $hostExe)
        $coreUpdateScript = @'
param([string]$Name, [string]$Type, [string]$Scope, [string]$Location)
$ErrorActionPreference = 'Stop'; $ConfirmPreference = 'None'; $ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Import-Module PowerShellGet -Force -ErrorAction SilentlyContinue
if (-not (Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' })) {
    Install-PackageProvider -Name NuGet -MinimumVersion '2.8.5.201' -Force -Scope CurrentUser -ErrorAction Stop | Out-Null
}
if ($Type -eq 'Script') {
    $installed = @(Get-InstalledScript -Name $Name -ErrorAction SilentlyContinue | Where-Object { [string]::IsNullOrWhiteSpace($Location) -or ($_.InstalledLocation -ieq $Location) })
    if ($installed.Count -gt 0) {
        $p = @{ Name = $Name; Force = $true; ErrorAction = 'Stop' }
        $m = Get-Command Update-Script -ErrorAction SilentlyContinue; if ($null -ne $m -and $m.Parameters.ContainsKey('AcceptLicense')) { $p['AcceptLicense'] = $true }
        Update-Script @p; return
    }
    if (Get-Command Update-PSResource -ErrorAction SilentlyContinue) {
        if (@(Get-InstalledPSResource -Name $Name -Scope $Scope -ErrorAction SilentlyContinue).Count -gt 0) {
            $p = @{ Name = $Name; Scope = $Scope; TrustRepository = $true; Quiet = $true; ErrorAction = 'Stop' }
            $m = Get-Command Update-PSResource -ErrorAction SilentlyContinue; if ($null -ne $m -and $m.Parameters.ContainsKey('AcceptLicense')) { $p['AcceptLicense'] = $true }
            Update-PSResource @p; return
        }
    }
    $ip = @{ Name = $Name; Scope = $Scope; Force = $true; ErrorAction = 'Stop' }
    $im = Get-Command Install-Script -ErrorAction SilentlyContinue; if ($null -ne $im -and $im.Parameters.ContainsKey('AcceptLicense')) { $ip['AcceptLicense'] = $true }
    Install-Script @ip
}
else {
    $p = @{ Name = $Name; Force = $true; ErrorAction = 'Stop' }
    $m = Get-Command Update-Module -ErrorAction SilentlyContinue; if ($null -ne $m -and $m.Parameters.ContainsKey('AcceptLicense')) { $p['AcceptLicense'] = $true }
    Update-Module @p
}
'@
        if ([string]::IsNullOrWhiteSpace($hostExe)) { & ([scriptblock]::Create($coreUpdateScript)) $name $type $scope $location }
        else {
            $childScript = "try { & {`n$coreUpdateScript`n} '$($name.Replace("'", "''"))' '$($type.Replace("'", "''"))' '$($scope.Replace("'", "''"))' '$($location.Replace("'", "''"))'; exit 0 } catch { [Console]::Error.WriteLine(`$_.Exception.Message); exit 1 }"
            $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($childScript))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $hostExe; $psi.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encoded"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            if ($psi.EnvironmentVariables.ContainsKey('PSModulePath')) { $psi.EnvironmentVariables.Remove('PSModulePath') }
            $proc = [System.Diagnostics.Process]::Start($psi)
            $outT = $proc.StandardOutput.ReadToEndAsync(); $errT = $proc.StandardError.ReadToEndAsync(); $proc.WaitForExit()
            $stdOut = $outT.GetAwaiter().GetResult(); $stdErr = $errT.GetAwaiter().GetResult()
            if ($proc.ExitCode -ne 0) { throw $(if (-not [string]::IsNullOrWhiteSpace($stdErr)) { $stdErr.Trim() } elseif (-not [string]::IsNullOrWhiteSpace($stdOut)) { $stdOut.Trim() } else { "Target $edition host exited with code $($proc.ExitCode)." }) }
        }
        return "Updated $type '$name' ($edition)."
    }
    Invoke-AsyncTask -Work $work -ArgumentList @($item.Name, $item.Type, $item.Scope, $item.Location, $targetEdition, $targetExe) -OnComplete {
        param($res, $err, $state)
        if ($err) { Set-Status -Message "Update failed: $err" -Level 'Error'; [System.Windows.MessageBox]::Show($window, "Update failed:`n$err", 'Error', 'OK', 'Error') | Out-Null }
        else { Set-Status -Message ($res | Out-String).Trim() -Level 'Success'; Invoke-ScanLocalPackages }
    }
}

$invokeLocalUninstall = {
    $item = $dgvLocal.SelectedItem
    if ($null -eq $item) { [System.Windows.MessageBox]::Show($window, 'Select an installed script or module from the list first.', 'No Item Selected', 'OK', 'Information') | Out-Null; return }
    $isAllUsers = ($item.Scope -eq 'AllUsers') -or ($item.Location -like "$env:ProgramFiles*") -or (-not [string]::IsNullOrWhiteSpace(${env:ProgramFiles(x86)}) -and ($item.Location -like "${env:ProgramFiles(x86)}*"))
    if ($isAllUsers -and (-not $script:IsAdmin)) { [System.Windows.MessageBox]::Show($window, "'$($item.Name)' is installed in AllUsers scope. Click 'Elevate' in the top bar first.", 'Admin Required', 'OK', 'Warning') | Out-Null; return }
    $currentEdition = if ($PSVersionTable.PSEdition -eq 'Core') { 'PS 7.x' } else { 'PS 5.1' }
    $targetEdition  = if (($item.PSObject.Properties.Name -contains 'Edition') -and (-not [string]::IsNullOrWhiteSpace($item.Edition))) { [string]$item.Edition } else { Get-PSPackageEditionFromPath -Path $item.Location -DefaultEdition $currentEdition }
    $targetExe = ''
    if ($targetEdition -ne $currentEdition) {
        $targetExe = Get-TargetHostExecutableForEdition -Edition $targetEdition
        if ([string]::IsNullOrWhiteSpace($targetExe) -or -not (Test-Path -LiteralPath $targetExe -PathType Leaf)) {
            if ($item.Type -eq 'Script') {
                if ([System.Windows.MessageBox]::Show($window, "$targetEdition is not installed on this PC, so '$($item.Name)' cannot be uninstalled via $targetEdition.`n`nRemove the orphaned script file and metadata directly from:`n$($item.Location)?", "$targetEdition Not Found", 'YesNo', 'Warning') -eq 'Yes') {
                    try {
                        $sf = Join-Path $item.Location "$($item.Name).ps1"; $xf = Join-Path (Join-Path $item.Location 'InstalledScriptInfos') "$($item.Name)_InstalledScriptInfo.xml"
                        if (Test-Path -LiteralPath $sf -PathType Leaf) { Remove-Item -LiteralPath $sf -Force -ErrorAction Stop }
                        if (Test-Path -LiteralPath $xf -PathType Leaf) { Remove-Item -LiteralPath $xf -Force -ErrorAction Stop }
                        Set-Status -Message "Removed orphaned $targetEdition script '$($item.Name)'." -Level 'Success'; Invoke-ScanLocalPackages
                    } catch { Set-Status -Message "Uninstall failed: $($_.Exception.Message)" -Level 'Error'; [System.Windows.MessageBox]::Show($window, "Failed to remove orphaned files:`n$($_.Exception.Message)", 'Error', 'OK', 'Error') | Out-Null }
                }
            }
            else { [System.Windows.MessageBox]::Show($window, "Cannot uninstall '$($item.Name)' because it is installed for $targetEdition, and the $targetEdition executable was not found on this PC.", "$targetEdition Not Found", 'OK', 'Warning') | Out-Null }
            return
        }
    }
    if ([System.Windows.MessageBox]::Show($window, "Uninstall $($item.Type) '$($item.Name)' (v$($item.InstalledVersion), $targetEdition)?", 'Confirm Uninstall', 'YesNo', 'Warning') -ne 'Yes') { return }
    Set-Status -Message "Uninstalling $($item.Type) '$($item.Name)' ($targetEdition)..." -Level 'Info'

    $work = {
        param($name, $type, $scope, $location, $edition, $hostExe)
        $coreUninstallScript = @'
param([string]$Name, [string]$Type, [string]$Scope, [string]$Location)
$ErrorActionPreference = 'Stop'; $ConfirmPreference = 'None'; $ProgressPreference = 'SilentlyContinue'
Import-Module PowerShellGet -Force -ErrorAction SilentlyContinue
if ($Type -eq 'Script') {
    $matched = @(Get-InstalledScript -Name $Name -ErrorAction SilentlyContinue | Where-Object { [string]::IsNullOrWhiteSpace($Location) -or ($_.InstalledLocation -ieq $Location) })
    if ($matched.Count -gt 0) {
        $p = @{ Name = $Name; Force = $true; ErrorAction = 'Stop' }
        if ($matched[0].Version) { $p['RequiredVersion'] = [string]$matched[0].Version }
        Uninstall-Script @p; return
    }
    if (Get-Command Uninstall-PSResource -ErrorAction SilentlyContinue) {
        if (@(Get-InstalledPSResource -Name $Name -Scope $Scope -ErrorAction SilentlyContinue).Count -gt 0) { Uninstall-PSResource -Name $Name -Scope $Scope -ErrorAction Stop; return }
    }
    $sf = Join-Path $Location "$Name.ps1"; $xf = Join-Path (Join-Path $Location 'InstalledScriptInfos') "${Name}_InstalledScriptInfo.xml"; $removed = $false
    if (Test-Path -LiteralPath $sf -PathType Leaf) { Remove-Item -LiteralPath $sf -Force -ErrorAction Stop; $removed = $true }
    if (Test-Path -LiteralPath $xf -PathType Leaf) { Remove-Item -LiteralPath $xf -Force -ErrorAction Stop; $removed = $true }
    if (-not $removed) { throw "Script '$Name' was not found at '$Location'." }
}
else {
    $matched = @(Get-InstalledModule -Name $Name -AllVersions -ErrorAction SilentlyContinue | Where-Object {
        [string]::IsNullOrWhiteSpace($Location) -or ($_.InstalledLocation -ieq $Location) -or ($_.InstalledLocation -like "$Location\*") -or ($Location -like "$($_.InstalledLocation)\*")
    })
    $p = @{ Name = $Name; Force = $true; ErrorAction = 'Stop' }
    $m = Get-Command Uninstall-Module -ErrorAction SilentlyContinue
    if ($null -ne $m -and $m.Parameters.ContainsKey('AllVersions')) { $p['AllVersions'] = $true }
    elseif ($matched.Count -gt 0 -and $matched[0].Version) { $p['RequiredVersion'] = [string]$matched[0].Version }
    Uninstall-Module @p
}
'@
        if ([string]::IsNullOrWhiteSpace($hostExe)) { & ([scriptblock]::Create($coreUninstallScript)) $name $type $scope $location }
        else {
            $childScript = "try { & {`n$coreUninstallScript`n} '$($name.Replace("'", "''"))' '$($type.Replace("'", "''"))' '$($scope.Replace("'", "''"))' '$($location.Replace("'", "''"))'; exit 0 } catch { [Console]::Error.WriteLine(`$_.Exception.Message); exit 1 }"
            $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($childScript))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $hostExe; $psi.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encoded"
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            if ($psi.EnvironmentVariables.ContainsKey('PSModulePath')) { $psi.EnvironmentVariables.Remove('PSModulePath') }
            $proc = [System.Diagnostics.Process]::Start($psi)
            $outT = $proc.StandardOutput.ReadToEndAsync(); $errT = $proc.StandardError.ReadToEndAsync(); $proc.WaitForExit()
            $stdOut = $outT.GetAwaiter().GetResult(); $stdErr = $errT.GetAwaiter().GetResult()
            if ($proc.ExitCode -ne 0) { throw $(if (-not [string]::IsNullOrWhiteSpace($stdErr)) { $stdErr.Trim() } elseif (-not [string]::IsNullOrWhiteSpace($stdOut)) { $stdOut.Trim() } else { "Target $edition host exited with code $($proc.ExitCode)." }) }
        }
        return "Uninstalled $type '$name' ($edition)."
    }
    Invoke-AsyncTask -Work $work -ArgumentList @($item.Name, $item.Type, $item.Scope, $item.Location, $targetEdition, $targetExe) -OnComplete {
        param($res, $err, $state)
        if ($err) { Set-Status -Message "Uninstall failed: $err" -Level 'Error'; [System.Windows.MessageBox]::Show($window, "Uninstall failed:`n$err", 'Error', 'OK', 'Error') | Out-Null }
        else { Set-Status -Message ($res | Out-String).Trim() -Level 'Success'; Invoke-ScanLocalPackages }
    }
}

$invokeLocalOpenFolder = { $item = $dgvLocal.SelectedItem; if ($null -ne $item -and (Test-Path -LiteralPath $item.Location)) { Start-Process explorer.exe -ArgumentList "`"$($item.Location)`"" } }
$invokeLocalOpenEditor = {
    $item = $dgvLocal.SelectedItem; if ($null -eq $item) { return }
    $tf = if ($item.Type -eq 'Script') { Join-Path $item.Location "$($item.Name).ps1" } else {
        $psm = Get-ChildItem -LiteralPath $item.Location -Recurse -Include '*.psm1', '*.psd1' -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($psm) { $psm.FullName } else { '' }
    }
    if ($tf -and (Test-Path -LiteralPath $tf)) {
        if (Get-Command code.cmd -ErrorAction SilentlyContinue) { Start-Process 'code.cmd' -ArgumentList "`"$tf`"" -WindowStyle Hidden }
        else { Start-Process 'notepad.exe' -ArgumentList "`"$tf`"" }
    }
}

$btnUpdateLocal.Add_Click($invokeLocalUpdate); $btnUninstallLocal.Add_Click($invokeLocalUninstall)
$btnOpenLocalFolder.Add_Click($invokeLocalOpenFolder); $btnEditLocal.Add_Click($invokeLocalOpenEditor)
$btnLocalShortcut.Add_Click({ Invoke-LocalCreateShortcut })
$mnuLocalShortcut.Add_Click({ Invoke-LocalCreateShortcut }); $mnuLocalEdit.Add_Click($invokeLocalOpenEditor)
$mnuLocalFolder.Add_Click($invokeLocalOpenFolder); $mnuLocalUpdate.Add_Click($invokeLocalUpdate); $mnuLocalUninstall.Add_Click($invokeLocalUninstall)

$dgvLocal.Add_PreviewMouseRightButtonDown({
    param($s, $e)
    $dep = $e.OriginalSource -as [System.Windows.DependencyObject]
    while ($null -ne $dep -and -not ($dep -is [System.Windows.Controls.DataGridRow])) { $dep = [System.Windows.Media.VisualTreeHelper]::GetParent($dep) }
    if ($dep -is [System.Windows.Controls.DataGridRow]) { $dgvLocal.SelectedItem = $dep.Item }
})
$dgvLocal.Add_MouseDoubleClick({
    param($s, $e)
    $dep = $e.OriginalSource -as [System.Windows.DependencyObject]
    while ($null -ne $dep -and -not ($dep -is [System.Windows.Controls.DataGridRow])) { $dep = [System.Windows.Media.VisualTreeHelper]::GetParent($dep) }
    if ($dep -is [System.Windows.Controls.DataGridRow]) { Invoke-LocalCreateShortcut }
})

# Publisher Events
$btnPubClearLog.Add_Click({ $txtPubLog.Clear() })
$cmbPubRecent.Add_SelectionChanged({
    if ($script:IsInitializing -or $script:SuppressEvents) { return }
    $idx = $cmbPubRecent.SelectedIndex; $items = @($script:Config.PubRecentPackages)
    if ($idx -lt 0 -or $idx -ge $items.Count) { return }
    $chosen = $items[$idx]; $isScript = ($chosen.Type -eq 'Script')
    $script:SuppressEvents = $true
    try {
        if ($isScript) { $rbPubScript.IsChecked = $true; $lblPubPath.Text = 'Script (.ps1):' }
        else { $rbPubModule.IsChecked = $true; $lblPubPath.Text = 'Module Folder:' }
        $txtPubPath.Text = $chosen.Path
    } finally { $script:SuppressEvents = $false }
    Write-PubLog "Switched to recent $($chosen.Type.ToLower()): $($chosen.Path)"
    Add-PubRecentPackage -Path $chosen.Path -Type $chosen.Type
    Import-PubTargetMetadata -TargetPath $chosen.Path -IsScript $isScript
})
$btnPubClearRecent.Add_Click({ $script:Config.PubRecentPackages = @(); Refresh-PubRecentDropdown; Save-PubStateToConfig; Write-PubLog 'Cleared Recent Packages history.' 'INFO' })

$rbPubScript.Add_Checked({
    $lblPubPath.Text = 'Script (.ps1):'
    if (-not $script:IsInitializing -and -not $script:SuppressEvents) {
        $script:Config.PubLastModulePath = $txtPubPath.Text.Trim(); $txtPubPath.Text = $script:Config.PubLastScriptPath
        Refresh-PubRecentDropdown -SelectPath $txtPubPath.Text; Save-PubStateToConfig
        if (-not [string]::IsNullOrWhiteSpace($txtPubPath.Text)) { Import-PubTargetMetadata -TargetPath $txtPubPath.Text -IsScript $true -QuietMissing }
        else { $lblPubLiveVer.Text = 'Live Gallery Version: Not checked'; Clear-PubMetadataFields -ApplyShareableDefaults $true }
    }
})
$rbPubModule.Add_Checked({
    $lblPubPath.Text = 'Module Folder:'
    if (-not $script:IsInitializing -and -not $script:SuppressEvents) {
        $script:Config.PubLastScriptPath = $txtPubPath.Text.Trim(); $txtPubPath.Text = $script:Config.PubLastModulePath
        Refresh-PubRecentDropdown -SelectPath $txtPubPath.Text; Save-PubStateToConfig
        if (-not [string]::IsNullOrWhiteSpace($txtPubPath.Text)) { Import-PubTargetMetadata -TargetPath $txtPubPath.Text -IsScript $false -QuietMissing }
        else { $lblPubLiveVer.Text = 'Live Gallery Version: Not checked'; Clear-PubMetadataFields -ApplyShareableDefaults $true }
    }
})
$txtPubPath.Add_LostFocus({
    $typedPath = $txtPubPath.Text.Trim()
    if (-not [string]::IsNullOrWhiteSpace($typedPath)) {
        $isScript = [bool]$rbPubScript.IsChecked
        if ($isScript) {
            if (Test-Path -LiteralPath $typedPath -PathType Leaf) {
                Add-PubRecentPackage -Path $typedPath -Type 'Script'
                Import-PubTargetMetadata -TargetPath $typedPath -IsScript $true -QuietMissing
                return
            }
        }
        else {
            $isDir  = Test-Path -LiteralPath $typedPath -PathType Container
            $isPsd1 = (Test-Path -LiteralPath $typedPath -PathType Leaf) -and ($typedPath -match '\.psd1$')
            if ($isDir -or $isPsd1) {
                $script:PubSelectedManifestPath = ''
                $script:PubSelectedBasePath     = ''
                $resolvedMod = Resolve-PubModuleTarget -InputPath $typedPath -AllowPrompt:$false
                $effectivePath = if ($null -ne $resolvedMod -and $resolvedMod.Exists -and $resolvedMod.NameMatchesFolder) { $resolvedMod.ModuleFolder } elseif ($isPsd1) { $resolvedMod.ModuleFolder } else { $typedPath }
                $txtPubPath.Text = $effectivePath
                Add-PubRecentPackage -Path $effectivePath -Type 'Module'
                Import-PubTargetMetadata -TargetPath $effectivePath -IsScript $false -QuietMissing -ResolvedModule $resolvedMod
                return
            }
        }
    }
    Save-PubStateToConfig
})

$btnPubBrowse.Add_Click({
    if ([bool]$rbPubScript.IsChecked) {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Filter = 'PowerShell Scripts (*.ps1)|*.ps1|All Files (*.*)|*.*'; $dlg.Title = 'Select a PowerShell Script to Publish'
        $cur = $txtPubPath.Text.Trim()
        if (-not [string]::IsNullOrWhiteSpace($cur)) { $pDir = Split-Path $cur -Parent; if (-not [string]::IsNullOrWhiteSpace($pDir) -and (Test-Path -LiteralPath $pDir -PathType Container)) { $dlg.InitialDirectory = $pDir } }
        if ($dlg.ShowDialog($window) -eq $true) { $txtPubPath.Text = $dlg.FileName; Add-PubRecentPackage -Path $dlg.FileName -Type 'Script'; Write-PubLog "Selected script: $($dlg.FileName)"; Import-PubTargetMetadata -TargetPath $dlg.FileName -IsScript $true }
    }
    else {
        $chosenDir = Select-FolderPathDialog -Title 'Select the PowerShell Module or Project Folder' -InitialPath $txtPubPath.Text.Trim() -Owner $window
        if (-not [string]::IsNullOrWhiteSpace($chosenDir)) {
            $script:PubSelectedManifestPath = ''
            $script:PubSelectedBasePath     = ''
            $resolvedMod = Resolve-PubModuleTarget -InputPath $chosenDir -AllowPrompt:$true
            $effectivePath = if ($null -ne $resolvedMod -and $resolvedMod.Exists -and $resolvedMod.NameMatchesFolder) { $resolvedMod.ModuleFolder } else { $chosenDir }
            $txtPubPath.Text = $effectivePath
            Add-PubRecentPackage -Path $effectivePath -Type 'Module'
            Write-PubLog "Selected module folder: $effectivePath"
            if ($null -ne $resolvedMod -and $resolvedMod.Exists) {
                if ($resolvedMod.ModuleFolder -ine $chosenDir) {
                    Write-PubLog "Found nested module '$($resolvedMod.ModuleName)' at: $($resolvedMod.ManifestPath)" 'INFO'
                }
                elseif (-not $resolvedMod.NameMatchesFolder) {
                    Write-PubLog "Loaded manifest '$($resolvedMod.ModuleName).psd1' (folder name differs; will auto-stage on publish)." 'INFO'
                }
            }
            Import-PubTargetMetadata -TargetPath $effectivePath -IsScript $false -ResolvedModule $resolvedMod
        }
    }
})

$stepPubVersion = {
    param([string]$Part)
    $raw = $txtPubVersion.Text.Trim()
    if ($raw -match '^(\d+)(?:\.(\d+))?(?:\.(\d+))?') {
        $maj = [int]$Matches[1]; $min = if ($Matches[2]) { [int]$Matches[2] } else { 0 }; $pat = if ($Matches[3]) { [int]$Matches[3] } else { 0 }
        switch ($Part) { 'Major' { $maj++; $min = 0; $pat = 0 } 'Minor' { $min++; $pat = 0 } 'Patch' { $pat++ } }
        $txtPubVersion.Text = "$maj.$min.$pat"; Write-PubLog "Version bumped ($Part): $raw -> $($txtPubVersion.Text)"
    } else { $txtPubVersion.Text = '1.0.0'; Write-PubLog "Invalid version format '$raw'. Reset to 1.0.0." 'WARN' }
}
$btnPubBumpMajor.Add_Click({ & $stepPubVersion 'Major' })
$btnPubBumpMinor.Add_Click({ & $stepPubVersion 'Minor' })
$btnPubBumpPatch.Add_Click({ & $stepPubVersion 'Patch' })

$btnPubSaveAuthor.Add_Click({
    $auth = $txtPubAuthor.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($auth)) { [System.Windows.MessageBox]::Show($window, 'Enter your username first.', 'Empty Author', 'OK', 'Warning') | Out-Null; return }
    $script:Config.Username = $auth; $txtSetUser.Text = $auth; $txtPubUser.Text = $auth; Save-AppConfig; Update-HeaderStatusBadges
    Write-PubLog "Saved default author '$auth' to shared config.json." 'SUCCESS'
    [System.Windows.MessageBox]::Show($window, "Saved '$auth' as your default Author for future sessions.", 'Author Saved', 'OK', 'Information') | Out-Null
})

$btnPubSaveMeta.Add_Click({
    $targetPath = $txtPubPath.Text.Trim(); $isScript = [bool]$rbPubScript.IsChecked
    if ($isScript -and -not (Test-Path -LiteralPath $targetPath -PathType Leaf)) { [System.Windows.MessageBox]::Show($window, 'Please select a valid .ps1 file first.', 'Missing File', 'OK', 'Warning') | Out-Null; return }
    if (-not $isScript -and -not (Test-Path -LiteralPath $targetPath -PathType Container)) { [System.Windows.MessageBox]::Show($window, 'Please select a valid module folder first.', 'Missing Folder', 'OK', 'Warning') | Out-Null; return }
    if ([string]::IsNullOrWhiteSpace($txtPubDesc.Text)) { Write-PubLog 'Cannot save metadata: Description field is empty.' 'WARN'; [System.Windows.MessageBox]::Show($window, 'Description cannot be empty.', 'Empty Description', 'OK', 'Warning') | Out-Null; [void]$txtPubDesc.Focus(); return }
    if ([string]::IsNullOrWhiteSpace($txtPubVersion.Text) -or [string]::IsNullOrWhiteSpace($txtPubAuthor.Text)) { [System.Windows.MessageBox]::Show($window, 'Version, Author, and Description are required fields.', 'Missing Metadata', 'OK', 'Warning') | Out-Null; return }
    try {
        if ($isScript) { Sync-PubScriptMetadata -FilePath $targetPath; $fileLabel = Split-Path $targetPath -Leaf }
        else { $modTarget = Sync-PubModuleMetadata -FolderPath $targetPath; $fileLabel = Split-Path $modTarget.ManifestPath -Leaf }
        $lblPubUploadState.Text = 'Status: Metadata Saved'; Write-PubLog "Successfully wrote updated metadata to '$fileLabel'." 'SUCCESS'
        [System.Windows.MessageBox]::Show($window, "Metadata changes have been written to '$fileLabel'.", 'Metadata Saved', 'OK', 'Information') | Out-Null
    } catch { $lblPubUploadState.Text = 'Status: Save Failed'; Write-PubLog "Failed to write metadata: $($_.Exception.Message)" 'ERROR'; [System.Windows.MessageBox]::Show($window, "Failed to save metadata:`n$($_.Exception.Message)", 'Save Error', 'OK', 'Error') | Out-Null }
})

$btnPubRepairTls.Add_Click({
    if (-not $script:IsAdmin) { [System.Windows.MessageBox]::Show($window, 'Click Elevate in the top bar first to update .NET TLS registry settings and Gallery modules.', 'Administrator Required', 'OK', 'Warning') | Out-Null; return }
    Set-PubUiBusyState -IsBusy $true; $lblPubUploadState.Text = 'Status: Checking TLS & Tools...'; Write-PubLog 'Checking .NET Strong Cryptography and PowerShell Gallery tools...'
    $work = {
        $ErrorActionPreference = 'Stop'; $logs = New-Object System.Collections.Generic.List[string]
        foreach ($path in @('HKLM:\SOFTWARE\Microsoft\.NETFramework\v4.0.30319', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\.NETFramework\v4.0.30319')) {
            if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
            $props = Get-ItemProperty -Path $path -ErrorAction SilentlyContinue
            if ($props.SchUseStrongCrypto -ne 1) { Set-ItemProperty -Path $path -Name 'SchUseStrongCrypto' -Value 1 -Type DWord -Force; $logs.Add("Updated SchUseStrongCrypto at $path") }
            if ($props.SystemDefaultTlsVersions -ne 1) { Set-ItemProperty -Path $path -Name 'SystemDefaultTlsVersions' -Value 1 -Type DWord -Force; $logs.Add("Updated SystemDefaultTlsVersions at $path") }
        }
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        if (-not (Get-Command Publish-PSResource -ErrorAction SilentlyContinue)) {
            $logs.Add('Installing NuGet provider and Microsoft.PowerShell.PSResourceGet...')
            Install-PackageProvider -Name NuGet -MinimumVersion '2.8.5.201' -Force -ErrorAction Stop | Out-Null
            Install-Module -Name Microsoft.PowerShell.PSResourceGet -Repository PSGallery -Force -AllowClobber -ErrorAction Stop
            $logs.Add('Installed Microsoft.PowerShell.PSResourceGet successfully!')
        } else { $logs.Add('Microsoft.PowerShell.PSResourceGet is already installed and ready.') }
        return @($logs)
    }
    Invoke-AsyncTask -Work $work -OnComplete {
        param($res, $err, $state)
        Set-PubUiBusyState -IsBusy $false
        if ($err) { $lblPubUploadState.Text = 'Status: Repair Failed'; Write-PubLog "TLS / Tool repair failed: $err" 'ERROR'; [System.Windows.MessageBox]::Show($window, "Repair failed:`n$err", 'Error', 'OK', 'Error') | Out-Null }
        else {
            foreach ($line in @($res | Where-Object { $_ })) { Write-PubLog $line 'SUCCESS' }
            Import-Module Microsoft.PowerShell.PSResourceGet -Force -ErrorAction SilentlyContinue
            $lblPubUploadState.Text = 'Status: Tools Ready'
            [System.Windows.MessageBox]::Show($window, 'TLS 1.2+ Strong Cryptography and PowerShell Gallery tools are configured and ready!', 'Repair Complete', 'OK', 'Information') | Out-Null
        }
    }
})

$btnPubCheckLive.Add_Click({
    $targetPath = $txtPubPath.Text.Trim(); $repo = if ([string]::IsNullOrWhiteSpace($txtPubRepo.Text)) { 'PSGallery' } else { $txtPubRepo.Text.Trim() }; $isScript = [bool]$rbPubScript.IsChecked
    if ($isScript -and -not (Test-Path -LiteralPath $targetPath -PathType Leaf)) { [System.Windows.MessageBox]::Show($window, 'Select a valid .ps1 file first.', 'Missing File', 'OK', 'Warning') | Out-Null; return }
    if (-not $isScript -and -not (Test-Path -LiteralPath $targetPath -PathType Container)) { [System.Windows.MessageBox]::Show($window, 'Select a valid module folder first.', 'Missing Folder', 'OK', 'Warning') | Out-Null; return }
    $pkgName = if ($isScript) { [System.IO.Path]::GetFileNameWithoutExtension($targetPath) } else { (Resolve-PubModuleTarget -InputPath $targetPath -AllowPrompt:$false).ModuleName }
    Set-PubUiBusyState -IsBusy $true; $lblPubLiveVer.Text = 'Live Gallery Version: Checking...'; $lblPubUploadState.Text = "Status: Querying $repo..."; Write-PubLog "Checking live version of '$pkgName' on $repo..."
    $work = {
        param($name, $repoName, $isScriptPkg)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; $versions = @()
        if (Get-Command Find-PSResource -ErrorAction SilentlyContinue) {
            try { foreach ($i in @(Find-PSResource -Name $name -Repository $repoName -ErrorAction Stop)) { if ($i.Version) { $versions += [version]$i.Version } } }
            catch { if ($_.Exception.Message -notmatch 'not found|No match|could not be found') { throw } }
        }
        elseif ($repoName -ieq 'PSGallery') {
            foreach ($e in @(Invoke-RestMethod -Uri "https://www.powershellgallery.com/api/v2/FindPackagesById()?id='$([Uri]::EscapeDataString($name))'" -Method Get -TimeoutSec 15 -ErrorAction Stop)) {
                $vProp = $e.PSObject.Properties['properties']
                if ($null -ne $vProp -and $null -ne $vProp.Value) { $verVal = $vProp.Value.PSObject.Properties['Version']; if ($null -ne $verVal -and ([string]$verVal.Value -match '^(\d+\.\d+(?:\.\d+)?(?:\.\d+)?)')) { $versions += [version]$Matches[1] } }
            }
        }
        elseif ($isScriptPkg) { try { $r = Find-Script -Name $name -Repository $repoName -ErrorAction Stop; if ($r -and $r.Version) { $versions += [version]$r.Version } } catch { } }
        else { try { $r = Find-Module -Name $name -Repository $repoName -ErrorAction Stop; if ($r -and $r.Version) { $versions += [version]$r.Version } } catch { } }
        if ($versions.Count -eq 0) { return '' }
        return ($versions | Sort-Object -Descending | Select-Object -First 1).ToString()
    }
    Invoke-AsyncTask -Work $work -ArgumentList @($pkgName, $repo, $isScript) -State @{ PkgName = $pkgName; Repo = $repo } -OnComplete {
        param($res, $err, $state)
        Set-PubUiBusyState -IsBusy $false
        if ($err) { $lblPubLiveVer.Text = 'Live Gallery Version: Lookup failed'; $lblPubUploadState.Text = 'Status: Lookup Failed'; Write-PubLog "Live version lookup failed: $err" 'ERROR'; return }
        $liveVerStr = ($res | Out-String).Trim()
        if ([string]::IsNullOrWhiteSpace($liveVerStr)) { $lblPubLiveVer.Text = 'Live Gallery Version: Not published yet'; $lblPubUploadState.Text = 'Status: New Package'; Write-PubLog "Package '$($state.PkgName)' not found on $($state.Repo) (ready for initial publish)." 'INFO'; return }
        $liveVer = [version]$liveVerStr; $localRaw = $txtPubVersion.Text.Trim()
        $localVer = if ($localRaw -match '^(\d+\.\d+(?:\.\d+)?(?:\.\d+)?)') { [version]$Matches[1] } else { [version]'0.0.0' }
        if ($localVer -gt $liveVer) { $lblPubLiveVer.Text = "Live Gallery Version: v$liveVer (OK)"; $lblPubUploadState.Text = 'Status: Version OK'; Write-PubLog "Version check PASSED: Local v$localVer > live v$liveVer." 'SUCCESS' }
        else {
            $lblPubLiveVer.Text = "Live Gallery Version: v$liveVer (Bump needed!)"; $lblPubUploadState.Text = 'Status: Version Conflict'
            Write-PubLog "Version WARNING: Local v$localVer <= live v$liveVer on $($state.Repo)!" 'WARN'
            $base = if ($liveVer -ge $localVer) { $liveVer } else { $localVer }; $nextPatch = if ($base.Build -ge 0) { $base.Build + 1 } else { 1 }; $suggested = "$($base.Major).$($base.Minor).$nextPatch"
            if ([System.Windows.MessageBox]::Show($window, "'$($state.PkgName)' is already at v$liveVer on $($state.Repo). Auto-bump local version to v$suggested now?", 'Live Version Warning', 'YesNo', 'Warning') -eq 'Yes') {
                $txtPubVersion.Text = $suggested; $lblPubLiveVer.Text = "Live Gallery Version: v$liveVer (OK)"; $lblPubUploadState.Text = "Status: Bumped to v$suggested"; Write-PubLog "Auto-bumped local version to v$suggested." 'SUCCESS'
            }
        }
    }
})

$btnPubValidate.Add_Click({
    $targetPath = $txtPubPath.Text.Trim(); $isScript = [bool]$rbPubScript.IsChecked
    if ($isScript -and -not (Test-Path -LiteralPath $targetPath -PathType Leaf)) { [System.Windows.MessageBox]::Show($window, 'Select a valid .ps1 file first.', 'Missing File', 'OK', 'Warning') | Out-Null; return }
    if (-not $isScript -and -not (Test-Path -LiteralPath $targetPath -PathType Container)) { [System.Windows.MessageBox]::Show($window, 'Select a valid module folder first.', 'Missing Folder', 'OK', 'Warning') | Out-Null; return }
    Add-PubRecentPackage -Path $targetPath -Type $(if ($isScript) { 'Script' } else { 'Module' })
    try {
        if ([bool]$chkPubAutoMeta.IsChecked) {
            if ([string]::IsNullOrWhiteSpace($txtPubDesc.Text) -or [string]::IsNullOrWhiteSpace($txtPubVersion.Text) -or [string]::IsNullOrWhiteSpace($txtPubAuthor.Text)) { throw 'Version, Author, and Description are required fields.' }
            if ($isScript) { Sync-PubScriptMetadata -FilePath $targetPath } else { [void](Sync-PubModuleMetadata -FolderPath $targetPath) }
        }
        if ($isScript) {
            $r = if (Get-Command Test-PSScriptFileInfo -ErrorAction SilentlyContinue) { Test-PSScriptFileInfo -Path $targetPath -ErrorAction Stop } else { Test-ScriptFileInfo -Path $targetPath -ErrorAction Stop }
            Write-PubLog "Script validation PASSED: $(Get-SafeProp $r 'Name' (Split-Path $targetPath -Leaf)) v$(Get-SafeProp $r 'Version' $txtPubVersion.Text) by $(Get-SafeProp $r 'Author' $txtPubAuthor.Text)" 'SUCCESS'
        } else {
            $modTarget = Resolve-PubModuleTarget -InputPath $targetPath -AllowPrompt:$false
            $mPath = $modTarget.ManifestPath
            if (-not (Test-Path -LiteralPath $mPath -PathType Leaf)) { throw "Expected manifest '$mPath' not found." }
            $r = Test-ModuleManifest -Path $mPath -ErrorAction Stop
            Write-PubLog "Module validation PASSED: $($r.Name) v$($r.Version) by $($r.Author)" 'SUCCESS'
        }
        $lblPubUploadState.Text = 'Status: Validated'; [System.Windows.MessageBox]::Show($window, 'Metadata is valid and ready for PowerShell Gallery!', 'Validation Passed', 'OK', 'Information') | Out-Null
    } catch { $lblPubUploadState.Text = 'Status: Validation Failed'; Write-PubLog "Validation FAILED: $($_.Exception.Message)" 'ERROR'; [System.Windows.MessageBox]::Show($window, "Validation failed:`n$($_.Exception.Message)", 'Validation Error', 'OK', 'Error') | Out-Null }
})

$pubUploadTimer = New-Object System.Windows.Threading.DispatcherTimer
$pubUploadTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$pubUploadTimer.Add_Tick({
    $job = $script:PublishJob; if (-not $job) { $pubUploadTimer.Stop(); return }
    $infoStream = $job.Instance.Streams.Information; while ($job.InfoIdx -lt $infoStream.Count) { Write-PubLog ($infoStream[$job.InfoIdx].ToString()) 'INFO'; $job.InfoIdx++ }
    $warnStream = $job.Instance.Streams.Warning; while ($job.WarnIdx -lt $warnStream.Count) { Write-PubLog ($warnStream[$job.WarnIdx].Message) 'WARN'; $job.WarnIdx++ }
    $elapsed = [int]((Get-Date) - $job.StartTime).TotalSeconds; $lblPubUploadState.Text = "Status: Uploading to $($job.Repo)... (${elapsed}s)"
    if ($job.AsyncResult.IsCompleted) {
        $pubUploadTimer.Stop()
        while ($job.InfoIdx -lt $infoStream.Count) { Write-PubLog ($infoStream[$job.InfoIdx].ToString()) 'INFO'; $job.InfoIdx++ }
        while ($job.WarnIdx -lt $warnStream.Count) { Write-PubLog ($warnStream[$job.WarnIdx].Message) 'WARN'; $job.WarnIdx++ }
        try {
            if ($job.Cancelled) { $lblPubUploadState.Text = 'Status: Cancelled'; Write-PubLog 'Upload cancelled by user.' 'WARN' }
            else {
                [void]$job.Instance.EndInvoke($job.AsyncResult)
                if ($job.Instance.HadErrors -or $job.Instance.Streams.Error.Count -gt 0) { throw $job.Instance.Streams.Error[0].Exception.Message }
                if ([string]::IsNullOrWhiteSpace($script:Config.Username) -and -not [string]::IsNullOrWhiteSpace($job.PublishedAuthor)) {
                    $script:Config.Username = $job.PublishedAuthor; $txtSetUser.Text = $job.PublishedAuthor; $txtPubUser.Text = $job.PublishedAuthor; Update-HeaderStatusBadges
                }
                Save-PubStateToConfig
                $lblPubLiveVer.Text = "Live Gallery Version: v$($job.PublishedVersion) (OK)"; $lblPubUploadState.Text = 'Status: Upload Complete!'
                Write-PubLog "Successfully published $($job.TypeLabel) '$($job.PackageName)' v$($job.PublishedVersion) to $($job.Repo)! (${elapsed}s)" 'SUCCESS'
                Write-PubLog "Gallery URL: https://www.powershellgallery.com/packages/$($job.PackageName)" 'INFO'
                [System.Windows.MessageBox]::Show($window, "Published $($job.TypeLabel) '$($job.PackageName)' (v$($job.PublishedVersion)) successfully to $($job.Repo)!", 'Upload Complete', 'OK', 'Information') | Out-Null
            }
        } catch { $lblPubUploadState.Text = 'Status: Publish Failed'; Write-PubLog "Publish FAILED: $($_.Exception.Message)" 'ERROR'; [System.Windows.MessageBox]::Show($window, "Failed to publish $($job.TypeLabel):`n$($_.Exception.Message)", 'Publish Error', 'OK', 'Error') | Out-Null }
        finally {
            if ($job.ContainsKey('StageRoot') -and -not [string]::IsNullOrWhiteSpace($job.StageRoot) -and (Test-Path -LiteralPath $job.StageRoot)) {
                Remove-Item -LiteralPath $job.StageRoot -Recurse -Force -ErrorAction SilentlyContinue
            }
            $job.Instance.Dispose(); $script:PublishJob = $null; Set-PubUiBusyState -IsBusy $false
        }
    }
})

$btnPubCancel.Add_Click({
    if ($script:PublishJob -and -not $script:PublishJob.Cancelled) {
        $script:PublishJob.Cancelled = $true; $lblPubUploadState.Text = 'Status: Cancelling...'; Write-PubLog 'Stopping background upload task...' 'WARN'
        try { $script:PublishJob.Instance.BeginStop($null, $null) | Out-Null } catch { }
    }
})

$btnPubPublish.Add_Click({
    $targetPath = $txtPubPath.Text.Trim(); $apiKey = Get-ProtectedApiKey; $repo = if ([string]::IsNullOrWhiteSpace($txtPubRepo.Text)) { 'PSGallery' } else { $txtPubRepo.Text.Trim() }; $isScript = [bool]$rbPubScript.IsChecked
    if ($isScript -and -not (Test-Path -LiteralPath $targetPath -PathType Leaf)) { [System.Windows.MessageBox]::Show($window, 'Select a valid .ps1 script file.', 'Missing File', 'OK', 'Warning') | Out-Null; return }
    if (-not $isScript -and -not (Test-Path -LiteralPath $targetPath -PathType Container)) { [System.Windows.MessageBox]::Show($window, 'Select a valid module folder.', 'Missing Folder', 'OK', 'Warning') | Out-Null; return }
    if ([string]::IsNullOrWhiteSpace($apiKey)) { [System.Windows.MessageBox]::Show($window, 'No DPAPI-encrypted API key found. Please enter and save your PowerShell Gallery API key in Settings & Keys first.', 'Missing API Key', 'OK', 'Warning') | Out-Null; Switch-MainTab 'Settings'; return }
    if ([string]::IsNullOrWhiteSpace($txtPubAuthor.Text) -or [string]::IsNullOrWhiteSpace($txtPubDesc.Text) -or [string]::IsNullOrWhiteSpace($txtPubVersion.Text)) { [System.Windows.MessageBox]::Show($window, 'Version, Author, and Description are required fields.', 'Missing Metadata', 'OK', 'Warning') | Out-Null; return }

    Add-PubRecentPackage -Path $targetPath -Type $(if ($isScript) { 'Script' } else { 'Module' })
    $modTarget = if ($isScript) { $null } else { Resolve-PubModuleTarget -InputPath $targetPath -AllowPrompt:$false }
    $pkgName   = if ($isScript) { [System.IO.Path]::GetFileNameWithoutExtension($targetPath) } else { $modTarget.ModuleName }
    $typeLabel = if ($isScript) { 'script' } else { 'module' }; $targetVer = $txtPubVersion.Text.Trim(); $targetAuth = $txtPubAuthor.Text.Trim()
    if ([System.Windows.MessageBox]::Show($window, "Publish $typeLabel '$pkgName' (v$targetVer) to '$repo'?", 'Confirm Publish', 'YesNo', 'Question') -ne 'Yes') { return }

    Set-PubUiBusyState -IsBusy $true -AllowCancel $true; $lblPubUploadState.Text = 'Status: Validating...'
    $stageRoot = $null
    try {
        Enable-DotNetStrongCrypto | Out-Null
        if ([bool]$chkPubAutoMeta.IsChecked) {
            if ($isScript) { Sync-PubScriptMetadata -FilePath $targetPath }
            else { $modTarget = Sync-PubModuleMetadata -FolderPath $targetPath }
        }
        Write-PubLog "Validating $typeLabel '$pkgName' before upload..."
        $publishPath = $targetPath
        if ($isScript) {
            if (Get-Command Test-PSScriptFileInfo -ErrorAction SilentlyContinue) { Test-PSScriptFileInfo -Path $targetPath -ErrorAction Stop | Out-Null }
            else { Test-ScriptFileInfo -Path $targetPath -ErrorAction Stop | Out-Null }
        }
        else {
            Test-ModuleManifest -Path $modTarget.ManifestPath -ErrorAction Stop | Out-Null
            $publishPath = $modTarget.ModuleFolder
            if ((Split-Path $modTarget.ModuleFolder -Leaf) -ine $modTarget.ModuleName) {
                $stageRoot   = Join-Path ([System.IO.Path]::GetTempPath()) ("PSGalStage_" + [Guid]::NewGuid().ToString('N'))
                $stageModDir = Join-Path $stageRoot $modTarget.ModuleName
                New-Item -ItemType Directory -Path $stageModDir -Force | Out-Null
                Get-ChildItem -LiteralPath $modTarget.ModuleFolder -Force | Where-Object {
                    $_.Name -notin @('.git', '.vs', '.vscode', 'node_modules')
                } | ForEach-Object {
                    Copy-Item -LiteralPath $_.FullName -Destination $stageModDir -Recurse -Force
                }
                $publishPath = $stageModDir
                Write-PubLog "Staged module folder '$($modTarget.ModuleFolder)' as '$($modTarget.ModuleName)' for gallery upload." 'INFO'
            }
        }

        Write-PubLog "Starting background upload of $typeLabel '$pkgName' to $repo..."
        $psInst = [PowerShell]::Create()
        [void]$psInst.AddScript({
            param($PathArg, $KeyArg, $RepoArg, $IsScriptArg)
            $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'; $ConfirmPreference = 'None'
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            if (Get-Command Publish-PSResource -ErrorAction SilentlyContinue) { Write-Information 'Publishing via PSResourceGet (Publish-PSResource)...' -InformationAction Continue; Publish-PSResource -Path $PathArg -ApiKey $KeyArg -Repository $RepoArg -Confirm:$false -ErrorAction Stop }
            elseif ($IsScriptArg) { Write-Information 'Publishing script via PowerShellGet (Publish-Script)...' -InformationAction Continue; Publish-Script -Path $PathArg -NuGetApiKey $KeyArg -Repository $RepoArg -Force -Confirm:$false -ErrorAction Stop }
            else { Write-Information 'Publishing module via PowerShellGet (Publish-Module)...' -InformationAction Continue; Publish-Module -Path $PathArg -NuGetApiKey $KeyArg -Repository $RepoArg -Force -Confirm:$false -ErrorAction Stop }
        })
        [void]$psInst.AddArgument($publishPath); [void]$psInst.AddArgument($apiKey); [void]$psInst.AddArgument($repo); [void]$psInst.AddArgument($isScript)
        $script:PublishJob = @{ Instance = $psInst; AsyncResult = $psInst.BeginInvoke(); StartTime = Get-Date; PackageName = $pkgName; TypeLabel = $typeLabel; Repo = $repo; PublishedAuthor = $targetAuth; PublishedVersion = $targetVer; InfoIdx = 0; WarnIdx = 0; Cancelled = $false; StageRoot = $stageRoot }
        $pubUploadTimer.Start()
    }
    catch {
        if ($stageRoot -and (Test-Path -LiteralPath $stageRoot)) { Remove-Item -LiteralPath $stageRoot -Recurse -Force -ErrorAction SilentlyContinue }
        $lblPubUploadState.Text = 'Status: Failed'; Write-PubLog "Publish FAILED: $($_.Exception.Message)" 'ERROR'; [System.Windows.MessageBox]::Show($window, "Failed to publish ${typeLabel}:`n$($_.Exception.Message)", 'Publish Error', 'OK', 'Error') | Out-Null; Set-PubUiBusyState -IsBusy $false
    }
})

# Settings Events
$btnToggleApi.Add_Click({
    if ($txtSetApiKeyPlain.Visibility -eq [System.Windows.Visibility]::Collapsed) {
        $txtSetApiKeyPlain.Text = $pwdSetApiKey.Password; $pwdSetApiKey.Visibility = [System.Windows.Visibility]::Collapsed; $txtSetApiKeyPlain.Visibility = [System.Windows.Visibility]::Visible; $btnToggleApi.Content = 'Hide'
    } else {
        $pwdSetApiKey.Password = $txtSetApiKeyPlain.Text; $txtSetApiKeyPlain.Visibility = [System.Windows.Visibility]::Collapsed; $pwdSetApiKey.Visibility = [System.Windows.Visibility]::Visible; $btnToggleApi.Content = 'Show'
    }
})
$btnClearApi.Add_Click({
    $pwdSetApiKey.Password = ''; $txtSetApiKeyPlain.Text = ''; Save-ProtectedApiKey -PlainApiKey ''; Update-HeaderStatusBadges
    Set-Status -Message 'DPAPI-encrypted API key deleted from disk.' -Level 'Info'
})
$btnBrowseSave.Add_Click({
    $chosen = Select-FolderPathDialog -Title 'Select Default Download / Save Folder' -InitialPath $txtSetSavePath.Text -Owner $window
    if (-not [string]::IsNullOrWhiteSpace($chosen)) { $txtSetSavePath.Text = $chosen }
})
$btnSaveSettings.Add_Click({
    $script:Config.Username = $txtSetUser.Text.Trim(); $script:Config.DefaultSavePath = $txtSetSavePath.Text.Trim(); $script:Config.PreferredScope = [string]$cmbSetScope.SelectedItem
    $script:Config.PubDefaultCompany = $txtSetDefaultCompany.Text.Trim(); $script:Config.PubDefaultCopyright = $txtSetDefaultCopyright.Text.Trim(); $script:Config.AutoElevate = [bool]$chkAutoElevate.IsChecked
    Save-AppConfig; Save-ProtectedApiKey -PlainApiKey (Get-SettingsApiKeyValue)
    $txtPubUser.Text = $script:Config.Username; $txtPubAuthor.Text = $script:Config.Username
    if ([string]::IsNullOrWhiteSpace($txtPubCompany.Text))   { $txtPubCompany.Text   = $script:Config.PubDefaultCompany }
    if ([string]::IsNullOrWhiteSpace($txtPubCopyright.Text)) { $txtPubCopyright.Text = $script:Config.PubDefaultCopyright }
    Update-HeaderStatusBadges; Set-Status -Message 'Configuration saved to config.json and API key encrypted via Windows DPAPI.' -Level 'Success'
    [System.Windows.MessageBox]::Show($window, 'Settings saved and API key encrypted with Windows DPAPI.', 'Saved', 'OK', 'Information') | Out-Null
})

$window.Add_Closed({
    [Microsoft.Win32.SystemEvents]::remove_UserPreferenceChanged($prefChangedHandler)
    Save-PubStateToConfig
    $pubUploadTimer.Stop()
    if ($script:PublishJob) { try { $script:PublishJob.Instance.Dispose() } catch { } }
    try { [PSGalSuite.NativeMethods]::RestoreHiddenConsoleWindow() } catch { }
})

# ==============================================================================
# 12. FINAL STATE HYDRATION & LAUNCH
# ==============================================================================
$txtPubRepo.Text = $script:Config.PubRepository; $txtPubAuthor.Text = $script:Config.Username; $txtPubCompany.Text = $script:Config.PubDefaultCompany
$txtPubCopyright.Text = $script:Config.PubDefaultCopyright; $txtPubTags.Text = $script:Config.PubDefaultTags; $txtPubProjUri.Text = $script:Config.PubDefaultProjUri
$txtPubLicUri.Text = $script:Config.PubDefaultLicUri; $chkPubAutoMeta.IsChecked = [bool]$script:Config.PubAutoInjectMeta
if ($script:Config.PubPackageType -eq 'Module') { $rbPubModule.IsChecked = $true; $lblPubPath.Text = 'Module Folder:'; $txtPubPath.Text = $script:Config.PubLastModulePath }
else { $rbPubScript.IsChecked = $true; $lblPubPath.Text = 'Script (.ps1):'; $txtPubPath.Text = $script:Config.PubLastScriptPath }

Refresh-PubRecentDropdown -SelectPath $txtPubPath.Text
$script:IsInitializing = $false
if ($script:ConfigNeedsUpgrade) { Save-AppConfig }

Switch-MainTab 'Discover'
Switch-MySubTab 'Published'
Apply-Theme
Enable-DotNetStrongCrypto | Out-Null

$window.Add_SourceInitialized({
    Apply-Theme
    if ($script:ShowConsole) {
        try { [void][PSGalSuite.NativeMethods]::ShowConsoleWindow() } catch { }
    }
    else {
        try { [PSGalSuite.NativeMethods]::HideConsoleWindow() } catch { }
    }
    $wa = [System.Windows.SystemParameters]::WorkArea
    $maxW = [Math]::Max(720, $wa.Width - 20); $maxH = [Math]::Max(520, $wa.Height - 20)
    $window.MinWidth  = [Math]::Min($window.MinWidth, $maxW); $window.MinHeight = [Math]::Min($window.MinHeight, $maxH)
    if ($window.Width -gt $maxW)  { $window.Width  = $maxW }
    if ($window.Height -gt $maxH) { $window.Height = $maxH }
})

$window.Add_ContentRendered({
    $window.Activate() | Out-Null
    if (-not [string]::IsNullOrWhiteSpace($txtPubPath.Text)) {
        Import-PubTargetMetadata -TargetPath $txtPubPath.Text.Trim() -IsScript ([bool]$rbPubScript.IsChecked) -QuietMissing
    }
    Write-PubLog "Publisher ready (PS $($PSVersionTable.PSVersion))."
    if ([string]::IsNullOrWhiteSpace($script:Config.Username)) {
        Set-Status -Message 'Tip: Configure your PowerShell Gallery username and DPAPI API key in Settings & Keys.' -Level 'Info'
    }
    Invoke-GallerySearch -PageIndex 0
})

[void]$window.ShowDialog()

}
catch {
    $errDetails = "PSGallery Manager failed to start:`n`n$($_.Exception.Message)`n`nLocation: $($_.InvocationInfo.PositionMessage)"
    [System.Windows.MessageBox]::Show($errDetails, 'PSGallery Manager Startup Error', 'OK', 'Error') | Out-Null
}
finally {
    try { [PSGalSuite.NativeMethods]::RestoreHiddenConsoleWindow() } catch { }
}


# SIG # Begin signature block
# MII9HAYJKoZIhvcNAQcCoII9DTCCPQkCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCAfDphFCAn6Uqjs
# nRxgMf9S0QN/tYxDHu5iqfufSTBXJKCCId4wggXMMIIDtKADAgECAhBUmNLR1FsZ
# lUgTecgRwIeZMA0GCSqGSIb3DQEBDAUAMHcxCzAJBgNVBAYTAlVTMR4wHAYDVQQK
# ExVNaWNyb3NvZnQgQ29ycG9yYXRpb24xSDBGBgNVBAMTP01pY3Jvc29mdCBJZGVu
# dGl0eSBWZXJpZmljYXRpb24gUm9vdCBDZXJ0aWZpY2F0ZSBBdXRob3JpdHkgMjAy
# MDAeFw0yMDA0MTYxODM2MTZaFw00NTA0MTYxODQ0NDBaMHcxCzAJBgNVBAYTAlVT
# MR4wHAYDVQQKExVNaWNyb3NvZnQgQ29ycG9yYXRpb24xSDBGBgNVBAMTP01pY3Jv
# c29mdCBJZGVudGl0eSBWZXJpZmljYXRpb24gUm9vdCBDZXJ0aWZpY2F0ZSBBdXRo
# b3JpdHkgMjAyMDCCAiIwDQYJKoZIhvcNAQEBBQADggIPADCCAgoCggIBALORKgeD
# Bmf9np3gx8C3pOZCBH8Ppttf+9Va10Wg+3cL8IDzpm1aTXlT2KCGhFdFIMeiVPvH
# or+Kx24186IVxC9O40qFlkkN/76Z2BT2vCcH7kKbK/ULkgbk/WkTZaiRcvKYhOuD
# PQ7k13ESSCHLDe32R0m3m/nJxxe2hE//uKya13NnSYXjhr03QNAlhtTetcJtYmrV
# qXi8LW9J+eVsFBT9FMfTZRY33stuvF4pjf1imxUs1gXmuYkyM6Nix9fWUmcIxC70
# ViueC4fM7Ke0pqrrBc0ZV6U6CwQnHJFnni1iLS8evtrAIMsEGcoz+4m+mOJyoHI1
# vnnhnINv5G0Xb5DzPQCGdTiO0OBJmrvb0/gwytVXiGhNctO/bX9x2P29Da6SZEi3
# W295JrXNm5UhhNHvDzI9e1eM80UHTHzgXhgONXaLbZ7LNnSrBfjgc10yVpRnlyUK
# xjU9lJfnwUSLgP3B+PR0GeUw9gb7IVc+BhyLaxWGJ0l7gpPKWeh1R+g/OPTHU3mg
# trTiXFHvvV84wRPmeAyVWi7FQFkozA8kwOy6CXcjmTimthzax7ogttc32H83rwjj
# O3HbbnMbfZlysOSGM1l0tRYAe1BtxoYT2v3EOYI9JACaYNq6lMAFUSw0rFCZE4e7
# swWAsk0wAly4JoNdtGNz764jlU9gKL431VulAgMBAAGjVDBSMA4GA1UdDwEB/wQE
# AwIBhjAPBgNVHRMBAf8EBTADAQH/MB0GA1UdDgQWBBTIftJqhSobyhmYBAcnz1AQ
# T2ioojAQBgkrBgEEAYI3FQEEAwIBADANBgkqhkiG9w0BAQwFAAOCAgEAr2rd5hnn
# LZRDGU7L6VCVZKUDkQKL4jaAOxWiUsIWGbZqWl10QzD0m/9gdAmxIR6QFm3FJI9c
# Zohj9E/MffISTEAQiwGf2qnIrvKVG8+dBetJPnSgaFvlVixlHIJ+U9pW2UYXeZJF
# xBA2CFIpF8svpvJ+1Gkkih6PsHMNzBxKq7Kq7aeRYwFkIqgyuH4yKLNncy2RtNwx
# AQv3Rwqm8ddK7VZgxCwIo3tAsLx0J1KH1r6I3TeKiW5niB31yV2g/rarOoDXGpc8
# FzYiQR6sTdWD5jw4vU8w6VSp07YEwzJ2YbuwGMUrGLPAgNW3lbBeUU0i/OxYqujY
# lLSlLu2S3ucYfCFX3VVj979tzR/SpncocMfiWzpbCNJbTsgAlrPhgzavhgplXHT2
# 6ux6anSg8Evu75SjrFDyh+3XOjCDyft9V77l4/hByuVkrrOj7FjshZrM77nq81YY
# uVxzmq/FdxeDWds3GhhyVKVB0rYjdaNDmuV3fJZ5t0GNv+zcgKCf0Xd1WF81E+Al
# GmcLfc4l+gcK5GEh2NQc5QfGNpn0ltDGFf5Ozdeui53bFv0ExpK91IjmqaOqu/dk
# ODtfzAzQNb50GQOmxapMomE2gj4d8yu8l13bS3g7LfU772Aj6PXsCyM2la+YZr9T
# 03u4aUoqlmZpxJTG9F9urJh4iIAGXKKy7aIwggacMIIEhKADAgECAhMzAA5QoBzA
# 6RqoUzgTAAAADlCgMA0GCSqGSIb3DQEBDAUAMFoxCzAJBgNVBAYTAlVTMR4wHAYD
# VQQKExVNaWNyb3NvZnQgQ29ycG9yYXRpb24xKzApBgNVBAMTIk1pY3Jvc29mdCBJ
# RCBWZXJpZmllZCBDUyBFT0MgQ0EgMDMwHhcNMjYxMjIzMDA0NTU1WhcNMjYxMjI2
# MDA0NTU1WjBdMQswCQYDVQQGEwJVUzELMAkGA1UECBMCcGExETAPBgNVBAcTCEFu
# bnZpbGxlMRYwFAYDVQQKEw1EYW5ueSBXYXJlaGFtMRYwFAYDVQQDEw1EYW5ueSBX
# YXJlaGFtMIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAiTAUMp6jgfJZ
# t2Obo1DtszAzjKqmTTOAUBiJdsKbK7j9/Ke3Li4xUsdYWAvYZJqHvZvd70caa1pY
# Fnk/4t4mVFeEhLrFSkLA3y9t/tiwFHsvaChOSsIEKo/u888ELANwjYVb24NMh2n5
# NR+zqrz3z91axyZiB0MBnRhM+Q2LegC9mzVTmyhKOMbQQTkObM/0sLxqeK+668xz
# H7FCepttVPUIBVYlo1G9EXzz0LeX9u0PhJLwQsLcshjBzP+Lw8+0jhvCCJAHXLnL
# Of21IGsDIqtgxLf0Nhj++QFGRcj601PbXzUhFINxS8GaUjxPZc7Nd0wwmVu6voe5
# Q9KotGxQkz3Amg93bL4qDwDfGQFF60z8ZuxXrLaC4t9D/OkCppisVSAAFgQfpR2N
# KfHzVzHHTwN7dqhyDACcsMIB67DBFq3q4ymAXBD75yF5bhGmZWZVVXuraRUrVJxU
# uq2mDExwiedKbVQysvoDVLlo3xLr/+3qYDNJertIjGZEaqX1YGe1AgMBAAGjggHW
# MIIB0jAMBgNVHRMBAf8EAjAAMA4GA1UdDwEB/wQEAwIHgDA9BgNVHSUENjA0Bgor
# BgEEAYI3YQEABggrBgEFBQcDAwYcKwYBBAGCN2GCzMacVYPZpoJ1g5y2qSaCwfeU
# ZjAdBgNVHQ4EFgQU2wDWOZDbuEbBZaIuOqdy9w88onUwHwYDVR0jBBgwFoAUa16l
# NMMFxWJKIVqOq3NgYtSsY4UwZwYDVR0fBGAwXjBcoFqgWIZWaHR0cDovL3d3dy5t
# aWNyb3NvZnQuY29tL3BraW9wcy9jcmwvTWljcm9zb2Z0JTIwSUQlMjBWZXJpZmll
# ZCUyMENTJTIwRU9DJTIwQ0ElMjAwMy5jcmwwdAYIKwYBBQUHAQEEaDBmMGQGCCsG
# AQUFBzAChlhodHRwOi8vd3d3Lm1pY3Jvc29mdC5jb20vcGtpb3BzL2NlcnRzL01p
# Y3Jvc29mdCUyMElEJTIwVmVyaWZpZWQlMjBDUyUyMEVPQyUyMENBJTIwMDMuY3J0
# MFQGA1UdIARNMEswSQYEVR0gADBBMD8GCCsGAQUFBwIBFjNodHRwOi8vd3d3Lm1p
# Y3Jvc29mdC5jb20vcGtpb3BzL0RvY3MvUmVwb3NpdG9yeS5odG0wDQYJKoZIhvcN
# AQEMBQADggIBAC1kWY+lIQpI/hIsKkaJzsOqKLeXlASV3k0M48MwgzmSh5/vGU09
# RYMtqQI+t2mmcJr9166c4MOUD8IwHIxSGh+lvsT4K+eap81ExdG+Y/z/y2N33aAO
# C3s1rI2rSydMBjwDjF92uG/bDB1gYfXgQxWKosjfH14on3shIHZ14hB7+7+1+xTS
# Jevda7AmaVDpzwSyn9oeBw0wWj+7TibguPG2Ug5Zoy15/H2x3v3lIiuIz0SpFUaR
# YLKSID1ywn7FlPUP7rUrjoJkn3SI3RvBieZRgvgYIW29dSeWCOiDhiYyef35NSrU
# J28o15bfSXYDMd1stp3z2CjbfsuoJ4YyZTqd/Se/sazINYlIncVsj81uRgrpAMn8
# joNmPAXlPC+fV57wMLanoqssN+V8JMUougxZ4O2yqfsjBBwXF1IULm4Eg4B2V8DU
# WSrKlnVdHMHZFPgbFEo/7372AqjfU37/L0uvEZThEPbe5m1d/Hnz2C1g5oLf8pUx
# cpyMd57cN4v5XcyMQDxtbujlVr2lCXm2CUFydhWJjBsnK8dHtOy9zS+oL+66UKZt
# 8mvTafxOwrQ605P1C3jmkoqUbqFWOgb/ooUAP22nDnD1us9z6F/GWrNKQk/D/D5+
# fznpMk10LnIN076UhamQdPL8eLKtOwoFL5bboMuTGCU2nxkpMvNM3hR6MIIGnDCC
# BISgAwIBAgITMwAOUKAcwOkaqFM4EwAAAA5QoDANBgkqhkiG9w0BAQwFADBaMQsw
# CQYDVQQGEwJVUzEeMBwGA1UEChMVTWljcm9zb2Z0IENvcnBvcmF0aW9uMSswKQYD
# VQQDEyJNaWNyb3NvZnQgSUQgVmVyaWZpZWQgQ1MgRU9DIENBIDAzMB4XDTI2MTIy
# MzAwNDU1NVoXDTI2MTIyNjAwNDU1NVowXTELMAkGA1UEBhMCVVMxCzAJBgNVBAgT
# AnBhMREwDwYDVQQHEwhBbm52aWxsZTEWMBQGA1UEChMNRGFubnkgV2FyZWhhbTEW
# MBQGA1UEAxMNRGFubnkgV2FyZWhhbTCCAaIwDQYJKoZIhvcNAQEBBQADggGPADCC
# AYoCggGBAIkwFDKeo4HyWbdjm6NQ7bMwM4yqpk0zgFAYiXbCmyu4/fynty4uMVLH
# WFgL2GSah72b3e9HGmtaWBZ5P+LeJlRXhIS6xUpCwN8vbf7YsBR7L2goTkrCBCqP
# 7vPPBCwDcI2FW9uDTIdp+TUfs6q898/dWscmYgdDAZ0YTPkNi3oAvZs1U5soSjjG
# 0EE5DmzP9LC8anivuuvMcx+xQnqbbVT1CAVWJaNRvRF889C3l/btD4SS8ELC3LIY
# wcz/i8PPtI4bwgiQB1y5yzn9tSBrAyKrYMS39DYY/vkBRkXI+tNT2181IRSDcUvB
# mlI8T2XOzXdMMJlbur6HuUPSqLRsUJM9wJoPd2y+Kg8A3xkBRetM/GbsV6y2guLf
# Q/zpAqaYrFUgABYEH6UdjSnx81cxx08De3aocgwAnLDCAeuwwRat6uMpgFwQ++ch
# eW4RpmVmVVV7q2kVK1ScVLqtpgxMcInnSm1UMrL6A1S5aN8S6//t6mAzSXq7SIxm
# RGql9WBntQIDAQABo4IB1jCCAdIwDAYDVR0TAQH/BAIwADAOBgNVHQ8BAf8EBAMC
# B4AwPQYDVR0lBDYwNAYKKwYBBAGCN2EBAAYIKwYBBQUHAwMGHCsGAQQBgjdhgszG
# nFWD2aaCdYOctqkmgsH3lGYwHQYDVR0OBBYEFNsA1jmQ27hGwWWiLjqncvcPPKJ1
# MB8GA1UdIwQYMBaAFGtepTTDBcViSiFajqtzYGLUrGOFMGcGA1UdHwRgMF4wXKBa
# oFiGVmh0dHA6Ly93d3cubWljcm9zb2Z0LmNvbS9wa2lvcHMvY3JsL01pY3Jvc29m
# dCUyMElEJTIwVmVyaWZpZWQlMjBDUyUyMEVPQyUyMENBJTIwMDMuY3JsMHQGCCsG
# AQUFBwEBBGgwZjBkBggrBgEFBQcwAoZYaHR0cDovL3d3dy5taWNyb3NvZnQuY29t
# L3BraW9wcy9jZXJ0cy9NaWNyb3NvZnQlMjBJRCUyMFZlcmlmaWVkJTIwQ1MlMjBF
# T0MlMjBDQSUyMDAzLmNydDBUBgNVHSAETTBLMEkGBFUdIAAwQTA/BggrBgEFBQcC
# ARYzaHR0cDovL3d3dy5taWNyb3NvZnQuY29tL3BraW9wcy9Eb2NzL1JlcG9zaXRv
# cnkuaHRtMA0GCSqGSIb3DQEBDAUAA4ICAQAtZFmPpSEKSP4SLCpGic7Dqii3l5QE
# ld5NDOPDMIM5koef7xlNPUWDLakCPrdppnCa/deunODDlA/CMByMUhofpb7E+Cvn
# mqfNRMXRvmP8/8tjd92gDgt7NayNq0snTAY8A4xfdrhv2wwdYGH14EMViqLI3x9e
# KJ97ISB2deIQe/u/tfsU0iXr3WuwJmlQ6c8Esp/aHgcNMFo/u04m4LjxtlIOWaMt
# efx9sd795SIriM9EqRVGkWCykiA9csJ+xZT1D+61K46CZJ90iN0bwYnmUYL4GCFt
# vXUnlgjog4YmMnn9+TUq1CdvKNeW30l2AzHdbLad89go237LqCeGMmU6nf0nv7Gs
# yDWJSJ3FbI/NbkYK6QDJ/I6DZjwF5Twvn1ee8DC2p6KrLDflfCTFKLoMWeDtsqn7
# IwQcFxdSFC5uBIOAdlfA1FkqypZ1XRzB2RT4GxRKP+9+9gKo31N+/y9LrxGU4RD2
# 3uZtXfx589gtYOaC3/KVMXKcjHee3DeL+V3MjEA8bW7o5Va9pQl5tglBcnYViYwb
# JyvHR7Tsvc0vqC/uulCmbfJr02n8TsK0OtOT9Qt45pKKlG6hVjoG/6KFAD9tpw5w
# 9brPc+hfxlqzSkJPw/w+fn856TJNdC5yDdO+lIWpkHTy/HiyrTsKBS+W26DLkxgl
# Np8ZKTLzTN4UejCCBygwggUQoAMCAQICEzMAAAAVBT5uGY6TKdkAAAAAABUwDQYJ
# KoZIhvcNAQEMBQAwYzELMAkGA1UEBhMCVVMxHjAcBgNVBAoTFU1pY3Jvc29mdCBD
# b3Jwb3JhdGlvbjE0MDIGA1UEAxMrTWljcm9zb2Z0IElEIFZlcmlmaWVkIENvZGUg
# U2lnbmluZyBQQ0EgMjAyMTAeFw0yNjAzMjYxODExMjhaFw0zMTAzMjYxODExMjha
# MFoxCzAJBgNVBAYTAlVTMR4wHAYDVQQKExVNaWNyb3NvZnQgQ29ycG9yYXRpb24x
# KzApBgNVBAMTIk1pY3Jvc29mdCBJRCBWZXJpZmllZCBDUyBFT0MgQ0EgMDMwggIi
# MA0GCSqGSIb3DQEBAQUAA4ICDwAwggIKAoICAQDg9Ms9AqovDnMePvMOe+KybhCd
# 8+lokzYORlS3kBVXseecbyGwBcsenlm5bLtMGPjiIFLzBQF+ghlVV/U29q5GcdeE
# EBCHTTGhL2koIrLc4UrliMRcbv9mOMtR/l7/xAmv0Fx4BJHn1dHt37fvrBqXmKjK
# fGf5DpyO/+hnV7TEreMtS19iO+bjZ/9Hnpg3PCk0e7YSbRTFkx97FZwRWpC4s3Ne
# pRfRXQh/WMAj7JmsYeVZohi4TF5yW2JMrJZqwHcyzJZYtD2Hlno5ZEJkdiZcEaxH
# OobmwO06Z1J9c23ps9PGIhGaq1sKLEAz9Doc5rLkYWGteDrscKhAp2kIc/oYlH9I
# j6BkOqqgWINEkEtC8ZNG1Mak+h3o65aj0iQKmdxW7IZaHO5cuyoMi+KtYfXeIIg3
# sVIbS2EL8kUtsDGdEqNqAq/isqTi1jXqLe6iKp1ni1SPdvPW9G03CTsYF68b/yuI
# QRwbdoBCXemMNJCS0dorCRY4b2WAAy4ng7SANcEgrBgZf535+QfLU5hGzrKjIpbM
# abauWb5FKWUKkMsPcXFkXRWO4noKPm4KWlFypqOpbJ/KONVReIlxHQRegAOBzIhR
# B7gr9IDQ1sc2MgOgQ+xVGW4oq4HD0mfAiwiyLskZrkaQ7JoanYjBNcR9RS26YxAV
# bcBtLitFTzCIEg5ZdQIDAQABo4IB3DCCAdgwDgYDVR0PAQH/BAQDAgGGMBAGCSsG
# AQQBgjcVAQQDAgEAMB0GA1UdDgQWBBRrXqU0wwXFYkohWo6rc2Bi1KxjhTBUBgNV
# HSAETTBLMEkGBFUdIAAwQTA/BggrBgEFBQcCARYzaHR0cDovL3d3dy5taWNyb3Nv
# ZnQuY29tL3BraW9wcy9Eb2NzL1JlcG9zaXRvcnkuaHRtMBkGCSsGAQQBgjcUAgQM
# HgoAUwB1AGIAQwBBMBIGA1UdEwEB/wQIMAYBAf8CAQAwHwYDVR0jBBgwFoAU2UEp
# sA8PY2zvadf1zSmepEhqMOYwcAYDVR0fBGkwZzBloGOgYYZfaHR0cDovL3d3dy5t
# aWNyb3NvZnQuY29tL3BraW9wcy9jcmwvTWljcm9zb2Z0JTIwSUQlMjBWZXJpZmll
# ZCUyMENvZGUlMjBTaWduaW5nJTIwUENBJTIwMjAyMS5jcmwwfQYIKwYBBQUHAQEE
# cTBvMG0GCCsGAQUFBzAChmFodHRwOi8vd3d3Lm1pY3Jvc29mdC5jb20vcGtpb3Bz
# L2NlcnRzL01pY3Jvc29mdCUyMElEJTIwVmVyaWZpZWQlMjBDb2RlJTIwU2lnbmlu
# ZyUyMFBDQSUyMDIwMjEuY3J0MA0GCSqGSIb3DQEBDAUAA4ICAQBdbiI8zwXLX8gl
# JEh/8Q22UMCUhWBO46Z9FPhwOR3mdlqRVLkYOon/MczUwrjDhx3X99SPH5PSflkG
# oTvnO9ZWHM5YFVYpO7NYuB+mfVSGAGZwiGOASWk0i2B7vn9nElJJmoiXxugfH5Yd
# BsrUgTt0AFNXkzmqTgk+S1Hxb1u/0HCqEHVZPk2A/6eJXYbtpRM5Fcz00jisUl9B
# RZgSebODV85bBzOveqyC3f0PnHCxRJNhMb8xP/sB/VI7pf2rheSV7zqUSv8vn/fI
# MblXeaVIlpqoq8SP9BJMjE/CoVXJxnkZQRM1Fa7kN9yztvReOhxSgPgpZx/Xl/jk
# wyEFVJTBfBp3sTgfIc/pmqv2ehtakL2AEj78EmOPQohxJT3wyX+P78GA25tLpAvz
# j3RMMHd8z18ZuuVi+60MAzGpOASH1L8Nlr3fZRZnQO+pyye2DCvYmHaIfdUgYJqn
# 7noxxGVv89+RaETh1tgCDvwNpFCSG7vl5A4ako+2fx409r9TWjXC7Oif1IQ5ZJzB
# 4Rf8GvBiHYjvMmHpledp1FGRLdSRFVpC3/OKpZY6avIqZp7+8pP/WQP903DdgrvA
# T6W4xPOBxXPa4tGksN3SuqJaiFYHSNyeBufn8iseujW4IbBSbHD4BPqbF3qZ+7nG
# 9d/d/G2/Lx4kH9cCmBfmsZdSkHmukDCCB54wggWGoAMCAQICEzMAAAAHh6M0o3ul
# jhwAAAAAAAcwDQYJKoZIhvcNAQEMBQAwdzELMAkGA1UEBhMCVVMxHjAcBgNVBAoT
# FU1pY3Jvc29mdCBDb3Jwb3JhdGlvbjFIMEYGA1UEAxM/TWljcm9zb2Z0IElkZW50
# aXR5IFZlcmlmaWNhdGlvbiBSb290IENlcnRpZmljYXRlIEF1dGhvcml0eSAyMDIw
# MB4XDTIxMDQwMTIwMDUyMFoXDTM2MDQwMTIwMTUyMFowYzELMAkGA1UEBhMCVVMx
# HjAcBgNVBAoTFU1pY3Jvc29mdCBDb3Jwb3JhdGlvbjE0MDIGA1UEAxMrTWljcm9z
# b2Z0IElEIFZlcmlmaWVkIENvZGUgU2lnbmluZyBQQ0EgMjAyMTCCAiIwDQYJKoZI
# hvcNAQEBBQADggIPADCCAgoCggIBALLwwK8ZiCji3VR6TElsaQhVCbRS/3pK+MHr
# JSj3Zxd3KU3rlfL3qrZilYKJNqztA9OQacr1AwoNcHbKBLbsQAhBnIB34zxf52bD
# pIO3NJlfIaTE/xrweLoQ71lzCHkD7A4As1Bs076Iu+mA6cQzsYYH/Cbl1icwQ6C6
# 5rU4V9NQhNUwgrx9rGQ//h890Q8JdjLLw0nV+ayQ2Fbkd242o9kH82RZsH3HEyqj
# AB5a8+Ae2nPIPc8sZU6ZE7iRrRZywRmrKDp5+TcmJX9MRff241UaOBs4NmHOyke8
# oU1TYrkxh+YeHgfWo5tTgkoSMoayqoDpHOLJs+qG8Tvh8SnifW2Jj3+ii11TS8/F
# GngEaNAWrbyfNrC69oKpRQXY9bGH6jn9NEJv9weFxhTwyvx9OJLXmRGbAUXN1U9n
# f4lXezky6Uh/cgjkVd6CGUAf0K+Jw+GE/5VpIVbcNr9rNE50Sbmy/4RTCEGvOq3G
# hjITbCa4crCzTTHgYYjHs1NbOc6brH+eKpWLtr+bGecy9CrwQyx7S/BfYJ+ozst7
# +yZtG2wR461uckFu0t+gCwLdN0A6cFtSRtR8bvxVFyWwTtgMMFRuBa3vmUOTnfKL
# sLefRaQcVTgRnzeLzdpt32cdYKp+dhr2ogc+qM6K4CBI5/j4VFyC4QFeUP2YAidL
# tvpXRRo3AgMBAAGjggI1MIICMTAOBgNVHQ8BAf8EBAMCAYYwEAYJKwYBBAGCNxUB
# BAMCAQAwHQYDVR0OBBYEFNlBKbAPD2Ns72nX9c0pnqRIajDmMFQGA1UdIARNMEsw
# SQYEVR0gADBBMD8GCCsGAQUFBwIBFjNodHRwOi8vd3d3Lm1pY3Jvc29mdC5jb20v
# cGtpb3BzL0RvY3MvUmVwb3NpdG9yeS5odG0wGQYJKwYBBAGCNxQCBAweCgBTAHUA
# YgBDAEEwDwYDVR0TAQH/BAUwAwEB/zAfBgNVHSMEGDAWgBTIftJqhSobyhmYBAcn
# z1AQT2ioojCBhAYDVR0fBH0wezB5oHegdYZzaHR0cDovL3d3dy5taWNyb3NvZnQu
# Y29tL3BraW9wcy9jcmwvTWljcm9zb2Z0JTIwSWRlbnRpdHklMjBWZXJpZmljYXRp
# b24lMjBSb290JTIwQ2VydGlmaWNhdGUlMjBBdXRob3JpdHklMjAyMDIwLmNybDCB
# wwYIKwYBBQUHAQEEgbYwgbMwgYEGCCsGAQUFBzAChnVodHRwOi8vd3d3Lm1pY3Jv
# c29mdC5jb20vcGtpb3BzL2NlcnRzL01pY3Jvc29mdCUyMElkZW50aXR5JTIwVmVy
# aWZpY2F0aW9uJTIwUm9vdCUyMENlcnRpZmljYXRlJTIwQXV0aG9yaXR5JTIwMjAy
# MC5jcnQwLQYIKwYBBQUHMAGGIWh0dHA6Ly9vbmVvY3NwLm1pY3Jvc29mdC5jb20v
# b2NzcDANBgkqhkiG9w0BAQwFAAOCAgEAfyUqnv7Uq+rdZgrbVyNMul5skONbhls5
# fccPlmIbzi+OwVdPQ4H55v7VOInnmezQEeW4LqK0wja+fBznANbXLB0KrdMCbHQp
# bLvG6UA/Xv2pfpVIE1CRFfNF4XKO8XYEa3oW8oVH+KZHgIQRIwAbyFKQ9iyj4aOW
# eAzwk+f9E5StNp5T8FG7/VEURIVWArbAzPt9ThVN3w1fAZkF7+YU9kbq1bCR2YD+
# MtunSQ1Rft6XG7b4e0ejRA7mB2IoX5hNh3UEauY0byxNRG+fT2MCEhQl9g2i2fs6
# VOG19CNep7SquKaBjhWmirYyANb0RJSLWjinMLXNOAga10n8i9jqeprzSMU5ODmr
# MCJE12xS/NWShg/tuLjAsKP6SzYZ+1Ry358ZTFcx0FS/mx2vSoU8s8HRvy+rnXqy
# UJ9HBqS0DErVLjQwK8VtsBdekBmdTbQVoCgPCqr+PDPB3xajYnzevs7eidBsM71P
# INK2BoE2UfMwxCCX3mccFgx6UsQeRSdVVVNSyALQe6PT12418xon2iDGE81OGCre
# LzDcMAZnrUAx4XQLUz6ZTl65yPUiOh3k7Yww94lDf+8oG2oZmDh5O1Qe38E+M3vh
# KwmzIeoB1dVLlz4i3IpaDcR+iuGjH2TdaC1ZOmBXiCRKJLj4DT2uhJ04ji+tHD6n
# 58vhavFIrmcxghqUMIIakAIBATBxMFoxCzAJBgNVBAYTAlVTMR4wHAYDVQQKExVN
# aWNyb3NvZnQgQ29ycG9yYXRpb24xKzApBgNVBAMTIk1pY3Jvc29mdCBJRCBWZXJp
# ZmllZCBDUyBFT0MgQ0EgMDMCEzMADlCgHMDpGqhTOBMAAAAOUKAwDQYJYIZIAWUD
# BAIBBQCgXjAQBgorBgEEAYI3AgEMMQIwADAZBgkqhkiG9w0BCQMxDAYKKwYBBAGC
# NwIBBDAvBgkqhkiG9w0BCQQxIgQgq20GYf5s+Sns3MB96gnCMv6yLMKz1q3GKJ8M
# +UbNo2wwDQYJKoZIhvcNAQEBBQAEggGAfEl+9f1RZdE9uW7YjThLJGXCetYsvW0Y
# HMY60qJUUiJeg/DAKJ7NGkJkFmL9UmT8hvTlawMjMPLk2OD9PkMvPzFOxD8UGZ2M
# Vg1H95qAuRUsKq9q0zHcOyG7O3XXnb0fwS0XgCRC6ZuZPsmYJ0iYUc7/2HzcTNJ1
# knVqEebKLgZRaT2Alx3BNrIuBuRSYKmEI0cpWnzPImn8vmfQmqKYHskL/GCLKBEQ
# nK/F/TN/ngQFJ6EHKIijaypjTfMY9TJdrgPhI1vAmTIHn7DDnX8Esmk+69g8qtOC
# L4zV+wB+OY75+UmWng1r1Kslh2PoLfVxuJK9leIkX/jN0jA/EpD2Steu0kWzeql6
# ybANBqCuQgoGMrMqRYwZgFdAvjGNHk6ztmBBe6vP7dr6sEFV4fXbutCw4HSenAX5
# D8dyclLGzcHWuDGBxVwTxWLXcD9XbPLu7ihj9BYQWfjZ14lrRU3rmLhB4z7GzQcP
# tSVH9y5MhKGpU6EO9wyeft2mlGShhce6oYIYFDCCGBAGCisGAQQBgjcDAwExghgA
# MIIX/AYJKoZIhvcNAQcCoIIX7TCCF+kCAQMxDzANBglghkgBZQMEAgEFADCCAWIG
# CyqGSIb3DQEJEAEEoIIBUQSCAU0wggFJAgEBBgorBgEEAYRZCgMBMDEwDQYJYIZI
# AWUDBAIBBQAEIHEXC1zPDjZWxhcljVpZfYebpRD8F1CFMo4OA/v26DW9AgZrJPFf
# IW0YEzIwMjYxMjIzMTUyODI3Ljg2OFowBIACAfSggeGkgd4wgdsxCzAJBgNVBAYT
# AlVTMRMwEQYDVQQIEwpXYXNoaW5ndG9uMRAwDgYDVQQHEwdSZWRtb25kMR4wHAYD
# VQQKExVNaWNyb3NvZnQgQ29ycG9yYXRpb24xJTAjBgNVBAsTHE1pY3Jvc29mdCBB
# bWVyaWNhIE9wZXJhdGlvbnMxJzAlBgNVBAsTHm5TaGllbGQgVFNTIEVTTjo3ODAw
# LTA1RTAtRDk0NzE1MDMGA1UEAxMsTWljcm9zb2Z0IFB1YmxpYyBSU0EgVGltZSBT
# dGFtcGluZyBBdXRob3JpdHmggg8hMIIHgjCCBWqgAwIBAgITMwAAAAXlzw//Zi7J
# hwAAAAAABTANBgkqhkiG9w0BAQwFADB3MQswCQYDVQQGEwJVUzEeMBwGA1UEChMV
# TWljcm9zb2Z0IENvcnBvcmF0aW9uMUgwRgYDVQQDEz9NaWNyb3NvZnQgSWRlbnRp
# dHkgVmVyaWZpY2F0aW9uIFJvb3QgQ2VydGlmaWNhdGUgQXV0aG9yaXR5IDIwMjAw
# HhcNMjAxMTE5MjAzMjMxWhcNMzUxMTE5MjA0MjMxWjBhMQswCQYDVQQGEwJVUzEe
# MBwGA1UEChMVTWljcm9zb2Z0IENvcnBvcmF0aW9uMTIwMAYDVQQDEylNaWNyb3Nv
# ZnQgUHVibGljIFJTQSBUaW1lc3RhbXBpbmcgQ0EgMjAyMDCCAiIwDQYJKoZIhvcN
# AQEBBQADggIPADCCAgoCggIBAJ5851Jj/eDFnwV9Y7UGIqMcHtfnlzPREwW9ZUZH
# d5HBXXBvf7KrQ5cMSqFSHGqg2/qJhYqOQxwuEQXG8kB41wsDJP5d0zmLYKAY8Zxv
# 3lYkuLDsfMuIEqvGYOPURAH+Ybl4SJEESnt0MbPEoKdNihwM5xGv0rGofJ1qOYST
# Ncc55EbBT7uq3wx3mXhtVmtcCEr5ZKTkKKE1CxZvNPWdGWJUPC6e4uRfWHIhZcgC
# sJ+sozf5EeH5KrlFnxpjKKTavwfFP6XaGZGWUG8TZaiTogRoAlqcevbiqioUz1Yt
# 4FRK53P6ovnUfANjIgM9JDdJ4e0qiDRm5sOTiEQtBLGd9Vhd1MadxoGcHrRCsS5r
# O9yhv2fjJHrmlQ0EIXmp4DhDBieKUGR+eZ4CNE3ctW4uvSDQVeSp9h1SaPV8UWEf
# yTxgGjOsRpeexIveR1MPTVf7gt8hY64XNPO6iyUGsEgt8c2PxF87E+CO7A28TpjN
# q5eLiiunhKbq0XbjkNoU5JhtYUrlmAbpxRjb9tSreDdtACpm3rkpxp7AQndnI0Sh
# u/fk1/rE3oWsDqMX3jjv40e8KN5YsJBnczyWB4JyeeFMW3JBfdeAKhzohFe8U5w9
# WuvcP1E8cIxLoKSDzCCBOu0hWdjzKNu8Y5SwB1lt5dQhABYyzR3dxEO/T1K/BVF3
# rV69AgMBAAGjggIbMIICFzAOBgNVHQ8BAf8EBAMCAYYwEAYJKwYBBAGCNxUBBAMC
# AQAwHQYDVR0OBBYEFGtpKDo1L0hjQM972K9J6T7ZPdshMFQGA1UdIARNMEswSQYE
# VR0gADBBMD8GCCsGAQUFBwIBFjNodHRwOi8vd3d3Lm1pY3Jvc29mdC5jb20vcGtp
# b3BzL0RvY3MvUmVwb3NpdG9yeS5odG0wEwYDVR0lBAwwCgYIKwYBBQUHAwgwGQYJ
# KwYBBAGCNxQCBAweCgBTAHUAYgBDAEEwDwYDVR0TAQH/BAUwAwEB/zAfBgNVHSME
# GDAWgBTIftJqhSobyhmYBAcnz1AQT2ioojCBhAYDVR0fBH0wezB5oHegdYZzaHR0
# cDovL3d3dy5taWNyb3NvZnQuY29tL3BraW9wcy9jcmwvTWljcm9zb2Z0JTIwSWRl
# bnRpdHklMjBWZXJpZmljYXRpb24lMjBSb290JTIwQ2VydGlmaWNhdGUlMjBBdXRo
# b3JpdHklMjAyMDIwLmNybDCBlAYIKwYBBQUHAQEEgYcwgYQwgYEGCCsGAQUFBzAC
# hnVodHRwOi8vd3d3Lm1pY3Jvc29mdC5jb20vcGtpb3BzL2NlcnRzL01pY3Jvc29m
# dCUyMElkZW50aXR5JTIwVmVyaWZpY2F0aW9uJTIwUm9vdCUyMENlcnRpZmljYXRl
# JTIwQXV0aG9yaXR5JTIwMjAyMC5jcnQwDQYJKoZIhvcNAQEMBQADggIBAF+Idsd+
# bbVaFXXnTHho+k7h2ESZJRWluLE0Oa/pO+4ge/XEizXvhs0Y7+KVYyb4nHlugBes
# nFqBGEdC2IWmtKMyS1OWIviwpnK3aL5JedwzbeBF7POyg6IGG/XhhJ3UqWeWTO+C
# zb1c2NP5zyEh89F72u9UIw+IfvM9lzDmc2O2END7MPnrcjWdQnrLn1Ntday7JSyr
# DvBdmgbNnCKNZPmhzoa8PccOiQljjTW6GePe5sGFuRHzdFt8y+bN2neF7Zu8hTO1
# I64XNGqst8S+w+RUdie8fXC1jKu3m9KGIqF4aldrYBamyh3g4nJPj/LR2CBaLyD+
# 2BuGZCVmoNR/dSpRCxlot0i79dKOChmoONqbMI8m04uLaEHAv4qwKHQ1vBzbV/nG
# 89LDKbRSSvijmwJwxRxLLpMQ/u4xXxFfR4f/gksSkbJp7oqLwliDm/h+w0aJ/U5c
# cnYhYb7vPKNMN+SZDWycU5ODIRfyoGl59BsXR/HpRGtiJquOYGmvA/pk5vC1lcnb
# eMrcWD/26ozePQ/TWfNXKBOmkFpvPE8CH+EeGGWzqTCjdAsno2jzTeNSxlx3glDG
# Jgcdz5D/AAxw9Sdgq/+rY7jjgs7X6fqPTXPmaCAJKVHAP19oEjJIBwD1LyHbaEgB
# xFCogYSOiUIr0Xqcr1nJfiWG2GwYe6ZoAF1bMIIHlzCCBX+gAwIBAgITMwAAAF4u
# EW4cdpzvBQAAAAAAXjANBgkqhkiG9w0BAQwFADBhMQswCQYDVQQGEwJVUzEeMBwG
# A1UEChMVTWljcm9zb2Z0IENvcnBvcmF0aW9uMTIwMAYDVQQDEylNaWNyb3NvZnQg
# UHVibGljIFJTQSBUaW1lc3RhbXBpbmcgQ0EgMjAyMDAeFw0yNjA5MTcxODU3MjNa
# Fw0yNzA5MTQxODU3MjNaMIHbMQswCQYDVQQGEwJVUzETMBEGA1UECBMKV2FzaGlu
# Z3RvbjEQMA4GA1UEBxMHUmVkbW9uZDEeMBwGA1UEChMVTWljcm9zb2Z0IENvcnBv
# cmF0aW9uMSUwIwYDVQQLExxNaWNyb3NvZnQgQW1lcmljYSBPcGVyYXRpb25zMScw
# JQYDVQQLEx5uU2hpZWxkIFRTUyBFU046NzgwMC0wNUUwLUQ5NDcxNTAzBgNVBAMT
# LE1pY3Jvc29mdCBQdWJsaWMgUlNBIFRpbWUgU3RhbXBpbmcgQXV0aG9yaXR5MIIC
# IjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEA1gvOf5GJOt6tgiCImsal0qsT
# NpZZxdPZ0BgboTfVpGX4ciReP1lrOqGv3R6XiKgHqxckp2pqnNRJ6/emfINX3idx
# iueutOYRMa6Geywf+XhIfuDbLOBvWivVAwJgqXq9exjpo4PnjaF0SrAaKu+ECf5k
# L/i0h5pOWIQIHCI3XJVf835ZChkmLvuAvIQ4OalAHaFYrKF8PNmqmc4Lfr6MY0t1
# BcKCtTkuVIlKP6VMjJ8d2vuVZnIT3FaTLJQizcABC1OAb3ZR8MPQACDYfgUOuV+5
# V796DMO7ySpL4OVoMdVcH7mGP5LU+cY4b0OXBUlWRRQDw6F1DuLjFIkrwgOtnUqw
# LmVePfmd9XyVr3JNArx2YUOVhg51wZ0KJml1fsnsfFkhlqo/hx2NCfzvO/2n7Ifl
# uieMVTmlAiIn1mFLZ0Rgdgw9YknK7zPdeWIv8N0GBmK8d4yn05XopzMnAfSt7xXV
# ejk2atcXdGtVBi0IoJHNr/aJ65G3Q9iSWhoxqfMwbprR31qHGEO2ITXVpCFeuWX9
# 1pmYeEGJ5Jwz3t5hPh76TQresBX3od9TqxW0ZeKnku8ndzv48EMyQlh9CX/L+loz
# meFb3BIQgBPyBh0Y9GorOiVh1qb0a+y3xeYdeRBuXq5RswLHADdTYJ4328iHkq9q
# X7t0FmxDjouziOGmQGUCAwEAAaOCAcswggHHMB0GA1UdDgQWBBSQn4797VyQVkhb
# Kvv62rAV6ylG7jAfBgNVHSMEGDAWgBRraSg6NS9IY0DPe9ivSek+2T3bITBsBgNV
# HR8EZTBjMGGgX6BdhltodHRwOi8vd3d3Lm1pY3Jvc29mdC5jb20vcGtpb3BzL2Ny
# bC9NaWNyb3NvZnQlMjBQdWJsaWMlMjBSU0ElMjBUaW1lc3RhbXBpbmclMjBDQSUy
# MDIwMjAuY3JsMHkGCCsGAQUFBwEBBG0wazBpBggrBgEFBQcwAoZdaHR0cDovL3d3
# dy5taWNyb3NvZnQuY29tL3BraW9wcy9jZXJ0cy9NaWNyb3NvZnQlMjBQdWJsaWMl
# MjBSU0ElMjBUaW1lc3RhbXBpbmclMjBDQSUyMDIwMjAuY3J0MAwGA1UdEwEB/wQC
# MAAwFgYDVR0lAQH/BAwwCgYIKwYBBQUHAwgwDgYDVR0PAQH/BAQDAgeAMGYGA1Ud
# IARfMF0wUQYMKwYBBAGCN0yDfQEBMEEwPwYIKwYBBQUHAgEWM2h0dHA6Ly93d3cu
# bWljcm9zb2Z0LmNvbS9wa2lvcHMvRG9jcy9SZXBvc2l0b3J5Lmh0bTAIBgZngQwB
# BAIwDQYJKoZIhvcNAQEMBQADggIBAEW79lPhy+PiUzaKdluIb+ZnLCWQ+h0AoCTe
# h+n+4F78DPqCYIArlLet6k2O0e35wmkYZPVYMgmSsLQeHNyBNRHEFaIe7Aut0CvA
# +UipCAcY1XQq7pjVSOyq5cEy5Pl9NVq+nCqEM6AN00OnGJu+w3gi5joBLYGG0lCj
# nLbc6KzpFTPN3JRsR0OqXxDy4b4qOQ8df2YGB1yzMfYYKO87kY40T5KlUUNQL9CJ
# KPQto93WYQ8EFhI+hqHq7G9y9NwF/7BjizZu7bhbJoX4C9ybfA/sIjfCSBhulWYg
# 0zsEfRzug5MyWb/lZlc1+V6FuA8PifWDqU15Mi18URV/uPtpb+R6jMbvOgG871Hc
# RZjpsln52amTLf/U526cRCxp5Meyjgw01DQ4NYE14od3w8RYR6KE3hbG585OW70n
# mW5RDwc7UWZV0KUvTv7ppgNZn5E5OyyDO/hA16DcnfGvVJ1Hs6i7eXoIIUvgAfqJ
# OSM3UXBH2rrskV+arneJqIRYnsGjdcKmhMz5ZpA8yOLEkDhfHX4bq7ToR6lM2Lpk
# mOLc5b0oHahBl1aippN69lGno6jINvbE+FC0pH0gOu22wMfpbQTSVbufWyKGy9EA
# jDfPK/p/DwPsbGaQ/RVa2RILLNcFtpHRFhccSBSCdVjBdTABr5hy51fHAn7XomWu
# ecLu9IMDMYIHRjCCB0ICAQEweDBhMQswCQYDVQQGEwJVUzEeMBwGA1UEChMVTWlj
# cm9zb2Z0IENvcnBvcmF0aW9uMTIwMAYDVQQDEylNaWNyb3NvZnQgUHVibGljIFJT
# QSBUaW1lc3RhbXBpbmcgQ0EgMjAyMAITMwAAAF4uEW4cdpzvBQAAAAAAXjANBglg
# hkgBZQMEAgEFAKCCBJ8wEQYLKoZIhvcNAQkQAg8xAgUAMBoGCSqGSIb3DQEJAzEN
# BgsqhkiG9w0BCRABBDAcBgkqhkiG9w0BCQUxDxcNMjYxMjIzMTUyODI3WjAvBgkq
# hkiG9w0BCQQxIgQgZBYyIyAM01YjmUFVwiGn2HfnYm2liY1Wp/EQO1kFYokwgbkG
# CyqGSIb3DQEJEAIvMYGpMIGmMIGjMIGgBCDZ9WbMO4dGDK2ZdHltUvszCHQIaqqi
# z7eQNuZeUFfuozB8MGWkYzBhMQswCQYDVQQGEwJVUzEeMBwGA1UEChMVTWljcm9z
# b2Z0IENvcnBvcmF0aW9uMTIwMAYDVQQDEylNaWNyb3NvZnQgUHVibGljIFJTQSBU
# aW1lc3RhbXBpbmcgQ0EgMjAyMAITMwAAAF4uEW4cdpzvBQAAAAAAXjCCA2EGCyqG
# SIb3DQEJEAISMYIDUDCCA0yhggNIMIIDRDCCAiwCAQEwggEJoYHhpIHeMIHbMQsw
# CQYDVQQGEwJVUzETMBEGA1UECBMKV2FzaGluZ3RvbjEQMA4GA1UEBxMHUmVkbW9u
# ZDEeMBwGA1UEChMVTWljcm9zb2Z0IENvcnBvcmF0aW9uMSUwIwYDVQQLExxNaWNy
# b3NvZnQgQW1lcmljYSBPcGVyYXRpb25zMScwJQYDVQQLEx5uU2hpZWxkIFRTUyBF
# U046NzgwMC0wNUUwLUQ5NDcxNTAzBgNVBAMTLE1pY3Jvc29mdCBQdWJsaWMgUlNB
# IFRpbWUgU3RhbXBpbmcgQXV0aG9yaXR5oiMKAQEwBwYFKw4DAhoDFQDerh3ZsDx8
# cNiNdj8L5q428f/oBaBnMGWkYzBhMQswCQYDVQQGEwJVUzEeMBwGA1UEChMVTWlj
# cm9zb2Z0IENvcnBvcmF0aW9uMTIwMAYDVQQDEylNaWNyb3NvZnQgUHVibGljIFJT
# QSBUaW1lc3RhbXBpbmcgQ0EgMjAyMDANBgkqhkiG9w0BAQsFAAIFAO7WB04wIhgP
# MjAyNjEyMjMwODM5NDJaGA8yMDI2MTIyNDA4Mzk0MlowdzA9BgorBgEEAYRZCgQB
# MS8wLTAKAgUA7tYHTgIBADAKAgEAAgIU5wIB/zAHAgEAAgISOzAKAgUA7tdYzgIB
# ADA2BgorBgEEAYRZCgQCMSgwJjAMBgorBgEEAYRZCgMCoAowCAIBAAIDB6EgoQow
# CAIBAAIDAYagMA0GCSqGSIb3DQEBCwUAA4IBAQAWepi2pPR1D+LVWIj2fLJ+XimQ
# UmUKUwzaWYG44PAyz0LhaPxDA8MyMlDd/FL45Bu3gdUG3A8IghZUtFYhDOhiof8K
# fZZsfSacrIHgpaKZ+cSXVk7BLfoEigXirx+3h/ot6nZ616VB2clPqeGVMCKOPEo6
# kciXsskbFlrbVhw9DKiw1anSQzyVlhO0/3W70G0Fuk2z69yGTzdCPgsTKyJqj5k9
# ICHOUWd8gnmHpP/MWUy0xk80Kz09YWFYBrHCgjRy/xe84eQb/kSs62YFsRt/mTqK
# i7yEQ9ryvl14aBePgBZWhBg9OqQ7y4DAHipdGQAijZ2d4JczveJtb8TWbQ7gMA0G
# CSqGSIb3DQEBAQUABIICAJh6WufEH155pFbFLMoEV6xz6FKALeozq9hWsd1TST43
# kooHaJOlO0JjdqsYkMh6tz0YryIlsSfl+SudJ4ms9dF1IiQkUhZk+hRettSGDGTc
# R0jLz8Pk/ccWsSt+E+BcQ9adzymvB0wnDWeftU9dOlo3b8vuo8dJ5EDEZ2REoAfJ
# NubXVvBYeQBCwKl0GDT5avo77mzSidzbZ+4/ZJqMrSSS4cqCL7w2EzY35q6uF+Ev
# vaWt/i4ViITvVCBLYEPbRNdWC0xuUz1o2UaH70cbc+i+sO4eaK5Q4PM3r9haYgIz
# /D5otfqEQQnN5fp4L2NWjzmuIxqFkeb4uTEzLgfIa85GEulUwNqCFHpHvyNgWgCa
# oUQ3o0PBY5rDYJQUFXQj3UQ3D9Giy+gXKji6ZlrJLMYzL65zAg/mrGO4ArUR6Gve
# 3AD1Ra8Nm1EgFYGsOawiCU/g+nYBEE9GYRoL2xyVSk9n9iV1N6qUviBmkTpshXbM
# D8iXLgzqXTt6KeYeJSkdWy19C+uP82QxyRiHJcK8mO8iXCODN172lYZeFb6TF/Mf
# uVAGUS9r/V3BsWQ3Pg+x1seki/GOBafKre8oLVMpH9VSjwiNDO6QC6kEHaEJ2lUg
# 63IPjqObpmxKm1I7m2HLELDz55ejKlqfxgYaJoAAI2yH/qjx20EnBIiecfOuUf5B
# SIG # End signature block
