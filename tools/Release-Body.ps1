# Writes the text of a GitHub release: the notes written for it, then how to install it on each
# platform. The install part is the same for every release apart from the version, so it is made
# here from the release receipt and never written by hand.
param(
    [Parameter(Mandatory)][string] $Notes,
    [Parameter(Mandatory)][string] $Release,
    [Parameter(Mandatory)][string] $Out
)
$ErrorActionPreference = 'Stop'
$paths = $ExecutionContext.SessionState.Path
$Notes = $paths.GetUnresolvedProviderPathFromPSPath($Notes)
$Release = $paths.GetUnresolvedProviderPathFromPSPath($Release)
$Out = $paths.GetUnresolvedProviderPathFromPSPath($Out)

$text = [IO.File]::ReadAllText($Notes).Replace("`r`n", "`n").TrimEnd()
if (!$text) { throw 'The notes are empty.' }
if ($text -match '(?m)^#+ +Install\s*$') { throw 'The notes already have an Install section. Remove it: this script writes that part.' }

$receipt = [IO.File]::ReadAllText((Join-Path $Release 'release-receipt.json')) | ConvertFrom-Json
if ($receipt.stage -notmatch '^[A-Za-z]+$' -or $receipt.version -notmatch '^\d+\.\d+\.\d+$') { throw 'The receipt names no release.' }
$apk = @($receipt.files.file -match '^Keep-[A-Za-z]+-[\d.]+-Android-arm64\.apk$')
if ($apk.Count -ne 1) { throw 'The receipt must list one Android APK.' }

# The installer names the repository in one line. Reading it here keeps that the one place to
# change when the release moves to another host.
$named = @(Select-String -LiteralPath (Join-Path $PSScriptRoot '../Install-Windows.ps1') -Pattern '^\s*\$releases = ''(https://[^''\s]+)/releases''\s*$')
if ($named.Count -ne 1) { throw 'Install-Windows.ps1 no longer names its releases page in one line.' }
$repo = $named[0].Matches[0].Groups[1].Value

# {'} is a typographic apostrophe and {dot} a middle dot. Both are filled in below so that this
# file stays plain ASCII.
$install = @'
## Install

- **Windows:** right-click **Start**, choose **Terminal** and paste `irm {repo}/raw/main/Install-Windows.ps1 | iex`
- **Android:** download [{apk}]({repo}/releases/download/v{version}/{apk}) on the phone and open it.
- **Ubuntu 24.04:** `wget -qO- {repo}/raw/main/Install-Ubuntu.sh | sh`

The Windows and Ubuntu lines install the newest release and update a Keep that is already there. On Ubuntu with Keep{'}s software source set up, {stage} {version} also arrives with your other updates.

[What you{'}ll see]({repo}#what-youll-see) {dot} [Android, every step]({repo}/blob/main/docs/android-install.md) {dot} [Removing Keep]({repo}#removing-keep) {dot} [Code signing policy]({repo}#code-signing-policy)
'@
$install = $install.Replace("`r`n", "`n").Replace('{repo}', $repo).Replace('{apk}', $apk[0]).
    Replace('{stage}', $receipt.stage).Replace('{version}', $receipt.version).
    Replace("{'}", [string][char]0x2019).Replace('{dot}', [string][char]0xB7)

[IO.File]::WriteAllText($Out, "$text`n`n$install`n", [Text.UTF8Encoding]::new($false))
Write-Output $Out
