# Generate monitoring from the contract

Demo code for part 4 of the series "Scalable Ops for data platforms": [generate monitoring from the contract](https://shpend-kelmendi.ch/2027/01/01/generate-monitoring-from-contract). The folders `.github`, `pipeline`, `pipeline-identity`, `contract-store` and `runner-databricks` belong to part 5, the folders `ingestion`, `serving` and `examples/chain` to part 6. Both follow.

This is a demo to read and to try out, not a module to use in production as it is.

Each data product deploys its own monitoring into one shared health model:

```text
platform/                 health model, shared resources, result table      one state
products/<name>/          contract + module call: entity, signals, links    one state per product
        └── the contract is also copied to a storage container, the runner notebook reads it there: one row per rule in ContractResult_CL
                                                    │
                          Azure Monitor health model reads the table
```

Each folder in `products/` stands for the repository of one data product. The platform is plain Terraform: a contract describes data products only.

**Status (2026-12-31):** deployed in a private subscription with this layout, one state for the platform and one per product. The three rules with cron schedules on Azure Databricks, the rules on Microsoft Fabric, the whole chain, and a product that depends on another one reached the expected states with the Data Contract CLI 1.3.1. The weekday and monthly schedules and the comparison of gold with raw are tested locally only. Skipping a broken contract is tested on Azure Databricks, not on Fabric. The way through the container is tested on both: the external volume with a contract from the pipeline template, the shortcut with a contract uploaded by hand. `prerequisites/` is new and not deployed yet: my demo used existing resources with the same names. `runner-databricks/` is tested with `terraform test` only: in my demo, I started the notebook by hand.

## Files

| Path | Purpose |
|---|---|
| `prerequisites/` | The resources that the platform stack expects: Log Analytics, endpoint, storage account, Key Vault, Event Hubs |
| `platform/` | Health model, shared resources, result table and data collection rule |
| `contract-store/` | One container for all contracts, and the external volume that the runner reads on Azure Databricks |
| `runner-databricks/` | The runner as an hourly job on Azure Databricks, with its own identity |
| `contract-store/connect-fabric.sh` | The same container for Microsoft Fabric, through a shortcut |
| `modules/data-product/` | The generator. Owned by the platform team, called by every product |
| `modules/data-product/ingestion/` | One query per shared source: did enough data arrive for a product? |
| `products/` | Sales report (Azure Databricks) and stock levels (Microsoft Fabric) |
| `examples/starter/` | Starter contract with three rules, to copy |
| `examples/monthly/` | Contract only: one load per month, the contract is on gold, two rules look back at raw |
| `examples/returns/` | The third product, for the "add a product" step. Depends on the sales report |
| `modules/data-product/serving/` | One query per way to serve data: do the requests for a product succeed? |
| `examples/ingestion/` | Contracts only: two products on one event hub and one behind Data Factory |
| `examples/chain/` | The whole chain for shipments: event hub, Application Insights, and a script that sends events and calls a small API |
| `runner/contract_runner.py` | The runner, the same file on both platforms |
| `runner/notebook_*.py` | Thin notebooks: Spark session, token, addresses |
| `runner/seed_databricks.py` | Writes the sales table and breaks it on request |
| `runner/seed_returns_databricks.py`, `runner/seed_shipments_databricks.py` | Healthy tables for returns and shipments |
| `tests/` | Tests of the runner without a cloud |

## Test locally

```bash
(cd prerequisites && terraform init && terraform test)
(cd platform && terraform init && terraform test)
(cd modules/data-product && terraform init && terraform test)
(cd contract-store && terraform init && terraform test)
(cd runner-databricks && terraform init && terraform test)
(cd pipeline && terraform init -backend=false && terraform test)
(cd pipeline-identity && terraform init && terraform test)

python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt    # Spark also needs Java 17
pytest tests
```

Expected: every `terraform test` succeeds, and `34 passed` for the runner.

## Deploy

You need an Azure subscription, Terraform 1.9 or later, and a workspace on Azure Databricks or Microsoft Fabric for the runner. The stacks create resources that cost money: mainly the Event Hubs namespace, which is billed per hour, the signals of the health model, and one runner job per hour.

There are two parts:

| Part | Who | How often |
|---|---|---|
| Set up the platform | The platform team, with a login that may assign roles | Once |
| Deploy a product | The pipeline of the product, through the template | With every change of a contract |

### Set up the platform, once

The first setup runs by hand, because it creates the identity that the pipelines use. Read every plan before you apply it.

```bash
az account show    # the right subscription?
deploy() { terraform -chdir="$1" init && terraform -chdir="$1" plan -out tfplan && read -p "Apply? Enter, or Ctrl+C " && terraform -chdir="$1" apply tfplan; }
out() { terraform -chdir="$1" output -raw "$2"; }

export TF_VAR_subscription_id="<subscription-id>"

# 1. The shared resources
deploy prerequisites
export TF_VAR_resource_group_name=$(out prerequisites resource_group_name)
export TF_VAR_storage_account_id=$(out prerequisites storage_account_id)
export TF_VAR_state_storage_account_id=$TF_VAR_storage_account_id
export TF_VAR_endpoint=$(out prerequisites dq_ingestion_endpoint)

# 2. The health model and the result table
deploy platform
export TF_VAR_health_model_id=$(out platform health_model_id)
export TF_VAR_log_analytics_workspace_id=$(out platform log_analytics_workspace_id)
export TF_VAR_dcr_id=$(out platform dcr_id)
export TF_VAR_dcr_immutable_id=$(out platform dcr_immutable_id)

# 3. The identity of the pipeline template
export TF_VAR_github_owner="<owner>"
export TF_VAR_github_owner_id="<id>"    # https://api.github.com/users/<owner>
deploy pipeline-identity
export TF_VAR_writer_principal_id=$(out pipeline-identity principal_id)

# 4. The container for the contracts, connected to Azure Databricks
export TF_VAR_databricks_host="https://adb-<id>.<n>.azuredatabricks.net"
export TF_VAR_catalog="<catalog>"
export TF_VAR_runner="<your-databricks-user>"
deploy contract-store
export TF_VAR_contracts_path=$(out contract-store contracts_path)

# 5. The runner as an hourly job on Azure Databricks
deploy runner-databricks
```

The commands are for bash. New role assignments need a few minutes. If a step or the first run fails with a permission error, wait and repeat it.

The platform stack finds the shared resources by their names and changes none of them. It creates its own health model, one table in the workspace, two role assignments on the resource group and one data collection rule. `pipeline-identity/` creates a managed identity that only the workflow file `deploy-contract.yml` can use, with a flexible federated identity credential (preview, December 2026). It gets Contributor on the health model, Reader on the Log Analytics workspace and Storage Blob Data Contributor on the container with the states.

The platform stack can also give the role for the data collection rule to an identity that you already have: set `TF_VAR_databricks_identity_object_id` or `TF_VAR_fabric_identity_object_id`. Keep them set afterwards. Without them, Terraform removes the roles.

**On Fabric**, connect the container with a shortcut instead of step 5. The stack in step 4 creates the container for both platforms, but it also expects an Azure Databricks workspace:

```bash
./contract-store/connect-fabric.sh <workspace-id> <lakehouse-id> "$TF_VAR_storage_account_id"
```

The script gives the workspace an identity, two roles, a connection without a password, and the shortcut `Files/contracts`. I ran these steps one by one, not as this script. Then upload `runner/contract_runner.py` to `Files/contract-runner`, paste `runner/notebook_fabric.py` into a notebook and schedule it every hour.

### Deploy a product through its pipeline

A product repository calls the template `.github/workflows/deploy-contract.yml` and hands in its contract, never its own Terraform code. `pipeline/` is the code that the template runs. It refuses a contract whose name is not the name of the calling repository.

1. Change the owner in `.github/workflows/deploy-contract.yml` to your own, and let your other repositories use it: Settings, Actions, General, Access.
2. Create a repository for the product, for example `demo-orders`, with a contract that has the same name. `examples/starter/orders.odcs.yaml` is a good start.
3. Set these Actions variables in it: `CONTRACT_TEMPLATE_CLIENT_ID` (output `client_id` of `pipeline-identity/`), `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`, `STATE_STORAGE_ACCOUNT`, `CONTRACT_STORAGE_ACCOUNT`, `HEALTH_MODEL_ID`, `LOG_ANALYTICS_WORKSPACE_ID`.
4. Add this workflow and push. On `main`, the template applies the plan. On any other branch, it only shows it.

```yaml
name: Monitoring
on:
  push:
    paths: ["*.odcs.yaml"]
permissions:
  contents: read
  id-token: write
jobs:
  deploy:
    uses: <owner>/contract-to-monitoring/.github/workflows/deploy-contract.yml@main
    with:
      contract: orders.odcs.yaml
      platform: databricks
```

After the apply, the template uploads the contract as `<platform>/<repository>.odcs.yaml`, and the next run of the runner checks it. Put a contract only into the folder of its own platform: the runner checks every contract it finds and sends degraded results if the table is not there.

Tested with GitHub Actions and two private repositories: the template deployed the contract, the product's own workflow could not sign in, and a contract with the name of another product was refused.

### Remove a product

The product team removes its own product. Add this workflow to the product repository and start it by hand on `main`. On any other branch, it only shows the plan.

```yaml
name: Remove monitoring
on: workflow_dispatch # started by hand, on main
permissions:
  contents: read
  id-token: write
jobs:
  remove:
    uses: <owner>/contract-to-monitoring/.github/workflows/deploy-contract.yml@main
    with:
      contract: orders.odcs.yaml
      platform: databricks
      remove: true
```

The template deletes the contract from the container and then destroys what is in the state of this product. Tested in Azure.

Check first that no other product names it under `dependsOn`. Azure removes the link of the other product without a warning, and the next plan of that product stops until its contract changes.

### Deploy a product by hand

To try the module without GitHub, deploy a folder of `products/` yourself. Set `TF_VAR_user_object_id` for `contract-store/`, so that you may upload.

```bash
deploy products/sales-report
az storage blob upload --auth-mode login --overwrite \
  --account-name <storage-account> --container-name contracts \
  --name databricks/sales-report.odcs.yaml --file products/sales-report/sales-report.odcs.yaml
```

To add a product, copy `examples/returns` to `products/` and do the same for it. `runner/seed_returns_databricks.py` creates its table. Without the table, returns is degraded.

## Test the whole chain

`examples/chain` creates Application Insights, one event hub in the namespace of `prerequisites`, two roles on that hub for your login, and the entity for `shipments`. Run `runner/seed_shipments_databricks.py` and upload `examples/ingestion/shipments.odcs.yaml` to the folder `databricks` of the container, so that the table in the middle has a result as well.

```bash
terraform -chdir=examples/chain init
terraform -chdir=examples/chain plan -out tfplan    # read it, then:
terraform -chdir=examples/chain apply tfplan

pip install -r examples/chain/requirements.txt    # worked with Python 3.13, not with 3.9
export APPLICATIONINSIGHTS_CONNECTION_STRING=$(terraform -chdir=examples/chain output -raw connection_string)
export EVENTHUB_NAMESPACE=$(terraform -chdir=examples/chain output -raw event_hub_namespace)
python examples/chain/chain_demo.py --events 600 --requests 200 --errors 0     # healthy
python examples/chain/chain_demo.py --events 20 --requests 200 --errors 0      # ingestion unhealthy
python examples/chain/chain_demo.py --events 600 --requests 200 --errors 20    # serving unhealthy
```

Both signals look back one hour. Wait an hour between two scenarios, or the older rows still count. Before the first event, `ingestion` is 0 and the product is unhealthy.

## How a rule becomes a color

| In the contract | Result |
|---|---|
| Rule holds | Healthy |
| Rule broken, `severity: warning` | Degraded |
| Rule broken, `severity: error` | Unhealthy |
| Rule could not run, or its result is missing or too old | at least Degraded, never Healthy |

Each product gets two signals from the runner results, content and operation, no matter how many rules it has. Log signals cost money per signal, and the table still shows which rule failed:

```kusto
ContractResult_CL
| where TimeGenerated > ago(1d) and State != "Healthy"
| project TimeGenerated, Product, ContractVersion, RuleId, State, Details
```

## Who checks what

| Question | Checked by |
|---|---|
| Does the shared resource work? | Health model, Azure metrics |
| Did enough data arrive for this product? (`ingestion`, optional) | Health model, KQL on the logs |
| Do the requests for this product succeed? (`serving`, optional) | Health model, KQL on the logs |
| Is the table complete, correct and on time? | Runner, because the health model cannot query a lakehouse table |

`ingestion` only works if the product name is in the log: as a property of the metric `events_processed` that the consumer sends to Application Insights, or as the user property `product` on the copy activity in Data Factory. Data Factory also needs a diagnostic setting with resource-specific tables.

## Limits

- Fabric starts `%pip` only in interactive runs. If you start the notebook through the job API, pass `_inlineInstallationEnabled` as `bool` in `executionData.parameters`. Not tested: whether a schedule needs it too.
- Right after the first deployment, the log signals can show Unknown until the health model may read Log Analytics. The products showed healthy during that time. Check that no signal is Unknown.
- Thresholds live in the contract and the runner reads them. A new threshold needs the new contract file on the platform, not a Terraform run. A new rule needs both.
- Only `quality` rules on tables are monitored. Nothing reads `slaProperties`, `servers` or the list of columns. Late data is a quality rule with `dimension: timeliness`.
- `schedule` is cron in UTC and says when the data is due. The runner still checks every rule every hour, always for the last due day (`${due_date}`). It knows no public holidays.
- `dependsOn`, `ingestion` and `serving` are custom properties of this demo, not part of the standard.
- Alerts are off. The owners in the contracts are example addresses. Set `enable_alerts = true` in the module call only after you replaced them.

## Clean up

Products first, then the platform. If you deployed `examples/chain` or added returns, destroy them first as well:

```bash
terraform -chdir=products/sales-report destroy
terraform -chdir=products/stock-levels destroy
```

A product that came through the pipeline is removed by its own pipeline. Do this before you delete the repository, see [Remove a product](#remove-a-product). If the repository is gone, its state is still in the container `contract-states`:

```bash
terraform -chdir=pipeline init -reconfigure \
  -backend-config="storage_account_name=<storage-account>" -backend-config="container_name=contract-states" \
  -backend-config="key=<repository>.tfstate" -backend-config="use_azuread_auth=true"
terraform -chdir=pipeline destroy -var product=<repository> -var contract_file=<path-to-contract>
```

Your login needs Storage Blob Data Contributor on that container for this. Then the rest, in reverse order, with the same variables as above:

```bash
for stack in runner-databricks contract-store pipeline-identity platform prerequisites; do
  terraform -chdir=$stack destroy
done
```
