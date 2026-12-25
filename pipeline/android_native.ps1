# The full game on Android, prepared on a Windows PC: double-click "Prepare Orbitals for Android.bat". The app itself comes from the Releases page.
#
#   powershell -ExecutionPolicy Bypass -File pipeline\android_native.ps1 [-Nup <file.nup>] [-Out <folder>] [-Work <folder>] [-Yes] [-Send]
#
# The same three steps as pipeline/android_native.sh on a Mac:
# 1. downloads the public source this part is based on (android-native\UPSTREAM) and applies our changes (android-native\orbitals-android.patch)
# 2. prepares your game: its code is translated for Android. Result: <out>\Android\ (your game stays as it is). The shaders are left to the device:
#    they are packed with a decoder that is part of the game (ARM code), which a PC can not run
# 3. -Send: copies the game and the prepared data to a device connected by USB, and installs the app if its .apk is in <out>\Android or in Downloads
# Windows PowerShell 5.1 and later. This file is plain ASCII on purpose.
param([string]$Nup = '', [string]$Out = '', [string]$Work = '', [switch]$Yes, [switch]$Send)
$ErrorActionPreference = 'Continue'   # a program that writes to its error output must not stop the script (PowerShell 5.1); every exit code is checked
$Here = Split-Path -Parent $PSScriptRoot; $AN = Join-Path $Here 'android-native'; $ID = '040032B023CA4000'
if (-not $Out) { $Out = Join-Path $Here 'out' }
if (-not $Work) { $Work = Join-Path $Here 'work' }
function Say([string]$m) { Write-Host ''; Write-Host "== $m" -ForegroundColor Cyan }
function Die([string]$m) { Write-Host ''; Write-Host "[ERROR] $m" -ForegroundColor Red; exit 1 }
function Ask([string]$q) { if ($Yes) { return $true }; return ((Read-Host "$q [y/N]") -match '^[yY]') }
function Find-Tool([string]$name, [string[]]$places) {
    $c = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    foreach ($p in $places) { if ($p) { $hit = Get-ChildItem -Path $p -ErrorAction SilentlyContinue | Select-Object -First 1; if ($hit) { return $hit.FullName } } }
    return ''
}
function Get-Tool([string]$name, [string]$what, [string]$package, [string[]]$places) {
    $t = Find-Tool $name $places
    if ($t) { return $t }
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { return '' }
    if (-not (Ask "$what is missing. Would you like to install it now with the Windows package manager (winget)?")) { return '' }
    & winget install --id $package --exact --source winget --accept-source-agreements --accept-package-agreements | Out-Host
    return (Find-Tool $name $places)
}

if (-not ((Test-Path (Join-Path $AN 'UPSTREAM')) -and (Test-Path (Join-Path $AN 'orbitals-android.patch')))) { Die 'this version of the builder does not include the native Android app' }
if (-not $Nup) {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $d = New-Object System.Windows.Forms.OpenFileDialog; $d.Title = 'Choose your Orbitals game file'; $d.Filter = 'Orbitals game file (*.nup)|*.nup'
        if ($d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { $Nup = $d.FileName }
    } catch { $Nup = (Read-Host 'Path of your Orbitals .nup file').Trim('"') }
}
if (-not $Nup -or -not (Test-Path -LiteralPath $Nup -PathType Leaf)) { Die 'no game file was selected. It is the file ending in .nup' }
$Nup = (Resolve-Path -LiteralPath $Nup).ProviderPath
New-Item -ItemType Directory -Force (Join-Path $Out 'Android'), $Work | Out-Null
$Out = (Resolve-Path -LiteralPath $Out).ProviderPath; $Work = (Resolve-Path -LiteralPath $Work).ProviderPath
$free = [math]::Floor((New-Object System.IO.DriveInfo ([System.IO.Path]::GetPathRoot($Work))).AvailableFreeSpace / 1GB)
if ($free -lt 8) { Die "about 8 GB of free disk space is required, but only $free GB is available" }

$up = ((Get-Content (Join-Path $AN 'UPSTREAM') -TotalCount 1).Trim()) -split '\s+'; $url = $up[0]; $commit = $up[1]
$patch = Join-Path $AN 'orbitals-android.patch'; $src = Join-Path $Work 'android-source'; $stampFile = Join-Path $src '.orbitals-stamp'
$stamp = "$commit " + (Get-FileHash -Algorithm SHA256 -LiteralPath $patch).Hash.Substring(0, 16).ToLower()
$have = ''; if (Test-Path -LiteralPath $stampFile) { $have = (Get-Content -LiteralPath $stampFile -TotalCount 1) }
if ($have -ne $stamp) {
    $git = Get-Tool 'git' 'Git (a free tool that fetches the source)' 'Git.Git' @("$env:ProgramFiles\Git\cmd\git.exe", "$env:LOCALAPPDATA\Programs\Git\cmd\git.exe")
    if (-not $git) { Die 'Git is required. Install it from https://git-scm.com/download/win and start again' }
    Say 'Downloading the Android source (public, GPL-3.0-or-later)'
    if (-not (Test-Path (Join-Path $src '.git'))) { & $git init -q $src; & $git -C $src remote add origin $url }
    # the files must be the exact bytes of the source: no line-end conversion, long paths allowed
    & $git -C $src config core.autocrlf false; & $git -C $src config core.longpaths true
    & $git -C $src cat-file -e "$commit^{commit}" 2>$null
    if ($LASTEXITCODE -ne 0) { & $git -C $src fetch -q --depth 1 origin $commit; if ($LASTEXITCODE -ne 0) { & $git -C $src fetch -q origin; if ($LASTEXITCODE -ne 0) { Die 'the download failed. Please check your internet connection and start again' } } }
    & $git -C $src checkout -q --force --detach $commit
    if ($LASTEXITCODE -ne 0) { Die "version $commit of the Android source is no longer available. Please download a newer version of this builder" }
    & $git -C $src clean -qfdx -e .online-deps -e .bananative-env
    & $git -C $src apply --whitespace=nowarn $patch
    if ($LASTEXITCODE -ne 0) { Die 'our changes do not apply to the Android source' }
    Set-Content -LiteralPath $stampFile -Value $stamp -Encoding ascii
}

$tool = Join-Path (Join-Path $src 'scripts') 'bananative.ps1'; $ps = (Get-Process -Id $PID).Path
if (-not (Test-Path -LiteralPath (Join-Path $src '.bananative-env'))) {
    Say 'Tools for preparing (once, about 400 MB)'
    $tools = Join-Path $Work 'android-tools'; New-Item -ItemType Directory -Force $tools | Out-Null
    & $ps -NoProfile -ExecutionPolicy Bypass -File $tool setup $tools
    if ($LASTEXITCODE -ne 0) { Die 'the tools could not be installed. Please check your internet connection and start again' }
}
$data = Join-Path (Join-Path $Out 'Android') "$ID-work"; $pack = Join-Path $data 'android-pack'
Say 'Preparing the game for Android: code only (a few minutes, depending on your PC)'
Write-Host 'The shaders are not included. The device prepares them in the last step.'
& $ps -NoProfile -ExecutionPolicy Bypass -File $tool pack $Nup --out $pack --work-dir (Join-Path $Work 'android-pack-work') --no-shaders
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $pack 'pack.tsv'))) { Die 'the preparation did not finish. Start again to continue where it stopped' }
Write-Host "Prepared: $data"

function By-Hand {
    Write-Host ''
    Write-Host 'To copy the files yourself, create a folder named "Orbitals" in the device''s storage and place these two items in it:'
    Write-Host "  1. your game file:   $Nup"
    Write-Host "  2. this folder:      $data"
    Write-Host 'Then open the app, tap Allow access to files, and select the game file there. The prepared files are found automatically. After selecting it, press Play. When asked whether to build the shaders first, choose Build them now, then Build shaders. This takes about 30 minutes; keep the device on its charger, with the screen off if you like. If you play before the shaders are ready, the game will stutter while it prepares them.'
}
if (-not $Send -and -not $Yes) { $Send = Ask 'Would you like to copy it to your device over USB now?' }
if (-not $Send) { By-Hand; exit 0 }

Say 'Sending to your device'
$adb = Get-Tool 'adb' "Google's small USB tool (adb)" 'Google.PlatformTools' @("$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe", "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Google.PlatformTools*\platform-tools\adb.exe")
if (-not $adb) { By-Hand; exit 0 }
$dev = @()
foreach ($try in 1..3) {
    $list = @(& $adb devices | Select-Object -Skip 1 | Where-Object { $_ -match '\S+\s+\S+' })
    $dev = @($list | Where-Object { $_ -match '\sdevice\s*$' } | ForEach-Object { ($_ -split '\s+')[0] })
    if ($dev.Count) { break }
    if ($list -match 'unauthorized') { Write-Host 'Please check the device and allow USB debugging for this computer (tick "Always allow").' }
    else {
        Write-Host 'No device was found. On the device:'
        Write-Host '  1. Settings, About: tap "Build number" seven times. This enables the developer options.'
        Write-Host '  2. Settings, System, Developer options: switch on "USB debugging".'
        Write-Host '  3. Connect the device to this PC with a USB data cable and confirm the prompt on its screen.'
    }
    if ($Yes) { break }
    Read-Host 'Press Enter to search again' | Out-Null
}
if (-not $dev.Count) { By-Hand; exit 0 }
function Name([string]$s) { return ("$(& $adb -s $s shell getprop ro.product.model)").Trim() }
$one = $dev[0]
if ($dev.Count -gt 1) {
    if ($Yes) { Write-Host "$($dev.Count) devices are connected. Please connect only the one you want to use."; By-Hand; exit 0 }
    Write-Host 'More than one device is connected:'; for ($i = 0; $i -lt $dev.Count; $i++) { Write-Host "  $($i + 1)) $(Name $dev[$i])" }
    $n = 0; if (-not [int]::TryParse((Read-Host "Which one? [1-$($dev.Count)]"), [ref]$n) -or $n -lt 1 -or $n -gt $dev.Count) { Die 'no device was selected' }
    $one = $dev[$n - 1]
}
Write-Host "Device: $(Name $one)"
$T = '/sdcard/Orbitals'; $leaf = (Split-Path -Leaf $Nup) -replace '[''"`$\\]', ''; $to = "$T/$leaf"; $size = (Get-Item -LiteralPath $Nup).Length
$there = ("$(& $adb -s $one shell "stat -c %s '$to' 2>/dev/null")").Trim()
$bytes = (Get-ChildItem -LiteralPath $pack -Recurse -File | Measure-Object Length -Sum).Sum; if ($there -ne "$size") { $bytes += $size }
$df = @(& $adb -s $one shell df -k /sdcard | Where-Object { $_.Trim() })[-1].Trim() -split '\s+'; $room = [double]$df[$df.Count - 3] * 1024
if ($room -lt $bytes * 1.05) { Die "the device has $([math]::Floor($room / 1GB)) GB of free storage, but $([math]::Ceiling($bytes * 1.05 / 1GB)) GB is required" }
& $adb -s $one shell mkdir -p "$T/$ID-work" | Out-Host
if ($there -eq "$size") { Write-Host 'Your game file is already on the device.' }
else { Say "Copying your game ($([math]::Round($size / 1GB, 1)) GB). This takes a few minutes; please leave the cable connected"; & $adb -s $one push $Nup $to; if ($LASTEXITCODE -ne 0) { Die 'copying was interrupted. Please check the cable and start again' } }
Say 'Copying the prepared data'
& $adb -s $one shell rm -rf "$T/$ID-work/android-pack" | Out-Host
& $adb -s $one push $pack "$T/$ID-work/"; if ($LASTEXITCODE -ne 0) { Die 'copying was interrupted. Please start again' }
$apk = Get-ChildItem -Path (Join-Path (Join-Path $Out 'Android') 'IgnitionDread-Android*.apk'), (Join-Path (Join-Path $HOME 'Downloads') 'IgnitionDread-Android*.apk') -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($apk) { Say 'Installing the app'; & $adb -s $one install -r $apk.FullName; if ($LASTEXITCODE -ne 0) { Write-Host "The app was not installed. Copy $($apk.Name) to the device and open it there." } }
else { Write-Host 'Now install the app by downloading IgnitionDread-Android from the Releases page on the device.' }
Say 'Done. Open the app on the device, tap Allow access to files, and select the game file in the Orbitals folder. After selecting it, press Play. When asked whether to build the shaders first, choose Build them now, then Build shaders. This takes about 30 minutes; keep the device on its charger, with the screen off if you like. If you play before the shaders are ready, the game will stutter while it prepares them.'
