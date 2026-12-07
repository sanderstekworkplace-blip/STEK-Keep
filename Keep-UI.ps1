# Navigate the running Keep app. From any checkout directory see AGENTS.md.
[CmdletBinding(DefaultParameterSetName='Windows')]
param(
    [Parameter(Position=0, ValueFromRemainingArguments)][string[]]$Destination = @('list'),
    [ValidateSet('Windows','Android')][string]$Platform = 'Windows',
    [Parameter(ParameterSetName='Windows')][int]$ProcessId,
    [Parameter(ParameterSetName='Android')][string]$Serial,
    [switch]$Lab
)
$ErrorActionPreference = 'Stop'
if ($Serial) { $Platform = 'Android' }
if ($ProcessId -and $Platform -ne 'Windows') { throw 'ProcessId selects a Windows instance.' }
if ($Destination[0] -ceq 'open') {
    if ($Destination.Count -ne 2) { throw 'Use open followed by one destination ID.' }
    $Destination = @($Destination[1])
}
foreach ($id in $Destination) {
    if ($id -cnotmatch '\A[a-z0-9][a-z0-9.-]{0,63}\z') { throw "Invalid destination: $id" }
}
. "$PSScriptRoot/tools/KeepNavigation.$Platform.ps1"
if ($Platform -eq 'Windows') {
    $product = if ($Lab) { 'keep_reconstruction_lab' } else { 'keep_reconstruction' }
    $candidates = @(Get-Process -Name Keep -ErrorAction SilentlyContinue | Where-Object {
        $_.MainModule.FileVersionInfo.ProductName -ceq $product -and (!$ProcessId -or $_.Id -eq $ProcessId)
    })
    if ($candidates.Count -eq 0) { throw "Open the requested Windows Keep instance first (lab=$Lab)." }
    if ($candidates.Count -gt 1) { throw "Select -ProcessId from the running Keep PIDs: $($candidates.Id -join ', ')." }
    $ProcessId = $candidates[0].Id
}
foreach ($id in $Destination) {
    $request = if ($id -cin @('where','list','back')) { $id } else { "open $id" }
    $reply = if ($Platform -eq 'Android') {
        Invoke-KeepAndroidNavigation -Request $request -Serial $Serial -Lab:$Lab
    } else {
        Invoke-KeepWindowsNavigation -Request $request -ProcessId $ProcessId
    }
    if ($reply -cnotmatch '\AOK(?:\s|\z)') { throw $reply }
    $reply
}
