function Invoke-KeepAdb {
    param([string[]]$Arguments, [string]$Serial, [string]$ShellLine, [switch]$AllowEmptyProcessList)
    # Inspect adb's exit code here: Android ps also uses 1 for an empty result.
    $PSNativeCommandUseErrorActionPreference = $false
    $sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { Join-Path $env:USERPROFILE '.android/Sdk' }
    $adb = Join-Path $sdk 'platform-tools/adb.exe'
    if (!(Test-Path -LiteralPath $adb -PathType Leaf)) { $adb = (Get-Command adb -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source }
    $device = if ($Serial) { @('-s', $Serial) } else { @() }
    $output = if ($PSBoundParameters.ContainsKey('ShellLine')) {
        # Use stdin so a valid 32 KiB command fits on Windows. The explicit LF
        # ends the exec command before PowerShell's pipe adds its line ending.
        $OutputEncoding = [Text.UTF8Encoding]::new($false)
        "$ShellLine`n" | & $adb @device shell -T sh 2>&1
    } else {
        & $adb @device @Arguments 2>&1
    }
    $text = $output -join "`n"
    if ($LASTEXITCODE -ne 0 -and !($AllowEmptyProcessList -and $LASTEXITCODE -eq 1 -and $text -match '\A\s*PID\s+NAME\s*\z')) {
        throw "Android transport: $text"
    }
    $text
}

function Get-KeepPhysicalAndroid([string]$Serial) {
    $resolved = Invoke-KeepAdb -Serial $Serial -Arguments @('get-serialno')
    if ($resolved -cnotmatch '\A\S+\z' -or $resolved -in 'unknown','offline','unauthorized' -or
        $resolved -clike 'emulator-*' -or ($Serial -and $resolved -cne $Serial)) {
        throw 'Select one connected, authorized physical Android device with -Serial. See adb devices -l.'
    }
    $resolved
}

function Send-KeepAndroidRequest {
    param([string]$Request, [string]$Serial, [switch]$Lab, [switch]$LabCommands, [switch]$Launch)
    $package = if ($Lab) { 'com.sanderstek.keep.flutter.lab' } else { 'com.sanderstek.keep.flutter' }
    $screen = '\A(?:where|list|back|open [a-z0-9.-]{1,64})\z'
    if (!$Request -or $Request.Length -gt 32768) { throw 'Request must contain 1 to 32768 ASCII characters.' }
    if ($Request -cnotmatch $screen) {
        if (!$Lab -or !$LabCommands -or $Request -cnotmatch '\Alab [A-Za-z0-9 ./_+=-]+\z') {
            throw 'Unsupported Android navigation request.'
        }
    }
    $launched = $false
    $startupReply = $null
    $wait = [Diagnostics.Stopwatch]::StartNew()
    do {
        # Both grammars exclude quotes, newlines and shell syntax. Single
        # quotes retain spaces, including the final space of an empty fill.
        $receipt = Invoke-KeepAdb -Serial $Serial -ShellLine "exec am broadcast --user current --receiver-foreground --receiver-registered-only -a $package.NAVIGATE -p $package --es request '$Request'"
        if ($receipt -notmatch '(?s)Broadcast completed: result=(-?\d+)(?:, data="(.*)")?\s*\z') {
            throw "Android returned no broadcast receipt: $receipt"
        }
        switch ($Matches[1]) {
            '-1' {
                $reply = [string]$Matches[2]
                if (!$Launch -or $reply -cne 'ERROR Keep is opening its vault') { return $reply }
                $startupReply = $reply
            }
            '0' {
                if (!$Launch) { throw 'The Android lab activity is not ready in the foreground. Launch it first.' }
                if (!$launched) {
                    $launched = $true
                    $start = Invoke-KeepAdb -Serial $Serial -Arguments @('shell', 'am', 'start', '--user', 'current',
                        '-W', '-a', 'android.intent.action.MAIN', '-c', 'android.intent.category.LAUNCHER',
                        '-n', "$package/com.sanderstek.keep_reconstruction.MainActivity")
                    if ($start -notmatch '(?m)^Status: ok\s*$') { throw "Could not start the $package launcher: $start" }
                }
            }
            '2' { } # The activity has started and Flutter is still loading.
            default { throw "Android navigation failed: $receipt" }
        }
        Start-Sleep -Milliseconds 120
    } while ($wait.Elapsed.TotalSeconds -lt 12)
    if ($startupReply) { return $startupReply }
    throw "The $package navigation receiver did not become ready."
}

function Invoke-KeepAndroidNavigation([string]$Request, [string]$Serial, [switch]$Lab) {
    Send-KeepAndroidRequest -Request $Request -Serial $Serial -Lab:$Lab -Launch
}

function Get-KeepAndroidLabProcess([string]$Serial) {
    $identity = Invoke-KeepAdb -Serial $Serial -Arguments @('shell', 'pm', 'list', 'packages', '--user', 'current', '-U', 'com.sanderstek.keep.flutter.lab')
    if ($identity -cnotmatch '(?m)^package:com\.sanderstek\.keep\.flutter\.lab uid:(\d+)\s*$') {
        throw 'The Android lab package is not installed for the current user.'
    }
    $processes = Invoke-KeepAdb -Serial $Serial -Arguments @('shell', 'ps', '-u', $Matches[1], '-o', 'PID,NAME') -AllowEmptyProcessList
    if ($processes -cmatch '(?m)^\s*(\d+)\s+com\.sanderstek\.keep\.flutter\.lab\s*$') { return [int]$Matches[1] }
    0
}

function Invoke-KeepAndroidLab {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('launch','close','reopen','identity','request')][string]$Operation,
        [string]$Request,
        [string]$Serial
    )
    $Serial = Get-KeepPhysicalAndroid $Serial
    $package = 'com.sanderstek.keep.flutter.lab'
    if ($Operation -eq 'request') {
        return Send-KeepAndroidRequest -Request $Request -Serial $Serial -Lab -LabCommands
    }
    if ($PSBoundParameters.ContainsKey('Request')) { throw 'Only the request operation accepts -Request.' }
    if ($Operation -in 'close','reopen') {
        $before = Get-KeepAndroidLabProcess $Serial
        if ($before) {
            $settled = Send-KeepAndroidRequest -Request 'lab settle' -Serial $Serial -Lab -LabCommands -Launch
            if ($settled -cnotmatch '\AOK(?:\s|\z)') { throw $settled }
            # Settling waits on the app and may outlive that process. Check the
            # PID again before stopping the package so a replacement lab is not
            # closed on the old process's acknowledgment.
            if ((Get-KeepAndroidLabProcess $Serial) -ne $before) { throw 'The lab process changed while settling.' }
            [void](Invoke-KeepAdb -Serial $Serial -Arguments @('shell', 'am', 'force-stop', '--user', 'current', $package))
            if (Get-KeepAndroidLabProcess $Serial) { throw 'The Android lab process is still running.' }
        }
        if ($Operation -eq 'close') { return 'OK closed' }
    }
    if ($Operation -in 'launch','reopen') {
        return Send-KeepAndroidRequest -Request 'where' -Serial $Serial -Lab -Launch
    }

    $processId = Get-KeepAndroidLabProcess $Serial
    if (!$processId) { throw 'The Android lab is closed. Launch it before requesting identity.' }
    $details = Invoke-KeepAdb -Serial $Serial -Arguments @('shell', 'dumpsys', 'package', $package)
    if ($details -cnotmatch '(?m)^\s*versionName=(\S+)') { throw 'Missing installed lab version.' }
    $version = $Matches[1]
    if ($details -cnotmatch '(?m)^\s*versionCode=(\d+)') { throw 'Missing installed lab build number.' }
    $fields = @('platform=android', "serial=$Serial", "pid=$processId", "package=$package", "version=$version", "build=$($Matches[1])")
    $paths = Invoke-KeepAdb -Serial $Serial -Arguments @('shell', 'pm', 'path', '--user', 'current', $package)
    $base = $false
    foreach ($entry in $paths -split "`n") {
        if ($entry -cnotmatch '\Apackage:(/[A-Za-z0-9_./~+=-]+\.apk)\z') { throw 'Invalid installed lab APK path.' }
        $apk = $Matches[1]
        $digest = Invoke-KeepAdb -Serial $Serial -Arguments @('shell', 'sha256sum', $apk)
        if ($digest -notmatch '\A([0-9a-fA-F]{64})\s') { throw 'Missing installed APK digest.' }
        $name = $apk.Substring($apk.LastIndexOf('/') + 1)
        if ($name -ceq 'base.apk') {
            $fields += "sha256=$($Matches[1])"
            $base = $true
        } else { $fields += "sha256.$name=$($Matches[1])" }
    }
    if (!$base -or (Get-KeepAndroidLabProcess $Serial) -ne $processId) { throw 'The installed lab identity changed.' }
    return $fields -join "`n"
}
