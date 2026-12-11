# Rewrites lib/nanogpt_offers.dart from NanoGPT's public catalog. Nothing here needs a key or an
# account: the model list and each model's host list are public. Run it when a host or a model is
# missing from Keep's table, read the difference, and commit it as a reviewed change.
#
# A host is kept for a model only when NanoGPT classes that route as zero retention ("zdr"), or as
# zero retention when the request requires it ("zdr_on_request"; Keep's request does). A model is
# kept only when NanoGPT lets a request choose its host: a fixed route can use hosts it does not name.
param(
    # Where the downloaded answers are kept. A file already there is not fetched again.
    [string] $Work = (Join-Path ([IO.Path]::GetTempPath()) "keep-nanogpt-offers-$(Get-Date -Format yyyyMMdd)")
)
$ErrorActionPreference = 'Stop'
$Work = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Work)
$out = Join-Path $PSScriptRoot '../lib/nanogpt_offers.dart'

# The exclusions, by serving company: CoreWeave, Featherless and Parasail (Keep sends to none of
# them on any router), AionLabs and Z.ai (neither is zero retention). A flex tier is not a
# standard-tier offer, as on OpenRouter.
$excluded = 'coreweave', 'featherless', 'parasail', 'aionlabs', 'zai'

function Get-Answer([string] $Uri, [string] $File) {
    if (!(Test-Path -LiteralPath $File) -or (Get-Item -LiteralPath $File).Length -lt 20) {
        & curl.exe -sSL --fail --max-time 60 --retry 2 -A 'Keep-offers' $Uri -o $File
        if ($LASTEXITCODE) { throw "No answer from $Uri" }
        Start-Sleep -Milliseconds 250
    }
    [IO.File]::ReadAllText($File) | ConvertFrom-Json
}

$hosts = Join-Path $Work 'prov'
[void] (New-Item -ItemType Directory -Force $hosts)
$ids = @((Get-Answer 'https://nano-gpt.com/api/v1/models' (Join-Path $Work 'ids.json')).data.id)
if ($ids.Count -lt 100) { throw "The model list has only $($ids.Count) rows." }

$table = [Collections.Generic.SortedDictionary[string, string[]]]::new([StringComparer]::Ordinal)
foreach ($id in $ids) {
    $file = Join-Path $hosts (($id -replace '[^A-Za-z0-9._-]', '~') + '.json')
    $answer = Get-Answer ('https://api.nano-gpt.com/api/models/' + [uri]::EscapeDataString($id) + '/providers') $file
    if ($null -eq $answer.canonicalId) { throw "No host list for $id." }
    if (!$answer.supportsProviderSelection) { continue }
    $kept = @(foreach ($p in $answer.providers) {
        if ($p.privacy.classification -notin 'zdr', 'zdr_on_request') { continue }
        if ($p.provider -notmatch '^[a-z0-9][a-z0-9-]{0,63}$') { throw "Unexpected host name on ${id}: $($p.provider)" }
        if (($p.provider -split '-')[0] -in $excluded -or $p.provider -like '*-flex') { continue }
        # Keep groups a company's region and speed tiers under the company (nanoGptCompany in
        # lib/router_offers.dart). A hyphen in any other place is a name nobody has read yet.
        if ($p.provider -match '-' -and $p.provider -notmatch '^[a-z0-9]+-(asap|eu|fast|standard|us)$') {
            throw "Host $($p.provider) on $id has a suffix Keep does not group. Read it, then add it to nanoGptCompany or to the exclusions."
        }
        $p.provider
    })
    if ($id -notmatch '^[A-Za-z0-9][A-Za-z0-9._/:@+-]{0,159}$') { throw "Unexpected model ID: $id" }
    if ($kept.Count) { $table[$id] = @($kept | Sort-Object -Unique) }
}
if ($table.Count -lt 50) { throw "Only $($table.Count) models kept a host." }

$date = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd')
$lines = @(
    "// Keep's reviewed NanoGPT destinations: for each model, the hosts NanoGPT's own"
    '// host list classes as zero retention, by its public provider ID. Written by'
    "// tools/Update-NanoGptOffers.ps1 from https://nano-gpt.com/api/v1/models and"
    "// https://api.nano-gpt.com/api/models/<id>/providers on $date (UTC); edit the"
    '// script and run it again instead of editing this table. Left out: a model'
    '// whose host a request cannot choose, a host without zero retention for that'
    '// model, a flex tier, and CoreWeave, Featherless, Parasail, AionLabs and Z.ai'
    '// on every model. NanoGPT does not say which named host answered a request.'
    'const reviewedNanoGptOffers = <String, List<String>>{'
)
foreach ($entry in $table.GetEnumerator()) {
    $lines += "  '$($entry.Key)': [" + (($entry.Value | ForEach-Object { "'$_'" }) -join ', ') + '],'
}
$lines += '};'
[IO.File]::WriteAllText($out, ($lines -join "`n") + "`n", [Text.UTF8Encoding]::new($false))
& dart format $out | Out-Null
if ($LASTEXITCODE) { throw 'dart format failed.' }
"{0} models, {1} hosts -> {2}" -f $table.Count, @($table.Values | ForEach-Object { $_ } | Sort-Object -Unique).Count, (Resolve-Path $out)
