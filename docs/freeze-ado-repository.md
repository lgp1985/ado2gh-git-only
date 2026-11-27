# Azure DevOps repository freeze script

[Freeze-AdoRepository.ps1](../scripts/Freeze-AdoRepository.ps1) is a standalone Azure DevOps Services permission tool. It is independent of the migration factory runbook and does not perform a migration.

## Prerequisites

- Windows PowerShell 5.1 or PowerShell 7. Azure CLI and Git are not required; the script calls REST APIs directly.
- An enabled Azure DevOps Services Git repository. Azure DevOps Server and legacy organization URLs are not supported.
- For the full workflow, an authorized operator with repository **Manage permissions** and a PAT with **Code (Read)**, **Identity (Read)**, and **Security (Read and manage)**. PAT scopes do not grant access the operator lacks.
- Approval to restrict the discovered users and groups, including affected automation.
- An existing protected directory outside the repository for snapshots. Restrict access: snapshots contain identity information and permission state, though they do not contain the PAT.

The implementation has been tested with mocked APIs, and permission updates and restoration have been exercised on one Azure DevOps Services repository. Complete freeze enforcement has not been established across representative identities. Validate it on an approved non-production repository before production use.

## Parameters and outcomes

| Parameter | Required when | Value |
| --- | --- | --- |
| `Mode` | Always | `Plan`, `Freeze`, `Restore`, `Verify`, or `Baseline`. |
| `SnapshotPath` | Always | New JSON file path for `Plan`; existing, unchanged plan snapshot for other modes. |
| `Organization` | `Plan` | URL such as `https://dev.azure.com/myorg`. |
| `Project` | `Plan` | Project name or ID, not a URL. |
| `Repository` | `Plan` | Repository name or ID, not a clone URL. |
| `ConfirmRepository` | `Freeze`, `Restore` | Exact, case-sensitive repository **name** stored in the snapshot, even if planning used an ID. |
| `BaselinePath` | `Baseline` | New JSON file path for Git refs and default branch. |

Parameters not used by a mode are ignored. In modes other than `Plan`, organization, project, and repository are taken from the snapshot. New output files must not already exist; parent directories must already exist. Prefer absolute paths.

| Mode | Expected outcome | Changes Azure DevOps permissions? |
| --- | --- | --- |
| `Plan` | Displays proposed changes and saves original/proposed entries, discovered identity names, permission bits, recorded scopes, and ACL fingerprints. | No |
| `Freeze` | Applies recorded write denies and verifies each updated entry. Leaves `Read` and other unrelated permission bits unchanged. | Yes |
| `Verify` | Displays each recorded permission's `allowed` result for the identity associated with the current `ADO_PAT`. | No |
| `Baseline` | Saves capture time, repository identity, default branch, and paginated branch/tag names and object IDs. Not a backup or PR export. | No |
| `Restore` | Restores original access entries and deletes entries created by the freeze. | Yes |

Output is console-formatted information, warnings, and status messages, plus the JSON files above. The script does not return structured result objects. Errors terminate execution; a successful `Freeze` invocation means the permission writes completed, **not** that the repository is fully frozen.

## Usage

Run examples from the repository root. Built-in help works without credentials:

```powershell
Get-Help .\scripts\Freeze-AdoRepository.ps1 -Full
Get-Help .\scripts\Freeze-AdoRepository.ps1 -Parameter SnapshotPath
Get-Help .\scripts\Freeze-AdoRepository.ps1 -Examples
```

### 1. Authenticate and plan

Set `ADO_PAT` securely in the current process. Do not include a PAT in command arguments, the snapshot, or source control. This example prompts without recording the PAT in shell history:

```powershell
$env:ADO_PAT = [System.Management.Automation.PSCredential]::new(
    'PAT', (Read-Host 'Azure DevOps PAT' -AsSecureString)
).GetNetworkCredential().Password

$snapshot = 'C:\secure\ado-repo-freeze.json'
.\scripts\Freeze-AdoRepository.ps1 -Mode Plan `
    -Organization 'https://dev.azure.com/myorg' -Project 'MyProject' `
    -Repository 'MyRepo' -SnapshotPath $snapshot
```

Use an existing protected directory in place of `C:\secure`. Review the complete JSON, including unresolved identities, group memberships, affected scopes, and original/proposed permissions. **Do not edit or discard the snapshot:** it is the input for application and recovery, not just a report.

Discovery finds identities with explicit write grants at the Git namespace root, project, repository, and existing descendant ACLs. It plans denies at the repository and existing descendant scopes; it does not change project-level ACLs. Group denies affect every member, potentially including administrators, service accounts, and migration identities.

### 2. Apply after approval

```powershell
.\scripts\Freeze-AdoRepository.ps1 -Mode Freeze -SnapshotPath $snapshot `
    -ConfirmRepository 'MyRepo'
```

The script restricts **Contribute**, **Force push**, **Create branch**, **Create tag**, **Manage notes**, both policy-bypass permissions, and **Contribute to pull requests** for discovered identities. It does not grant read access, change `Read`, or disable the repository.

### 3. Verify access

Using each representative developer, automation, and migration identity's authorized PAT in `ADO_PAT`, run:

```powershell
.\scripts\Freeze-AdoRepository.ps1 -Mode Verify -SnapshotPath $snapshot
```

Results apply **only to the current PAT identity and recorded scopes**. The check conservatively treats administrators as allowed. It is not a pass/fail assertion for the freeze or proof of actual Git/PR behavior.

Independently verify blocked writes for representative users and automation, and needed read access for migration/validation identities. Review system-managed permissions, privileged access, PR activity, and identities without discoverable explicit grants. Coordinate administrators and stop write-producing automation. Later group membership or ACL changes can invalidate the freeze; the script does not prevent administrators from changing permissions.

### 4. Capture the baseline

After independent verification, use the operator's read access:

```powershell
.\scripts\Freeze-AdoRepository.ps1 -Mode Baseline -SnapshotPath $snapshot `
    -BaselinePath 'C:\secure\ado-repo-baseline.json'
```

Record relevant PR state separately. This mode neither confirms the freeze nor creates a repository backup.

### 5. Restore

When rollback or reopening is approved, use an authorized permission operator:

```powershell
.\scripts\Freeze-AdoRepository.ps1 -Mode Restore -SnapshotPath $snapshot `
    -ConfirmRepository 'MyRepo'
```

Restore preflights all recorded entries. Entries still in their original state are left alone; frozen entries are restored to their original state or deleted if newly created. It does not blindly delete pre-existing permissions. ACL inheritance is not changed; newly empty ACLs may remain. Review effective access afterward and retain the snapshot securely until recovery is no longer needed.

Remove the process credential when finished, including after a failure:

```powershell
Remove-Item Env:\ADO_PAT
```

## Failure and recovery

- **Stale plan:** `Freeze` refuses to proceed if the inspected root, project, or repository ACLs differ from the plan. If no freeze has been applied, create a new snapshot at a new path and review it.
- **Interrupted or failed updates:** permission writes are not atomic. Preserve the same snapshot and run `Restore` to undo applied entries before creating a new plan. Do not assume a failed invocation made no changes.
- **Delayed permission reads:** after each successful write or deletion, verification retries reads up to six times with two-second intervals. It does not repeat the mutation. If verification still fails, inspect the current state and use the saved snapshot for recovery.
- **Permission conflict:** restoration stops if a recorded entry matches neither its original nor frozen state. Have an administrator investigate subsequent edits rather than overwrite them. Retry only after resolving the conflict.
- **Concurrent edits:** checks and writes are separate requests; a change between them cannot be ruled out. Coordinate permission administrators throughout application and restoration.
- **Missing grants or unresolved identities:** no discovered grants is an error, not evidence of a freeze. Investigate unresolved identities before approving a plan.
- **Authentication errors:** confirm PAT scopes, operator permissions, and organization access. A sign-in HTML response is rejected rather than treated as success.

## References

- [Repository permissions](https://learn.microsoft.com/en-us/azure/devops/repos/git/set-git-repository-permissions?view=azure-devops)
- [Repository settings](https://learn.microsoft.com/en-us/azure/devops/repos/git/repository-settings?view=azure-devops)
- [Permission inheritance](https://learn.microsoft.com/en-us/azure/devops/organizations/security/about-permissions#permission-inheritance)
- [Security namespace reference](https://learn.microsoft.com/en-us/azure/devops/organizations/security/namespace-reference)
