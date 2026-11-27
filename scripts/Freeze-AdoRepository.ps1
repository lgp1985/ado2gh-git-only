<#
.SYNOPSIS
Plans, applies, inspects, and reverses Azure DevOps repository write restrictions.

.DESCRIPTION
For Azure DevOps Services, discovers identities with explicit write grants on
the Git namespace root, project, repository, and existing descendant ACLs.
Plan saves the original and proposed access entries without changing permissions.
Freeze applies the reviewed snapshot while leaving Read permissions unchanged.
Restore restores original entries and removes entries created by the freeze.
Verify reports effective permissions for the current PAT identity only.
Baseline saves branch/tag object IDs and the default branch.

Set ADO_PAT securely in the process environment before invoking the script.
For the full workflow, use a PAT with Code (Read), Identity (Read), and Security
(Read and manage), belonging to an operator with repository Manage permissions.
Azure CLI and Git are not required; the script calls Azure DevOps REST APIs.

ACL-based restrictions do not guarantee a complete freeze. Review administrators,
system permissions, group memberships, PR activity, and automation separately.
Permission writes are not atomic. Retain the snapshot to recover partial changes.

.PARAMETER Mode
Required. Plan creates a new snapshot and displays proposed changes; no permission
writes occur. Freeze applies a reviewed snapshot after stale-plan and conflict
checks. Restore reverses recorded changes after conflict checks. Verify displays
allowed permissions for the current ADO_PAT identity at recorded scopes; it does
not assert that the repository is frozen. Baseline writes a separate Git refs
snapshot; it does not verify the freeze or capture PR state.

.PARAMETER SnapshotPath
Required for every mode. In Plan, the destination JSON file must not exist.
In other modes, supply the unchanged JSON snapshot produced by Plan.
The parent directory must already exist. Prefer an absolute path in a protected
location outside the repository. The snapshot contains identity and permission
information, not the PAT; retain it until restoration is no longer needed.

.PARAMETER Organization
Required only for Plan. Azure DevOps Services organization URL, for example
https://dev.azure.com/myorg. Azure DevOps Server and legacy URLs are not supported.
Other modes read the organization from SnapshotPath and ignore this parameter.

.PARAMETER Project
Required only for Plan. Source project name or ID, not a project URL.
Other modes read the project ID from SnapshotPath and ignore this parameter.

.PARAMETER Repository
Required only for Plan. Source repository name or ID, not a clone URL.
Other modes read the repository ID from SnapshotPath and ignore this parameter.

.PARAMETER ConfirmRepository
Required for Freeze and Restore. Must exactly match the case-sensitive repository
name stored in the snapshot, even if Plan was called with a repository ID.
This is explicit approval to modify permissions. Other modes ignore it.

.PARAMETER BaselinePath
Required only for Baseline. Destination JSON file for capture time, repository
identity, default branch, and paginated branch/tag names and object IDs.
The file must not exist and its parent directory must already exist.
Other modes ignore it. This is not a repository backup or a PR-state export.

.EXAMPLE
Get-Help .\scripts\Freeze-AdoRepository.ps1 -Full
Displays this help without requiring authentication or calling Azure DevOps.

.EXAMPLE
.\scripts\Freeze-AdoRepository.ps1 -Mode Plan -Organization 'https://dev.azure.com/myorg' -Project 'MyProject' -Repository 'MyRepo' -SnapshotPath 'C:\secure\freeze.json'
Discovers write grants, saves original/proposed entries, and displays the plan.
Requires ADO_PAT and an existing protected C:\secure directory.

.EXAMPLE
.\scripts\Freeze-AdoRepository.ps1 -Mode Freeze -SnapshotPath 'C:\secure\freeze.json' -ConfirmRepository 'MyRepo'
Applies the reviewed plan. A successful return means permission updates completed,
not that all writers have been blocked. Test actual access independently.

.EXAMPLE
.\scripts\Freeze-AdoRepository.ps1 -Mode Verify -SnapshotPath 'C:\secure\freeze.json'
Displays allowed permissions for the current PAT identity at recorded scopes.
Repeat using authorized representative identities; this is not an all-user check.

.EXAMPLE
.\scripts\Freeze-AdoRepository.ps1 -Mode Baseline -SnapshotPath 'C:\secure\freeze.json' -BaselinePath 'C:\secure\baseline.json'
Captures Git refs after the freeze has been independently verified.

.EXAMPLE
.\scripts\Freeze-AdoRepository.ps1 -Mode Restore -SnapshotPath 'C:\secure\freeze.json' -ConfirmRepository 'MyRepo'
Restores recorded entries or deletes entries that did not exist before the freeze.
Also recovers partial freezes. Stops on conflicts with subsequent permission edits.

.INPUTS
None. Pipeline input is not supported.

.OUTPUTS
Console-formatted plans and permission results, warnings, and status messages.
Plan and Baseline create JSON files. No structured result objects are returned.
Errors terminate execution; failed writes may leave a partially applied operation.

.NOTES
Validated with mocked APIs on Windows PowerShell 5.1 and PowerShell 7.
Permission updates and restoration were exercised on one Azure DevOps Services
repository. Complete freeze enforcement still requires identity-specific testing.
Restore leaves ACL inheritance unchanged; newly empty ACLs may remain.
Coordinate permission administrators to avoid changes between checks and writes.
See docs\freeze-ado-repository.md for prerequisites, usage, and recovery.

.LINK
https://learn.microsoft.com/en-us/azure/devops/repos/git/set-git-repository-permissions?view=azure-devops

.LINK
https://learn.microsoft.com/en-us/azure/devops/repos/git/repository-settings?view=azure-devops
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Plan', 'Freeze', 'Restore', 'Verify', 'Baseline')]
    [string]$Mode,
    [Parameter(Mandatory)]
    [string]$SnapshotPath,
    [string]$Organization,
    [string]$Project,
    [string]$Repository,
    [string]$ConfirmRepository,
    [string]$BaselinePath
)

$ErrorActionPreference = 'Stop'
$namespaceId = '2e9eb7ed-3c0a-47d4-87c1-0ffdd275fd87'
$writeNames = @('GenericContribute', 'ForcePush', 'CreateBranch', 'CreateTag', 'ManageNote', 'PolicyExempt', 'PullRequestContribute', 'PullRequestBypassPolicy')

function Invoke-Ado {
    param([string]$Method, [string]$Uri, $Body)
    $args = @{ Method = $Method; Uri = $Uri; Headers = $script:headers; ErrorAction = 'Stop' }
    if ($null -ne $Body) {
        $args.Body = ConvertTo-Json -InputObject $Body -Depth 20 -Compress
        $args.ContentType = 'application/json'
    }
    $response = Invoke-RestMethod @args
    if ($response -is [string] -and $response -match '(?i)<!doctype|<html') {
        throw 'Azure DevOps returned a sign-in page instead of an API response. Check authentication.'
    }
    return $response
}

function Get-Acls {
    param([string]$Token, [bool]$Recurse)
    $tokenQuery = [uri]::EscapeDataString($Token)
    $url = "$script:baseUrl/_apis/accesscontrollists/$($script:namespaceId)?token=$tokenQuery&recurse=$($Recurse.ToString().ToLowerInvariant())&api-version=7.1"
    $response = Invoke-Ado -Method Get -Uri $url
    if ($null -eq $response -or $null -eq $response.value -or $null -eq $response.count) {
        throw "Invalid ACL response for $Token; refusing to continue."
    }
    foreach ($acl in $response.value) {
        if ($acl.token -ne $Token -and (-not $Recurse -or -not $acl.token.StartsWith("$Token/", [StringComparison]::OrdinalIgnoreCase))) {
            throw "Unexpected ACL returned while querying $Token."
        }
    }
    return @($response.value)
}

function Get-Entry {
    param($Acl, [string]$Descriptor)
    if ($null -eq $Acl -or $null -eq $Acl.acesDictionary) { return $null }
    $property = $Acl.acesDictionary.PSObject.Properties[$Descriptor]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Get-AclFingerprint {
    param($Acls)
    $rows = foreach ($acl in @($Acls | Sort-Object token)) {
        $entries = @()
        if ($null -ne $acl.acesDictionary) {
            $entries = @($acl.acesDictionary.PSObject.Properties | Sort-Object Name | ForEach-Object {
                [ordered]@{ descriptor = $_.Name; allow = [int]$_.Value.allow; deny = [int]$_.Value.deny }
            })
        }
        [ordered]@{ token = $acl.token; inherit = [bool]$acl.inheritPermissions; entries = $entries }
    }
    return ConvertTo-Json -InputObject @($rows) -Depth 10 -Compress
}

function Test-EntryEquals {
    param($Entry, [bool]$Exists, [int]$Allow, [int]$Deny)
    if (-not $Exists) { return $null -eq $Entry }
    return $null -ne $Entry -and [int]$Entry.allow -eq $Allow -and [int]$Entry.deny -eq $Deny
}

function Get-ExactEntry {
    param([string]$Token, [string]$Descriptor)
    $acls = @(Get-Acls -Token $Token -Recurse $false)
    $acl = @($acls | Where-Object { $_.token -eq $Token })
    if ($acl.Count -gt 1) { throw "Duplicate ACL for $Token." }
    if ($acl.Count -eq 0) { return $null }
    return Get-Entry -Acl $acl[0] -Descriptor $Descriptor
}

function Set-Entry {
    param([string]$Token, [string]$Descriptor, [bool]$Exists, [int]$Allow, [int]$Deny)
    if ($Exists) {
        $body = @{
            token = $Token
            merge = $false
            accessControlEntries = @(@{ descriptor = $Descriptor; allow = $Allow; deny = $Deny })
        }
        $result = Invoke-Ado -Method Post -Uri "$script:baseUrl/_apis/accesscontrolentries/$($script:namespaceId)?api-version=7.1" -Body $body
        if ($null -eq $result -or $null -eq $result.value -or @($result.value).Count -ne 1) {
            throw "Unexpected update response for $Descriptor on $Token. Inspect the snapshot before retrying."
        }
    }
    else {
        $t = [uri]::EscapeDataString($Token)
        $d = [uri]::EscapeDataString($Descriptor)
        $result = Invoke-Ado -Method Delete -Uri "$script:baseUrl/_apis/accesscontrolentries/$($script:namespaceId)?token=$t&descriptors=$d&api-version=7.1"
        if ($result -ne $true) { throw "Could not remove the created entry for $Descriptor on $Token." }
    }
    # Security reads can lag a successful write; retry reads, never the mutation.
    for ($attempt = 0; $attempt -lt 6; $attempt++) {
        $actual = Get-ExactEntry -Token $Token -Descriptor $Descriptor
        if (Test-EntryEquals $actual $Exists $Allow $Deny) { return }
        if ($attempt -lt 5) { Start-Sleep -Seconds 2 }
    }
    throw "Verification failed for $Descriptor on $Token. Inspect the snapshot before retrying."
}

function New-Plan {
    param($AncestorAcls, $RepositoryAcls, [string]$RepoToken, [int]$Mask)
    $candidates = @{}
    foreach ($acl in @($AncestorAcls) + @($RepositoryAcls)) {
        if ($null -eq $acl.acesDictionary) { continue }
        foreach ($property in $acl.acesDictionary.PSObject.Properties) {
            if (([int]$property.Value.allow -band $Mask) -ne 0) {
                $candidates[$property.Name] = $true
            }
        }
    }
    if ($candidates.Count -eq 0) { throw 'No explicit write grants were discovered. Review permissions manually; no plan was created.' }
    $targetAcls = @($RepositoryAcls)
    if (@($targetAcls | Where-Object { $_.token -eq $RepoToken }).Count -eq 0) {
        $targetAcls += [pscustomobject]@{ token = $RepoToken; acesDictionary = $null }
    }
    $changes = foreach ($acl in @($targetAcls | Sort-Object token)) {
        if ($acl.token -ne $RepoToken -and -not $acl.token.StartsWith("$RepoToken/", [StringComparison]::OrdinalIgnoreCase)) {
            throw "Unexpected ACL outside the repository: $($acl.token)"
        }
        foreach ($descriptor in @($candidates.Keys | Sort-Object)) {
            $original = Get-Entry -Acl $acl -Descriptor $descriptor
            $exists = $null -ne $original
            $allow = if ($exists) { [int]$original.allow } else { 0 }
            $deny = if ($exists) { [int]$original.deny } else { 0 }
            $newAllow = $allow -band (-bnot $Mask)
            $newDeny = $deny -bor $Mask
            if ($exists -and $allow -eq $newAllow -and $deny -eq $newDeny) { continue }
            [ordered]@{
                token = $acl.token; descriptor = $descriptor
                originalExists = $exists; originalAllow = $allow; originalDeny = $deny
                frozenAllow = $newAllow; frozenDeny = $newDeny
            }
        }
    }
    return @($changes)
}

function Assert-Snapshot {
    param($Snapshot)
    if ($Snapshot.version -ne 1 -or $Snapshot.namespaceId -ne $script:namespaceId -or
        $Snapshot.organization -notmatch '^https://dev\.azure\.com/[A-Za-z0-9][A-Za-z0-9._-]*$' -or
        $Snapshot.projectId -notmatch '^[0-9a-fA-F-]{36}$' -or $Snapshot.repositoryId -notmatch '^[0-9a-fA-F-]{36}$' -or
        [string]::IsNullOrWhiteSpace($Snapshot.repositoryName) -or [int]$Snapshot.permissionMask -le 0 -or @($Snapshot.changes).Count -eq 0) {
        throw 'Invalid or unsupported snapshot.'
    }
    $repoToken = "repoV2/$($Snapshot.projectId)/$($Snapshot.repositoryId)"
    $seen = @{}
    foreach ($change in $Snapshot.changes) {
        $key = "$($change.token)`n$($change.descriptor)"
        if (($change.token -ne $repoToken -and -not $change.token.StartsWith("$repoToken/", [StringComparison]::OrdinalIgnoreCase)) -or
            [string]::IsNullOrWhiteSpace($change.descriptor) -or $change.descriptor.Contains(',') -or $seen.ContainsKey($key) -or
            $change.originalExists -isnot [bool] -or
            $null -eq $change.originalAllow -or $null -eq $change.originalDeny -or
            $null -eq $change.frozenAllow -or $null -eq $change.frozenDeny -or
            [int]$change.originalAllow -lt 0 -or [int]$change.originalDeny -lt 0 -or
            (-not $change.originalExists -and ([int]$change.originalAllow -ne 0 -or [int]$change.originalDeny -ne 0)) -or
            [int]$change.frozenAllow -ne ([int]$change.originalAllow -band (-bnot [int]$Snapshot.permissionMask)) -or
            [int]$change.frozenDeny -ne ([int]$change.originalDeny -bor [int]$Snapshot.permissionMask)) {
            throw 'Snapshot contains an invalid or duplicate permission change.'
        }
        $seen[$key] = $true
    }
}

function Write-NewJson {
    param([string]$Path, $Value)
    $json = ConvertTo-Json -InputObject $Value -Depth 30
    $fullPath = [IO.Path]::GetFullPath($Path)
    $stream = [IO.File]::Open($fullPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        $writer = [IO.StreamWriter]::new($stream, [Text.UTF8Encoding]::new($false))
        try { $writer.Write($json) } finally { $writer.Dispose() }
    }
    finally { $stream.Dispose() }
}

if ([string]::IsNullOrWhiteSpace($env:ADO_PAT)) {
    throw 'Set ADO_PAT in the process environment to a PAT with Code (Read), Identity (Read), and Security (Read and manage); do not put it in the snapshot.'
}
$basic = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes(":$($env:ADO_PAT)"))
$script:headers = @{ Authorization = "Basic $basic"; Accept = 'application/json' }

if ($Mode -eq 'Plan') {
    if ([string]::IsNullOrWhiteSpace($Organization) -or [string]::IsNullOrWhiteSpace($Project) -or [string]::IsNullOrWhiteSpace($Repository)) {
        throw 'Plan requires Organization, Project, and Repository.'
    }
    if ($Organization -notmatch '^https://dev\.azure\.com/[A-Za-z0-9][A-Za-z0-9._-]*/?$') {
        throw 'Organization must be an Azure DevOps Services URL such as https://dev.azure.com/myorg.'
    }
    $script:baseUrl = $Organization.TrimEnd('/')
    $projectPath = [uri]::EscapeDataString($Project)
    $repoPath = [uri]::EscapeDataString($Repository)
    $repo = Invoke-Ado -Method Get -Uri "$script:baseUrl/$projectPath/_apis/git/repositories/$($repoPath)?api-version=7.1"
    if ($null -eq $repo.id -or $null -eq $repo.project.id -or $null -eq $repo.name -or $repo.isDisabled) {
        throw 'Repository could not be verified or is disabled.'
    }
    $ns = Invoke-Ado -Method Get -Uri "$script:baseUrl/_apis/securitynamespaces/$($script:namespaceId)?api-version=7.1"
    $namespace = @($ns.value | Where-Object { $_.namespaceId -eq $script:namespaceId })
    if ($namespace.Count -ne 1) { throw 'Could not verify the Git repository security namespace.' }
    $mask = 0
    $permissionBits = @()
    foreach ($name in @('GenericRead') + $writeNames) {
        $action = @($namespace[0].actions | Where-Object { $_.name -eq $name })
        if ($action.Count -ne 1 -or [int]$action[0].bit -le 0) { throw "Missing or invalid permission bit: $name." }
        $permissionBits += [ordered]@{ name = $name; bit = [int]$action[0].bit }
        if ($name -ne 'GenericRead') { $mask = $mask -bor [int]$action[0].bit }
    }
    $projectToken = "repoV2/$($repo.project.id)"
    $repoToken = "$projectToken/$($repo.id)"
    $rootAcls = @(Get-Acls -Token 'repoV2' -Recurse $false)
    $projectAcls = @(Get-Acls -Token $projectToken -Recurse $false)
    $repoAcls = @(Get-Acls -Token $repoToken -Recurse $true)
    $changes = @(New-Plan -AncestorAcls @($rootAcls + $projectAcls) -RepositoryAcls $repoAcls -RepoToken $repoToken -Mask $mask)
    if ($changes.Count -eq 0) { throw 'No permission changes are needed; verify the freeze manually.' }
    $descriptors = @($changes | ForEach-Object { $_.descriptor } | Sort-Object -Unique)
    $identities = @{}
    $orgName = $script:baseUrl.Substring('https://dev.azure.com/'.Length)
    for ($i = 0; $i -lt $descriptors.Count; $i += 30) {
        $last = [Math]::Min($i + 29, $descriptors.Count - 1)
        $query = [uri]::EscapeDataString(($descriptors[$i..$last] -join ','))
        $response = Invoke-Ado -Method Get -Uri "https://vssps.dev.azure.com/$orgName/_apis/identities?descriptors=$query&queryMembership=None&api-version=7.1"
        if ($null -eq $response -or $null -eq $response.value) { throw 'Could not resolve ACL identities; no plan was created.' }
        foreach ($identity in $response.value) { $identities[$identity.descriptor] = $identity.providerDisplayName }
    }
    foreach ($change in $changes) {
        $name = $identities[$change.descriptor]
        if ([string]::IsNullOrWhiteSpace($name)) {
            Write-Warning "Identity could not be resolved: $($change.descriptor). Investigate before applying."
            $name = '(unresolved)'
        }
        $change.identityName = $name
    }
    $snapshot = [ordered]@{
        version = 1; createdUtc = [DateTime]::UtcNow.ToString('o')
        organization = $script:baseUrl; projectId = $repo.project.id; projectName = $repo.project.name
        repositoryId = $repo.id; repositoryName = $repo.name; namespaceId = $script:namespaceId
        permissions = $writeNames; permissionBits = $permissionBits; permissionMask = $mask
        repositoryTokens = @(@($repoToken) + @($repoAcls | ForEach-Object { $_.token }) | Sort-Object -Unique)
        rootFingerprint = Get-AclFingerprint $rootAcls
        projectFingerprint = Get-AclFingerprint $projectAcls
        repositoryFingerprint = Get-AclFingerprint $repoAcls
        changes = $changes
    }
    Write-NewJson -Path $SnapshotPath -Value $snapshot
    Write-Host "Plan saved to $SnapshotPath. Review every identity descriptor and scope before applying."
    $changes | ForEach-Object { [pscustomobject]$_ } | Format-List token, identityName, descriptor, originalExists, originalAllow, originalDeny, frozenAllow, frozenDeny
    Write-Warning 'This is ACL-based discovery, not proof of a complete freeze. Review system permissions, group membership, administrators, and service identities.'
    return
}

$snapshot = Get-Content -LiteralPath $SnapshotPath -Raw | ConvertFrom-Json
Assert-Snapshot $snapshot
$script:baseUrl = $snapshot.organization
$repoToken = "repoV2/$($snapshot.projectId)/$($snapshot.repositoryId)"

if ($Mode -eq 'Verify') {
    $evaluations = @()
    foreach ($token in $snapshot.repositoryTokens) {
        if ($token -ne $repoToken -and -not $token.StartsWith("$repoToken/", [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Snapshot contains a verification token outside the repository.'
        }
        foreach ($permission in $snapshot.permissionBits) {
            if ([int]$permission.bit -le 0) { throw 'Snapshot contains an invalid permission bit.' }
            $evaluations += @{ securityNamespaceId = $script:namespaceId; token = $token; permissions = [int]$permission.bit }
        }
    }
    if ($evaluations.Count -eq 0) { throw 'Snapshot does not contain verification targets.' }
    $results = @()
    for ($i = 0; $i -lt $evaluations.Count; $i += 100) {
        $last = [Math]::Min($i + 99, $evaluations.Count - 1)
        $batch = @($evaluations[$i..$last])
        $body = @{ alwaysAllowAdministrators = $true; evaluations = $batch }
        $response = Invoke-Ado -Method Post -Uri "$script:baseUrl/_apis/security/permissionevaluationbatch?api-version=7.1" -Body $body
        if ($null -eq $response -or @($response.evaluations).Count -ne $batch.Count) {
            throw 'Invalid effective-permissions response.'
        }
        $seenResults = @{}
        foreach ($result in $response.evaluations) {
            $requested = @($batch | Where-Object { $_.token -eq $result.token -and $_.permissions -eq $result.permissions })
            $permission = @($snapshot.permissionBits | Where-Object { $_.bit -eq $result.permissions })
            $key = "$($result.token)`n$($result.permissions)"
            if ($requested.Count -ne 1 -or $permission.Count -ne 1 -or $result.value -isnot [bool] -or $seenResults.ContainsKey($key)) {
                throw 'Unexpected effective-permissions result.'
            }
            $seenResults[$key] = $true
            $results += [pscustomobject]@{ token = $result.token; permission = $permission[0].name; allowed = $result.value }
        }
    }
    $results | Format-List token, permission, allowed
    Write-Warning 'These results apply only to the current PAT identity and recorded scopes. Check actual read/write behavior, PRs, system privileges, and other identities separately.'
    return
}

if ($Mode -eq 'Baseline') {
    if ([string]::IsNullOrWhiteSpace($BaselinePath)) { throw 'Baseline requires BaselinePath.' }
    $repo = Invoke-Ado -Method Get -Uri "$script:baseUrl/$($snapshot.projectId)/_apis/git/repositories/$($snapshot.repositoryId)?api-version=7.1"
    $refs = @()
    foreach ($filter in @('heads/', 'tags/')) {
        $continuation = $null
        do {
            $url = "$script:baseUrl/$($snapshot.projectId)/_apis/git/repositories/$($snapshot.repositoryId)/refs?filter=$filter&`$top=1000&api-version=7.1"
            if ($continuation) { $url += '&continuationToken=' + [uri]::EscapeDataString($continuation) }
            $response = Invoke-WebRequest -Method Get -Uri $url -Headers $script:headers -UseBasicParsing -ErrorAction Stop
            $body = $response.Content | ConvertFrom-Json
            if ($null -eq $body.value -or $null -eq $body.count) { throw 'Invalid refs response; baseline not written.' }
            $refs += @($body.value | Select-Object name, objectId)
            $continuation = $response.Headers['x-ms-continuationtoken']
        } while ($continuation)
    }
    Write-NewJson -Path $BaselinePath -Value ([ordered]@{ capturedUtc = [DateTime]::UtcNow.ToString('o'); organization = $snapshot.organization; projectId = $snapshot.projectId; repositoryId = $snapshot.repositoryId; defaultBranch = $repo.defaultBranch; refs = $refs })
    Write-Host "Git baseline saved to $BaselinePath. Confirm the freeze and record PR state separately."
    return
}

if ($ConfirmRepository -cne $snapshot.repositoryName) {
    throw "Confirmation required: pass -ConfirmRepository '$($snapshot.repositoryName)' after reviewing the snapshot."
}
if ($Mode -eq 'Freeze') {
    $root = @(Get-Acls -Token 'repoV2' -Recurse $false)
    $currentProjectAcls = @(Get-Acls -Token "repoV2/$($snapshot.projectId)" -Recurse $false)
    $repositoryAcls = @(Get-Acls -Token $repoToken -Recurse $true)
    $checks = @(
        @{ name = 'root'; actual = (Get-AclFingerprint $root); expected = $snapshot.rootFingerprint },
        @{ name = 'project'; actual = (Get-AclFingerprint $currentProjectAcls); expected = $snapshot.projectFingerprint },
        @{ name = 'repository'; actual = (Get-AclFingerprint $repositoryAcls); expected = $snapshot.repositoryFingerprint }
    )
    foreach ($check in $checks) {
        if ($check.actual -cne $check.expected) {
            throw "$($check.name) ACLs changed since planning. Create and review a new snapshot; no changes were made."
        }
    }
}

# Preflight all entries before modifying any; a partial operation can be restored.
foreach ($change in $snapshot.changes) {
    $current = Get-ExactEntry -Token $change.token -Descriptor $change.descriptor
    $original = Test-EntryEquals $current ([bool]$change.originalExists) ([int]$change.originalAllow) ([int]$change.originalDeny)
    $frozen = Test-EntryEquals $current $true ([int]$change.frozenAllow) ([int]$change.frozenDeny)
    if (-not $original -and -not $frozen) {
        throw "Permission conflict for $($change.descriptor) on $($change.token). No changes made in this invocation."
    }
}
foreach ($change in $snapshot.changes) {
    $current = Get-ExactEntry -Token $change.token -Descriptor $change.descriptor
    $original = Test-EntryEquals $current ([bool]$change.originalExists) ([int]$change.originalAllow) ([int]$change.originalDeny)
    $frozen = Test-EntryEquals $current $true ([int]$change.frozenAllow) ([int]$change.frozenDeny)
    if (-not $original -and -not $frozen) { throw "Concurrent permission change on $($change.token); stopped. Use the snapshot to inspect or restore." }
    if ($Mode -eq 'Freeze' -and -not $frozen) {
        Set-Entry $change.token $change.descriptor $true ([int]$change.frozenAllow) ([int]$change.frozenDeny)
    }
    elseif ($Mode -eq 'Restore' -and -not $original) {
        Set-Entry $change.token $change.descriptor ([bool]$change.originalExists) ([int]$change.originalAllow) ([int]$change.originalDeny)
    }
}
if ($Mode -eq 'Freeze') {
    Write-Warning 'Permission updates completed, but the freeze is NOT verified. Test representative users and automation, check system/branch permissions, and verify migration read access.'
}
else {
    Write-Host 'Recorded access entries restored. Review effective permissions and inheritance; newly empty ACLs may remain.'
}
