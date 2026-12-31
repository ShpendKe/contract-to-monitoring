"""Local tests with a real Spark session, no cloud: pytest tests"""
import datetime as dt
import sys
from pathlib import Path

import pytest
import yaml
from pyspark.sql import SparkSession

ROOT = Path(__file__).parent.parent
sys.path.insert(0, str(ROOT / "runner"))
import contract_runner as cr  # noqa: E402


@pytest.fixture(scope="session")
def spark():
    session = (SparkSession.builder.master("local[2]").config("spark.ui.enabled", "false")
               .config("spark.sql.shuffle.partitions", "2")
               .config("spark.sql.session.timeZone", "UTC").getOrCreate())
    yield session
    session.stop()


def at(text):
    return dt.datetime.fromisoformat(text)


def load(path, **schedules):
    """The contract on local tables, on request with another schedule per rule."""
    contract = yaml.safe_load((ROOT / path).read_text())
    contract["schema"][0]["physicalName"] = "source"
    for rule in cr.quality_rules(contract):
        rule["schedule"] = schedules.get(rule["id"], rule.get("schedule"))
        if rule["schedule"] is None:
            del rule["schedule"]
    return contract


def table(spark, days, column="order_date", view="source"):
    """Rows per day, e.g. {"2026-12-28": 6000}."""
    spark.sql(" UNION ALL ".join(
        f"SELECT CONCAT('{day}-', id) AS id, DATE'{day}' AS {column} FROM range({rows})"
        for day, rows in days.items())).createOrReplaceTempView(view)


def broken(spark, contract, now):
    """All rules that are not healthy. Every rule must send a result."""
    rows = cr.run_contract(spark, contract, at(now))
    assert [r["RuleId"] for r in rows] == [r["id"] for r in cr.quality_rules(contract)]
    return {r["RuleId"]: r["State"] for r in rows if r["State"] != "Healthy"}


# --- One load per day: the same three rules in all three contracts -----------------

DAILY = [("products/sales-report/sales-report.odcs.yaml", "sales_daily"),
         ("examples/starter/orders.odcs.yaml", "orders")]


@pytest.mark.parametrize("path,name", DAILY)
@pytest.mark.parametrize("now,rows,late,very_late,volume", [
    ("2026-12-29 06:59", None, None, None, None),                    # not due yet
    ("2026-12-29 07:00", None, "Degraded", None, "Degraded"),
    ("2026-12-29 09:00", None, "Degraded", "Unhealthy", "Degraded"),
    ("2026-12-29 10:00", 6000, None, None, None),                    # arrived late, healthy again
    ("2026-12-29 10:00", 3000, None, None, "Degraded"),              # partial load
])
def test_daily(spark, path, name, now, rows, late, very_late, volume):
    table(spark, {"2026-12-27": 6000, **({"2026-12-28": rows} if rows else {})})
    want = {f"{name}_late": late, f"{name}_very_late": very_late, f"{name}_volume_plausible": volume}
    assert broken(spark, load(path), now) == {rule: state for rule, state in want.items() if state}


def test_returns_have_their_own_times(spark):
    table(spark, {"2026-12-27": 10}, column="return_date")
    c = load("examples/returns/returns.odcs.yaml")
    assert broken(spark, c, "2026-12-29 11:59") == {}
    assert broken(spark, c, "2026-12-29 12:00") == {"returns_late": "Degraded"}
    assert broken(spark, c, "2026-12-29 18:00") == {"returns_late": "Degraded", "returns_very_late": "Unhealthy"}


# --- Monday to Friday: the check runs on the day after, Tuesday to Saturday ----------

@pytest.mark.parametrize("newest,now,late", [
    ("2026-12-18", "2026-12-19 07:00", False),  # Friday arrived on Saturday
    ("2026-12-17", "2026-12-19 07:00", True),   # Friday is missing on Saturday ...
    ("2026-12-17", "2026-12-20 12:00", True),   # ... and still on Sunday
    ("2026-12-18", "2026-12-21 12:00", False),  # on Monday, nothing new is due
    ("2026-12-18", "2026-12-22 06:59", False),
    ("2026-12-18", "2026-12-22 07:00", True),   # Monday is due on Tuesday
])
def test_monday_to_friday(spark, newest, now, late):
    table(spark, {newest: 6000})
    c = load("examples/starter/orders.odcs.yaml", orders_late="0 7 * * 2-6",
             orders_very_late="0 9 * * 2-6", orders_volume_plausible="0 7 * * 2-6")
    assert ("orders_late" in broken(spark, c, now)) == late


# --- Once a month, from raw to gold ----------------------------------------------------

NOV, DEC = {"2026-11-15": 2000}, {"2026-12-15": 2000}


@pytest.mark.parametrize("now,raw,gold,want", [
    ("2026-12-20 08:00", NOV, NOV, {}),    # in the middle of the month, nothing new is due
    ("2027-01-04 06:59", NOV, NOV, {}),
    ("2027-01-04 07:00", NOV, NOV, {"raw_volume": "Unhealthy", "commissions_late": "Degraded"}),
    ("2027-01-04 07:00", NOV | DEC, NOV | DEC, {}),
    ("2027-01-04 07:00", NOV | DEC, NOV, {"raw_to_gold_complete": "Unhealthy", "commissions_late": "Degraded"}),
    ("2027-01-04 07:00", NOV | DEC, NOV | {"2026-12-15": 1500}, {"raw_to_gold_complete": "Unhealthy"}),
    ("2027-01-06 08:00", NOV | DEC, NOV | DEC, {}),  # arrived two days late, healthy again
])
def test_monthly_load_from_raw_to_gold(spark, now, raw, gold, want):
    table(spark, gold)
    table(spark, raw, view="commissions_raw")
    c = load("examples/monthly/commissions.odcs.yaml")
    for rule in cr.quality_rules(c):
        rule["query"] = rule["query"].replace("sales.commissions_raw", "commissions_raw")
    assert broken(spark, c, now) == want


# --- A stream has no schedule -------------------------------------------------------------

@pytest.mark.parametrize("age,want", [
    (5, {}), (6.5, {"inventory_late": "Degraded"}),
    (9, {"inventory_late": "Degraded", "inventory_very_late": "Unhealthy"})])
def test_stock_levels(spark, age, want):
    now = at("2026-12-29 08:00")
    spark.sql(f"SELECT TIMESTAMP'{now - dt.timedelta(hours=age)}' AS observed_at").createOrReplaceTempView("source")
    c = load("products/stock-levels/stock-levels.odcs.yaml")
    for rule in cr.quality_rules(c):
        rule["query"] = rule["query"].replace("current_timestamp()", f"TIMESTAMP'{now}'")
    assert broken(spark, c, str(now)) == want


# --- When a check cannot run ----------------------------------------------------------------

SALES = DAILY[0][0]


def test_missing_table_is_degraded(spark):
    c = load(SALES)
    c["schema"][0]["physicalName"] = "does_not_exist"
    assert set(broken(spark, c, "2026-12-29 10:00").values()) == {"Degraded"}


def test_broken_query_is_degraded_not_unhealthy(spark):
    table(spark, {"2026-12-28": 6000})
    c = load(SALES)
    cr.quality_rules(c)[1]["query"] = "SELECT no_such_column FROM ${table}"
    assert broken(spark, c, "2026-12-29 10:00") == {"sales_daily_very_late": "Degraded"}


def test_wrong_schedule_is_degraded(spark):
    table(spark, {"2026-12-28": 6000})
    assert set(broken(spark, load(SALES, sales_daily_late="0 25 * * *"), "2026-12-29 10:00").values()) == {"Degraded"}


def test_empty_table_is_not_on_time(spark):
    table(spark, {"2026-12-28": 0})
    assert broken(spark, load(SALES), "2026-12-29 10:00")["sales_daily_very_late"] == "Unhealthy"


def test_broken_contract_does_not_stop_the_others(tmp_path):
    (tmp_path / "a.odcs.yaml").write_text("name: [not closed")
    (tmp_path / "b.odcs.yaml").write_text("name: returns\nversion: 1.0.0\n")
    (tmp_path / "c.odcs.yaml").write_text("version: 1.0.0\n")
    (tmp_path / "d.odcs.yaml").write_text("")
    (tmp_path / "e.odcs.yaml").write_text("name: x\nversion: 1.0.0\nschema: [{name: t, quality: [{type: sql}]}]\n")
    assert [c["name"] for c in cr.contracts_in(tmp_path)] == ["returns"]


def test_runner_takes_every_contract_in_its_folder():
    assert [c["name"] for c in cr.contracts_in(ROOT / "examples/ingestion")] == ["deliveries", "prices", "shipments"]


def test_a_wrong_folder_stops_the_run(tmp_path):
    with pytest.raises(FileNotFoundError):
        cr.contracts_in(tmp_path)
    with pytest.raises(FileNotFoundError):
        cr.contracts_in(tmp_path / "missing")
