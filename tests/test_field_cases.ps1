# test_field_cases.ps1 - field-test cases for the kit tools: reproduces the script bugs NK-01,
# NK-05, NK-06, NK-07, NK-09 and NK-15 in fresh test repositories and checks the fixed behaviour,
# plus the edge cases found while fixing them.
# Each scenario gets its own fresh repository, set up with a simplified part of
# _session/kit/procedures/setup_new_repo.md: kit copy, git init, neutral identity, no remote,
# .gitignore and .gitattributes from the kit's templates; no README; where a case needs it, the
# kit is approved locally with trust.ps1 (without -Expect). Cases that test a missing or broken
# ignore state make it on purpose and ask git itself (git check-ignore) that it is really there.
#
# Usage (from the repository root; -Shell picks the shell that runs the kit tools):
#   pwsh -NoProfile -File tests/test_field_cases.ps1 -Out <new folder> [-Kit <put_in_your_repo_root>] [-Shell powershell.exe]
# "Met = yes" means the fixed behaviour holds. Exit code: 0 when every case is met, 1 otherwise.
# Writes only below -Out (which must not exist yet); deletes nothing. For the whole run inherited
# GIT_* variables are removed, git reads no global or system configuration of the machine and no
# global ignore file, and the kit guard folder points into -Out; all is restored at the end.
# report.md holds absolute paths and the computer name of the run.

param(
    [string] $Kit = '',
    [Parameter(Mandatory = $true)] [string] $Out,
    [string] $Shell = 'pwsh.exe',
    # Writes the manifest in each test copy first: for a kit working tree whose manifest is not set yet.
    [switch] $Remanifest
)
$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath $Out) { throw "exists: $Out" }
# Default: the kit next to this folder ($PSScriptRoot is empty in parameter defaults under 5.1).
if (-not $Kit) { $Kit = Join-Path (Split-Path -Parent $PSScriptRoot) 'put_in_your_repo_root' }
$Kit = (Resolve-Path -LiteralPath $Kit).Path
if (-not (Test-Path -LiteralPath (Join-Path $Kit '_session\kit\tools\check.ps1'))) { throw "not a kit folder (put_in_your_repo_root): $Kit" }
New-Item -ItemType Directory $Out | Out-Null
$Out = (Resolve-Path -LiteralPath $Out).Path
$results = New-Object System.Collections.Generic.List[object]
$log = New-Object System.Collections.Generic.List[string]
$utf8 = New-Object System.Text.UTF8Encoding($false)
$logDir = Join-Path $Out '_streams'
New-Item -ItemType Directory $logDir | Out-Null
$script:callNo = 0

# Isolation for the whole run (set inside try, restored in finally): every inherited GIT_*
# variable is removed (GIT_DIR, GIT_WORK_TREE, GIT_INDEX_FILE ... would send git elsewhere); git
# reads only a global config file in -Out, whose core.excludesFile is an empty file, and no
# system config; XDG_CONFIG_HOME points into -Out (no global git/ignore or git/attributes);
# the kit guard folder points into -Out. Variables that were not set before are removed again.
$savedEnv = @{}
$isoNames = @(@(Get-ChildItem Env: | Where-Object { $_.Name -like 'GIT_*' } | ForEach-Object { $_.Name }) + @('GIT_CONFIG_GLOBAL', 'GIT_CONFIG_NOSYSTEM', 'XDG_CONFIG_HOME', 'KIT_GUARD_DIR') | Sort-Object -Unique)
foreach ($n in $isoNames) { $savedEnv[$n] = [Environment]::GetEnvironmentVariable($n, 'Process') }
function Restore-Env {
    foreach ($n in $savedEnv.Keys) {
        if ($null -eq $savedEnv[$n]) { if (Test-Path -LiteralPath ('Env:\' + $n)) { Remove-Item -LiteralPath ('Env:\' + $n) } }
        else { Set-Item -LiteralPath ('Env:\' + $n) -Value $savedEnv[$n] }
    }
}

function Invoke-Git([string]$repo, [string[]]$gitArgs) {
    $ErrorActionPreference = 'Continue'
    $o = (& git -C $repo @gitArgs 2>&1)
    if ($LASTEXITCODE -ne 0) { throw ("git {0} failed ({1}): {2}" -f ($gitArgs -join ' '), $LASTEXITCODE, ($o -join ' ')) }
    return $o
}

function Set-File([string]$path, [string[]]$lines) {
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
    [IO.File]::WriteAllText($path, (($lines -join "`n") + "`n"), $utf8)
}

function New-TestRepo([string]$name) {
    $repo = Join-Path $Out $name
    New-Item -ItemType Directory $repo | Out-Null
    Copy-Item -Recurse -Force (Join-Path $Kit '*') $repo
    if (Test-Path -LiteralPath (Join-Path $Kit '.start.md')) { Copy-Item -Force (Join-Path $Kit '.start.md') $repo }
    Invoke-Git $repo @('init', '-q', '-b', 'main') | Out-Null
    Invoke-Git $repo @('config', 'user.name', 'Sandbox Tester') | Out-Null
    Invoke-Git $repo @('config', 'user.email', 'sandbox@example.invalid') | Out-Null
    # Project survey question 6 answered "Add": the kit blocks become .gitignore and .gitattributes.
    $templates = Join-Path $repo '_session\kit\templates'
    $gib = Join-Path $templates 'gitignore_block'
    if (Test-Path -LiteralPath $gib) { Set-File (Join-Path $repo '.gitignore') ([IO.File]::ReadAllLines($gib)) }
    elseif (Test-Path -LiteralPath (Join-Path $Kit '.gitignore')) { Copy-Item -Force (Join-Path $Kit '.gitignore') $repo }   # older kits
    else { throw "no gitignore block in the kit: $gib" }
    $gab = Join-Path $templates 'gitattributes_block'
    if (Test-Path -LiteralPath $gab) { Set-File (Join-Path $repo '.gitattributes') ([IO.File]::ReadAllLines($gab)) }
    if ($Remanifest) {
        $m = Invoke-Tool "setup $name" $repo '_session/kit/tools/manifest.ps1'
        if ($m.Exit -ne 0) { throw "manifest.ps1 failed in $repo (exit $($m.Exit))" }
    }
    return $repo
}

function Set-BaselineValue([string]$repo, [string]$key, [string]$value) {
    $bl = Join-Path $repo '_session\this_repo\baseline.md'
    $text = [IO.File]::ReadAllText($bl)
    $pattern = '(?m)^- ' + $key + ': FILL IN\r?$'
    if (([regex]::Matches($text, $pattern)).Count -ne 1) { throw "baseline anchor for $key not found exactly once" }
    $text = [regex]::Replace($text, $pattern, ('- ' + $key + ': ' + $value))
    [IO.File]::WriteAllText($bl, $text, $utf8)
}

function Add-BaselineText([string]$repo, [string[]]$lines) {
    $bl = Join-Path $repo '_session\this_repo\baseline.md'
    [IO.File]::AppendAllText($bl, (($lines -join "`n") + "`n"), $utf8)
}

# Keeps only the comment lines of the kit block: marker kept, every pattern removed.
function Remove-IgnorePatterns([string]$repo) {
    $gi = Join-Path $repo '.gitignore'
    Set-File $gi @([IO.File]::ReadAllLines($gi) | Where-Object { $_ -match '^#' })
}

# Runs a kit tool as a user or hook would. Out = stdout only (what a hook passes on), Err = stderr.
function Invoke-Tool([string]$case, [string]$repo, [string]$rel, [string[]]$toolArgs = @(), [string]$stdin = $null) {
    $ErrorActionPreference = 'Continue'
    $script:callNo++
    $errFile = Join-Path $logDir ('{0:d3}.stderr' -f $script:callNo)
    $path = Join-Path $repo $rel
    Push-Location $repo
    try {
        if ($stdin) { $o = ($stdin | & $Shell -NoProfile -File $path @toolArgs 2> $errFile) }
        else { $o = (& $Shell -NoProfile -File $path @toolArgs 2> $errFile) }
        $code = $LASTEXITCODE
    } finally { Pop-Location }
    $text = (@($o | ForEach-Object { "$_" }) -join "`n")
    $err = ''
    if (Test-Path -LiteralPath $errFile) { $err = [IO.File]::ReadAllText($errFile).Trim() }
    $log.Add("### $case :: $rel $($toolArgs -join ' ')$(if ($stdin) { ' <<< ' + $stdin })")
    $log.Add('```text')
    $log.Add($text)
    if ($err) { $log.Add('--- stderr ---'); $log.Add($err) }
    $log.Add("exit $code")
    $log.Add('```')
    return [pscustomobject]@{ Exit = $code; Out = $text; Err = $err }
}

function Add-Result([string]$case, [string]$expect, [string]$actual, [bool]$met) {
    $results.Add([pscustomobject]@{ Case = $case; Expect = $expect; Actual = $actual; Met = $(if ($met) { 'yes' } else { 'no' }) })
}

function Get-Lines([string]$text, [string]$pattern) {
    return (@($text -split "`n" | Where-Object { $_ -match $pattern }) -join ' / ')
}

function Get-CheckIgnore([string]$repo, [string]$path) {
    $ErrorActionPreference = 'Continue'
    & git -C $repo check-ignore -q --no-index -- $path 2>$null
    return $LASTEXITCODE
}

function Join-Sorted([string[]]$items) { return (@($items | Sort-Object) -join '; ') }

# The paths check.ps1 names in its privacy lines, sorted and joined with '; ', for an exact
# comparison: "<level> not ignored by git, would be committed: a, b. ..." (kind 'not ignored')
# or "<level> tracked by git although private: a. Untrack ..." (kind 'tracked'). Only the
# explanations check.ps1 appends are cut off, each in full; anything else stays part of the path.
function Get-Reported([string]$text, [string]$level, [string]$kind) {
    $phrase = $(if ($kind -eq 'tracked') { 'tracked by git although private: ' } else { 'not ignored by git, would be committed: ' })
    $suffixes = @('. Untrack with "git rm --cached <path>" (keeps the file; with the user''s word)', '. The kit block of .gitignore protects it (rules/git.md)')
    $paths = @()
    foreach ($line in ($text -split "`n")) {
        $line = $line.TrimEnd()
        if ($line -notmatch ('^' + $level + ' +' + [regex]::Escape($phrase))) { continue }
        $rest = $line.Substring($Matches[0].Length)
        if ($rest.EndsWith(' (baseline.md: gitignore track everything)')) { $rest = $rest.Substring(0, $rest.Length - ' (baseline.md: gitignore track everything)'.Length) }
        foreach ($sx in $suffixes) { if ($rest.EndsWith($sx)) { $rest = $rest.Substring(0, $rest.Length - $sx.Length); break } }
        $paths += ($rest -split ', ')
    }
    return (Join-Sorted $paths)
}

# No question to the user, in any wording found so far: no word "ask" (any case), no line ending
# in "?", no "unaccounted". The -Out path is taken out first (tools print the repository path).
function Test-NoQuestion([string]$text) {
    foreach ($p in @($Out, ($Out -replace '\\', '/'))) { $text = [regex]::Replace($text, [regex]::Escape($p), '<out>', 'IgnoreCase') }
    return ($text -notmatch '(?i)\bask\b' -and $text -notmatch '(?m)\?\s*$' -and $text -notmatch '(?i)unaccounted')
}

$exitCode = 1
try {
$emptyFile = Join-Path $Out '_git_empty'
[IO.File]::WriteAllText($emptyFile, '', $utf8)
$globalConfig = Join-Path $Out '_gitconfig'
[IO.File]::WriteAllText($globalConfig, ("[core]`n`texcludesFile = `"{0}`"`n" -f ($emptyFile -replace '\\', '/')), $utf8)
$xdgDir = Join-Path $Out '_xdg'
New-Item -ItemType Directory $xdgDir | Out-Null
$guardDir = Join-Path $Out '_kit_guard'
New-Item -ItemType Directory $guardDir | Out-Null
foreach ($n in $isoNames) { if (Test-Path -LiteralPath ('Env:\' + $n)) { Remove-Item -LiteralPath ('Env:\' + $n) } }
$env:GIT_CONFIG_GLOBAL = $globalConfig
$env:GIT_CONFIG_NOSYSTEM = '1'
$env:XDG_CONFIG_HOME = $xdgDir
$env:KIT_GUARD_DIR = $guardDir

# git must honour the isolation (GIT_CONFIG_GLOBAL needs git 2.32 or later): it reads our global
# file, and nothing outside -Out ignores a sample path.
$ErrorActionPreference = 'Continue'
$excl = (& git config --global --get core.excludesFile 2>$null)
$globalCode = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
if ($globalCode -ne 0 -or "$excl" -ne ($emptyFile -replace '\\', '/')) { throw "git does not read GIT_CONFIG_GLOBAL (exit $globalCode); git 2.32 or later is needed" }
$pre = Join-Path $Out '_preflight'
New-Item -ItemType Directory $pre | Out-Null
Invoke-Git $pre @('init', '-q') | Out-Null
$preCode = Get-CheckIgnore $pre '_session/user/probe.txt'
if ($preCode -ne 1) { throw "git check-ignore in an empty repository gave exit $preCode, expected 1: an ignore rule outside -Out still applies" }
$shellVersion = (& $Shell -NoProfile -Command '$PSVersionTable.PSVersion.ToString()')

$privacyPattern = 'not ignored|tracked by git|may get committed|could not be asked'
# The private places of check.ps1 (one sample path per line of the kit block).
$places = @('_session/user/', '_external/', '_session/this_repo/releases/', '_session/this_repo/transfer/*.zip', '_session/this_repo/deleted/')
$allPlaces = Join-Sorted $places
$sharedPlaces = Join-Sorted @($places | Where-Object { $_ -ne '_session/user/' })
$gapJournal = @('# Journal 20261129 testpc', '', '- 20261129_100000 T002 reply', '- 20261129_130000 T002 prompt')

# ---------- NK-01: privacy check judges the comment marker, not the ignore rules ----------
$r = New-TestRepo 'nk01a-patterns-removed'
Remove-IgnorePatterns $r
Set-File (Join-Path $r '_session\user\probe.txt') @('probe')
$c = Invoke-Tool 'NK-01a' $r '_session/kit/tools/check.ps1'
$ci = Get-CheckIgnore $r '_session/user/probe.txt'
$rep = Get-Reported $c.Out 'ERROR' 'not ignored'
Add-Result 'NK-01a marker kept, every pattern removed, _session/user/probe.txt exists' ('git check-ignore exit 1; check exit 1, "not ignored" ERRORs name exactly the {0} private places' -f $places.Count) ("git check-ignore exit {0}; check exit {1}; ERROR not ignored: {2}; {3}" -f $ci, $c.Exit, $rep, (Get-Lines $c.Out '^RESULT')) ($ci -eq 1 -and $c.Exit -eq 1 -and $rep -eq $allPlaces)

$r = New-TestRepo 'nk01b-marker-renamed'
$gi = Join-Path $r '.gitignore'
Set-File $gi @([IO.File]::ReadAllLines($gi) | ForEach-Object { $_ -replace '^# >>> session kit', '# >>> kit lines' })
Set-File (Join-Path $r '_session\user\probe.txt') @('probe')
$c = Invoke-Tool 'NK-01b' $r '_session/kit/tools/check.ps1'
$ci = Get-CheckIgnore $r '_session/user/probe.txt'
Add-Result 'NK-01b marker renamed, every pattern kept' 'git check-ignore exit 0; check exit 0, RESULT: OK, no privacy line' ("git check-ignore exit {0}; check exit {1}; {2}" -f $ci, $c.Exit, (Get-Lines $c.Out "^(RESULT|ERROR|WARN.*($privacyPattern))")) ($ci -eq 0 -and $c.Exit -eq 0 -and $c.Out -match '(?m)^RESULT: OK' -and $c.Out -notmatch $privacyPattern)

$r = New-TestRepo 'nk01c-tracked-file'
Set-File (Join-Path $r '_session\user\user.md') @('# User', '')
Invoke-Git $r @('add', '-f', '--', '_session/user/user.md') | Out-Null
$c = Invoke-Tool 'NK-01c' $r '_session/kit/tools/check.ps1'
$rep = Get-Reported $c.Out 'ERROR' 'tracked'
Add-Result 'NK-01c patterns intact, _session/user/user.md force-added to the index' 'check exit 1, "tracked" ERROR names exactly _session/user/user.md' ("check exit {0}; ERROR tracked: {1}; {2}" -f $c.Exit, $rep, (Get-Lines $c.Out '^RESULT')) ($c.Exit -eq 1 -and $rep -eq '_session/user/user.md')

$r = New-TestRepo 'nk01d-track-everything'
Set-File (Join-Path $r '.gitignore') @('# project lines')
Set-BaselineValue $r 'gitignore' 'Track everything, no kit block'
$ci = Get-CheckIgnore $r '_external/probe.txt'
$c = Invoke-Tool 'NK-01d' $r '_session/kit/tools/check.ps1'
$repE = Get-Reported $c.Out 'ERROR' 'not ignored'
$repW = Get-Reported $c.Out 'WARN' 'not ignored'
Add-Result 'NK-01d no kit block, Settings gitignore: Track everything (survey question 6)' 'git check-ignore _external/probe.txt exit 1; check exit 1: ERROR only for _session/user/, a WARN "track everything" for each other private place' ("git check-ignore exit {0}; check exit {1}; ERROR: {2}; WARN: {3}" -f $ci, $c.Exit, $repE, $repW) ($ci -eq 1 -and $c.Exit -eq 1 -and $repE -eq '_session/user/' -and $repW -eq $sharedPlaces -and @($c.Out -split "`n" | Where-Object { $_ -match '^WARN +not ignored by git' -and $_ -notmatch '\(baseline\.md: gitignore track everything\)$' }).Count -eq 0)

$r = New-TestRepo 'nk01e-fresh-kit'
$ci = Get-CheckIgnore $r '_session/user/probe.txt'
$c = Invoke-Tool 'NK-01e' $r '_session/kit/tools/check.ps1'
Add-Result 'NK-01e fresh kit with its gitignore block, nothing changed (regression)' 'git check-ignore exit 0; check exit 0, RESULT: OK, no privacy line' ("git check-ignore exit {0}; check exit {1}; {2}" -f $ci, $c.Exit, (Get-Lines $c.Out "^(RESULT|ERROR|WARN.*($privacyPattern))")) ($ci -eq 0 -and $c.Exit -eq 0 -and $c.Out -match '(?m)^RESULT: OK' -and $c.Out -notmatch $privacyPattern)

$r = New-TestRepo 'nk01f-partial-pattern'
$gi = Join-Path $r '.gitignore'
Set-File $gi @([IO.File]::ReadAllLines($gi) | ForEach-Object { $_ -replace '^_session/user/$', '_session/user/*.txt' })
Set-File (Join-Path $r '_session\user\user.md') @('# User', '')
$ci = Get-CheckIgnore $r '_session/user/user.md'
$c = Invoke-Tool 'NK-01f' $r '_session/kit/tools/check.ps1'
$rep = Get-Reported $c.Out 'ERROR' 'not ignored'
Add-Result 'NK-01f kit block ignores only _session/user/*.txt, user.md exists (edge case)' 'git check-ignore user.md exit 1; check exit 1, "not ignored" ERROR names exactly _session/user/user.md' ("git check-ignore exit {0}; check exit {1}; ERROR not ignored: {2}; {3}" -f $ci, $c.Exit, $rep, (Get-Lines $c.Out '^RESULT')) ($ci -eq 1 -and $c.Exit -eq 1 -and $rep -eq '_session/user/user.md')

$r = New-TestRepo 'nk01g-example-lines'
Remove-IgnorePatterns $r
Set-BaselineValue $r 'gitignore' 'Add the kit block to it'
Set-BaselineValue $r 'time' 'Tracked, not billed'
Add-BaselineText $r @('', '## Example', '', '- gitignore: Track everything, no kit block', '- time: Not tracked')
Set-File (Join-Path $r '_session\this_repo\journal\20261129_testpc.md') $gapJournal
$ci = Get-CheckIgnore $r '_external/probe.txt'
$c = Invoke-Tool 'NK-01g check' $r '_session/kit/tools/check.ps1'
$s = Invoke-Tool 'NK-07e start' $r '_session/kit/tools/start.ps1'
$rep = Get-Reported $c.Out 'ERROR' 'not ignored'
Add-Result 'NK-01g Settings say "Add the kit block", example lines elsewhere say track everything; patterns removed (edge case)' 'git check-ignore _external/probe.txt exit 1; check exit 1, "not ignored" ERRORs for exactly the private places, no downgrade' ("git check-ignore exit {0}; check exit {1}; ERROR not ignored: {2}; {3}" -f $ci, $c.Exit, $rep, (Get-Lines $c.Out '^(RESULT|WARN[^\n]*not ignored)')) ($ci -eq 1 -and $c.Exit -eq 1 -and $rep -eq $allPlaces -and $c.Out -notmatch 'track everything')
Add-Result 'NK-07e same repo: Settings time "Tracked, not billed", example line "time: Not tracked" (edge case)' 'start exit 0, gap of 3.00 hours asked, no "Time: not tracked"' ("start exit {0}; {1}" -f $s.Exit, (Get-Lines $s.Out '(Time: not tracked|ASK THE USER|until 20261129_130000)')) ($s.Exit -eq 0 -and $s.Out -match 'ASK THE USER' -and $s.Out -match 'until 20261129_130000: 3\.00 hours' -and $s.Out -notmatch 'Time: not tracked')

$r = New-TestRepo 'nk01h-zip-in-transfer-subfolder'
Set-File (Join-Path $r '_session\this_repo\transfer\20261201_120000_package\test.zip') @('zip')
Invoke-Git $r @('add', '--', '_session/this_repo/transfer') | Out-Null
$c = Invoke-Tool 'NK-01h' $r '_session/kit/tools/check.ps1'
Add-Result 'NK-01h tracked transfer/<folder>/test.zip, allowed by the kit (edge case)' 'check exit 0, RESULT: OK, no privacy line' ("check exit {0}; {1}" -f $c.Exit, (Get-Lines $c.Out "^(RESULT|ERROR|WARN.*($privacyPattern))")) ($c.Exit -eq 0 -and $c.Out -match '(?m)^RESULT: OK' -and $c.Out -notmatch $privacyPattern)

$r = New-TestRepo 'nk01i-zip-in-transfer'
Set-File (Join-Path $r '_session\this_repo\transfer\test.zip') @('zip')
Invoke-Git $r @('add', '-f', '--', '_session/this_repo/transfer/test.zip') | Out-Null
$c = Invoke-Tool 'NK-01i' $r '_session/kit/tools/check.ps1'
$rep = Get-Reported $c.Out 'ERROR' 'tracked'
Add-Result 'NK-01i transfer/test.zip force-added' 'check exit 1, "tracked" ERROR names exactly it' ("check exit {0}; ERROR tracked: {1}; {2}" -f $c.Exit, $rep, (Get-Lines $c.Out '^RESULT')) ($c.Exit -eq 1 -and $rep -eq '_session/this_repo/transfer/test.zip')

# Settings are read only from the real section: a fenced example before it, a remark naming an
# earlier option, a heading variant. Patterns removed, one original staged in the transfer inbox,
# journal with a 3-hour gap; Settings choose "Add the kit block to it" and "Tracked, not billed".
function New-SettingsCase([string]$name, [string]$gitignoreValue, [string]$timeValue) {
    $repo = New-TestRepo $name
    Remove-IgnorePatterns $repo
    Set-BaselineValue $repo 'gitignore' $gitignoreValue
    Set-BaselineValue $repo 'time' $timeValue
    Set-File (Join-Path $repo '_external\20261201_100000_probe.png') @('png')
    Invoke-Git $repo @('add', '--', '_external/20261201_100000_probe.png') | Out-Null
    Set-File (Join-Path $repo '_session\this_repo\journal\20261129_testpc.md') $gapJournal
    return $repo
}
function Add-SettingsResult([string]$label, [string]$repo) {
    $c = Invoke-Tool "$label check" $repo '_session/kit/tools/check.ps1'
    $s = Invoke-Tool "$label start" $repo '_session/kit/tools/start.ps1'
    $repT = Get-Reported $c.Out 'ERROR' 'tracked'
    $repN = Get-Reported $c.Out 'ERROR' 'not ignored'
    Add-Result $label 'check exit 1, "tracked" ERROR names exactly the staged original, "not ignored" ERRORs exactly the private places; start exit 0 asks the 3.00 h gap' ("check exit {0}; ERROR tracked: {1}; ERROR not ignored: {2}; start exit {3}; {4}" -f $c.Exit, $repT, $repN, $s.Exit, (Get-Lines $s.Out '(Time: not tracked|ASK THE USER)')) ($c.Exit -eq 1 -and $repT -eq '_external/20261201_100000_probe.png' -and $repN -eq $allPlaces -and $s.Exit -eq 0 -and $s.Out -match 'ASK THE USER' -and $s.Out -match 'after 20261129_100000 \(T002\) until 20261129_130000: 3\.00 hours' -and $s.Out -notmatch 'Time: not tracked')
}
# Replaces the Settings heading with: example text before it, then the heading again.
function Set-BeforeSettings([string]$repo, [string]$before) {
    $bl = Join-Path $repo '_session\this_repo\baseline.md'
    $text = [IO.File]::ReadAllText($bl)
    if (([regex]::Matches($text, '(?m)^## Settings\r?$')).Count -ne 1) { throw 'Settings heading not found exactly once' }
    [IO.File]::WriteAllText($bl, ([regex]::Replace($text, '(?m)^## Settings(?=\r?$)', ($before + "`n`n## Settings"))), $utf8)
}
$r = New-SettingsCase 'settings-fence' 'Add the kit block to it' 'Tracked, not billed'
Set-BeforeSettings $r ("Example of a filled-in section:`n`n" + '```markdown' + "`n## Settings`n`n- time: Not tracked`n- gitignore: Track everything, no kit block`n" + '```')
Add-SettingsResult 'Settings A: fenced example with "## Settings" before the real section (edge case)' $r
$r = New-SettingsCase 'settings-remark' 'Add the kit block to it (previously: Track everything, no kit block)' 'Tracked, not billed (previously Not tracked)'
Add-SettingsResult 'Settings B: values name an earlier option in a remark (edge case)' $r
$r = New-SettingsCase 'settings-heading' 'Add the kit block to it' 'Tracked, not billed'
Add-BaselineText $r @('', '##  Settings', '', '- time: Not tracked', '- gitignore: Track everything, no kit block')
Add-SettingsResult 'Settings C: a second heading "##  Settings" later with other values (first section wins)' $r
$r = New-SettingsCase 'settings-fence4' 'Add the kit block to it' 'Tracked, not billed'
Set-BeforeSettings $r ("Example:`n`n" + '````markdown' + "`n" + '```' + "`n## Settings`n`n- time: Not tracked`n- gitignore: Track everything, no kit block`n" + '````')
Add-SettingsResult 'Settings E: four-backtick fence holding a three-backtick line and an example (edge case)' $r
$r = New-SettingsCase 'settings-other-title' 'Add the kit block to it' 'Tracked, not billed'
Set-BeforeSettings $r "## Settings example`n`n- time: Not tracked`n- gitignore: Track everything, no kit block"
Add-SettingsResult 'Settings F: "## Settings example" before the real section (edge case)' $r
$r = New-SettingsCase 'settings-second-section' 'Add the kit block to it' 'Tracked, not billed'
$bl = Join-Path $r '_session\this_repo\baseline.md'
[IO.File]::WriteAllText($bl, ([regex]::Replace([IO.File]::ReadAllText($bl), '(?m)^- time: Tracked, not billed\r?\n', '')), $utf8)
Add-BaselineText $r @('', '## Notes', '', '## Settings', '', '- time: Not tracked')
$s = Invoke-Tool 'Settings G start' $r '_session/kit/tools/start.ps1'
Add-Result 'Settings G: key missing in the first Settings section, present in a second one (edge case)' 'start exit 0, gap asked, no "Time: not tracked"' ("start exit {0}; {1}" -f $s.Exit, (Get-Lines $s.Out '(Time: not tracked|ASK THE USER)')) ($s.Exit -eq 0 -and $s.Out -match 'ASK THE USER' -and $s.Out -match 'after 20261129_100000 \(T002\) until 20261129_130000: 3\.00 hours' -and $s.Out -notmatch 'Time: not tracked')
$dateCase = 0
foreach ($v in @(@('01.12.2026: Not tracked', $true), @('2026/12/01: Not tracked', $true), @('20261201: Not tracked', $true), @('Tracked, not billed (was: Not tracked)', $false))) {
    $dateCase++
    $r = New-TestRepo ('settings-date-' + $dateCase)
    Set-BaselineValue $r 'time' $v[0]
    Set-File (Join-Path $r '_session\this_repo\journal\20261129_testpc.md') $gapJournal
    $s = Invoke-Tool "Settings H $($v[0])" $r '_session/kit/tools/start.ps1'
    $nt = $s.Out -match 'Time: not tracked'
    $quiet = Test-NoQuestion $s.Out
    $expect = $(if ($v[1]) { 'start exit 0; not tracked: yes, asks nothing' } else { 'start exit 0; not tracked: no, gap of 3.00 hours asked' })
    Add-Result ("Settings H: time value '{0}' (edge case)" -f $v[0]) $expect ("start exit {0}; not tracked: {1}; asks nothing: {2}" -f $s.Exit, $(if ($nt) { 'yes' } else { 'no' }), $(if ($quiet) { 'yes' } else { 'no' })) ($s.Exit -eq 0 -and $nt -eq $v[1] -and $(if ($v[1]) { $quiet } else { $s.Out -match 'ASK THE USER' -and $s.Out -match 'until 20261129_130000: 3\.00 hours' }))
}
$r = New-TestRepo 'settings-heading-variant'
$bl = Join-Path $r '_session\this_repo\baseline.md'
$text = [IO.File]::ReadAllText($bl)
[IO.File]::WriteAllText($bl, ([regex]::Replace($text, '(?m)^## Settings(?=\r?$)', '##  Settings ##')), $utf8)
Set-BaselineValue $r 'time' '(2026-12-01) Not tracked'
Set-File (Join-Path $r '_session\this_repo\journal\20261129_testpc.md') $gapJournal
$s = Invoke-Tool 'Settings D start' $r '_session/kit/tools/start.ps1'
Add-Result 'Settings D: heading "##  Settings ##", value "(2026-12-01) Not tracked" (edge case)' 'start exit 0, says "Time: not tracked", asks nothing' ("start exit {0}; {1}" -f $s.Exit, (Get-Lines $s.Out '(gaps|unaccounted|Time:)')) ($s.Exit -eq 0 -and $s.Out -match 'Time: not tracked' -and (Test-NoQuestion $s.Out))

# ---------- NK-05: one hour of unattended run counts as two ----------
function Get-TaskRow([string]$repo, [string]$task) {
    $tt = Join-Path $repo '_session\this_repo\timetable.md'
    if (-not (Test-Path -LiteralPath $tt)) { return '(no timetable.md)' }
    return (Get-Lines ([IO.File]::ReadAllText($tt)) ('^\| ' + $task + ' '))
}
function Split-Cells([string]$line) { return @($line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() }) }
# Section "Per Task" of the timetable: exactly one row for the task, as many cells as the header,
# and the header's columns User, Assistant, Running, Adjust, Sum hold the expected values.
function Test-Row([string]$repo, [string]$task, [string]$cols) {
    $tt = Join-Path $repo '_session\this_repo\timetable.md'
    if (-not (Test-Path -LiteralPath $tt)) { return $false }
    $in = $false; $head = $null; $rows = @()
    foreach ($line in [IO.File]::ReadAllLines($tt)) {
        if ($line -match '^## ') { $in = $line -match '^## Per Task'; continue }
        if (-not $in -or -not $line.StartsWith('|')) { continue }
        $cells = Split-Cells $line
        if ($null -eq $head) { $head = $cells }
        elseif ($cells[0] -eq $task) { $rows += , $cells }
    }
    if ($null -eq $head -or $rows.Count -ne 1 -or $rows[0].Count -ne $head.Count) { return $false }
    $want = @($cols -split ' ')
    $names = @('User', 'Assistant', 'Running', 'Adjust', 'Sum')
    for ($i = 0; $i -lt $names.Count; $i++) {
        $at = [array]::IndexOf($head, $names[$i])
        if ($at -lt 0 -or $rows[0][$at] -ne $want[$i]) { return $false }
    }
    return $true
}
# The rows of the timetable section "Open Gaps": "| after | until | hours | task |".
function Get-OpenGapRows([string]$repo) {
    $tt = Join-Path $repo '_session\this_repo\timetable.md'
    if (-not (Test-Path -LiteralPath $tt)) { return '(no timetable.md)' }
    $in = $false; $rows = @()
    foreach ($line in [IO.File]::ReadAllLines($tt)) {
        if ($line -match '^## ') { $in = $line -match '^## Open Gaps' }
        elseif ($in -and $line -match '^\| \d') { $rows += $line }
    }
    return ($rows -join ' / ')
}

$r = New-TestRepo 'nk05a-run-only'
Set-File (Join-Path $r '_session\this_repo\journal\20261129_testpc.md') @('# Journal 20261129 testpc', '', '- 20261129_100000 T002 run start', '- 20261129_110000 T002 run end')
$c = Invoke-Tool 'NK-05a' $r '_session/kit/tools/times.ps1'
$row = Get-TaskRow $r 'T002'
Add-Result 'NK-05a journal: run start 10:00, run end 11:00, nothing else' 'times exit 0; T002 user 0.00, assistant 0.00, running 1.00, sum 1.00' ("times exit {0}; {1}; {2}" -f $c.Exit, (Get-Lines $c.Out '^Tasks:'), $row) ($c.Exit -eq 0 -and (Test-Row $r 'T002' '0.00 0.00 1.00 0.00 1.00'))

$r = New-TestRepo 'nk05b-run-with-turn'
Set-File (Join-Path $r '_session\this_repo\journal\20261129_testpc.md') @('# Journal 20261129 testpc', '', '- 20261129_093000 T002 reply', '- 20261129_100000 T002 run start', '- 20261129_103000 T003 prompt', '- 20261129_104000 T003 reply', '- 20261129_110000 T002 run end')
$c = Invoke-Tool 'NK-05b' $r '_session/kit/tools/times.ps1'
$row2 = Get-TaskRow $r 'T002'; $row3 = Get-TaskRow $r 'T003'
Add-Result 'NK-05b run of T002 10:00-11:00, a turn on T003 inside it (regression: other task still counts)' 'times exit 0; T002 0.50 0.00 1.00 0.00 1.50; T003 0.50 0.17 0.00 0.00 0.67' ("times exit {0}; {1} / {2}" -f $c.Exit, $row2, $row3) ($c.Exit -eq 0 -and (Test-Row $r 'T002' '0.50 0.00 1.00 0.00 1.50') -and (Test-Row $r 'T003' '0.50 0.17 0.00 0.00 0.67'))

$r = New-TestRepo 'nk05c-long-run'
Set-File (Join-Path $r '_session\this_repo\journal\20261201_testpc.md') @('# Journal 20261201 testpc', '', '- 20261201_100000 T002 run start', '- 20261201_130000 T002 run end')
$c = Invoke-Tool 'NK-05c times' $r '_session/kit/tools/times.ps1'
$s = Invoke-Tool 'NK-05c start' $r '_session/kit/tools/start.ps1'
$gaps = Get-OpenGapRows $r
$row = Get-TaskRow $r 'T002'
Add-Result 'NK-05c run of 3 hours, no other line (edge case: start and timetable must agree)' 'times exit 0, 1 open gap, timetable gap row exactly "20261201_100000 | 20261201_130000 | 3.00 | T002", T002 0.00 0.00 3.00 0.00 3.00; start exit 0 lists the same gap' ("times exit {0}; {1}; gap rows: {2}; {3}; start exit {4}: {5}" -f $c.Exit, (Get-Lines $c.Out '^Tasks:'), $gaps, $row, $s.Exit, (Get-Lines $s.Out 'after 20261201_100000')) ($c.Exit -eq 0 -and $s.Exit -eq 0 -and $c.Out -match 'Open gaps: 1\.' -and $gaps -eq '| 20261201_100000 | 20261201_130000 | 3.00 | T002 |' -and (Test-Row $r 'T002' '0.00 0.00 3.00 0.00 3.00') -and $s.Out -match 'after 20261201_100000 \(T002\) until 20261201_130000: 3\.00 hours')

$r = New-TestRepo 'nk05d-gap-answer'
Set-File (Join-Path $r '_session\this_repo\journal\20261201_testpc.md') @('# Journal 20261201 testpc', '', '- 20261201_100000 T002 run start', '- 20261201_130000 T002 run end', '- 20261201_130000 T001 gap 20261201_100000 0.50h')
$c = Invoke-Tool 'NK-05d' $r '_session/kit/tools/times.ps1'
$row1 = Get-TaskRow $r 'T001'; $row2 = Get-TaskRow $r 'T002'
Add-Result 'NK-05d same run, gap answered with 0.50 h on T001 (edge case: answer must still count)' 'times exit 0; T001 0.50 0.00 0.00 0.00 0.50; T002 0.00 0.00 3.00 0.00 3.00' ("times exit {0}; {1} // {2}" -f $c.Exit, $row1, $row2) ($c.Exit -eq 0 -and (Test-Row $r 'T001' '0.50 0.00 0.00 0.00 0.50') -and (Test-Row $r 'T002' '0.00 0.00 3.00 0.00 3.00'))

$r = New-TestRepo 'nk05e-run-not-ended'
Set-File (Join-Path $r '_session\this_repo\journal\20261201_testpc.md') @('# Journal 20261201 testpc', '', '- 20261201_100000 T002 run start', '- 20261201_103000 T002 prompt', '- 20261201_110000 T002 reply')
$c = Invoke-Tool 'NK-05e' $r '_session/kit/tools/times.ps1'
$row = Get-TaskRow $r 'T002'
Add-Result 'NK-05e run without end, turn on the same task (edge case: nothing lost)' 'times exit 0; T002 user 0.50, assistant 0.50, sum 1.00; 1 run not ended' ("times exit {0}; {1}; {2}" -f $c.Exit, (Get-Lines $c.Out '^Tasks:'), $row) ($c.Exit -eq 0 -and (Test-Row $r 'T002' '0.50 0.50 0.00 0.00 1.00') -and $c.Out -match 'Runs not ended: 1\.')

# ---------- NK-06: impossible timecode passes check and aborts start ----------
$r = New-TestRepo 'nk06-bad-timecode'
Set-File (Join-Path $r '_session\this_repo\journal\20261130_testpc.md') @('# Journal 20261130 testpc', '', '- 20261130_100000 T002 prompt', '- 20261131_250000 T002 reply', '- 20261130_103000 T002 reply')
$c = Invoke-Tool 'NK-06 check' $r '_session/kit/tools/check.ps1'
Add-Result 'NK-06a journal line "- 20261131_250000 T002 reply": check' 'check exit 1, ERROR names file, line and timecode' ("check exit {0}; {1}" -f $c.Exit, (Get-Lines $c.Out '^(RESULT|ERROR.*20261130_testpc)')) ($c.Exit -eq 1 -and $c.Out -match '(?m)^ERROR journal timecode is not a real date and time: 20261130_testpc\.md:4 \(20261131_250000\)')
$tm = Invoke-Tool 'NK-06 times' $r '_session/kit/tools/times.ps1'
Add-Result 'NK-06c same journal: times' 'times exit 0; the valid lines give assistant 0.50' ("times exit {0}; {1}; {2}" -f $tm.Exit, (Get-Lines $tm.Out '^Tasks:'), (Get-Lines $tm.Err '(Exception|not supported|valid DateTime)')) ($tm.Exit -eq 0 -and (Test-Row $r 'T002' '0.00 0.50 0.00 0.00 0.50'))
$s = Invoke-Tool 'NK-06 start' $r '_session/kit/tools/start.ps1'
$written = @(Get-ChildItem -LiteralPath (Join-Path $r '_session\this_repo\journal') -File | ForEach-Object { [IO.File]::ReadAllLines($_.FullName) } | Where-Object { $_ -match '^- \d{8}_\d{6} T000 session start' }).Count
Add-Result 'NK-06b same journal: start' 'start exit 0, WARN names the line, one session start line written to the journal file' ("start exit {0}; start lines on disk: {1}; {2}" -f $s.Exit, $written, (Get-Lines ($s.Out + "`n" + $s.Err) '(WARN|Exception|not supported|valid DateTime)')) ($s.Exit -eq 0 -and $s.Out -match '(?m)^WARN: journal line 20261130_testpc\.md:4 ' -and $written -eq 1)

# ---------- NK-07: gap questions although time is not tracked ----------
$r = New-TestRepo 'nk07a-not-tracked'
Set-BaselineValue $r 'time' 'Not tracked'
Set-File (Join-Path $r '_session\this_repo\journal\20261129_testpc.md') $gapJournal
$s = Invoke-Tool 'NK-07a start' $r '_session/kit/tools/start.ps1'
Add-Result 'NK-07a Settings "time: Not tracked", journal lines 3 h apart: start' 'start exit 0, says "Time: not tracked", asks nothing' ("start exit {0}; {1}" -f $s.Exit, (Get-Lines $s.Out '(gaps|unaccounted|Time:)')) ($s.Exit -eq 0 -and $s.Out -match 'Time: not tracked' -and (Test-NoQuestion $s.Out))
# The session start hook checks the kit against the user's approval first: approve it as a user
# would after setup (trust.ps1), so the hook runs the start script without a kit-check notice.
$tr = Invoke-Tool 'NK-07b trust' $r '_session/kit/tools/trust.ps1'
$h = Invoke-Tool 'NK-07b hook' $r '_session/kit/tools/hooks/session_start.ps1' @() '{"source":"startup","hook_event_name":"SessionStart"}'
Add-Result 'NK-07b same repo, kit approved with trust.ps1: session start hook' 'trust exit 0; hook exit 0, no KIT CHECK line, start report printed, "not tracked" in step 3 and report, asks nothing' ("trust exit {0}; {1}; hook exit {2}; {3}" -f $tr.Exit, (Get-Lines $tr.Out '^Approved'), $h.Exit, (Get-Lines $h.Out '(^3\.|KIT CHECK|Kit version|Time:|gaps|unaccounted)')) ($tr.Exit -eq 0 -and $tr.Out -match '(?m)^Approved: \d+ kit files' -and $h.Exit -eq 0 -and $h.Out -notmatch 'KIT CHECK' -and $h.Out -match '----- start\.ps1 -----\n(.*\n)*Kit version:' -and $h.Out -match '3\. [^\n]*Time is not tracked here' -and $h.Out -match 'Time: not tracked' -and (Test-NoQuestion $h.Out))

$r = New-TestRepo 'nk07c-tracked'
Set-BaselineValue $r 'time' 'Tracked, not billed'
Set-File (Join-Path $r '_session\this_repo\journal\20261129_testpc.md') $gapJournal
$s = Invoke-Tool 'NK-07c start' $r '_session/kit/tools/start.ps1'
Add-Result 'NK-07c "time: Tracked, not billed", same journal (regression)' 'start exit 0, gap of 3.00 hours asked' ("start exit {0}; {1}" -f $s.Exit, (Get-Lines $s.Out '(ASK THE USER|after 20261129_100000)')) ($s.Exit -eq 0 -and $s.Out -match 'ASK THE USER' -and $s.Out -match 'after 20261129_100000 \(T002\) until 20261129_130000: 3\.00 hours')

$r = New-TestRepo 'nk07d-first-start'
Set-BaselineValue $r 'time' 'Not tracked'
$s = Invoke-Tool 'NK-07d start' $r '_session/kit/tools/start.ps1'
Add-Result 'NK-07d "time: Not tracked", empty journal, first start (edge case)' 'start exit 0, says "Time: not tracked", asks nothing' ("start exit {0}; {1}" -f $s.Exit, (Get-Lines $s.Out '(Journal: empty|Time:)')) ($s.Exit -eq 0 -and $s.Out -match 'Time: not tracked' -and (Test-NoQuestion $s.Out))

$r = New-TestRepo 'nk07f-dated-value'
Set-BaselineValue $r 'time' '2026-12-01: Not tracked'
Set-File (Join-Path $r '_session\this_repo\journal\20261129_testpc.md') $gapJournal
$s = Invoke-Tool 'NK-07f start' $r '_session/kit/tools/start.ps1'
Add-Result 'NK-07f "time: 2026-12-01: Not tracked" (edge case: date before the value)' 'start exit 0, says "Time: not tracked", asks nothing' ("start exit {0}; {1}" -f $s.Exit, (Get-Lines $s.Out '(gaps|unaccounted|Time:)')) ($s.Exit -eq 0 -and $s.Out -match 'Time: not tracked' -and (Test-NoQuestion $s.Out))

# ---------- NK-09: topic reminder "log\b" matches Blog and Katalog ----------
# changelog, syslog and Logfile are meant to remind (the kit lists them on purpose).
$r = New-TestRepo 'nk09-topic'
foreach ($w in @(@('Blog', $false), @('Katalog', $false), @('Blogpost', $false), @('Baum', $false), @('check the log', $true), @('two logs', $true), @('see the changelog', $true), @('read the syslog', $true), @('open the Logfile', $true))) {
    $json = '{"hook_event_name":"UserPromptSubmit","prompt":"' + $w[0] + '"}'
    $t = Invoke-Tool "NK-09 $($w[0])" $r '_session/kit/tools/hooks/topic_reminder.ps1' @() $json
    $got = $t.Out -match 'capture\.md'
    Add-Result ("NK-09 prompt '{0}'" -f $w[0]) ("exit 0, empty stderr, capture.md reminder on stdout: {0}" -f $(if ($w[1]) { 'yes' } else { 'no' })) ("exit {0}; stderr {1}; reminder: {2}" -f $t.Exit, $(if ($t.Err) { 'not empty' } else { 'empty' }), $(if ($got) { 'yes' } else { 'no' })) ($t.Exit -eq 0 -and -not $t.Err -and $got -eq $w[1])
}

# ---------- NK-15: long journal line is an error that cannot be fixed ----------
$r = New-TestRepo 'nk15-long-journal-line'
$long = '- 20261130_100000 T002 ' + ('x' * 92)
Set-File (Join-Path $r '_session\this_repo\journal\20261130_testpc.md') @('# Journal 20261130 testpc', '', $long)
$c = Invoke-Tool 'NK-15a' $r '_session/kit/tools/check.ps1'
Add-Result ("NK-15a journal line of {0} characters" -f $long.Length) 'check exit 0, RESULT: OK, no line-width message' ("check exit {0}; {1}" -f $c.Exit, (Get-Lines $c.Out '^(RESULT|ERROR)')) ($c.Exit -eq 0 -and $c.Out -match '(?m)^RESULT: OK' -and $c.Out -notmatch 'line over')
$r = New-TestRepo 'nk15b-long-task-line'
$t2 = Join-Path $r '_session\this_repo\tasks\open\t002.md'
$t2text = [IO.File]::ReadAllText($t2)
$t2nl = $(if ($t2text.Length -gt 0 -and -not $t2text.EndsWith("`n")) { "`n" } else { '' })
[IO.File]::AppendAllText($t2, $t2nl + ('x' * 115) + "`n", $utf8)
$lineNo = @([IO.File]::ReadAllLines($t2)).Count
$c = Invoke-Tool 'NK-15b' $r '_session/kit/tools/check.ps1'
Add-Result 'NK-15b line of 115 characters in a task file (regression)' ("check exit 1, ERROR line over 100 characters: _session/this_repo/tasks/open/t002.md:{0} (115)" -f $lineNo) ("check exit {0}; {1}" -f $c.Exit, (Get-Lines $c.Out '^(RESULT|ERROR|WARN.*line over)')) ($c.Exit -eq 1 -and $c.Out -match ('(?m)^ERROR line over 100 characters: _session/this_repo/tasks/open/t002\.md:' + $lineNo + ' \(115\)\s*$'))

# ---------- report ----------
$met = @($results | Where-Object { $_.Met -eq 'yes' }).Count
$report = New-Object System.Collections.Generic.List[string]
$report.Add("# test_field_cases.ps1: $Kit")
$report.Add('')
$report.Add(("Shell: {0} {1}. Harness: PowerShell {2}. Run: {3}. Folder: {4}. Remanifest: {5}" -f $Shell, $shellVersion, $PSVersionTable.PSVersion, (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Out, [bool]$Remanifest))
$report.Add('')
$report.Add('| Case | Fixed behaviour | Actual | Met |')
$report.Add('|---|---|---|---|')
foreach ($x in $results) { $report.Add(('| {0} | {1} | {2} | {3} |' -f ($x.Case -replace '\|', '\|'), ($x.Expect -replace '\|', '\|'), ($x.Actual -replace '\|', '\|'), $x.Met)) }
$report.Add('')
$report.Add(("Met: {0} of {1}" -f $met, $results.Count))
$report.Add('')
$report.Add('## Raw output')
$report.Add('')
foreach ($l in $log) { $report.Add($l) }
[IO.File]::WriteAllText((Join-Path $Out 'report.md'), (($report -join "`n") + "`n"), $utf8)
$results | Format-Table -AutoSize -Wrap Case, Met, Actual | Out-String -Width 220
("Met: {0} of {1}. Report: {2}" -f $met, $results.Count, (Join-Path $Out 'report.md'))
if ($met -eq $results.Count) { $exitCode = 0 }
} finally {
    Restore-Env
}
exit $exitCode
