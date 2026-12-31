"""Reads a data contract, checks it with Spark and sends one row per rule.

The same file runs on Azure Databricks and Microsoft Fabric. The notebooks next
to it only provide the Spark session, the token and the addresses.

All rules run with the open source Data Contract CLI. Only quality rules count.
"""
import copy
import datetime as dt
import json
from pathlib import Path

import requests
import yaml
from croniter import croniter

HEALTHY, DEGRADED, UNHEALTHY = "Healthy", "Degraded", "Unhealthy"
STREAM = "Custom-ContractResult_CL"
COULD_NOT_RUN = ("Error evaluating check:", " could not run: ")  # how CLI 1.3.1 words it
DUE_DATE = "${due_date}"


# --- What the contract contains ----------------------------------------------

def contracts_in(folder):
    """Every platform has its own folder, so all contracts in it belong here.

    A broken file is skipped, so that it does not stop the other products. Its
    product turns degraded, because its last results get too old after three hours.
    """
    contracts = []
    # A wrong path or a missing permission must stop the run. An empty list would look like
    # a run without problems. On Azure Databricks, a volume that cannot be read contains only
    # the file mount.err, so the message lists what is there.
    files = sorted(Path(folder).iterdir())
    paths = [path for path in files if path.name.endswith(".odcs.yaml")]
    if not paths:
        raise FileNotFoundError(f"No contracts in {folder}, only: {[path.name for path in files]}")
    for path in paths:
        try:
            contract = yaml.safe_load(path.read_text())
            # Every result row needs these three.
            contract["name"], contract["version"], [rule["id"] for rule in quality_rules(contract)]
            contracts.append(contract)
        except (yaml.YAMLError, AttributeError, KeyError, TypeError) as error:
            print(f"Skipped {path.name}: {error!r}")
    return contracts


def quality_rules(contract):
    return [rule for table in contract.get("schema", []) for rule in table.get("quality", [])]


def last_due(schedule, now):
    """The last day on which the rule was due. "0 7 * * 2-6" on a Sunday gives Saturday.

    So every rule runs every hour and always has a fresh result, also on the days
    between two loads. A load that arrives late turns the rule healthy again.
    """
    return croniter(schedule, now + dt.timedelta(seconds=1)).get_prev(dt.datetime).date()


# --- Check: Data Contract CLI ----------------------------------------------------

def check(spark, contract, now):
    from datacontract.data_contract import DataContract

    # The CLI reads temporary views named like the tables in the contract.
    local = copy.deepcopy(contract)
    for table in local["schema"]:
        spark.table(table.pop("physicalName", table["name"])).createOrReplaceTempView(table["name"])
    for rule in quality_rules(local):
        if "schedule" in rule:
            rule["query"] = rule["query"].replace(DUE_DATE, str(last_due(rule["schedule"], now)))
    # The standard has no server type for a Spark session. The CLI reads the real
    # type from the custom property "customType".
    local["servers"] = [{
        "server": "spark",
        "type": "custom",
        "customProperties": [{"property": "customType", "value": "dataframe"}],
    }]
    run = DataContract(data_contract_str=yaml.safe_dump(local), spark=spark).test()

    checks = {c.qualityId: c for c in run.checks if c.qualityId}
    results = []
    for rule in quality_rules(contract):
        check = checks.get(rule["id"])
        outcome = check.result.value if check and check.result else "missing"
        # The CLI reports a query that crashed as "failed". That says nothing about the data.
        if outcome == "failed" and any(text in (check.reason or "") for text in COULD_NOT_RUN):
            outcome = "error"
        if outcome == "passed":
            state = HEALTHY
        elif outcome == "failed" and rule["severity"] == "error":
            state = UNHEALTHY
        else:
            state = DEGRADED  # a warning, or a rule that could not run
        reason = (check.reason if check else None) or ("ok" if outcome == "passed" else f"check result: {outcome}")
        results.append((rule["id"], state, reason))
    return results


# --- Run and send ------------------------------------------------------------------

def run_contract(spark, contract, now=None):
    """One row per rule. A check that crashes is degraded, never healthy."""
    now = now or dt.datetime.now(dt.timezone.utc).replace(tzinfo=None)
    spark.conf.set("spark.sql.session.timeZone", "UTC")
    try:
        results = check(spark, contract, now)
    except Exception as error:
        results = [(rule["id"], DEGRADED, f"check failed: {error}"[:500]) for rule in quality_rules(contract)]
    return [
        {
            "TimeGenerated": now.strftime("%Y-%m-%dT%H:%M:%SZ"),
            "Product": contract["name"],
            "ContractVersion": str(contract["version"]),
            "RuleId": rule_id,
            "State": state,
            "Details": details,
        }
        for rule_id, state, details in results
    ]


def send(rows, endpoint, rule_id, token):
    """Logs Ingestion API. Expect HTTP 204."""
    response = requests.post(
        f"{endpoint}/dataCollectionRules/{rule_id}/streams/{STREAM}?api-version=2023-01-01",
        headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
        data=json.dumps(rows),
        timeout=30,
    )
    response.raise_for_status()
    return response.status_code
