# ADO-to-GitHub Migration Factory Runbook (GEI)

## Document summary

| Document item | Current value |
| --- | --- |
| Document Title | ADO to GitHub Migration Using GEI |
| Program | Cloud Accelerate Factory – ADO to GitHub Migration |
| Version | 1.5 |
| Date Last Modified | 01-Dec-2026 |
| Date Last Reviewed | 25-Nov-2026 |
| Status | N/A |
| Document Description | This document outlines the step-by-step process for migrating repositories from ADO to GitHub using GitHub Enterprise Importer (GEI) |

## Executive summary

### Objective

This document provides the procedure for migrating source code repositories from Azure DevOps to GitHub using GitHub Enterprise Importer (GEI).

### Supported scope and customer responsibilities

* This runbook covers **Azure DevOps Cloud** to a **GitHub Enterprise Cloud organization**, on GitHub.com or GHE.com. It does not cover Azure DevOps Server as a source or GitHub Enterprise Server as a destination.
* GitHub Enterprise Cloud with Enterprise Managed Users (EMU) and non-EMU GitHub Enterprise Cloud are supported targets. GHE.com with data residency requires EMU. GEI can also use GitHub Enterprise Server as a **source** through a different migration workflow; that is not the ADO workflow described here.
* The customer designs and provisions the target enterprise, organizations, identity, and governance. The Migration Factory accelerates and orchestrates migration into that environment; engage a GitHub SME separately when organization design is needed.
* Azure DevOps uses **organization → project → repository**; GitHub uses **enterprise → organization → repository**. An ADO project does not automatically require its own GitHub organization. Agree the repository and team mapping with the customer before migration.

### Migration data and customer actions

This matrix describes GEI, not a Git-only copy. Confirm the current [GitHub migration scope](https://docs.github.com/en/migrations/ado/understand-migrations-from-azure-devops-to-github) and review each repository's migration log.

| ADO object or data | GEI behavior | Customer action |
| --- | --- | --- |
| Git source, branches, tags, and commit history | Migrated as Git source, subject to GEI limits. | Verify expected refs, history, and the default branch. |
| Pull requests and PR user history | Migrated, including supported work-item links and attachments. Open PRs are not a technical blocker. | Review PR state, content, and migration warnings; resolve or close open PRs beforehand where practical. [Reclaim mannequins](#user-identity-mapping-mannequins) when appropriate. |
| Repository-scoped branch policies | Some are migrated; user-scoped and cross-repository policies are excluded. | Compare each source policy with the resulting GitHub protection or ruleset. Confirm conversions in a trial and recreate gaps; do not assume a one-to-one mapping. |
| Repository permissions | ADO permissions are not migrated. ADO2GH may create project-based Maintainers and Admins teams, but they are not a copy of the source access model. | Review team membership and repository access; configure and test the intended permissions. |
| Git LFS | Git-tracked pointers migrate with the repository; LFS objects do not. | Transfer LFS objects separately and verify that the payloads are available. |
| Azure Pipelines | Pipeline definitions are not converted to GitHub Actions by repository migration. Rewiring changes the repository source, not where the pipeline runs, publishes artifacts, or accesses existing ADO NuGet feeds. | Keep the pipeline in ADO and [rewire its repository connection](#pipeline-rewiring) if required; validate triggers, builds, and downstream dependencies. |
| Azure Boards work items and other ADO services | Work items, pipeline definitions, artifacts, test plans, releases, and dashboards remain in ADO. Work-item links on migrated PRs are included. | Configure and validate [Azure Boards integration](#azure-boards-integration) or plan a separate migration for these services. |

## Generate PAT tokens

### GitHub PAT

* The identity using the token must be a **target organization owner** or have the **migrator role** granted by an organization owner. Token scopes alone do not grant that role.
* Create a GitHub **personal access token (classic)**. GEI does not accept a fine-grained PAT; confirm the target organization permits classic PATs.
* For repository migration and migration logs, use the scopes appropriate to the identity:
  - Organization owner: `repo`, `workflow`, and `admin:org`.
  - Migrator: `repo`, `workflow`, and `read:org`.
* Only an organization owner can [reclaim mannequins](#user-identity-mapping-mannequins). Additional factory scripts and integrations can require different permissions; verify those separately.
* Refer to [Manage access](https://docs.github.com/en/migrations/ado/manage-access) for current requirements.
* **For Azure Boards integration**, the GitHub PAT must have the following scopes:
  - `admin:repo_hook`
  - `user:email`
  - `read:user`
  - `repo`

> **Note:** Use a dedicated GitHub PAT (`GH_PAT`) for Azure Boards integration. Avoid reusing the GitHub PAT used for migration activities.

* If the target organization uses SAML SSO or requires linked-identity authorization, authenticate through the identity provider and authorize the classic PAT for the **target organization**: **Settings → Developer settings → Personal access tokens → Tokens (classic) → Configure SSO → Authorize**. This is separate from selecting scopes and obtaining the owner/migrator role. Follow the [SSO authorization guide](https://docs.github.com/en/authentication/authenticating-with-single-sign-on/authorizing-a-personal-access-token-for-use-with-single-sign-on) if the option is not visible.

### Azure DevOps PAT

* For the GEI repository migration itself, GitHub documents `Code (Read)`, `Identity (Read)`, and `Work Items (Read)`. The PAT's identity must also be able to read the source repositories.
* GitHub recommends a full-access ADO PAT for the optional inventory report. Obtain approval and use a separate, short-lived token rather than broadening the migration token unnecessarily. See [Manage access](https://docs.github.com/en/migrations/ado/manage-access).
* The following broader scopes are listed for the factory scripts and additional operations. Verify which steps actually need them and grant only the approved access:
  - Analytics (Read)
  - Build (Read)
  - Code (Read); Code (Full); Code (Status) - require full access for ADO repo disable
  - GitHub Connections (Read & manage)
  - Graph (Read)
  - Identity (Read)
  - Pipeline Resources (Use)
  - User Profile (Read)
  - Project and Team (Read)
  - Release (Read)
  - Security (Manage)
  - Service Connections (Read & query)
  - Work Items (Read)
* The scopes below are the starting configuration for the Azure DevOps PAT used for [pipeline rewiring](#pipeline-rewiring), not a verified minimum. Use a dedicated test identity and token to validate the minimum for the installed extension version and target environment. Token scopes do not grant the identity access to edit a pipeline or use a service connection; verify both separately in [the permission trial](#validate-rewiring-permissions).
  - Build (Read & Execute)
  - Code (Read)
  - Service Connections (Read, Query & Manage)
  - Identity (Read)
  - Work Items (Read)
  - Release (Read)
* The following scope is required for the Azure DevOps Personal Access Token (PAT) used for Azure Boards integration:
  - Full Access

## Install GitHub CLI and gh-ado2gh extension

### Install GitHub CLI

Install GitHub CLI using the [official installation instructions](https://github.com/cli/cli#installation).

### Authenticate GitHub

* For GitHub Enterprise Cloud **without Data Residency**, run `gh auth login --hostname github.com`.
* For GitHub Enterprise Cloud **with Data Residency**, run `gh auth login --hostname <github-dr-host>`.

### Install the gh-ado2gh extension

Install the ADO2GH CLI extension:

* For GitHub Enterprise Cloud **without Data Residency**, run `gh extension install github/gh-ado2gh`.
* For GitHub Enterprise Cloud **with Data Residency**, run `gh extension install https://github.com/github/gh-ado2gh`.

## Pre-migration

Complete the following activities to plan and scope the migration from Azure DevOps to GitHub.

### Configure IP allow lists

Configure the customer's allowed IP list as required. Follow GitHub's [IP allow-list guidance for ADO migrations](https://docs.github.com/en/migrations/ado/manage-access#configure-ip-allow-lists-on-github).

### GitHub governance considerations

* Review the customer's existing security controls before migration. Organization or enterprise rulesets can block imported history.
* Where necessary and approved, add **Repository migrations** to the bypass list of each applicable ruleset rather than disabling governance broadly. The bypass applies during migration; verify the rules and intended enforcement after migration. See [Manage access](https://docs.github.com/en/migrations/ado/manage-access#allow-migrations-to-bypass-repository-rulesets).

### Set PAT tokens and target settings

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

### Generate the inventory report

Run:

```shell
gh ado2gh inventory-report --ado-org "your-ado-org"
```

The inventory report command generates multiple CSV files. The `repos.csv` file contains repository-related metadata that can be used for planning.

### Count repositories by team project (optional)

Use one of the following commands:

**Bash**

```bash
cut -d',' -f2 repos.csv | sort | uniq -c | sort -nr
```

**PowerShell**

```powershell
Import-Csv repos.csv |
  Select-Object -ExpandProperty teamproject |
  Group-Object |
  Sort-Object Count -Descending |
  ForEach-Object { "$($_.Count) $($_.Name)" }
```

### Analyze repository size and complexity

Review repository size, large files, and history during the trial migration. A large repository is not by itself proof that a push will exceed the limit. See [2 GiB push limit](#2-gib-push-limit) for diagnosis and remediation, and [GitHub's migration limitations](https://docs.github.com/en/migrations/ado/understand-migrations-from-azure-devops-to-github) for supported scope and size limits.

### Update the inventory report

* Filter the ADO repository list based on criteria such as size, priority, and complexity.
* Add and populate the following columns for each repository:

  | CSV column | `gh ado2gh migrate-repo` option | Value |
  | --- | --- | --- |
  | `github_org` | `--github-org` | Target GitHub organization name, such as `acme-engineering`; use the organization name, not a URL. |
  | `github_repo` | `--github-repo` | Name for the new target repository, such as `billing-api`; use the repository name, not `org/repo` or a URL. The target must not already exist. |
  | `gh_repo_visibility` | `--target-repo-visibility` | Approved target visibility: `private`, `internal`, or `public`. |

`private` limits access to authorized users; `internal` makes the repository readable by enterprise members; `public` makes it accessible on the internet. Confirm that the target enterprise, organization policies, and repository owner allow the selected visibility. See [GitHub repository visibility](https://docs.github.com/en/enterprise-cloud@latest/repositories/creating-and-managing-repositories/about-repositories#about-repository-visibility).

The `gh ado2gh migrate-repo` command defaults to `private` when the visibility option is omitted. The factory scripts pass the CSV value explicitly, so populate it for every row rather than relying on that CLI default. Check the installed extension's options with `gh ado2gh migrate-repo --help`.

For example, the following shows the six required fields used by the [reviewed factory scripts](https://github.com/Azure/cloud-accelerate-factory/blob/8e2811d798fa9e1f866bde1a99f2b812785d61bd/GITHUB/ADO-GITHUB/Migration-ADO-GITHUB.zip). Keep any other inventory columns needed for planning:

```csv
org,teamproject,repo,github_org,github_repo,gh_repo_visibility
ado-example,Finance,billing-service,acme-engineering,billing-api,private
```

For that row, the corresponding migration command is:

```shell
gh ado2gh migrate-repo --ado-org "ado-example" --ado-team-project "Finance" --ado-repo "billing-service" --github-org "acme-engineering" --github-repo "billing-api" --target-repo-visibility "private"
```

For GitHub Enterprise Cloud with Data Residency, also specify `--target-api-url "https://api.SUBDOMAIN.ghe.com"`. This command is illustrative; verify the source, target, permissions, and migration approval before running it.

The reviewed Bash and PowerShell scripts read CSV columns by **header name** and pass the values to `gh`; `gh ado2gh migrate-repo` itself does not read this CSV. In the reviewed PowerShell script's debug message, `--github-org {4}`, `--github-repo {5}`, and `--target-repo-visibility {7}` are format-string placeholders for these three values. They are **not** CSV column positions or literal CLI arguments; `{6}` represents the target API URL. Script versions may differ, so verify the downloaded scripts before using them.

### Download the Azure DevOps-to-GitHub migration scripts

Download the factory Bash and PowerShell scripts from the link below. Before using a particular version with data residency, test that the migration, validation, and integration steps all use the intended GHE.com host; support for the GEI target alone does not establish support for every script or extension.

<https://github.com/Azure/cloud-accelerate-factory/blob/dev/GITHUB/ADO-GITHUB/Migration-ADO-GITHUB.zip>

### Run the migration readiness check

* The readiness script reports active pull requests and running or queued pipelines in the selected repositories. Review the findings with the repository owners and agree how to handle them before the freeze.
* **Open or closed PRs can be migrated.** An open PR is not a GEI migration blocker. Resolving or closing open PRs where practical is a governance recommendation, not a prerequisite; assess the impact on developers and the target's permissions.
* Run the script for your shell:
  - Bash: `./1_migration_readiness_check.sh`
  - PowerShell: `./1_migration_readiness_check.ps1`
* Only with the PR owner's approval, an unwanted PR can be abandoned using `az repos pr update --id <PR_ID> --status abandoned`. Do not abandon PRs solely to satisfy migration tooling.

### Grant the migrator role

If the migration operator is not a GitHub organization owner, an organization owner must grant that user the **Migrator** role before the migration:

* GitHub Enterprise Cloud **without Data Residency**:

  ```shell
  gh ado2gh grant-migrator-role --github-org GH-ORG-NAME --actor GITHUB-HANDLE --actor-type USER
  ```

* GitHub Enterprise Cloud **with Data Residency**:

  ```shell
  gh ado2gh grant-migrator-role --github-org GH-ORG-NAME --actor GITHUB-HANDLE --actor-type USER --target-api-url "https://api.SUBDOMAIN.ghe.com"
  ```

Migrators need a `GH_PAT` with `repo`, `read:org`, and `workflow` scopes. This role does not grant permission to reclaim mannequins.

References:

* [Manage access](https://docs.github.com/en/migrations/ado/manage-access)
* [Granting the migrator role](https://docs.github.com/en/migrations/ado/granting-the-migrator-role)

## Migration

### Pre-migration checklist

**Environment verification**

* Supported GitHub Enterprise Cloud organization is configured.
* Operator is an organization owner or approved migrator; PAT scopes and applicable SSO authorization are verified.
* Target repository name and visibility are approved; **the target repository does not already exist**.
* Teams, permissions, and security controls are reviewed.

**Communication**

* Stakeholders are notified 24 or 48 hours prior.
* Migration window is scheduled.
* Support channels are established.
* Rollback procedures are documented.

**Source environment**

* Open PRs and active pipelines are reviewed; source freeze and cutover window are agreed.
* Final backup is completed.
* Migration tools are tested.
* Network connectivity is verified.
* [Migration-data matrix](#migration-data-and-customer-actions) and validation responsibilities are reviewed.

### Migration order strategy

Consider these approaches:

* **Low-risk first:** Start with the least critical repositories.
* **High-value first:** Migrate the most important repositories early.
* **Size-based:** Migrate small repositories first to identify issues.
* **Team-based:** Migrate by development team to minimize coordination.

A recommended order is:

1. Test/sandbox repositories
2. Documentation repositories
3. Libraries and shared components
4. Application repositories
5. Critical production repositories

Adjust that order for pipeline dependencies. During inventory, classify pipelines as self-contained YAML, YAML with shared templates, or classic. Self-contained pipelines can move independently. If an application pipeline references centralized Azure Repos templates through a YAML repository resource with `type: git`, migrate the application repository first and leave the template repository readable in ADO during the initial rewiring. Verify template resolution in an end-to-end trial before scheduling the wave. If the template repository later moves to GitHub, treat it as a separate wave: inventory all consumers, update their resource types and repository references, authorize the new connection, and validate builds before retiring the ADO template source.

### Source freeze and cutover

1. Agree and announce a production freeze window with repository and pipeline owners. Stop pushes, merges, branch/tag changes, and automation that writes to the source; keep the ADO repository **readable** by GEI and the validation tools.
2. Record the final source baseline, including default branch, expected refs, and relevant PRs, and keep an approved backup. Prefer restricting write access to disabling the repository before migration: disabling it can also prevent migration and validation reads.
3. Migrate to a **new** target repository. GEI creates the repository; do not pre-create it. [Validate the result](#validate-the-migration) and obtain repository-owner sign-off before directing developers and integrations to GitHub.
4. Keep the ADO source read-only for the agreed retention/rollback period. [Disable it](#disable-the-ado-repository) only after validation and cutover if the customer approves and the rollback plan permits it.

The factory's GEI flow is a one-time migration, **not an incremental synchronization service**. Changes made during or after migration are not automatically copied. If the freeze is broken, stop cutover and agree with the customer whether to reconcile the missing changes manually or repeat the migration to a new available target. Preserve and assess any changes already made on GitHub; deleting an existing target requires explicit approval and an appropriate backup. See [GitHub's migration guidance](https://docs.github.com/en/migrations/ado/migrate-your-repositories-from-azure-devops-to-github).

### Execute migration

Run the migration script for your shell:

* Bash: `./2_migration.sh`
* PowerShell: `./2_migration.ps1`

The scripts submit and monitor migration requests; once accepted, GitHub's backend performs the migration. Increasing the operator VM's CPU does not directly accelerate that backend work, although local or network problems can still affect submission and other local steps.

Submitting many repositories does **not** mean all are migrating at once. GitHub controls service-side concurrency and may queue jobs; launching more scripts does not guarantee more active migrations. Do not promise a fixed concurrency number from an anecdotal observation: confirm current service limits with GitHub and use trial runs to estimate batch timing.

### Check migration status

Monitor progress and confirm completion for each repository. A migration ID confirms submission, not success. If using `--queue-only`, wait for the final status separately and review the **Migration Log** in each destination repository for warnings and failures.

**Check status by migration ID**

* GitHub Enterprise Cloud **without Data Residency**: `gh ado2gh wait-for-migration --migration-id <migration-id>`
* GitHub Enterprise Cloud **with Data Residency**: `gh ado2gh wait-for-migration --migration-id <migration-id> --target-api-url "https://api.SUBDOMAIN.ghe.com"`

**Optional: monitor migrations with the [gh-migration-monitor extension](https://github.com/mona-actions/gh-migration-monitor/tree/main)**

* Supported for GitHub Enterprise Cloud **without Data Residency**:
  1. Install the extension with `gh extension install mona-actions/gh-migration-monitor`.
  2. Provision `GHMM_GITHUB_TOKEN` using the approved secret mechanism, then launch the monitor without putting the token in a command argument: `gh migration-monitor --organization "{github-org}"`.
* The extension does not support GitHub Enterprise Cloud with Data Residency.

### Validate the migration

Run the validation script for your shell:

* Bash: `./3_post_migration_validation.sh`
* PowerShell: `./3_post_migration_validation.ps1`
* For **GitHub Enterprise Cloud with Data Residency**, ensure the GitHub CLI is authenticated against and uses the Data Residency hostname before running post-migration validation scripts. Validate the downloaded script's host support in a trial.
* To authenticate the GitHub CLI against the Data Residency hostname, run `gh auth login --hostname <github-dr-host>`.

#### What the factory validator checks

The following describes the Bash and PowerShell validators in the [reviewed factory archive revision](https://github.com/Azure/cloud-accelerate-factory/blob/8e2811d798fa9e1f866bde1a99f2b812785d61bd/GITHUB/ADO-GITHUB/Migration-ADO-GITHUB.zip). Other versions can differ; inspect the downloaded script and its output before relying on these thresholds.

* The scripts compare the **returned** branch names and counts and print the source and target default branch names. Review differences and ensure the API responses cover the expected branches.
* If both returned branch counts are **10 or fewer**, they check commit counts and latest commit SHA for each source branch also present on GitHub.
* If either returned branch count is **greater than 10**, they check commit count and latest SHA for **only the GitHub default branch**, provided it exists on both sides. They do not sample 10 branches. A missing branch is logged and skipped for commit/SHA comparison.
* These checks do not compare every commit identity or establish PR, policy, permission, tag, or LFS-object parity. Review warnings, migration logs, and the remaining data separately before sign-off.
* Compare expected branches and tags from the source baseline against the target, even when GEI reports success. A missing expected ref blocks cutover unless the repository owner explicitly accepts and records the exception and its impact.

For a deeper Git-only comparison, this repository's separate [Compare-GitRepositories.ps1](../scripts/Compare-GitRepositories.ps1) compares branch and tag refs, reachable commit identities, default branch, and LFS pointers across temporary mirror clones. See the [Git validation procedure](migration-plan.md#git-validation) for usage and limitations. It requires Git, Git LFS, and approved source/target read access. It does **not** verify LFS payload availability or PR and policy metadata; it is not the factory archive's validator.

### Migration limitations

Check these limits during inventory and confirm findings in a trial. See [GitHub's migration scope and limitations](https://docs.github.com/en/migrations/ado/understand-migrations-from-azure-devops-to-github) for the full list and current limits.

| Check | Published limit | Preflight action |
| --- | --- | --- |
| Individual Git file | 400 MiB during GEI; 100 MiB for normal Git pushes | Identify large blobs in history. If Git LFS is needed, plan a separate payload transfer and verify availability after migration. |
| Git reference name | 255 bytes | Check the byte length of branch and tag ref names, not the character count. Resolve overlong refs with the owner and verify the resulting expected refs on GitHub. |
| Single Git commit | 2 GiB | Investigate unusually large commits during the trial; confirm the cause before proposing a history rewrite. |
| Single push | 2 GiB | Confirm a pack-size failure in the migration log. An uncompressed file total does not establish the size of the packed push. See [2 GiB push limit](#2-gib-push-limit). |

If a limit blocks migration or leaves required data missing, agree on a supported mitigation with the customer and rerun validation. Engage GitHub Support or the migration partner when the appropriate mitigation is unclear.

### Azure Pipelines and Boards integration

#### Pipeline rewiring

Repository migration does **not** convert an Azure Pipeline into GitHub Actions. The existing pipeline remains in Azure DevOps; rewiring changes its repository connection to the migrated GitHub repository. A YAML pipeline file is Git content, but its ADO pipeline definition, service connection, triggers, and permissions still need review.

Rewiring changes an existing ADO pipeline. Obtain approval, record the original repository connection and trigger settings, and test with a dedicated non-production pipeline before changing production. See the [pipeline demonstration and acceptance](#pipeline-demonstration-and-acceptance) walkthrough, which uses a YAML pipeline. Validate UI-defined triggers separately with the specific extension version. Route classic releases with direct artifact-clone dependencies to a separate assessment; do not assume `rewire-pipeline` supports them. Validate any proposed API-based alternative in a trial before using it.

Install the Azure Pipelines app in the target GitHub organization:

> **Note:** For GitHub Enterprise Cloud with Data Residency, install the Azure Pipelines app from [the GHE.com app page](https://SUBDOMAIN.ghe.com/apps/external-app/azure-pipelines).

1. For GitHub.com, open the [Azure Pipelines app installation page](https://github.com/apps/azure-pipelines/installations/new). Have an authorized installer install the app in the target organization and grant it access only to the approved repositories. For Data Residency, use the GHE.com app page above. Alternatively, in GitHub navigate to **Organization → Settings → Third-party Access → GitHub Apps → Azure Pipelines**.
2. The app redirects to Azure DevOps. Select the appropriate organization and project, then select a repository to activate the service connection. When the pipeline wizard reaches the Configure Pipeline page, you can exit without creating another pipeline.
3. In Azure DevOps, open **Project Settings → Service Connections**, select the new service connection, and record its ID. Verify that the pipeline is authorized to use it.

The GitHub App installation controls which GitHub repositories the integration can access; the ADO service connection authorizes pipelines to use that integration for checkout. Access to the connection is not a restriction to one repository: verify which repositories users with access can select. Authorize only the intended pipelines rather than granting access to all pipelines. If sharing is approved, use **Security → Project Permissions** to add only the required projects. Verify that each approved project sees the same connection GUID and that the intended pipelines are authorized in each project.

Rewire a pipeline to GitHub Enterprise Cloud without Data Residency:

```shell
gh ado2gh rewire-pipeline --ado-org "<ADO_ORG_NAME>" --ado-team-project "<ADO_PROJECT_NAME>" --ado-pipeline "<ADO_PIPELINE_NAME>" --github-org "<GITHUB_ORG_NAME>" --github-repo "<GITHUB_REPO_NAME>" --service-connection-id "<SERVICE_CONNECTION_ID>"
```

Rewire a pipeline to GitHub Enterprise Cloud with Data Residency:

```shell
gh ado2gh rewire-pipeline --ado-org "<ADO_ORG_NAME>" --ado-team-project "<ADO_PROJECT_NAME>" --ado-pipeline "<ADO_PIPELINE_NAME>" --github-org "<GITHUB_ORG_NAME>" --github-repo "<GITHUB_REPO_NAME>" --service-connection-id "<SERVICE_CONNECTION_ID>" --target-api-url "https://api.SUBDOMAIN.ghe.com"
```

##### Validate rewiring permissions

Run these checks in a representative sandbox before production approval. For each automated negative test, remove only the named permission and keep the PAT scopes and other grants unchanged. After each test, verify the pipeline still points to the intended source or restore the sandbox baseline before continuing.

| Scenario | Expected result |
| --- | --- |
| Automation identity can edit the pipeline and use the service connection | Rewiring succeeds and the pipeline points to the approved repository and connection. |
| Automation identity cannot edit the pipeline but can use the connection | Rewiring is denied and the pipeline definition is unchanged. |
| Automation identity can edit the pipeline but cannot use the connection | Rewiring is denied and the pipeline definition is unchanged. |
| A pipeline editor without service-connection access tries to change the source in the ADO UI | The repository change is blocked. Test this in the target environment's configuration; do not assume customer-specific behavior applies elsewhere. |
| An authorized operator checks repository selection and any shared projects | Only approved GitHub repositories are available through the installation. Where shared, the same connection GUID is visible and usable by the intended pipelines in approved projects. |

Record the environment, extension version, PAT scopes (never the token), effective grants, and actual results. Establish the minimum by reducing scopes in the sandbox and rerunning the required operations. If a disallowed change succeeds or an unintended repository is available, pause production rewiring until the access is corrected and the negative test passes. See [Manage security in Azure Pipelines](https://learn.microsoft.com/en-us/azure/devops/pipelines/policies/permissions?view=azure-devops) for permission and role details.

##### Pipeline demonstration and acceptance

1. Prepare an approved sandbox ADO repository and a dedicated YAML pipeline with a harmless build and no production deployment credentials. Record its source, YAML path, default branch, triggers, service connection, and a successful baseline build.
2. Migrate the sandbox repository to a new GitHub target and verify its Git content. Install/configure the Azure Pipelines app for that target, obtain an approved service connection, and complete the [permission trial](#validate-rewiring-permissions).
3. Run the appropriate `rewire-pipeline` command above **only for the sandbox pipeline**. In ADO, confirm the pipeline now points to the intended GitHub organization, repository, branch, YAML path, and service connection.
4. Run the pipeline manually, then make an approved test push and open a test PR in the sandbox. Verify CI and PR triggers and build results. Where applicable, confirm centralized templates resolve, artifacts publish to the expected ADO location, and the pipeline can still use its existing ADO NuGet feeds. Azure Repos policies do not enforce merges on GitHub: compare the resulting GitHub protections or rulesets with the source, recreate any gaps, and verify that the required Azure Pipelines status check blocks a sandbox merge when it is missing or failing and clears that gate when it passes. Correct and retest any differences.
5. Record the results and owner sign-off. If the demo fails, restore the saved source connection and trigger configuration under the pipeline owner's approved rollback procedure, then verify the pipeline again. Apply the same assessment and approval separately before production rewiring.

See [Connect Azure Pipelines to GitHub](https://learn.microsoft.com/en-us/azure/devops/pipelines/repos/github) for integration and trigger details.

#### Azure Boards integration

Configure Azure Boards integration using either the CLI or GitHub App.

1. **CLI integration**

   This approach uses the `integrate-boards` command to create the GitHub connection and integrate the repository with Azure Boards. Configure the required PAT permissions as described in the [GitHub PAT](#github-pat) and [Azure DevOps PAT](#azure-devops-pat) sections.

   Run:

   ```shell
   gh ado2gh integrate-boards --ado-org "{ado_org}" --ado-team-project "{ado-team-project}" --github-org "{github-org}" --github-repo "{github-repo}"
   ```

2. **GitHub App integration**

   > **Note:** For GitHub Enterprise Cloud with Data Residency, install the Azure Boards app from [the GHE.com app page](https://SUBDOMAIN.ghe.com/apps/external-app/azure-boards).

   1. For GitHub.com, open the [Azure Boards app installation page](https://github.com/apps/azure-boards/installations/new) and install the app in the target organization. For Data Residency, use the GHE.com app page above. Alternatively, in GitHub navigate to **Organization → Settings → Third-party Access → GitHub Apps → Azure Boards**.
   2. Click **Configure**, select the Azure DevOps organization and project, and authorize the connection.
   3. Select the repositories to integrate and save the configuration. This creates a **GitHub Connection** in Azure DevOps.
   4. In Azure DevOps, verify the connection under **Project Settings → GitHub Connections**.

3. **Link GitHub activity to Azure Boards work items**

   From a GitHub commit, pull request, branch, or issue, reference the Azure Boards work item ID (for example, `AB#123`). See [Link GitHub activity to work items](https://learn.microsoft.com/en-us/azure/devops/boards/github/link-to-from-github?view=azure-devops#use-ab-to-link-from-github-to-azure-boards-work-items).

> **Notes:**
>
> * Existing Azure DevOps pull request links may remain available as historical references on Azure Boards work items.
> * Newly migrated repositories are not automatically added to an existing GitHub Connection. Add them through the GitHub App configuration or programmatically using the [Azure DevOps GitHub Connections REST API](https://learn.microsoft.com/en-us/rest/api/azure/devops/wit/github-connections?view=azure-devops-rest-7.2).
> * A GitHub App–based Azure Boards integration connects to only one Azure DevOps organization per app installation. See [Connect to multiple Azure DevOps organizations](https://learn.microsoft.com/en-us/azure/devops/boards/github/connect-to-github?view=azure-devops#connect-to-multiple-azure-devops-organizations).
> * Azure DevOps Services supports up to [2,000 GitHub repository connections](https://learn.microsoft.com/en-us/azure/devops/boards/github/?view=azure-devops) per connection; a user can connect up to [1,000 GitHub repositories](https://learn.microsoft.com/en-us/azure/devops/boards/github/connect-to-github?view=azure-devops) to an Azure Boards project.

## Post-migration activities

### User identity mapping (mannequins)

Only a target organization owner can reclaim mannequins; a migrator must ask an owner to perform this step.

1. **GitHub.com**
   1. Generate the CSV: `gh ado2gh generate-mannequin-csv --github-org "{github-org}"`.
   2. Map each mannequin to the correct GitHub user in the CSV.
   3. Reclaim mannequins: `gh ado2gh reclaim-mannequin --github-org "{github-org}" --csv "$CSV_FILE" --skip-invitation`.
2. **GHE.com with data residency**
   1. Generate the CSV: `gh ado2gh generate-mannequin-csv --github-org "{github-org}" --target-api-url "https://api.SUBDOMAIN.ghe.com"`.
   2. Map each mannequin to the correct GitHub user in the CSV.
   3. Reclaim mannequins: `gh ado2gh reclaim-mannequin --github-org "{github-org}" --csv "$CSV_FILE" --skip-invitation --target-api-url "https://api.SUBDOMAIN.ghe.com"`.

### Developer migration verification checklist

**Access**

* Can authenticate to GitHub using SSO and access the target organization.
* Can see the migrated repositories and has the expected team membership.

**Repository content**

* Repository is accessible in the GitHub web interface.
* All expected branches, files, and commit history are present.
* Expected Git tags are present. ADO release definitions remain in ADO and require separate validation.
* README and documentation display correctly.

**Local development**

* Clone the repository: `git clone https://<github-host>/<org>/<repo>.git`.
* Update existing local clones and verify the remote:

  ```shell
  git remote set-url origin https://<github-host>/<org>/<repo>.git
  git remote -v
  ```

* Verify that authentication works for GitHub pull and push operations.
* Verify that developers can check out the required branches.

**Workflow and integration**

* In an approved sandbox or with repository-owner approval, create and push a test branch. Do not merge test content without review:

  ```shell
  git checkout -b test-migration-verification
  echo "Migration test" >> test-file.txt
  git add test-file.txt
  git commit -m "Test commit post-migration"
  git push origin test-migration-verification
  ```

* Verify pull-request creation and the expected code-review requirements.
* Verify branch protections, merge options, Azure Pipelines triggers, and required status checks.

**Security and permissions**

* Users can perform the expected actions (read, write, or admin).
* Users cannot access repositories outside their intended scope.

### Disable the ADO repository

Only after migration validation and cutover, and with customer approval, disable the source repository if this is compatible with the retention and rollback plan. Do not use this command as the pre-migration write freeze: validation and migration still need source read access.

```shell
gh ado2gh disable-ado-repo --ado-org "<ADO_ORG_NAME>" --ado-team-project "<ADO_PROJECT_NAME>" --ado-repo "<ADO_REPO_NAME>"
```

### Update the Git remote

To switch the remote origin from ADO to GitHub, run `git remote set-url origin "<GitHub repository URL>"`.

## Troubleshooting guide

### Authentication failures

**Issue:** Migration fails due to token permissions.

**Resolution:**

* Verify [GitHub](#github-pat) and [Azure DevOps](#azure-devops-pat) token permissions and scopes.
* Confirm the GitHub identity is an organization owner or approved migrator and the PAT is SSO-authorized for the target organization where required.
* Ensure authentication uses the correct GitHub Enterprise Cloud hostname, including the Data Residency hostname when applicable.

### Mannequin resolution

**Issue:** Users still appear as mannequins after migration.

**Resolution:**

Follow [user identity mapping](#user-identity-mapping-mannequins) to generate the CSV and confirm that an organization owner performs reclamation.

Update the `target-user` column in `mannequins.csv`. For example:

| mannequin-user | mannequin-id | target-user |
| --- | --- | --- |
| john-mannequin | MDQ6VXNlcjEyMw==, | john.doe |
| jane-mannequin | CDQ6VXNlcjEyMw==, | jane.smith |

Apply the mapping:

```shell
gh ado2gh reclaim-mannequin --github-org "$GITHUB_ORG" --csv mannequins.csv --skip-invitation
```

For GitHub Enterprise Cloud with Data Residency, use the appropriate Data Residency API endpoint:

```shell
gh ado2gh reclaim-mannequin --github-org "$GITHUB_ORG" --csv mannequins.csv --skip-invitation --target-api-url https://api.SUBDOMAIN.ghe.com
```

### Repository migration timeout

**Issue:** A migration is taking longer than expected or appears stalled.

**Resolution:**

1. [Check the migration ID and final status](#check-migration-status) first; do not resubmit a queued or in-progress job.
2. Review the migration log and [GitHub Status](https://www.githubstatus.com/). For Data Residency, also check the applicable regional status page, such as [US](https://us.githubstatus.com/), [EU](https://eu.githubstatus.com/), or [Australia](https://au.githubstatus.com/).
3. If the job failed, inspect any partial target and agree on an available target and retry plan with the customer. Do not delete or overwrite a target automatically.
4. If the cause remains unclear, open a support ticket.

### 2 GiB push limit

**Issue:** The migration log reports `fatal: pack exceeds maximum allowed size (2.00 GiB)`, possibly with a remote unpack failure. An unpack failure or remote hangup alone is not enough to diagnose the size limit; check the full log.

GitHub limits a **single push** to 2 GiB. This differs from repository size and the separate limit on individual files in regular Git: GitHub warns above 50 MiB and blocks files above 100 MiB. Splitting a push or commit does not fix a file that exceeds the individual file limit. Consider Git LFS or an approved external location for required large files; GEI does not transfer LFS payloads.

#### Preserve and investigate

1. Stop retries and record the migration ID, final status, log, source repository, default branch, and expected branches and tags. If the log includes `refs/github-services/chunked-upload/<commit-sha>`, treat that SHA as a **candidate checkpoint**, not proof that the commit itself exceeds 2 GiB. Investigate it and the preceding history.
2. Obtain owner approval and create an independent, protected backup of the original repository before any rewrite. A mirror clone captures Git refs and history, but not ADO PRs, policies, permissions, or LFS payloads; preserve those separately under the customer's backup plan. Verify the backup's expected branches, tags, default branch, history, and LFS objects.
3. Create a separate ADO test repository from the backup, for example by [importing into a new or empty repository](https://learn.microsoft.com/en-us/azure/devops/repos/git/import-git-repository). Verify its refs, default branch, and needed LFS objects before changing it. An import or mirror push is not a complete backup of ADO metadata. If a copy or push hits an ADO size limit, investigate an approved import or transfer method; do not assume it bypasses every limit.
4. Inspect the candidate in a clean clone of the test repository. Replace `<commit-sha>` with the SHA from the log:

   ```shell
   git show --no-patch --format=fuller <commit-sha>
   git diff-tree --root --no-commit-id -r -m --raw <commit-sha>
   git ls-tree -r -l <commit-sha>
   git count-objects -vH
   ```

   `diff-tree` lists changes, including separate comparisons for merge parents; `ls-tree` reports blob sizes in the resulting tree. Inspect a specific blob with `git cat-file -s <blob-sha>`. Deleted paths do not have a new blob. Blob sizes, duplicate blobs, compression, delta reuse, and objects already present on the remote affect the resulting pack differently. In particular, `size-pack` is the size of local pack files for the repository, **not** the size of one commit or of GEI's next push.
5. Decide with the repository owner whether the problem is cumulative history, an oversized individual commit, or unwanted large files in history. If the evidence is inconclusive, reproduce in a trial and consult GitHub Support rather than assuming a particular commit is the cause.

#### Choose a remediation

* **Cumulative history, without one oversized commit:** For a **direct Git migration**, [GitHub's staged-push procedure](https://docs.github.com/en/get-started/using-git/troubleshooting-the-2-gb-push-limit#splitting-up-a-large-push) pushes intermediate commits before remaining refs; reduce the interval if a stage exceeds the limit. It does not rewrite history. This is a separate Git-only migration, not a way to pre-seed a GEI target: GEI requires a new target repository and also migrates supported PR data and other metadata. If GEI is required, use trial results and engage GitHub Support for a supported GEI path.
* **One oversized commit, with its content required:** On the test copy, [split the commit into smaller commits](#split-a-commit-on-the-test-copy), provided the affected history can safely be rewritten. A target around 1.5 GiB per batch may leave headroom, but raw file sizes do not guarantee the packed push will be below 2 GiB. Test the actual migration.
* **Unneeded files in history:** With explicit approval to remove the content, use [GitHub's history-removal guidance](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-large-files-on-github#removing-files-from-a-repositorys-history). For an earlier commit, GitHub recommends `git filter-repo`. After installing it, the following example removes a repository-relative path from history in a **fresh test clone**:

  ```shell
  git filter-repo --invert-paths --path "<path-to-unneeded-file>"
  ```

  Include additional `--path` arguments for historical names or locations and validate every affected ref. This removes content from the rewritten history and working tree; save any required files outside the clone first. `git filter-repo` may remove the `origin` remote as a safety measure; verify the destination before any publication. Deleting the files in a later commit alone does not remove them from earlier history. For a file in the latest unpushed commit, the linked guide also describes removing it from the index and amending that commit.
* **Discard all history:** Starting a new repository from the current files is a last-resort, Git-only alternative described in the [2 GiB guidance](https://docs.github.com/en/get-started/using-git/troubleshooting-the-2-gb-push-limit#starting-from-scratch). It loses history and is not equivalent to a GEI migration; require explicit owner acceptance.

#### Split a commit on the test copy

Rewriting changes commit IDs and can affect signed commits and tags, branches, open PRs, links, automation, and other clones. Agree on a freeze, affected refs, permissions, rollback, and collaborator recovery before any production change. A single-branch interactive rebase is appropriate only after confirming the affected commits belong to one branch and there are no subsequent merges; shared or merged history requires a separately designed rewrite across all affected refs. Do not silently flatten merges or leave other branches and tags pointing to the original oversized history.

1. In a clean, fully fetched working clone of the test repository, check out the affected branch. Record its original tip and verify the backup independently. For a non-root, non-merge candidate, start `git rebase -i <commit-sha>^`, mark the candidate `edit`, and save. For a root commit, or if the topology cannot safely be handled this way, stop and develop a separately tested plan.
2. When rebase stops at the commit, run `git reset HEAD^`. This moves the branch back one commit while retaining the changes in the working tree; it does not keep them staged.
3. Stage and commit approved groups of paths, including deletions and renames, using `git add -A -- <path>...` followed by `git commit -m "<batch description>"`. Inspect `git diff --cached` and `git status` for each batch. Commit every intended change without including unrelated files.
4. Run `git rebase --continue` and resolve any conflicts carefully. If the rewrite cannot be completed safely, use `git rebase --abort`; do not delete untracked files to resolve a conflict.
5. Compare the final tree with the recorded original tip, for example with `git diff --exit-code <original-tip> HEAD`, and verify the new history, all affected refs, and LFS pointers. A matching final tree alone does not prove that intermediate history, metadata, or other branches are correct.
6. Publish only to the approved **test** branch. Verify the remote and record its current branch SHA, then use an explicit lease to avoid overwriting a concurrent change:

   ```shell
   git push --force-with-lease=refs/heads/<branch>:<expected-remote-sha> origin HEAD:refs/heads/<branch>
   ```

   A rejected lease or branch policy is a stop signal: investigate and obtain any required approval instead of forcing through it. Do not use IDE sync or merge the old history back into the rewritten branch.

#### Retry and cut over

1. Run a GEI trial from the remediated test repository into a **new, unused** test target. Add the Data Residency `--target-api-url` when applicable. Check final status and migration logs, not just submission:

   ```shell
   gh ado2gh migrate-repo --ado-org "<ADO_ORG_NAME>" --ado-team-project "<ADO_PROJECT_NAME>" --ado-repo "<TEST_ADO_REPO>" --github-org "<TEST_GITHUB_ORG>" --github-repo "<NEW_TEST_REPO>"
   ```

2. Validate content, branch and tag reachability, default branch, LFS payloads, and applicable PR and policy outcomes. A copied ADO repository may not carry the original PRs or policies, so a successful copy-based trial does not validate their production migration. If the same error remains, investigate other commits or refs and repeat the trial; contact GitHub Support if needed.
3. Before production, obtain explicit owner sign-off on the chosen source, data and PR impact, rewrite, freeze, recovery plan, and target name. Keep the independent original backup unchanged. A rewritten test copy is not automatically equivalent to the original ADO source for GEI metadata; assess the trade-off before selecting it as a migration source.
4. If owners approve rewriting the original ADO repository, perform the tested rewrite during the freeze using an approved, ref-specific publication plan and verify the resulting source before running GEI. Coordinate existing clones and outstanding work so old history is not reintroduced; restore temporary permissions afterward. Do not claim the rewritten production repository itself is an untouched rollback copy.
5. Migrate to an available target, review final status and logs, and perform the [migration validation](#validate-the-migration) and owner sign-off before cutover. GEI does not perform delta migrations; account for any writes made after the snapshot or freeze.

### Access denied or permission denied

**Issue:** Migration fails due to insufficient permissions.

**Resolution:**

* Verify GitHub and Azure DevOps token permissions and scopes.
* Confirm the token identities can access the required source and target resources.
* Check SSO authorization and the GitHub hostname used by the CLI.

### Repository already exists

**Issue:** The target repository name conflicts with an existing repository.

**Resolution:**

* Confirm whether the target repository already exists and choose an available name for the GEI migration.
* Archiving an existing repository does **not** free its name. Do not delete it unless its owner explicitly approves and required data has been preserved.

### Pull-request migration failure

**Issue:** Pull requests fail to migrate as expected.

**Resolution:**

* Review the repository's migration log, source access, and reported PR warnings.
* After migration, have an organization owner review and [reclaim mannequins](#user-identity-mapping-mannequins) where appropriate. Mannequin reclamation is a post-migration identity task, not a prerequisite for migrating open PRs.
* If data remains missing, agree on manual remediation or a new migration target before retrying.

### Branch protection or ruleset conflicts

**Issue:** Migration fails due to ruleset or branch-protection conflicts.

**Resolution:**

* Identify the conflicting control from the migration log. For applicable organization or enterprise rulesets, use the approved **Repository migrations** bypass described in [GitHub Governance considerations](#github-governance-considerations).
* Obtain owner approval for any other narrowly scoped temporary change. Verify the intended protections after migration; do not disable controls broadly.

### PowerShell execution policy

**Issue:** A PowerShell script cannot be run because of the execution policy.

**Resolution:** In the current PowerShell process, run `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass`.

### Rollback process

If critical issues arise during migration:

1. **Pause and assess**
   * Pause new migration submissions and assess any active migrations.
   * Notify stakeholders and assess the impact.
2. **Roll back**
   * Preserve and assess any changes already made on GitHub; reconcile them with the source as agreed before reopening ADO for writes.
   * Restore Azure DevOps access according to the approved rollback plan and notify teams.
   * Do not delete a GitHub repository without explicit owner approval and an appropriate backup.
3. **Plan recovery**
   * Analyze the failure cause, update the migration plan, and reschedule as appropriate.

### Abort or cancel a migration

To abort a migration, run the command for the target environment:

* GitHub Enterprise Cloud **without Data Residency**: `gh ado2gh abort-migration --migration-id "MIGRATION-ID"`
* GitHub Enterprise Cloud **with Data Residency**: `gh ado2gh abort-migration --migration-id "MIGRATION-ID" --target-api-url "https://api.SUBDOMAIN.ghe.com"`

### GitHub Marketplace app installation issues

**Issue:** A 403 error occurs while installing the Azure Pipelines GitHub App.

**Resolution:** Verify the target GitHub host and organization, confirm the installer is authorized for that organization, and check whether enterprise policy restricts the app or requires approval. Use the appropriate direct installation link in [Pipeline rewiring](#pipeline-rewiring) and involve an enterprise admin if policy requires their approval or the installer cannot proceed.

**Issue:** A 404 error occurs while installing the Azure Pipelines app.

**Resolution:** Open the [Azure Pipelines app installation page](https://github.com/apps/azure-pipelines/installations/new).

### GitHub organization ID not found

**Issue:** The CLI reports that it failed to look up the GitHub organization name.

**Resolution:**

* Check PAT permissions under **Settings → Personal access tokens → Tokens (classic)** and confirm the token identity has the required organization access.
* Confirm commands use the correct GitHub Enterprise Cloud or Data Residency API endpoint.

### SSO authorization error when granting the migrator role

When granting the migrator role on GitHub.com or GHE.com, the command may report:

> **Error:** Resource protected by organization SAML enforcement. You must grant your Personal Access token access to this organization.

Sign in through the identity provider, then open [classic token settings on GitHub.com](https://github.com/settings/tokens). Alternatively, on the correct GitHub hostname, navigate to **Settings → Developer settings → Personal access tokens → Tokens (classic)**. For the PAT, choose **Configure SSO → Authorize** for the target organization. The identity granting the migrator role must be an organization owner; the identity running a migration must be an owner or have the migrator role.

## References

* [Manage access and PAT scopes](https://docs.github.com/en/migrations/ado/manage-access)
* [Prepare for an ADO-to-GitHub migration](https://docs.github.com/en/migrations/ado/prepare-for-your-migration-from-azure-devops-to-github)
* [Configure IP allow lists](https://docs.github.com/en/migrations/ado/manage-access#configure-ip-allow-lists-on-github)
* [Migrate repositories from Azure DevOps to GitHub](https://docs.github.com/en/migrations/ado/migrate-your-repositories-from-azure-devops-to-github)
* [Understand migration scope and limitations](https://docs.github.com/en/migrations/ado/understand-migrations-from-azure-devops-to-github)
* [Troubleshooting the 2 GiB push limit](https://docs.github.com/en/get-started/using-git/troubleshooting-the-2-gb-push-limit)
* [About large files and removing files from history](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-large-files-on-github#removing-files-from-a-repositorys-history)
* [GEI Migration Failure — 2GB Pack Size Limit Remediation Runbook, Sreevardhana Vejendla](https://sreehub16.github.io/posts/gei-2gb-push-limit-remediation/)