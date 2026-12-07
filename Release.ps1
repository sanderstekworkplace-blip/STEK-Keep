# Run from a clean committed checkout. Sign both deliverables before publishing the directory.
param(
    [string] $Shelf = (Join-Path $PSScriptRoot '../STEK-Work/packaging/dist/keep'),
    [string] $MingwGcc = ($env:KEEP_MINGW_GCC ?? 'x86_64-w64-mingw32-gcc')
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Push-Location $PSScriptRoot
try {
    if ($env:KEEP_UNSIGNED_RELEASE -eq '1') { throw 'Clear KEEP_UNSIGNED_RELEASE before producing the signed pair.' }
    if (!$env:ANDROID_HOME) { throw 'Set ANDROID_HOME before building the native library and app.' }
    if (git status --porcelain --untracked-files=normal) { throw 'Commit the release inputs first.' }
    $rev = (git rev-parse HEAD).Trim()
    $title = Get-Content PRODUCT-VERSION.md -TotalCount 1
    if ($title -notmatch '^# Keep — (Alpha|RC) (\d+\.\d+\.\d+)$') { throw 'Invalid product version.' }
    $stage = $Matches[1]; $version = $Matches[2]
    $spec = Select-String -Path pubspec.yaml -Pattern '^version: (\S+)\+(\d+)$'
    if ($spec.Matches.Groups[1].Value -ne $version) { throw 'Package and product versions differ.' }
    $build = [int]$spec.Matches.Groups[2].Value
    Write-Output "STEK VERSION: $stage $version = generation.feature.fix."
    $tag = "$version-$($rev.Substring(0,7))"
    $Shelf = [IO.Path]::GetFullPath($Shelf)
    $dest = Join-Path $Shelf $tag
    if (Test-Path -LiteralPath $dest) { throw "Release directory already exists: $dest" }
    $scratch = Join-Path $Shelf ".$tag-$([guid]::NewGuid())"
    New-Item -ItemType Directory -Path $scratch -Force | Out-Null
    flutter pub get --enforce-lockfile
    & ./migration/Build-Native.ps1 -Platform Windows -MingwGcc $MingwGcc
    & ./migration/Build-Native.ps1 -Platform Android
    flutter build windows --release --no-pub
    $bundle = (Resolve-Path 'build/windows/x64/runner/Release').Path
    $exe = Get-Item -LiteralPath "$bundle/Keep.exe"
    if ($exe.VersionInfo.FileVersion -ne "$version+$build") { throw "Unexpected Windows version $($exe.VersionInfo.FileVersion)" }
    # Windows builds leave previous outputs in runner/Release. Ship only this
    # configuration's install manifest plus the executables emitted in place by MSVC.
    $zip = "$scratch/Keep-$stage-$version-Windows-x64.zip"
    $archive = [IO.Compression.ZipFile]::Open($zip,[IO.Compression.ZipArchiveMode]::Create)
    try {
        $files = @($exe.FullName, "$bundle/KeepLauncher.exe") + @(Get-Content 'build/windows/x64/install_manifest.txt')
        foreach ($file in $files | ForEach-Object { [IO.Path]::GetFullPath($_) } | Sort-Object -Unique) {
            if (!$file.StartsWith($bundle+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Unexpected CMake install path.' }
            $name = [IO.Path]::GetRelativePath($bundle,$file).Replace('\','/')
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,$file,$name)
        }
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,(Resolve-Path LICENSE).Path,'LICENSE')
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,(Resolve-Path LICENSE.md).Path,'LICENSE.md')
    } finally { $archive.Dispose() }
    $sealed = [IO.File]::ReadAllBytes("$env:LOCALAPPDATA/Keep-Reconstruction/signing/windows-publisher.dpapi")
    $raw = [Security.Cryptography.ProtectedData]::Unprotect($sealed,$null,'CurrentUser')
    try {
        $cert = [Security.Cryptography.X509Certificates.X509Certificate2]::new($raw,'',[Security.Cryptography.X509Certificates.X509KeyStorageFlags]::EphemeralKeySet)
    } finally { [Array]::Clear($raw) }
    if ($cert.Thumbprint -ne '8D76A544AD5D0B05E1F083FE02418F70DB0878B5') { throw 'Unexpected Windows signer.' }
    $cms = [Security.Cryptography.Pkcs.SignedCms]::new([Security.Cryptography.Pkcs.ContentInfo]::new([IO.File]::ReadAllBytes($zip)),$true)
    $cms.ComputeSignature([Security.Cryptography.Pkcs.CmsSigner]::new($cert))
    $cms.CheckSignature($true)
    [IO.File]::WriteAllBytes("$zip.p7s",$cms.Encode())
    [IO.File]::WriteAllBytes("$scratch/Windows-local-publisher.cer",$cert.RawData)
    flutter build apk --release --split-per-abi --target-platform android-arm64 --no-pub
    $apk = "$scratch/Keep-$stage-$version-Android-arm64.apk"
    Copy-Item -LiteralPath 'build/app/outputs/flutter-apk/app-arm64-v8a-release.apk' -Destination $apk
    $androidSigner = 'f3325d723db1fb024d4bf668a0b413e2c62b2fdf0a8a4fb0e184dbe7c1b9e108'
    $signature = & "$env:ANDROID_HOME/build-tools/36.0.0/apksigner.bat" verify --print-certs $apk
    if ($signature -notcontains "Signer #1 certificate SHA-256 digest: $androidSigner") { throw 'Unexpected Android signer.' }
    $files = foreach ($f in Get-ChildItem -LiteralPath $scratch -File) {
        [ordered]@{file=$f.Name; bytes=$f.Length; sha256=(Get-FileHash -LiteralPath $f.FullName).Hash.ToLowerInvariant()}
    }
    [ordered]@{version=$version;stage=$stage;build=$build;sourceRevision=$rev;windowsPublisher=$cert.Thumbprint;androidSigner=$androidSigner;files=$files} |
        ConvertTo-Json -Depth 4 | Set-Content -LiteralPath "$scratch/release-receipt.json"
    Move-Item -LiteralPath $scratch -Destination $dest
    Write-Output $dest
} finally { Pop-Location }
