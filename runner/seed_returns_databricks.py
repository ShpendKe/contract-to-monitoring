# Databricks notebook source
# MAGIC %md
# MAGIC # Seed `<catalog>.sales.returns_daily`
# MAGIC The table of the third product (`examples/returns`), with healthy data for the last
# MAGIC three days. It **replaces** the table, so only run it in the demo workspace.

# COMMAND ----------

dbutils.widgets.text("catalog", "main")  # the catalog from the contract
catalog = dbutils.widgets.get("catalog")

spark.conf.set("spark.sql.session.timeZone", "UTC")
spark.sql(f"CREATE SCHEMA IF NOT EXISTS `{catalog}`.sales")
(
    spark.range(600)  # 200 rows per day, up to yesterday
    .selectExpr("concat('r-', id) AS return_id", "date_sub(current_date(), CAST(id % 3 AS INT) + 1) AS return_date")
    .write.mode("overwrite").option("overwriteSchema", "true").saveAsTable(f"`{catalog}`.sales.returns_daily")
)
