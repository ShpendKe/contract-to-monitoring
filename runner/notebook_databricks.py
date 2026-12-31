# Databricks notebook source
# MAGIC %md
# MAGIC # Contract runner on Azure Databricks
# MAGIC Checks every contract in the folder `contracts` and sends one row per rule to
# MAGIC `ContractResult_CL`. Schedule: every hour. Keep this file next to
# MAGIC `contract_runner.py`. The pipelines put the contracts into a storage container,
# MAGIC which the notebook reads through an external volume.

# COMMAND ----------

# MAGIC %pip install "datacontract-cli[dataframe]==1.3.1" croniter==8.0.1

# COMMAND ----------

dbutils.library.restartPython()

# COMMAND ----------

dbutils.widgets.text("contracts", "")  # terraform -chdir=contract-store output -raw contracts_path
dbutils.widgets.text("catalog", "main")  # one per environment, the contracts only name schema and table
dbutils.widgets.text("endpoint", "")  # terraform -chdir=prerequisites output -raw dq_ingestion_endpoint
dbutils.widgets.text("dcr_immutable_id", "")  # terraform -chdir=platform output -raw dcr_immutable_id
dbutils.widgets.text("service_credential", "")  # Unity Catalog service credential

# COMMAND ----------

import contract_runner as cr

spark.sql(f"USE CATALOG `{dbutils.widgets.get('catalog')}`")
rows = []
for contract in cr.contracts_in(dbutils.widgets.get("contracts")):
    rows += cr.run_contract(spark, contract)
display(rows)

# COMMAND ----------

credential = dbutils.credentials.getServiceCredentialsProvider(dbutils.widgets.get("service_credential"))
token = credential.get_token("https://monitor.azure.com/.default").token
print(cr.send(rows, dbutils.widgets.get("endpoint"), dbutils.widgets.get("dcr_immutable_id"), token))  # expect 204
