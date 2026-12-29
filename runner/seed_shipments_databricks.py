# Databricks notebook source
# MAGIC %md
# MAGIC # Seed `<catalog>.warehouse.shipments`
# MAGIC The table in the middle of the chain demo (`examples/chain`). It **replaces** the
# MAGIC table, so only run it in the demo workspace.

# COMMAND ----------

dbutils.widgets.text("catalog", "main")  # the catalog from the contract
catalog = dbutils.widgets.get("catalog")

spark.sql(f"CREATE SCHEMA IF NOT EXISTS `{catalog}`.warehouse")
(
    spark.range(600)
    .selectExpr("concat('s-', id) AS shipment_id")
    .write.mode("overwrite").option("overwriteSchema", "true").saveAsTable(f"`{catalog}`.warehouse.shipments")
)
