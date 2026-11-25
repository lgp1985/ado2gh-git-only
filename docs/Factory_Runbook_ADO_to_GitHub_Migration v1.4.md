# **Factory\_Runbook\_ADO\_To\_GitHub\_Migration Using GEI**

**Document Summary**

|  |  |
| --- | --- |
| **Document Item** | **Current Value** |
| Document Title | ADO to GitHub Migration Using GEI |
| Program | Cloud Accelerate Factory – ADO to GitHub Migration |
| Date Last Modified | 25-Nov-2026 |
| Date Last Reviewed | 25-Nov-2026 |
| Status | N/A |
| Document Description | This document outlines the step-by-step process for migration repositories from ADO to GitHub using GitHub Enterprise Importer (GEI) |

# Executive Summary

## Objective

This document is to provide detailed procedure/steps to migrating source code repositories from Azure DevOps to GitHub using GitHub Enterprise Importer (GEI) tool.

## Supported scope and customer responsibilities

* This runbook covers **Azure DevOps Cloud** to a **GitHub Enterprise Cloud organization**, on GitHub.com or GHE.com. It does not cover Azure DevOps Server as a source or GitHub Enterprise Server as a destination.
* GitHub Enterprise Cloud with Enterprise Managed Users (EMU) and non-EMU GitHub Enterprise Cloud are supported targets. GHE.com with data residency requires EMU. GEI can also use GitHub Enterprise Server as a **source** through a different migration workflow; that is not the ADO workflow described here.
* The customer designs and provisions the target enterprise, organizations, identity, and governance. The Migration Factory accelerates and orchestrates migration into that environment; engage a GitHub SME separately when organization design is needed.
* Azure DevOps uses **organization → project → repository**; GitHub uses **enterprise → organization → repository**. An ADO project does not automatically require its own GitHub organization. Agree the repository and team mapping with the customer before migration.

## Migration data and customer actions

This matrix describes GEI, not a Git-only copy. Confirm the current [GitHub migration scope](https://docs.github.com/en/migrations/ado/understand-migrations-from-azure-devops-to-github) and review each repository's migration log.

| ADO object or data | GEI behavior | Customer action |
| --- | --- | --- |
| Git source, branches, tags, and commit history | Migrated as Git source, subject to GEI limits. | Verify expected refs, history, and the default branch. |
| Pull requests and PR user history | Migrated, including supported work-item links and attachments. Open PRs are not a technical blocker. | Review PR state, content, and migration warnings; resolve or close open PRs beforehand where practical. Reclaim mannequins when appropriate. |
| Repository-scoped branch policies | Some are migrated; user-scoped and cross-repository policies are excluded. | Compare each source policy with the resulting GitHub protection or ruleset. Confirm conversions in a trial and recreate gaps; do not assume a one-to-one mapping. |
| Repository permissions | ADO permissions are not migrated. ADO2GH may create project-based Maintainers and Admins teams, but they are not a copy of the source access model. | Review team membership and repository access; configure and test the intended permissions. |
| Git LFS | Git-tracked pointers migrate with the repository; LFS objects do not. | Transfer LFS objects separately and verify that the payloads are available. |
| Azure Pipelines | Pipeline definitions are not converted to GitHub Actions by repository migration. | Keep the pipeline in ADO and rewire its repository connection if required; validate triggers and builds. |
| Azure Boards work items and other ADO services | Work items, pipeline definitions, artifacts, test plans, releases, and dashboards remain in ADO. Work-item links on migrated PRs are included. | Configure and validate integrations or plan a separate migration for these services. |

# Generate PAT Tokens

## GitHub PAT Token

* The identity using the token must be a **target organization owner** or have the **migrator role** granted by an organization owner. Token scopes alone do not grant that role.
* Create a GitHub **personal access token (classic)**. GEI does not accept a fine-grained PAT; confirm the target organization permits classic PATs.
* For repository migration and migration logs, use the scopes appropriate to the identity:
  + Organization owner: `repo`, `workflow`, and `admin:org`.
  + Migrator: `repo`, `workflow`, and `read:org`.
* Only an organization owner can reclaim mannequins. Additional factory scripts and integrations can require different permissions; verify those separately.
* Refer to [Manage access](https://docs.github.com/en/migrations/ado/manage-access) for current requirements.
* **For Azure Boards integration**, the GitHub PAT must have the following scopes:
  + admin:repo\_hook
  + user:email
  + read:user
  + repo

***Note:*** *Use a dedicated GitHub PAT (GH\_PAT) for Azure Boards integration. Avoid reusing the GitHub PAT used for migration activities.*

* If the target organization uses SAML SSO or requires linked-identity authorization, authenticate through the identity provider and authorize the classic PAT for the **target organization**: **Settings → Developer settings → Personal access tokens → Tokens (classic) → Configure SSO → Authorize**. This is separate from selecting scopes and obtaining the owner/migrator role. Follow the [SSO authorization guide](https://docs.github.com/en/authentication/authenticating-with-single-sign-on/authorizing-a-personal-access-token-for-use-with-single-sign-on) if the option is not visible.

## ADO PAT Token

* For the GEI repository migration itself, GitHub documents `Code (Read)`, `Identity (Read)`, and `Work Items (Read)`. The PAT's identity must also be able to read the source repositories.
* GitHub recommends a full-access ADO PAT for the optional inventory report. Obtain approval and use a separate, short-lived token rather than broadening the migration token unnecessarily. See [Manage access](https://docs.github.com/en/migrations/ado/manage-access).
* The following broader scopes are listed for the factory scripts and additional operations. Verify which steps actually need them and grant only the approved access:
  + Analytics (Read)
  + Build (Read)
  + Code (Read); Code (Full); Code (Status) - require full access for ADO repo disable
  + GitHub Connections (Read & manage)
  + Graph (Read)
  + Identity (Read)
  + Pipeline Resources (Use)
  + User Profile (Read)
  + Project and Team (Read)
  + Release (Read)
  + Security (Manage)
  + Service Connections (Read & query)
  + Work Items (Read)
* The scopes below are required for Azure DevOps personal access token (PAT for performing pipeline rewiring):
  + Build (Read & Execute)
  + Code (Read)
  + Service Connections (Read, Query & Manage)
  + Identity (Read);
  + Work Items (Read)
  + Release (Read)
* The following scope is required for the Azure DevOps Personal Access Token (PAT) used for Azure Boards integration:
  + Full Access

# Install GitHub CLI and gh-ado2gh extension

## Install GitHub CLI

* Install GitHub CLI using below link
  + [cli/cli: GitHub’s official command line tool](https://github.com/cli/cli#installation)

## Authenticate GitHub

* For GitHub Enterprise Cloud **without Data Residency**:
  + `gh auth login --hostname github.com`
* For GitHub Enterprise Cloud **with Data Residency**:
  + `gh auth login --hostname <github-dr-host>`

## Install gh-ado2gh Extension

* Install ADO2GH CLI extension by running the below command
  + For GitHub Enterprise Cloud **without Data Residency**:
    - `gh extension install github/gh-ado2gh`
  + For GitHub Enterprise Cloud **with Data Residency**:
    - `gh extension install https://github.com/github/gh-ado2gh`

# Pre-Migration

As a part of pre-migration steps, below activities need to be performed to support planning and scoping for migration from Azure DevOps to GitHub

## Configuration of IP allow lists

* The customer should configure the allowed IP list as per their setup. Refer to [Reference](#reference) for guidance.

## GitHub Governance considerations

* Review the customer's existing security controls before migration. Organization or enterprise rulesets can block imported history.
* Where necessary and approved, add **Repository migrations** to the bypass list of each applicable ruleset rather than disabling governance broadly. The bypass applies during migration; verify the rules and intended enforcement after migration. See [Manage access](https://docs.github.com/en/migrations/ado/manage-access#allow-migrations-to-bypass-repository-rulesets).

## Set PAT Tokens

Provision `ADO_PAT` and `GH_PAT` in the process environment using the customer's approved secret mechanism. Do not put PAT values in command arguments, shell history, files, or logs. Configure the following **non-secret** variables for the factory scripts; `GITHUB_TYPE` and `GITHUB_API_URL` are script settings, not substitutes for the CLI's `--target-api-url` option.

For GitHub.com:

```bash
export GITHUB_TYPE="GitHub"
export GH_HOST="github.com"
```

```powershell
$env:GITHUB_TYPE = "GitHub"
$env:GH_HOST = "github.com"
```

For GHE.com with data residency, replace `SUBDOMAIN` with the enterprise subdomain:

```bash
export GITHUB_TYPE="GitHubDR"
export GITHUB_API_URL="https://api.SUBDOMAIN.ghe.com"
export GH_HOST="SUBDOMAIN.ghe.com"
```

```powershell
$env:GITHUB_TYPE = "GitHubDR"
$env:GITHUB_API_URL = "https://api.SUBDOMAIN.ghe.com"
$env:GH_HOST = "SUBDOMAIN.ghe.com"
```

Authenticate `gh` to the same hostname and verify that each script and integration supports the selected target.

## Generate Inventory Report

* Execute the command below
  + `gh ado2gh inventory-report --ado-org "your-ado-org"`
* The inventory report command generates multiple CSV files. The repos.csv file contains repository-related metadata that can be used further.

## Repository Count by team Project (Optional)

* Execute the command below
  + In Bash
    - `cut -d',' -f2 repos.csv | sort | uniq -c | sort -nr`
  + In PowerShell
    - `Import-Csv repos.csv | Select-Object -ExpandProperty teamproject | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Count) $($_.Name)" }`

## Analyzing Repository sizes and complexity

* Refer to [Reference](#reference) for GitHub limitations.

## Update Inventory Report

* Update the inventory report to filter the ADO repository list based on the criteria (size, priority, complexity, etc.)
* Update the inventory report to add three columns to capture names of organization, repository name, and repository visibility at the target SCM (GitHub). The preferred names of the headers of the columns are below.
  + github\_org
  + github\_repo
  + gh\_repo\_visibility

## Azure DevOps to GitHub migration scripts

* Download the factory Bash and PowerShell scripts from the link below. Before using a particular version with data residency, test that the migration, validation, and integration steps all use the intended GHE.com host; support for the GEI target alone does not establish support for every script or extension.

<https://github.com/Azure/cloud-accelerate-factory/blob/dev/GITHUB/ADO-GITHUB/Migration-ADO-GITHUB.zip>

## Migration Readiness Check

* The readiness script reports active pull requests and running or queued pipelines in the selected repositories. Review the findings with the repository owners and agree how to handle them before the freeze.
* **Open or closed PRs can be migrated.** An open PR is not a GEI migration blocker. Resolving or closing open PRs where practical is a governance recommendation, not a prerequisite; assess the impact on developers and the target's permissions.
* Run the script
  + In Bash
    - `./1_migration_readiness_check.sh`
  + In PowerShell
    - `./1_migration_readiness_check.ps1`
* Only with the PR owner's approval, an unwanted PR can be abandoned using `az repos pr update --id <PR_ID> --status abandoned`. Do not abandon PRs solely to satisfy migration tooling.

## Migrator role

* If the migration is being carried out by a user who is not a GitHub Organization Owner, a GitHub Organization Owner must grant the ‘Migrator’ role to that user before performing the migration using the below command:
  + For GitHub Enterprise Cloud **without Data Residency**:
    - `gh ado2gh grant-migrator-role --github-org GH-ORG-NAME --actor GITHUB-HANDLE --actor-type USER`
  + For GitHub Enterprise Cloud **with Data Residency**:
    - `gh ado2gh grant-migrator-role --github-org GH-ORG-NAME --actor GITHUB-HANDLE --actor-type USER --target-api-url "https://api.SUBDOMAIN.ghe.com"`
* Migrator users need to create GH\_PAT with below scopes (This scope doesn’t have Reclaim mannequin permission)
  + Migrator role:(repo, read:org, workflow)
* References:
  + <https://docs.github.com/en/migrations/ado/manage-access>,
  + <https://docs.github.com/en/migrations/ado/granting-the-migrator-role>

# Migration

## Checklist before Migration

* Environment Verification
  + Supported GitHub Enterprise Cloud organization already configured
  + Operator is an organization owner or approved migrator; PAT scopes and applicable SSO authorization verified
  + Target repository name and visibility approved; **the target repository does not already exist**
  + Teams, permissions, and security controls reviewed
* Communication
  + Stakeholders notified 24 or 48 hours prior
  + Migration window scheduled
  + Support channels established
  + Rollback procedures documented
* Source Environment
  + Open PRs and active pipelines reviewed; source freeze and cutover window agreed
  + Final backup completed
  + Migration tools tested
  + Network connectivity verified
  + Migration-data matrix and validation responsibilities reviewed

## Migration Order Strategy

* Approach Options
  + **Low-Risk First**: Start with least critical repositories
  + **High-Value First**: Migrate most important repositories early
  + **Size-Based**: Migrate small repositories first to identify issues
  + **Team-Based**: Migrate by development team to minimize coordination
* Recommended Order
  + Test/sandbox repositories
  + Documentation repositories
  + Libraries and shared components
  + Application repositories
  + Critical production repositories

## Source freeze and cutover

1. Agree and announce a production freeze window with repository and pipeline owners. Stop pushes, merges, branch/tag changes, and automation that writes to the source; keep the ADO repository **readable** by GEI and the validation tools.
2. Record the final source baseline, including default branch, expected refs, and relevant PRs, and keep an approved backup. Prefer restricting write access to disabling the repository before migration: disabling it can also prevent migration and validation reads.
3. Migrate to a **new** target repository. GEI creates the repository; do not pre-create it. Validate the result and obtain repository-owner sign-off before directing developers and integrations to GitHub.
4. Keep the ADO source read-only for the agreed retention/rollback period. Disable it only after validation and cutover if the customer approves and the rollback plan permits it.

The factory's GEI flow is a one-time migration, **not an incremental synchronization service**. Changes made during or after migration are not automatically copied. If the freeze is broken, stop cutover and agree with the customer whether to reconcile the missing changes manually or repeat the migration to a new available target. Preserve and assess any changes already made on GitHub; deleting an existing target requires explicit approval and an appropriate backup. See [GitHub's migration guidance](https://docs.github.com/en/migrations/ado/migrate-your-repositories-from-azure-devops-to-github).

## Execute Migration

* Start the migration by running below command
  + In Bash
    - `./2_migration.sh`
  + In PowerShell
    - `./2_migration.ps1`

The scripts submit and monitor migration requests; once accepted, GitHub's backend performs the migration. Increasing the operator VM's CPU does not directly accelerate that backend work, although local or network problems can still affect submission and other local steps.

Submitting many repositories does **not** mean all are migrating at once. GitHub controls service-side concurrency and may queue jobs; launching more scripts does not guarantee more active migrations. Do not promise a fixed concurrency number from an anecdotal observation: confirm current service limits with GitHub and use trial runs to estimate batch timing.

## Migration Check Status

* After executing migrations, it’s critical to monitor the progress and validate completion for each repository. This section outlines how to check migration status using the GitHub CLI and how to install and run a monitoring tool for real-time visibility.
* A migration ID confirms submission, not success. If using `--queue-only`, wait for the final status separately. Review the **Migration Log** in each destination repository for warnings and failures.

1. **Check Migration Status by Migration ID**
   * For GitHub Enterprise Cloud **without Data Residency**:
     + `gh ado2gh wait-for-migration --migration-id <migration-id>`
   * GitHub Enterprise Cloud **with Data Residency**:
     + `gh ado2gh wait-for-migration --migration-id <migration-id> --target-api-url "https://api.SUBDOMAIN.ghe.com"`
2. **Monitor migrations with GitHub Extension (**[**gh-migration-monitor**](https://github.com/mona-actions/gh-migration-monitor/tree/main)**)**
   * For GitHub Enterprise Cloud **without Data Residency**:
     + Install the Extension
       - `gh extension install mona-actions/gh-migration-monitor`
     + Provision `GHMM_GITHUB_TOKEN` using the approved secret mechanism, then launch the monitor without putting the token in a command argument:
       - `gh migration-monitor --organization "{github-org}"`
   * GitHub Enterprise Cloud **with Data Residency**:
     + Migration-monitor extension is not supported in GitHub Cloud with Data Residency.

## Validation Checks

* Run the script
  + In Bash
    - `./3_post_migration_validation.sh`
  + In PowerShell
    - `./3_post_migration_validation.ps1`
* For **GitHub Enterprise Cloud with Data Residency**, ensure the GitHub CLI is authenticated against and uses the Data Residency hostname before running post-migration validation scripts. Validate the downloaded script's host support in a trial.
* To authenticate GitHub CLI against DR hostname use below command:
  + `gh auth login --hostname <github-dr-host>`

### What the factory validator checks

The following describes the Bash and PowerShell validators in the [reviewed factory archive revision](https://github.com/Azure/cloud-accelerate-factory/blob/8e2811d798fa9e1f866bde1a99f2b812785d61bd/GITHUB/ADO-GITHUB/Migration-ADO-GITHUB.zip). Other versions can differ; inspect the downloaded script and its output before relying on these thresholds.

* The scripts compare the **returned** branch names and counts and print the source and target default branch names. Review differences and ensure the API responses cover the expected branches.
* If both returned branch counts are **10 or fewer**, they check commit counts and latest commit SHA for each source branch also present on GitHub.
* If either returned branch count is **greater than 10**, they check commit count and latest SHA for **only the GitHub default branch**, provided it exists on both sides. They do not sample 10 branches. A missing branch is logged and skipped for commit/SHA comparison.
* These checks do not compare every commit identity or establish PR, policy, permission, tag, or LFS-object parity. Review warnings, migration logs, and the remaining data separately before sign-off.

For a deeper Git-only comparison, this repository's separate [Compare-GitRepositories.ps1](../scripts/Compare-GitRepositories.ps1) compares branch and tag refs, reachable commit identities, default branch, and LFS pointers across temporary mirror clones. It requires Git, Git LFS, and approved source/target read access. It does **not** verify LFS payload availability or PR and policy metadata; it is not the factory archive's validator.

## Limitations in migration

* Refer to the [GitHub documentation](https://docs.github.com/en/migrations/ado/understand-migrations-from-azure-devops-to-github) for details on migration limitations, supported migration scope, and repository size limitations.

## Azure DevOps Pipeline & Boards Integration

### Pipeline Rewiring

Repository migration does **not** convert an Azure Pipeline into GitHub Actions. The existing pipeline remains in Azure DevOps; rewiring changes its repository connection to the migrated GitHub repository. A YAML pipeline file is Git content, but its ADO pipeline definition, service connection, triggers, and permissions still need review.

Rewiring changes an existing ADO pipeline. Obtain approval, record the original repository connection and trigger settings, and test with a dedicated non-production pipeline before changing production. The walkthrough below uses a YAML pipeline; validate classic-pipeline compatibility and UI-defined triggers separately with the specific extension version before relying on them.

* The App called ‘Azure Pipelines’ to be installed in the target GitHub org:
  + Install the Azure Pipelines app from the GitHub Marketplace.

***Note: For GitHub Enterprise Cloud with Data Residency, Install Azure Pipelines app in GitHub Cloud with Data Residency using URL,*** [***https://SUBDOMAIN.ghe.com/apps/external-app/azure-pipelines***](https://SUBDOMAIN.ghe.com/apps/external-app/azure-pipelines)

* + Navigate to: Organization → Settings → Third-party Access → GitHub Apps → Azure Pipelines.
  + Add/Install the app to the GitHub organization where the repositories will be migrated.
  + After the app is installed, it redirects to the Azure DevOps pipeline creation widget, where you must select the repository to activate the service connection.
  + After selecting the repository, you will be redirected to Azure DevOps, where you must choose the appropriate organization and project.
  + A new pipeline wizard will open. Select a repository, and it will proceed to the Configure Pipeline page. Users can safely exit the configuration screen.
  + Grant the app access to the approved repositories.
* Go to Project Settings → Service Connections and open the newly created service connection. Record its ID for the rewire command and verify that the pipeline is authorized to use it.

***Note:*** *To share the Service Connection across different projects, select Security and open Project Permissions, where you will have the option to share it with multiple projects.*

* Run the command below to rewire pipelines to **GitHub Enterprise Cloud without Data Residency**

```shell
gh ado2gh rewire-pipeline --ado-org "<ADO_ORG_NAME>" --ado-team-project "<ADO_PROJECT_NAME>" --ado-pipeline "<ADO_PIPELINE_NAME>" --github-org "<GITHUB_ORG_NAME>" --github-repo "<GITHUB_REPO_NAME>" --service-connection-id "<SERVICE_CONNECTION_ID>"
```

* Run the command below to rewire pipelines to **GitHub Enterprise Cloud with Data Residency**

```shell
gh ado2gh rewire-pipeline --ado-org "<ADO_ORG_NAME>" --ado-team-project "<ADO_PROJECT_NAME>" --ado-pipeline "<ADO_PIPELINE_NAME>" --github-org "<GITHUB_ORG_NAME>" --github-repo "<GITHUB_REPO_NAME>" --service-connection-id "<SERVICE_CONNECTION_ID>" --target-api-url "https://api.SUBDOMAIN.ghe.com"
```

#### Pipeline demonstration and acceptance

1. Prepare an approved sandbox ADO repository and a dedicated YAML pipeline with a harmless build and no production deployment credentials. Record its source, YAML path, default branch, triggers, service connection, and a successful baseline build.
2. Migrate the sandbox repository to a new GitHub target and verify its Git content. Install/configure the Azure Pipelines app for that target and obtain an approved service connection.
3. Run the appropriate `rewire-pipeline` command above **only for the sandbox pipeline**. In ADO, confirm the pipeline now points to the intended GitHub organization, repository, branch, YAML path, and service connection.
4. Run the pipeline manually, then make an approved test push and open a test PR in the sandbox. Verify CI and PR triggers, build results, and the GitHub status check. Do not assume trigger settings were preserved; correct and retest any differences.
5. Record the results and owner sign-off. If the demo fails, restore the saved source connection and trigger configuration under the pipeline owner's approved rollback procedure, then verify the pipeline again. Apply the same assessment and approval separately before production rewiring.

See [Connect Azure Pipelines to GitHub](https://learn.microsoft.com/en-us/azure/devops/pipelines/repos/github) for integration and trigger details.

### Azure Boards Integration

1. **Steps to integrate Azure Boards**
   * Azure Boards integration can be configured using one of the following approaches:
2. **<u>Using CLI integration</u>**

* This approach uses the `integrate-boards` command to create the GitHub connection and integrate the repository with Azure Boards. For this method, the required PAT permissions must be configured as described in the [GH\_PAT](#github-pat-token) and [ADO\_PAT](#ado-pat-token) sections.
* Run the below command to integrate with Azure boards

```shell
gh ado2gh integrate-boards --ado-org "{ado_org}" --ado-team-project "{ado-team-project}" --github-org "{github-org}" --github-repo "{github-repo}"
```

1. **<u>Using GitHub app integration</u>**

* The App called ‘Azure Boards’ to be installed in the target GitHub org:
  + Install the Azure Boards app from the GitHub Marketplace.

***Note: For GitHub Enterprise Cloud with Data Residency, Install Azure Boards app in GitHub Cloud with Data Residency using URL, https://SUBDOMAIN.ghe.com/apps/external-app/azure-boards***

* + Navigate to: Organization → Settings → Third-party Access → GitHub Apps → Azure Boards.
  + Add/Install the app to the GitHub organization where the repositories will be migrated.
  + After the app is installed, click Configure, select the Azure DevOps organization and project, and authorize the connection.
  + Select all the repositories to integrate with Azure Boards.
  + Save the configuration. This automatically creates a **GitHub Connection** in Azure DevOps.
  + Verify the GitHub Connection by navigating to Project Settings → GitHub Connections in Azure DevOps.

1. **Linking GitHub Activity to Azure Boards Work Items**
   * From a GitHub commit, pull request, branch, or issue, reference the Azure Boards work item by using the work item ID (for example, AB#123).
   * For additional information, refer to: [Link GitHub commits, pull requests, branches, and issues to work items in Azure Boards](https://learn.microsoft.com/en-us/azure/devops/boards/github/link-to-from-github?view=azure-devops#use-ab-to-link-from-github-to-azure-boards-work-items)

**Note:**

* Existing Azure DevOps pull request links may remain available as historical references on Azure Boards work items after integration.
* Newly migrated repositories are not automatically added to an existing GitHub Connection. Additional repositories must be added manually through the GitHub App configuration or programmatically using the Azure DevOps GitHub Connections REST API and custom automation scripts. Reference: [Azure DevOps GitHub Connections REST API](https://learn.microsoft.com/en-us/rest/api/azure/devops/wit/github-connections?view=azure-devops-rest-7.2)
  + The GitHub App–based Azure Boards integration supports connection to only one Azure DevOps organization per GitHub App installation. A single GitHub App configuration cannot be shared across multiple Azure DevOps organizations. Reference: [Connect to Azure DevOps Org](https://learn.microsoft.com/en-us/azure/devops/boards/github/connect-to-github?view=azure-devops#connect-to-multiple-azure-devops-organizations)
* Azure DevOps Services supports up to [2,000 GitHub repository connections](https://learn.microsoft.com/en-us/azure/devops/boards/github/?view=azure-devops) per connection and user can connect up to [1,000 GitHub repositories](https://learn.microsoft.com/en-us/azure/devops/boards/github/connect-to-github?view=azure-devops) to an Azure Boards project.

# Post Migration Activities

## User Identity Mapping (Mannequins)

Only a target organization owner can reclaim mannequins; a migrator must ask an owner to perform this step.

1. For GitHub Enterprise Cloud **without Data Residency:**

* Generate Mannequin CSV for Organization:
  + 1. `gh ado2gh generate-mannequin-csv --github-org "{github-org}"`
* Reclaim mannequins by mapping them to the correct GitHub users. (Update the Mannequin CSV with Target User)
  + 1. `gh ado2gh reclaim-mannequin --github-org "{github-org}" --csv $CSV_FILE --skip-invitation`

1. For GitHub Enterprise Cloud **with Data Residency:**

* Generate Mannequin CSV for Organization:
  + 1. `gh ado2gh generate-mannequin-csv --github-org "{github-org}" --target-api-url https://api.SUBDOMAIN.ghe.com`
* Reclaim mannequins by mapping them to the correct GitHub users. (Update the Mannequin CSV with Target User)
  + 1. `gh ado2gh reclaim-mannequin --github-org "{github-org}" --csv $CSV_FILE --skip-invitation --target-api-url https://api.SUBDOMAIN.ghe.com`

## Developer Migration Verification Checklist

1. Basic Access verification
   * **GitHub Login:** Can authenticate to GitHub using SSO (GitHub Enterprise Cloud hostname, or Data Residency hostname if applicable)
   * **Organization Access**: Can see the target GitHub organization
   * **Repository Visibility**: Can view migrated repositories in the organization
   * **Team Membership**: Assigned to appropriate GitHub teams
2. Repository Content Verification
   1. **Repository Accessible**: Can access repository via GitHub web interface
   2. **Branches Present**: All expected branches are visible (main, develop, feature branches)
   3. **Commit History**: Git history appears complete and accurate
   4. **Files and Folders**: All source code files and directories are present
   5. **Tags**: Expected Git tags are present. ADO release definitions remain in ADO and require separate validation.
   6. **README and Documentation**: Repository documentation displays properly
3. Local Development Setup
   1. **Clone Repository**: Successfully clone repository to local machine using `git clone` command

`git clone https://<github-host>/<org>/<repo>.git`

* 1. **Remote URLs Updated:** Update existing local repositories

`git remote set-url origin https://<github-host>/<org>/<repo>.git`

`git remote -v` — verify the new URL.

* 1. **Authentication Works**: Can push/pull without authentication issues
  2. **Branch Checkout**: Can switch between different branches locally

1. Workflow Verification
   1. **Create Branch**: Can create and push new feature branches. Run this test only in an approved sandbox or with explicit repository-owner approval; do not merge test content without review.

      ```shell
      git checkout -b test-migration-verification
      echo "Migration test" >> test-file.txt
      git add test-file.txt
      git commit -m "Test commit post-migration"
      git push origin test-migration-verification
      ```

* 1. **Pull Request Creation**: Can create pull requests through GitHub interface
  2. **Code Review Process**: Pull request requires appropriate reviews (if configured)
  3. **Branch Protection**: Cannot push directly to protected branches (main/develop)
  4. **Merge Options**: Can merge PRs using configured merge strategies

1. Integration Verification (if applicable)
   1. **Pipeline Triggers**: Azure Pipelines triggered by GitHub commits (if retained)
   2. **Status Checks**: Required status checks appear on pull requests
2. Security and Permissions
   1. **Appropriate Access**: Can perform expected actions (read/write/admin)
   2. **Cannot Access Restricted**: Cannot access repositories outside team scope

## Disable ADO Repo

Only after migration validation and cutover, and with customer approval, disable the source repository if this is compatible with the retention and rollback plan. Do not use this command as the pre-migration write freeze: validation and migration still need source read access.

```shell
gh ado2gh disable-ado-repo --ado-org "<ADO_ORG_NAME>" --ado-team-project "<ADO_PROJECT_NAME>" --ado-repo "<ADO_REPO_NAME>"
```

## Setup Remote Repo

1. Please use this command to switch the remote origin from ADO to GitHub
   1. `git remote set-url origin "$GitHub repository url"`

# Troubleshooting Guide

## Authentication Failures

1. **Issue:** Migration fails due to token permissions
   1. **Solution:**
      1. Verify GitHub token permissions
      2. Verify Azure DevOps token
      3. Update token scopes if needed
      4. Confirm the GitHub identity is an organization owner or approved migrator and the PAT is SSO-authorized for the target organization where required.
      5. Ensure authentication is performed against the correct GitHub Enterprise Cloud hostname (Data Residency hostname if applicable)

## Mannequin Resolution

1. **Issue:** Users show as mannequins after migration
   1. **Solution:**
      1. Update target-user in mannequins.csv as like below

|  |  |  |
| --- | --- | --- |
| **mannequin-user** | **mannequin-id** | **target-user** |
| john-mannequin | MDQ6VXNlcjEyMw==, | john.doe |
| jane-mannequin | CDQ6VXNlcjEyMw==, | jane.smith |

* + 1. Apply Mapping using the command below

```shell
gh ado2gh reclaim-mannequin --github-org "$GITHUB_ORG" --csv mannequins.csv --skip-invitation
```

Note: For GitHub Enterprise Cloud with Data Residency (DR),ensure the command is executed against the appropriate GitHub Enterprise Cloud Data Residency API endpoint.

```shell
gh ado2gh reclaim-mannequin --github-org "$GITHUB_ORG" --csv mannequins.csv --skip-invitation --target-api-url https://api.SUBDOMAIN.ghe.com
```

## Repository Migration failed with timeout

1. **Issue:**There may be an issue with GitHub that is causing this issue
   1. **Solution:**
      1. Check the migration ID and final status first; a queued or in-progress job should not be submitted again.
      2. Review the migration log and check GitHub Status.
      3. If the job failed, inspect any partial target and agree on an available target and retry plan with the customer. Do not delete or overwrite a target automatically.

<https://www.githubstatus.com>

* + 1. If a customer has chosen "GHEC with Data Residency" on top of standard GHEC, then check the regionalized page as well

**e.g.** [us.githubstatus.com](https://us.githubstatus.com/), [eu.githubstatus.com](https://eu.githubstatus.com/), [au.githubstatus.com](https://au.githubstatus.com/), etc.

* + 1. Create a ticket

## Access denied or Permission denied Error

1. **Issue:**Migration fails due to insufficient permissions
   1. **Solution:**
      1. Verify GitHub token permissions
      2. Verify Azure DevOps token
      3. Update token scopes if needed

## Repository already exists

1. **Issue:** Target repository name conflicts
   1. **Solution:**
      1. Confirm whether the target repository already exists and choose an available name for the GEI migration.
      2. Archiving an existing repository does **not** free its name. Do not delete it unless its owner explicitly approves and required data has been preserved.

## Failed to Migrate pull requests

1. **Issue**: Pull requests fail to migrate properly
   1. **Solution:**
      1. Review the repository's migration log and verify source access and the reported PR warnings.
      2. After migration, have an organization owner review and reclaim mannequins where appropriate. Mannequin reclamation is a post-migration identity task, not a prerequisite for migrating open PRs.
      3. If data remains missing, agree on manual remediation or a new migration target before retrying.

## Branch Protection rule conflicts

1. **Issue:** Migration fails due to ruleset or branch-protection conflicts
   1. **Solution:**
      1. Identify the conflicting control from the migration log. For applicable organization or enterprise rulesets, use the approved **Repository migrations** bypass described in [GitHub Governance considerations](#github-governance-considerations).
      2. Obtain owner approval for any other narrowly scoped temporary change. Verify the intended protections after migration; do not disable controls broadly.

## PowerShell Execution Policy

1. **Issue:**PowerShell script cannot be run on the current system. PowerShell script cannot be loaded. PowerShell script is not digitally signed
   1. **Solution:** Execute the below command:
      1. `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass`

## Rollback Process

1. **Issue:**If critical issues arise during migration
   1. **Solution:**
      1. **Immediate Actions**
         1. Pause new migration submissions and assess any active migrations
         2. Notify stakeholders
         3. Assess impact scope
      2. **Rollback**
         1. Preserve and assess any changes already made on GitHub; reconcile them with the source as agreed before reopening ADO for writes.
         2. Restore Azure DevOps access according to the approved rollback plan and notify teams.
         3. Do not delete a GitHub repository without explicit owner approval and an appropriate backup.
      3. **Recovery Planning**
         1. Analyze failure cause
         2. Update migration plan
         3. Reschedule migration

## Abort or Cancel Migration

1. To abort or cancel migration process execute below command
   1. For GitHub Enterprise Cloud **without Data Residency:**
      1. `gh ado2gh abort-migration --migration-id "MIGRATION-ID"`
   2. For GitHub Enterprise Cloud **with Data Residency:**
      1. `gh ado2gh abort-migration --migration-id "MIGRATION-ID" --target-api-url https://api.SUBDOMAIN.ghe.com`

## Issue in installing GitHub Marketplace apps

1. **Issue:**403 error while installing the Azure Marketplace apps
   1. **Solution:**
      1. Install the Azure Marketplace app using **Enterprise Admin** permissions.
2. **Issue:**404 error while installing the Azure Marketplace apps
   1. **Solution:**
      1. Install from this URL,

<https://github.com/apps/azure-pipelines/installations/new>

## GitHub Organization ID not found

* **Issue:**Failed to look up GitHub org name error while migrating repository
  1. **Solution:**
     1. Check PAT token permission [**Settings -> Personal access tokens -> Tokens (classic)**] at GitHub enterprise/org level
     2. Confirm commands are executed against the correct GitHub Enterprise Cloud or Data Residency API endpoint

## SSO access issue when granting the migrator role

* **Issue:** When granting the migrator role on GitHub.com or GHE.com, the command reports:

**[ERROR]** Resource protected by organization SAML enforcement. You must grant your Personal Access token access to this organization.

* 1. **Solution:**
     1. Sign in through the identity provider, then open **Settings → Developer settings → Personal access tokens → Tokens (classic)** on the correct GitHub hostname.
     2. For the PAT, choose **Configure SSO → Authorize** for the target organization. The identity granting the migrator role must be an organization owner; the identity running a migration must be an owner or granted migrator.

# Reference

* Azure DevOps and GitHub roles, PAT scopes, and access:

<https://docs.github.com/en/migrations/ado/manage-access>

* Source-to-target organization mapping and repository permissions:

<https://docs.github.com/en/migrations/ado/prepare-for-your-migration-from-azure-devops-to-github>

* Configuring IP allowed list:

[https://docs.github.com/en/enterprise-cloud@latest/migrations/using-github-enterprise-importer/migrating-from-azure-devops-to-github-enterprise-cloud/managing-access-for-a-migration-from-azure-devops#configuring-ip-allow-lists-for-migrations](https://docs.github.com/en/enterprise-cloud%40latest/migrations/using-github-enterprise-importer/migrating-from-azure-devops-to-github-enterprise-cloud/managing-access-for-a-migration-from-azure-devops#configuring-ip-allow-lists-for-migrations)

* Azure DevOps to GitHub migration CLI references:

[https://docs.github.com/en/enterprise-cloud@latest/migrations/ado/migrating-repositories-from-azure-devops-to-github-enterprise-cloud](https://docs.github.com/en/enterprise-cloud%40latest/migrations/ado/migrating-repositories-from-azure-devops-to-github-enterprise-cloud)

* Limitation of migrated data:

[https://docs.github.com/en/enterprise-cloud@latest/migrations/using-github-enterprise-importer/migrating-from-azure-devops-to-github-enterprise-cloud/about-migrations-from-azure-devops-to-github-enterprise-cloud#limitations-on-migrated-data](https://docs.github.com/en/enterprise-cloud%40latest/migrations/using-github-enterprise-importer/migrating-from-azure-devops-to-github-enterprise-cloud/about-migrations-from-azure-devops-to-github-enterprise-cloud#limitations-on-migrated-data)