param([Parameter(Mandatory)][string]$PackageDirectory)
$ErrorActionPreference = 'Stop'
$packages = [IO.Path]::GetFullPath("$env:LOCALAPPDATA/Programs/SandersTek/Keep/packages")
$root = Split-Path -Parent $packages
$folder = Get-Item -LiteralPath $PackageDirectory
if (!$folder.PSIsContainer -or $folder.Parent.FullName -ne $packages) {
    throw 'Choose an installed Keep release from its packages directory.'
}
$exe = Get-Item -LiteralPath (Join-Path $folder.FullName 'Keep.exe')
if (!(Test-Path -LiteralPath (Join-Path $folder.FullName 'data/app.so'))) {
    throw 'The selected folder is missing the release application.'
}
$shell = New-Object -ComObject WScript.Shell
$launcher = Join-Path $root 'Keep.exe'
$bundled = Join-Path $folder.FullName 'KeepLauncher.exe'
$start = Join-Path ([Environment]::GetFolderPath('Programs')) 'Keep.lnk'
$startup = Join-Path ([Environment]::GetFolderPath('Startup')) 'Keep.lnk'
$taskbar = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Microsoft/Internet Explorer/Quick Launch/User Pinned/TaskBar'

function Write-ApplicationLink([string]$Path) {
    $link = $shell.CreateShortcut($Path)
    $link.TargetPath = $exe.FullName
    $link.WorkingDirectory = $folder.FullName
    $link.IconLocation = "$($exe.FullName),0"
    $link.Save()
}
function Test-PackagedTarget([string]$Target) {
    if (!$Target -or [IO.Path]::GetFileName($Target) -ine 'Keep.exe') { return $false }
    $parent = [IO.Path]::GetDirectoryName($Target)
    return $parent -and [IO.Path]::GetDirectoryName($parent) -ieq $packages
}

# Previously released ZIPs can still be registered on a fresh machine.
if (!(Test-Path -LiteralPath $bundled) -and !(Test-Path -LiteralPath $launcher)) {
    Write-ApplicationLink $start
    return
}
$temp = Join-Path $root ('.register-' + [guid]::NewGuid())
try {
    if ((Test-Path -LiteralPath $bundled) -and
        (!(Test-Path -LiteralPath $launcher) -or (Get-FileHash $bundled).Hash -ne (Get-FileHash $launcher).Hash)) {
        [IO.File]::Copy($bundled, "$temp.exe")
        [IO.File]::Move("$temp.exe", $launcher, $true)
    }
    # Only this private shortcut changes destination on an ordinary upgrade.
    Write-ApplicationLink "$temp.lnk"
    [IO.File]::Move("$temp.lnk", (Join-Path $root 'active.lnk'), $true)

    $links = @($start)
    $candidates = @(Get-Item -LiteralPath $startup -ErrorAction SilentlyContinue)
    if (Test-Path -LiteralPath $taskbar) { $candidates += @(Get-ChildItem -LiteralPath $taskbar -Filter '*.lnk' -File) }
    foreach ($item in $candidates) {
        try { $target = $shell.CreateShortcut($item.FullName).TargetPath } catch { continue }
        if (Test-PackagedTarget $target) { $links += $item.FullName }
    }
    foreach ($path in $links) {
        if ((Test-Path -LiteralPath $path) -and $shell.CreateShortcut($path).TargetPath -ieq $launcher) { continue }
        & $launcher --register-link $path $launcher | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Could not update Keep shortcut '$path' (exit $LASTEXITCODE)." }
    }
} finally {
    foreach ($file in "$temp.exe","$temp.lnk") {
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file }
    }
}
Write-Output "Keep opens $($exe.VersionInfo.FileVersion) through $launcher"
