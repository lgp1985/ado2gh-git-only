# **Factory\_Runbook\_ADO\_To\_GitHub\_Migration Using GEI**

**Document Summary**

|  |  |
| --- | --- |
| **Document Item** | **Current Value** |
| Document Title | ADO to GitHub Migration Using GEI |
| Program | Cloud Accelerate Factory – ADO to GitHub Migration |
| Date Last Modified | 05-May-2026 |
| Date Last Reviewed |  |
| Status | N/A |
| Document Description | This document outlines the step-by-step process for migration repositories from ADO to GitHub using GitHub Enterprise Importer (GEI) |

# Executive Summary

## Objective

This document is to provide detailed procedure/steps to migrating source code repositories from Azure DevOps to GitHub using GitHub Enterprise Importer (GEI) tool.

# Generate PAT Tokens

## GitHub PAT Token

* Create a GitHub Personal Access Token with scope as below
  + repo (full control)
  + workflow
  + admin:org (full control)
  + user (read access)
* Refer [**section-8**](#_Reference) for documentation
* **For Azure Boards integration**, the GitHub PAT must have the following scopes:
  + admin:repo\_hook
  + user:email
  + read:user
  + repo

***Note:*** *Use a dedicated GitHub PAT (GH\_PAT) for Azure Boards integration. Avoid reusing the GitHub PAT used for migration activities.*

* If GitHub Enterprise Cloud (including Data Residency) uses SSO with SAML enforcement, ensure that the GitHub Personal Access Token (PAT) used for migration is authorized for SSO access to the target organization.
  + Login to GitHub Cloud with Data Residency go to Settings -> Personal access tokens -> Tokens (classic)]
  + In the token, which was created for migration activity, click on "Configure SSO" and select "Authorize" for the account that was used for creating PAT

## ADO PAT Token

* The Azure DevOps personal access token (PAT) with full access to generate the inventory report.
  + Refer [**section-8**](#_Reference) for documentation
* The scopes below are required for Azure DevOps personal access token (PAT) for performing migration:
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
  + gh auth login --hostname github.com
* For GitHub Enterprise Cloud **with Data Residency**:
  + gh auth login --hostname <github-dr-host>

## Install gh-ado2gh Extension

* Install ADO2GH CLI extension by running the below command
  + For GitHub Enterprise Cloud **without Data Residency**:
    - gh extension install github/gh-ado2gh
  + For GitHub Enterprise Cloud **with Data Residency**:
    - gh extension install https://github.com/github/gh-ado2gh

# Pre-Migration

As a part of pre-migration steps, below activities need to be performed to support planning and scoping for migration from Azure DevOps to GitHub

## Configuration of IP allow lists

* The customer should configure the allowed IP list as per their setup. If not done yet, refer to [**section-8**](#_Reference)of the documentation for guidance

## GitHub Governance considerations

* It is recommended to avoid configuring organization-level rules, policies, or enforcement settings in GitHub until the migration is complete.
* If governance controls are required, they should be implemented post-migration to prevent potential conflicts or migration failures, such as branch protection rules blocking data import or pipeline execution.

## Set PAT Tokens

* Set PAT Tokens
  + In Bash
    - export ADO\_PAT="your-ado-pat-token"
    - export GH\_PAT="your-github-pat-token"

# For GitHub Enterprise Cloud without Data Residency

* + - export GITHUB\_TYPE="GitHub"

# For GitHub Enterprise Cloud with Data Residency

* + - export GITHUB\_TYPE="GitHubDR"
    - export GITHUB\_API\_URL="https://api.SUBDOMAIN.ghe.com"
  + In PowerShell
    - $env:ADO\_PAT = "your-ado-pat-token"
    - $env:GH\_PAT = "your-github-pat-token"

# For GitHub Enterprise Cloud without Data Residency

* + - $env:export GITHUB\_TYPE="GitHub"

# For GitHub Enterprise Cloud with Data Residency

* + - $env:export GITHUB\_TYPE="GitHubDR"
    - $env:GITHUB\_API\_URL="https://api.SUBDOMAIN.ghe.com"

## Generate Inventory Report

* Execute the command below
  + gh ado2gh inventory-report --ado-org "your-ado-org"
* The inventory report command generates multiple CSV files. The repos.csv file contains repository-related metadata that can be used further.

## Repository Count by team Project (Optional)

* Execute the command below
  + In Bash
    - cut -d',' -f2 repos.csv | sort | uniq -c | sort -nr
  + In PowerShell
    - Import-Csv repos.csv | Select-Object -ExpandProperty teamproject | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($\_.Count) $($\_.Name)" }

## Analyzing Repository sizes and complexity

* Refer to [**section-8**](#_Reference) of the documentation for limitations of GitHub

## Update Inventory Report

* Update the inventory report to filter the ADO repository list based on the criteria (size, priority, complexity, etc.)
* Update the inventory report to add three columns to capture names of organization, repository name, and repository visibility at the target SCM (GitHub). The preferred names of the headers of the columns are below.
  + github\_org
  + github\_repo
  + gh\_repo\_visibility

## Azure DevOps to GitHub migration scripts

* Download Bash and PowerShell Scripts for GitHub Enterprise Cloud **without Data Residency** from the below link

<https://github.com/Azure/cloud-accelerate-factory/blob/dev/GITHUB/ADO-GITHUB/Migration-ADO-GITHUB.zip>

## Migration Readiness Check

* The script validates whether a repository in an ADO project is ready for migration. It checks Active Pull Requests and Running Pipelines in the selected repos
* Run the script
  + In Bash
    - ./1\_migration\_readiness\_check.sh
  + In PowerShell
    - ./1\_migration\_readiness\_check.ps1
* Abandoned pull request script
  + az repos pr update --id <PR Id> –-status abandoned

## Migrator role

* If the migration is being carried out by a user who is not a GitHub Organization Owner, a GitHub Organization Owner must grant the ‘Migrator’ role to that user before performing the migration using the below command:
  + For GitHub Enterprise Cloud **without Data Residency**:
    - gh ado2gh grant-migrator-role --github-org GH-ORG-NAME --actor GITHUB-HANDLE --actor-type USER
  + For GitHub Enterprise Cloud **with Data Residency**:
    - gh ado2gh grant-migrator-role --github-org GH-ORG-NAME --actor GITHUB-HANDLE --actor-type USER --target-api-url "https://api.SUBDOMAIN.ghe.com"
* Migrator users need to create GH\_PAT with below scopes (This scope doesn’t have Reclaim mannequin permission)
  + Migrator role:(repo, read:org, workflow)
* References:
  + <https://docs.github.com/en/migrations/ado/manage-access>,
  + <https://docs.github.com/en/migrations/ado/granting-the-migrator-role>

# Migration

## Checklist before Migration

* Environment Verification
  + GitHub organization configured
  + Teams and permissions set
  + Security controls active
* Communication
  + Stakeholders notified 24 or 48 hours prior
  + Migration window scheduled
  + Support channels established
  + Rollback procedures documented
* Source Environment
  + Repository freeze implemented
  + Final backup completed
  + Migration tools tested
  + Network connectivity verified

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

## Execute Migration

* Start the migration by running below command
  + In Bash
    - ./2\_migration.sh
  + In PowerShell
    - ./2\_migration.ps1

## Migration Check Status

* After executing migrations, it’s critical to monitor the progress and validate completion for each repository. This section outlines how to check migration status using the GitHub CLI and how to install and run a monitoring tool for real-time visibility.

1. **Check Migration Status by Migration ID**
   * For GitHub Enterprise Cloud **without Data Residency**:
     + gh ado2gh wait-for-migration --migration-id <migration-id>
   * GitHub Enterprise Cloud **with Data Residency**:
     + gh ado2gh wait-for-migration --migration-id <migration-id> --target-api-url "https://api.SUBDOMAIN.ghe.com"
2. **Monitor migrations with GitHub Extension (**[**gh-migration-monitor**](https://github.com/mona-actions/gh-migration-monitor/tree/main)**)**
   * For GitHub Enterprise Cloud **without Data Residency**:
     + Install the Extension
       - gh extension install mona-actions/gh-migration-monitor
     + Launch the Monitor
       - gh migration-monitor --organization "{github-org}" --github-token "your-github-pat-token"
   * GitHub Enterprise Cloud **with Data Residency**:
     + Migration-monitor extension is not supported in GitHub Cloud with Data Residency.

## Validation Checks

* Run the script
  + In Bash
    - ./3\_post\_migration\_validation.sh
  + In PowerShell
    - ./ 3\_post\_migration\_validation.ps1
* For **GitHub Enterprise Cloud with Data Residency**, ensure the GitHub CLI is authenticated against the Data Residency hostname before running post‑migration validation scripts.
* To authenticate GitHub CLI against DR hostname use below command:
  + gh auth login --hostname <github-dr-host>

## Limitations in migration

* Refer to the [GitHub documentation](https://docs.github.com/en/migrations/ado/understand-migrations-from-azure-devops-to-github) for details on migration limitations, supported migration scope, and repository size limitations.

## Azure DevOps Pipeline & Boards Integration

### Pipeline Rewiring

* The App called ‘Azure Pipelines’ to be installed in the target GitHub org:
  + Install the Azure Pipelines app from the GitHub Marketplace.

***Note: For GitHub Enterprise Cloud with Data Residency, Install Azure Pipelines app in GitHub Cloud with Data Residency using URL,*** [***https://SUBDOMAIN.ghe.com/apps/external-app/azure-pipelines***](https://SUBDOMAIN.ghe.com/apps/external-app/azure-pipelines)

* + Navigate to: Organization → Settings → Third-party Access → GitHub Apps → Azure Pipelines.
  + Add/Install the app to the GitHub organization where the repositories will be migrated.
  + After the app is installed, it redirects to the Azure DevOps pipeline creation widget, where you must select the repository to activate the service connection.
  + After selecting the repository, you will be redirected to Azure DevOps, where you must choose the appropriate organization and project.
  + A new pipeline wizard will open. Select a repository, and it will proceed to the Configure Pipeline page. Users can safely exit the configuration screen.
  + Configure Azure Pipelines to include all the repositories.
* Go to Project Settings à Service Connections and open the newly created Service Connection and note the Service Connection ID. This ID will be used while executing pipeline rewire command

***Note:*** *To share the Service Connection across different projects, select Security and open Project Permissions, where you will have the option to share it with multiple projects.*

* Run the command below to rewire pipelines to **GitHub Enterprise Cloud without Data Residency**

gh ado2gh rewire-pipeline --ado-org "<ADO\_ORG\_NAME>" --ado-team-project "<ADO\_PROJECT\_NAME>" --ado-pipeline "<ADO\_PIPELINE\_NAME>" --github-org "<GITHUB\_ORG\_NAME>" --github-repo "<GITHUB\_REPO\_NAME>" --service-connection-id "<SERVICE\_CONNECTION\_ID>"

* Run the command below to rewire pipelines to **GitHub Enterprise Cloud with Data Residency**

gh ado2gh rewire-pipeline --ado-org "<ADO\_ORG\_NAME>" --ado-team-project "<ADO\_PROJECT\_NAME>" --ado-pipeline "<ADO\_PIPELINE\_NAME>" --github-org "<GITHUB\_ORG\_NAME>" --github-repo "<GITHUB\_REPO\_NAME>" --service-connection-id "<SERVICE\_CONNECTION\_ID>" --target-api-url <https://api.SUBDOMAIN.ghe.com>

* ***Note:*** *GEI can also rewire Classic pipelines.*

### Azure Boards Integration

1. **Steps to integrate Azure Boards**
   * Azure Boards integration can be configured using one of the following approaches:
2. **<u>Using CLI integration</u>**

* This approach uses the integrate-boards command to create the GitHub connection and integrate the repository with Azure Boards. For this method, the required PAT permissions must be configured as described in the [GH\_PAT](#_GitHub_PAT_Token) and [ADO\_PAT](#_ADO_PAT_Token) section.
* Run the below command to integrate with Azure boards

gh ado2gh integrate-boards --ado-org "{ado\_org}" --ado-team-project "{ado-team-project}" --github-org "{github-org}" --github-repo "{github-repo}"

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

1. For GitHub Enterprise Cloud **without Data Residency:**

* Generate Mannequin CSV for Organization:
  + 1. gh ado2gh generate-mannequin-csv --github-org "{github-org}"
* Reclaim mannequins by mapping them to the correct GitHub users. (Update the Mannequin CSV with Target User)
  + 1. gh ado2gh reclaim-mannequin --github-org "{github-org}" --csv $CSV\_FILE --skip-invitation

1. For GitHub Enterprise Cloud **with Data Residency:**

* Generate Mannequin CSV for Organization:
  + 1. gh ado2gh generate-mannequin-csv --github-org "{github-org}" --target-api-url <https://api.SUBDOMAIN.ghe.com>
* Reclaim mannequins by mapping them to the correct GitHub users. (Update the Mannequin CSV with Target User)
  + 1. gh ado2gh reclaim-mannequin --github-org "{github-org}" --csv $CSV\_FILE --skip-invitation --target-api-url https://api.SUBDOMAIN.ghe.com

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
   5. **Tags and Releases**: Release tags and release notes migrated correctly
   6. **README and Documentation**: Repository documentation displays properly
3. Local Development Setup
   1. **Clone Repository**: Successfully clone repository to local machine using git clone command

git clone https://[ github-host]/[org]/[repo].git

* 1. **Remote URLs Updated:** Update existing local repositories

git remote set-url origin https://[ github-host]/[org]/[repo].git

git remote -v # Verify new URL

* 1. **Authentication Works**: Can push/pull without authentication issues
  2. **Branch Checkout**: Can switch between different branches locally

1. Workflow Verification
   1. **Create Branch**: Can create and push new feature branches

git checkout -b test-migration-verification

echo "Migration test" >> test-file.txt

git add test-file.txt

git commit -m "Test commit post-migration"

git push origin test-migration-verification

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

1. To disable the repo in ADO, execute the command below.
   1. gh ado2gh disable-ado-repo --ado-org $ADO\_ORG\_NAME --ado-team-project $project --ado-repo $ADO\_REPO-NAME

## Setup Remote Repo

1. Please use this command to switch the remote origin from ADO to GitHub
   1. git remote set-url origin "$GitHub repository url"

# Troubleshooting Guide

## Authentication Failures

1. **Issue:** Migration fails due to token permissions
   1. **Solution:**
      1. Verify GitHub token permissions
      2. Verify Azure DevOps token
      3. Update token scopes if needed
      4. Ensure authentication is performed against the correct GitHub Enterprise Cloud hostname (Data Residency hostname if applicable)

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

gh ado2gh reclaim-mannequin --github-org "$GITHUB\_ORG" --csv-file mannequins.csv --skip-invitation

Note: For GitHub Enterprise Cloud with Data Residency (DR),ensure the command is executed against the appropriate GitHub Enterprise Cloud Data Residency API endpoint.

gh ado2gh reclaim-mannequin --github-org "$GITHUB\_ORG" --csv-file mannequins.csv --skip-invitation --target-api-url https://api.SUBDOMAIN.ghe.com

## Repository Migration failed with timeout

1. **Issue:**There may be an issue with GitHub that is causing this issue
   1. **Solution:**
      1. Retry the migration steps
      2. If it fails again, check GitHub Status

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
      1. Check if repository exists
      2. Option 1: Use different name
      3. Option 2: Delete existing repository (CAUTION)
      4. Option 3: Archive existing repository first

## Failed to Migrate pull requests

1. **Issue**: Pull requests fail to migrate properly
   1. **Solution:**
      1. Verify user mappings and permissions
      2. Check for mannequin users causing PR issues
      3. Create user mapping CSV
      4. Apply user mapping before migration
      5. Alternative: Migrate repositories first, then handle mannequins

## Branch Protection rule conflicts

1. **Issue:**Pull Migration fails due to branch protection conflicts
   1. **Solution:**
      1. Temporarily remove protection for migration
      2. Perform migration
      3. Restore branch protection after migration

## PowerShell Execution Policy

1. **Issue:**PowerShell script cannot be run on the current system. PowerShell script cannot be loaded. PowerShell script is not digitally signed
   1. **Solution:** Execute the below command:
      1. Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

## Rollback Process

1. **Issue:**If critical issues arise during migration
   1. **Solution:**
      1. **Immediate Actions**
         1. Stop current migrations
         2. Notify stakeholders
         3. Assess impact scope
      2. **Rollback**
         1. Delete problematic GitHub repositories
         2. Restore Azure DevOps access/repository freeze
         3. Notify teams of rollback
      3. **Recovery Planning**
         1. Analyze failure cause
         2. Update migration plan
         3. Reschedule migration

## Abort or Cancel Migration

1. To abort or cancel migration process execute below command
   1. For GitHub Enterprise Cloud **without Data Residency:**
      1. gh ado2gh abort-migration --migration-id "MIGRATION-ID"
   2. For GitHub Enterprise Cloud **with Data Residency:**
      1. gh ado2gh abort-migration --migration-id "MIGRATION-ID" --target-api-url https://api.SUBDOMAIN.ghe.com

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

## Access issue when granting migrator role for GitHub Cloud DR

* **Issue:**When running grant migrator role command for GitHub with Data Residency, it throws error:

**[ERROR]** Resource protected by organization SAML enforcement. You must grant your Personal Access token access to this organization.

* 1. **Solution:**
     1. Login to GitHub Cloud with Data Residency go to **Settings -> Personal access tokens -> Tokens (classic)**]
     2. In the token, which was created for migration activity, click on "Configure SSO" and select "Authorize" for the account that was used for creating PAT

# Reference

* Azure DevOps to GitHub migration GitHub PAT token details:

<https://docs.github.com/en/migrations/using-github-enterprise-importer/migrating-from-azure-devops-to-github-enterprise-cloud/managing-access-for-a-migration-from-azure-devops#required-roles-for-github>

* Azure DevOps to GitHub migration Azure DevOps PAT token details:

<https://docs.github.com/en/migrations/using-github-enterprise-importer/migrating-from-azure-devops-to-github-enterprise-cloud/managing-access-for-a-migration-from-azure-devops#personal-access-tokens-for-azure-devops>

* Configuring IP allowed list:

[https://docs.github.com/en/enterprise-cloud@latest/migrations/using-github-enterprise-importer/migrating-from-azure-devops-to-github-enterprise-cloud/managing-access-for-a-migration-from-azure-devops#configuring-ip-allow-lists-for-migrations](https://docs.github.com/en/enterprise-cloud%40latest/migrations/using-github-enterprise-importer/migrating-from-azure-devops-to-github-enterprise-cloud/managing-access-for-a-migration-from-azure-devops#configuring-ip-allow-lists-for-migrations)

* Azure DevOps to GitHub migration CLI references:

[https://docs.github.com/en/enterprise-cloud@latest/migrations/ado/migrating-repositories-from-azure-devops-to-github-enterprise-cloud](https://docs.github.com/en/enterprise-cloud%40latest/migrations/ado/migrating-repositories-from-azure-devops-to-github-enterprise-cloud)

* Limitation of migrated data:

[https://docs.github.com/en/enterprise-cloud@latest/migrations/using-github-enterprise-importer/migrating-from-azure-devops-to-github-enterprise-cloud/about-migrations-from-azure-devops-to-github-enterprise-cloud#limitations-on-migrated-data](https://docs.github.com/en/enterprise-cloud%40latest/migrations/using-github-enterprise-importer/migrating-from-azure-devops-to-github-enterprise-cloud/about-migrations-from-azure-devops-to-github-enterprise-cloud#limitations-on-migrated-data)