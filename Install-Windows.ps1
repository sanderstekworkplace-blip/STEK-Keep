param([Parameter(Mandatory)][string]$Zip)
$ErrorActionPreference = 'Stop'
$archive = Get-Item -LiteralPath $Zip
$receipt = Get-Content -LiteralPath (Join-Path $archive.DirectoryName 'release-receipt.json') -Raw | ConvertFrom-Json
if ($receipt.sourceRevision -cnotmatch '^[a-f0-9]{40}$' -or $receipt.version -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid release identity.' }
# Verify and extract the same byte array. Reopening the selected ZIP by path
# after checking its signature would let its contents change between those
# operations.
$bytes = [IO.File]::ReadAllBytes($archive.FullName)
$cms = [Security.Cryptography.Pkcs.SignedCms]::new([Security.Cryptography.Pkcs.ContentInfo]::new($bytes),$true)
$cms.Decode([IO.File]::ReadAllBytes("$($archive.FullName).p7s"))
$cms.CheckSignature($true)
if ($cms.SignerInfos.Count -ne 1 -or $cms.SignerInfos[0].Certificate.Thumbprint -ne '8D76A544AD5D0B05E1F083FE02418F70DB0878B5') { throw 'Unexpected Windows publisher.' }
$root = [IO.Path]::GetFullPath("$env:LOCALAPPDATA/Programs/SandersTek/Keep/packages")
$dir = Join-Path $root "$($receipt.version)-$($receipt.sourceRevision.Substring(0,7))"
# Stage on the installation volume. A failed extraction leaves the working shortcut intact.
$stage = Join-Path $root ('.install-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $stage -Force | Out-Null
try {
    $stream = [IO.MemoryStream]::new($bytes,$false)
    try { [IO.Compression.ZipFile]::ExtractToDirectory($stream,$stage) } finally { $stream.Dispose() }
    $exe = Get-Item -LiteralPath "$stage/Keep.exe"
    if ($exe.VersionInfo.FileVersion -ne "$($receipt.version)+$($receipt.build)") { throw 'Signed application and receipt version differ.' }
    if (Test-Path -LiteralPath $dir) {
        foreach ($file in Get-ChildItem -LiteralPath $stage -File -Recurse) {
            $installed = Join-Path $dir ([IO.Path]::GetRelativePath($stage,$file.FullName))
            if ((Get-FileHash -LiteralPath $file.FullName).Hash -ne (Get-FileHash -LiteralPath $installed).Hash) { throw 'Installed package differs from the signed release.' }
        }
        if (@(Get-ChildItem -LiteralPath $stage -File -Recurse).Count -ne @(Get-ChildItem -LiteralPath $dir -File -Recurse).Count) { throw 'Unexpected files in installed package.' }
    } else {
        [IO.Directory]::Move($stage,$dir)
    }
    & "$PSScriptRoot/Register-Windows.ps1" -PackageDirectory $dir
} finally {
    if ((Test-Path -LiteralPath $stage) -and (Split-Path -Parent ([IO.Path]::GetFullPath($stage))) -eq $root) { Remove-Item -LiteralPath $stage -Recurse -Force }
}

