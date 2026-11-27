$ErrorActionPreference = 'Stop'
$fixtureNames = @('testProject', 'testRepo', 'testRepoToken', 'testAcls', 'testWrites', 'testFailAfter', 'testStaleToken', 'testStaleResponse', 'testStaleReads')
foreach ($name in $fixtureNames) {
    if (Get-Variable -Name $name -Scope Global -ErrorAction SilentlyContinue) {
        throw "Test fixture variable already exists: $name. Run the tests in a fresh PowerShell process."
    }
}
foreach ($name in @('Invoke-RestMethod', 'Invoke-WebRequest')) {
    if (Get-Command -Name $name -CommandType Function -ErrorAction SilentlyContinue) {
        throw "A function named $name already exists. Run the tests in a fresh PowerShell process."
    }
}
$scriptPath = Join-Path $PSScriptRoot 'Freeze-AdoRepository.ps1'
$snapshotPath = Join-Path ([IO.Path]::GetTempPath()) "ado-freeze-test-$([guid]::NewGuid()).json"
$baselinePath = Join-Path ([IO.Path]::GetTempPath()) "ado-baseline-test-$([guid]::NewGuid()).json"
$oldPat = $env:ADO_PAT
$env:ADO_PAT = 'test-token'
$global:testProject = '11111111-1111-1111-1111-111111111111'
$global:testRepo = '22222222-2222-2222-2222-222222222222'
$global:testRepoToken = "repoV2/$global:testProject/$global:testRepo"
$global:testAcls = @{}
$global:testAcls["repoV2/$global:testProject"] = @{
    token = "repoV2/$global:testProject"; inheritPermissions = $true
    acesDictionary = @{
        'test;writer' = @{ descriptor = 'test;writer'; allow = 6; deny = 0 }
        'test;inherited' = @{ descriptor = 'test;inherited'; allow = 4; deny = 0 }
    }
}
$global:testAcls[$global:testRepoToken] = @{
    token = $global:testRepoToken; inheritPermissions = $true
    acesDictionary = @{ 'test;writer' = @{ descriptor = 'test;writer'; allow = 2; deny = 0 } }
}
$global:testAcls["$global:testRepoToken/refs/heads/main"] = @{
    token = "$global:testRepoToken/refs/heads/main"; inheritPermissions = $true
    acesDictionary = @{ 'test;writer' = @{ descriptor = 'test;writer'; allow = 4; deny = 0 } }
}
$global:testWrites = 0
$global:testFailAfter = -1
$global:testStaleToken = $null
$global:testStaleResponse = $null
$global:testStaleReads = 0

function Save-StaleResponse([string]$Token) {
    $global:testStaleToken = $Token
    $values = @($global:testAcls.Values | Where-Object { $_.token -eq $Token })
    $global:testStaleResponse = @{ count = $values.Count; value = $values } | ConvertTo-Json -Depth 20
}

function global:Invoke-RestMethod {
    param($Method, $Uri, $Headers, $ErrorAction, $Body, $ContentType)
    if ($Uri -match '/_apis/identities') {
        return @{ value = @(
            @{ descriptor = 'test;writer'; providerDisplayName = 'Writer' }
            @{ descriptor = 'test;inherited'; providerDisplayName = 'Inherited writer' }
        ) } | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    }
    if ($Uri -match '/_apis/git/repositories/') {
        return @{ id = $global:testRepo; name = 'example'; project = @{ id = $global:testProject; name = 'project' }; isDisabled = $false; defaultBranch = 'refs/heads/main' }
    }
    if ($Uri -match '/_apis/securitynamespaces/') {
        $names = @('GenericRead', 'GenericContribute', 'ForcePush', 'CreateBranch', 'CreateTag', 'ManageNote', 'PolicyExempt', 'PullRequestContribute', 'PullRequestBypassPolicy')
        $bits = @(2, 4, 8, 16, 32, 64, 128, 16384, 32768)
        $actions = for ($i = 0; $i -lt $names.Count; $i++) { @{ name = $names[$i]; bit = $bits[$i] } }
        return @{ value = @(@{ namespaceId = '2e9eb7ed-3c0a-47d4-87c1-0ffdd275fd87'; actions = $actions }) } | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    }
    $query = @{}
    foreach ($pair in ([uri]$Uri).Query.TrimStart('?').Split('&')) {
        $parts = $pair.Split('=', 2)
        if ($parts.Count -eq 2) { $query[$parts[0]] = [uri]::UnescapeDataString($parts[1]) }
    }
    if ($Uri -match '/_apis/security/permissionevaluationbatch') {
        $payload = $Body | ConvertFrom-Json
        $results = @($payload.evaluations | ForEach-Object {
            @{ token = $_.token; permissions = $_.permissions; value = ($_.permissions -eq 2) }
        })
        return @{ evaluations = $results } | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    }
    if ($Uri -match '/_apis/accesscontrollists/') {
        $token = $query.token
        if ($token -eq $global:testStaleToken) {
            $global:testStaleToken = $null
            $global:testStaleReads++
            return $global:testStaleResponse | ConvertFrom-Json
        }
        $values = @($global:testAcls.Values | Where-Object {
            $_.token -eq $token -or ($query.recurse -eq 'true' -and $_.token.StartsWith("$token/"))
        })
        return @{ count = $values.Count; value = $values } | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    }
    if ($Uri -match '/_apis/accesscontrolentries/' -and $Method -eq 'Post') {
        if ($global:testWrites -eq $global:testFailAfter) { throw 'Simulated interrupted permission update.' }
        $payload = $Body | ConvertFrom-Json
        $entry = $payload.accessControlEntries[0]
        Save-StaleResponse $payload.token
        if (-not $global:testAcls.ContainsKey($payload.token)) {
            $global:testAcls[$payload.token] = @{ token = $payload.token; inheritPermissions = $true; acesDictionary = @{} }
        }
        $global:testAcls[$payload.token].acesDictionary[$entry.descriptor] = @{ descriptor = $entry.descriptor; allow = $entry.allow; deny = $entry.deny }
        $global:testWrites++
        return @{ count = 1; value = @($entry) } | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    }
    if ($Uri -match '/_apis/accesscontrolentries/' -and $Method -eq 'Delete') {
        Save-StaleResponse $query.token
        $global:testAcls[$query.token].acesDictionary.Remove($query.descriptors)
        $global:testWrites++
        return $true
    }
    throw "Unexpected test request: $Method $Uri"
}

function global:Invoke-WebRequest {
    param($Method, $Uri, $Headers, [switch]$UseBasicParsing, $ErrorAction)
    if ($Uri -match 'filter=heads/' -and $Uri -notmatch 'continuationToken=') {
        return @{ Content = '{"count":1,"value":[{"name":"refs/heads/main","objectId":"111"}]}'; Headers = @{ 'x-ms-continuationtoken' = 'next' } }
    }
    if ($Uri -match 'filter=heads/' -and $Uri -match 'continuationToken=next') {
        return @{ Content = '{"count":1,"value":[{"name":"refs/heads/other","objectId":"222"}]}'; Headers = @{} }
    }
    if ($Uri -match 'filter=tags/') {
        return @{ Content = '{"count":1,"value":[{"name":"refs/tags/v1","objectId":"333"}]}'; Headers = @{} }
    }
    throw "Unexpected test request: $Method $Uri"
}

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

try {
    & $scriptPath -Mode Plan -Organization 'https://dev.azure.com/example' -Project project -Repository example -SnapshotPath $snapshotPath
    $snapshot = Get-Content -LiteralPath $snapshotPath -Raw | ConvertFrom-Json
    Assert-True ($snapshot.changes.Count -eq 4) 'Expected repository and branch entries for both discovered identities.'
    Assert-True ($global:testWrites -eq 0) 'Planning must not write permissions.'

    $global:testAcls[$global:testRepoToken].acesDictionary['test;writer'].allow = 3
    try {
        & $scriptPath -Mode Freeze -SnapshotPath $snapshotPath -ConfirmRepository example
        throw 'Freeze should have rejected changed ACLs.'
    }
    catch {
        if ($_.Exception.Message -notmatch 'ACLs changed') { throw }
    }
    Assert-True ($global:testWrites -eq 0) 'A stale plan must not write permissions.'
    $global:testAcls[$global:testRepoToken].acesDictionary['test;writer'].allow = 2

    $global:testFailAfter = 1
    try {
        & $scriptPath -Mode Freeze -SnapshotPath $snapshotPath -ConfirmRepository example
        throw 'Freeze should have failed mid-operation.'
    }
    catch {
        if ($_.Exception.Message -notmatch 'Simulated interrupted') { throw }
    }
    $global:testFailAfter = -1
    & $scriptPath -Mode Restore -SnapshotPath $snapshotPath -ConfirmRepository example
    Assert-True (-not $global:testAcls[$global:testRepoToken].acesDictionary.ContainsKey('test;inherited')) 'Partial freeze must be restorable.'

    & $scriptPath -Mode Freeze -SnapshotPath $snapshotPath -ConfirmRepository example
    & $scriptPath -Mode Verify -SnapshotPath $snapshotPath
    & $scriptPath -Mode Baseline -SnapshotPath $snapshotPath -BaselinePath $baselinePath
    $baseline = Get-Content -LiteralPath $baselinePath -Raw | ConvertFrom-Json
    Assert-True ($baseline.refs.Count -eq 3 -and $baseline.defaultBranch -eq 'refs/heads/main') 'Baseline must include paginated branches, tags, and the default branch.'
    Assert-True ($global:testAcls[$global:testRepoToken].acesDictionary['test;writer'].allow -eq 2) 'Read permission must be preserved.'
    Assert-True (($global:testAcls["$global:testRepoToken/refs/heads/main"].acesDictionary['test;writer'].allow -band 4) -eq 0) 'Branch-specific write allow must be removed.'
    Assert-True (($global:testAcls["$global:testRepoToken/refs/heads/main"].acesDictionary['test;writer'].deny -band 4) -ne 0) 'Branch-specific write deny must be applied.'

    $global:testAcls[$global:testRepoToken].acesDictionary['test;writer'].allow = 3
    $writesBeforeConflict = $global:testWrites
    try {
        & $scriptPath -Mode Restore -SnapshotPath $snapshotPath -ConfirmRepository example
        throw 'Restore should have rejected the conflict.'
    }
    catch {
        if ($_.Exception.Message -notmatch 'Permission conflict') { throw }
    }
    Assert-True ($global:testWrites -eq $writesBeforeConflict) 'A restore conflict must stop before any writes.'
    $global:testAcls[$global:testRepoToken].acesDictionary['test;writer'].allow = 2
    & $scriptPath -Mode Restore -SnapshotPath $snapshotPath -ConfirmRepository example
    Assert-True ($global:testAcls[$global:testRepoToken].acesDictionary['test;writer'].allow -eq 2) 'Original repository entry must be restored.'
    Assert-True ($global:testAcls["$global:testRepoToken/refs/heads/main"].acesDictionary['test;writer'].allow -eq 4) 'Original branch entry must be restored.'
    Assert-True ($global:testAcls["$global:testRepoToken/refs/heads/main"].acesDictionary['test;writer'].deny -eq 0) 'Original branch deny must be restored.'
    Assert-True (-not $global:testAcls[$global:testRepoToken].acesDictionary.ContainsKey('test;inherited')) 'New repository entries must be removed on restore.'
    Assert-True (-not $global:testAcls["$global:testRepoToken/refs/heads/main"].acesDictionary.ContainsKey('test;inherited')) 'New branch entries must be removed on restore.'
    Assert-True ($global:testStaleReads -gt 0) 'Verification must tolerate stale reads after updates and deletions.'
    Write-Output 'Freeze planning, stale-plan protection, delayed verification, branch freeze, conflict handling, and restoration passed.'
}
finally {
    Remove-Item -LiteralPath Function:\Invoke-RestMethod -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath Function:\Invoke-WebRequest -ErrorAction SilentlyContinue
    foreach ($name in $fixtureNames) { Remove-Variable -Name $name -Scope Global -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath $snapshotPath) { Remove-Item -LiteralPath $snapshotPath }
    if (Test-Path -LiteralPath $baselinePath) { Remove-Item -LiteralPath $baselinePath }
    $env:ADO_PAT = $oldPat
}
