# Rewrites the router description in docs/nanogpt.keep-provider.json from NanoGPT's public catalog:
# which serving hosts Keep may name for each model. Nothing here needs a key or an account: the
# model list and each model's host list are public. Run it when a host or a model is missing, read
# the difference, and import the file in Keep. No new Keep build is involved.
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
$out = Join-Path $PSScriptRoot '../docs/nanogpt.keep-provider.json'

# The exclusions, by serving company: CoreWeave, Featherless and Parasail (Keep sends to none of
# them on any router), AionLabs and Z.ai (neither is zero retention). A flex tier is not a
# standard-tier offer, as on OpenRouter. Keep refuses a file that lists any of them.
$excluded = 'coreweave', 'featherless', 'parasail', 'aionlabs', 'zai'
# NanoGPT lists a company's region or speed tier as a host of its own: wafer and wafer-us are one
# company. These words go into the file as the router's tiers, and Keep groups by them.
$tiers = 'asap', 'eu', 'fast', 'standard', 'us'
# The pin fields NanoGPT documents. It answers 400 to provider.data_collection.
$fields = 'allow_fallbacks', 'require_parameters', 'zdr'
# Hosts the file marks as permissive: where the owner starts, not a promise that a model answers.
# Two kinds of evidence, both said in the file's notes. $checked are companies SandersTek checked
# on another router: a host-pinned test of 2026-11-20 (Cloudflare, Crusoe, Decart, DeepInfra, Wafer)
# or a reading of their terms on 2026-10-13 (Phala, RedPill, SambaNova, xAI). The rest are found
# here: a company that serves at least one model NanoGPT lists as uncensored or abliterated.
$checked = 'cloudflare', 'crusoe', 'decart', 'deepinfra', 'phala', 'redpill', 'sambanova', 'wafer', 'xai'
$uncensored = 'uncensor|abliterat|derestrict|heretic'
# Left for the owner to mark.
$unmarked = 'arliai'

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
        # A hyphen in any other place is a name nobody has read yet.
        if ($p.provider -match '-' -and $p.provider -notmatch "^[a-z0-9]+-($($tiers -join '|'))$") {
            throw "Host $($p.provider) on $id has a suffix that is not a known tier. Read it, then add it to the tiers or to the exclusions."
        }
        $p.provider
    })
    if ($id -notmatch '^[A-Za-z0-9][A-Za-z0-9._/:@+-]{0,159}$') { throw "Unexpected model ID: $id" }
    if ($kept.Count) { $table[$id] = @($kept | Sort-Object -Unique) }
}
$companies = @($table.Values | ForEach-Object { $_ } | ForEach-Object { $_ -replace "-($($tiers -join '|'))$", '' } | Sort-Object -Unique)
$serving = @(foreach ($entry in $table.GetEnumerator()) {
    if ($entry.Key -match $uncensored) { $entry.Value | ForEach-Object { $_ -replace "-($($tiers -join '|'))$", '' } }
})
$marks = @($companies | Where-Object { ($_ -in $checked -or $_ -in $serving) -and $_ -notin $unmarked })
if ($table.Count -lt 50) { throw "Only $($table.Count) models kept a host." }

# The router description is the last member of the file. Everything above it is written by hand.
$quote = { param($s) '"' + $s + '"' }
$rows = foreach ($entry in $table.GetEnumerator()) {
    '      ' + (& $quote $entry.Key) + ': [' + (($entry.Value | ForEach-Object { & $quote $_ }) -join ', ') + ']'
}
$router = @(
    '  "router": {'
    '    "fields": [' + (($fields | ForEach-Object { & $quote $_ }) -join ', ') + '],'
    '    "tiers": [' + (($tiers | ForEach-Object { & $quote $_ }) -join ', ') + '],'
    '    "permissive": [' + (($marks | ForEach-Object { & $quote $_ }) -join ', ') + '],'
    '    "hosts": {'
    ($rows -join ",`n")
    '    }'
    '  }'
    '}'
) -join "`n"
$text = [IO.File]::ReadAllText($out).Replace("`r`n", "`n")
$at = $text.IndexOf("`n  `"router`": {")
if ($at -lt 0) { throw "No router description in $out." }
$date = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd')
$head = [regex]::Replace($text.Substring(0, $at + 1), '"researched": "\d{4}-\d\d-\d\d"', "`"researched`": `"$date`"")
$text = $head + $router + "`n"
$check = $text | ConvertFrom-Json -AsHashtable
if ($check.router.hosts.Count -ne $table.Count) { throw 'The written file does not read back with every model.' }
[IO.File]::WriteAllText($out, $text, [Text.UTF8Encoding]::new($false))
"{0} models, {1} hosts, {4} marked permissive, {2:N0} bytes -> {3}" -f $table.Count, @($table.Values | ForEach-Object { $_ } | Sort-Object -Unique).Count, [Text.Encoding]::UTF8.GetByteCount($text), (Resolve-Path $out), $marks.Count
