# PowerShell 7. All operations address the isolated Keep lab.
param(
    [Parameter(Position=0)][ValidateSet('Windows','Android','help')][string]$Device = 'help',
    [Parameter(Position=1)][ValidatePattern('\A[A-Za-z][A-Za-z0-9-]{0,31}\z')][string]$Action = 'identity',
    [Parameter(Position=2)][string]$Target,
    [Parameter(Position=3)][AllowEmptyString()][string]$Text,
    [string]$InputFile,
    [string]$At,
    [string]$Serial,
    [int]$ProcessId
)
$ErrorActionPreference = 'Stop'
if ($Device -eq 'help') {
    @'
Keep-Dev.ps1 Windows|Android ACTION [TARGET] [TEXT] [-Serial SERIAL | -ProcessId PID]
  identity                   Artifact, running process, active vault profile and screen
  launch | close | reopen    Control the isolated lab
  inspect                    Current screen, Back, destinations and control rows
                             Each row gives ID, available actions, state and caption
  list | where | back        Available destinations, actual screen or ordinary Back
  open DESTINATION           Open the named Keep screen
  controls                   Named controls on the current screen and available actions
  reveal ID                  Scroll the control into view and verify it is reachable
  read ID | fill ID TEXT     Read the field, or edit it and return its verified value
  unfocus ID                 Leave the focused field and dismiss its keyboard
  fill ID -InputFile PATH    Use exact UTF-8 file contents, including line breaks
  tap ID                     Activate the identified control
  next ID | previous ID      Move one page through the selected scrollable region
  increase ID | decrease ID  Adjust a control that offers the action
  -At VIEW                   Apply an action only to the view returned by inspect
  diagnostics                Application errors, sync state and last request outcome
Start with launch, then inspect. Use an action and ID from its row. Inspect again
after opening a dialog, scrolling or receiving a stale handle. Stable keep.* IDs
also work across launches. keep.live.* handles belong to the displayed control.
'@
    return
}
$Action = $Action.ToLowerInvariant()
if ($ProcessId -and $Device -ne 'Windows') { throw '-ProcessId selects a Windows lab.' }
if ($Serial -and $Device -ne 'Android') { throw '-Serial selects an Android device.' }
$needsTarget = $Action -notin 'launch','close','reopen','identity','inspect','where','list','back','controls','diagnostics'
if ($PSBoundParameters.ContainsKey('At') -and ($At -cnotmatch '\A[a-z0-9.-]{1,128}\z' -or (!$needsTarget -and $Action -ne 'back'))) {
    throw 'Use -At with the view from inspect and a navigation or control action.'
}
if ($needsTarget -ne $PSBoundParameters.ContainsKey('Target')) { throw "Check the target for '$Action'. Use Keep-Dev.ps1 help." }
if ($Action -eq 'open' -and $Target -cnotmatch '\A[a-z0-9][a-z0-9.-]{0,63}\z') { throw 'Use an exact destination from list.' }
if ($needsTarget -and $Action -ne 'open' -and $Target -cnotmatch '\Akeep\.[A-Za-z0-9_.-]{1,128}\z') { throw 'Use an exact ID from inspect.' }
$inline = $PSBoundParameters.ContainsKey('Text')
$file = $PSBoundParameters.ContainsKey('InputFile')
if (($Action -eq 'fill') -ne ($inline -or $file) -or ($inline -and $file)) {
    throw 'Only fill takes text. Supply one value or -InputFile.'
}
$utf8 = [Text.UTF8Encoding]::new($false,$true)
. "$PSScriptRoot/tools/KeepNavigation.$Device.ps1"
$select = @{}
if ($ProcessId) { $select.ProcessId = $ProcessId }
if ($Serial) { $select.Serial = $Serial }
$invoke = "Invoke-Keep${Device}Lab"
function Request([string]$wire) {
    if ($At) {
        if ($wire.StartsWith('lab ')) { $wire = $wire.Substring(4) }
        $wire = "lab at $At $wire"
    }
    if ($wire.Length -gt 32768) { throw 'Command exceeds the 32 KiB lab transport limit.' }
    $reply = & $invoke -Operation request -Request $wire @select
    if ($wire -ceq 'lab inspect' -and $reply -match '^ERROR (Expected an exact Keep control identifier|Unsupported navigation request)') {
        throw 'This running lab predates inspect. Use identity to identify the build. Rebuild and reopen the Windows lab, or install the updated Android debug APK.'
    }
    if ($reply -isnot [string] -or $reply -cnotmatch '\AOK(?:\s|\z)') { throw "Keep lab: $reply" }
    $reply
}
switch ($Action) {
    { $_ -in 'launch','close','reopen' } {
        $result = & $invoke -Operation $Action @select
        if ($result -like 'ERROR*') { throw $result }
        $result
    }
    'identity' {
        $identity = & $invoke -Operation identity @select
        if ($identity -notmatch '(?m)^pid=(\d+)\r?$') { throw "No running lab PID in artifact identity. $identity" }
        $instance = $Matches[1]
        if ($Device -eq 'Windows') { $select.ProcessId = [int]$instance }
        elseif ($identity -match '(?m)^serial=([^\r\n]+)') { $select.Serial = $Matches[1] }
        $runtime = Request 'lab identity'
        if ($runtime -notmatch '(?m)^pid=(\d+)\r?$' -or $Matches[1] -ne $instance) { throw 'The lab process changed during identification.' }
        $identity
        ($runtime -split '\r?\n') | Where-Object { $_ -notmatch '^(OK$|pid=)' }
    }
    { $_ -in 'list','where','back' } { Request $Action }
    'open' { Request "open $Target" }
    { $_ -in 'diagnostics','controls','inspect' } { Request "lab $Action" }
    { $_ -in 'read','fill' } {
        $wire = "lab $Action $Target"
        if ($Action -eq 'fill') {
            if ($file) { $Text = [IO.File]::ReadAllText((Get-Item -LiteralPath $InputFile).FullName, $utf8) }
            $wire += ' ' + [Convert]::ToBase64String($utf8.GetBytes($Text))
        }
        $reply = Request $wire
        if ($reply -cnotmatch '\AOK\r?\n([A-Za-z0-9+/=]*)\z') { throw 'Keep returned an invalid field receipt.' }
        $actual = $utf8.GetString([Convert]::FromBase64String($Matches[1]))
        if ($Action -eq 'fill' -and ![string]::Equals($actual,$Text,[StringComparison]::Ordinal)) { throw 'Field readback differed from the supplied text.' }
        $actual
    }
    default { Request "lab $Action $Target" }
}
