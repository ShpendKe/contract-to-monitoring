# Databricks notebook source
# MAGIC %md
# MAGIC # Seed `<catalog>.sales.sales_daily`
# MAGIC Writes the table with 6000 orders
# MAGIC for yesterday. It **replaces** the table, so only run it in the demo workspace.
# MAGIC Pick a scenario to break the contract on purpose.

# COMMAND ----------

dbutils.widgets.dropdown("scenario", "healthy", ["healthy", "small_load", "missing_load"])
dbutils.widgets.text("catalog", "main")  # the catalog from the contract
scenario = dbutils.widgets.get("scenario")
catalog = dbutils.widgets.get("catalog")

rows = 3000 if scenario == "small_load" else 6000  # the contract expects at least 5000
days_back = 2 if scenario == "missing_load" else 1

spark.conf.set("spark.sql.session.timeZone", "UTC")
spark.sql(f"CREATE SCHEMA IF NOT EXISTS `{catalog}`.sales")
(
    spark.range(rows)
    .selectExpr(
        "concat('o-', id) AS order_id",
        f"date_sub(current_date(), {days_back}) AS order_date",
        "element_at(array('north', 'south', 'east', 'west'), CAST(id % 4 AS INT) + 1) AS region",
        "CAST(10 + id % 90 AS DECIMAL(12, 2)) AS net_amount",
    )
    .write.mode("overwrite").option("overwriteSchema", "true").saveAsTable(f"`{catalog}`.sales.sales_daily")
)
