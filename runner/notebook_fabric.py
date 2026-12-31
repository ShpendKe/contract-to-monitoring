# Contract runner on Microsoft Fabric. Paste each block into one cell of a Spark
# notebook with the demo lakehouse attached as default. Schedule: every hour.
# Upload contract_runner.py to Files/contract-runner. The contracts come from the storage
# container, through the shortcut Files/contracts (contract-store/connect-fabric.sh).

# --- Cell 1 ---
# %pip install "datacontract-cli[dataframe]==1.3.1" croniter==8.0.1

# --- Cell 2: placeholders, fill in your own values ---
TENANT_ID = "<tenant-id>"
CLIENT_ID = "<client-id>"
KEY_VAULT_URL = "https://<key-vault>.vault.azure.net/"
CERTIFICATE_NAME = "<certificate-name>"  # the certificate from part 3b
ENDPOINT = "<dq_ingestion_endpoint>"
DCR_IMMUTABLE_ID = "<dcr_immutable_id>"

# --- Cell 3 ---
import base64
import sys

from azure.identity import CertificateCredential

ROOT = "/lakehouse/default/Files/contract-runner"
sys.path.insert(0, ROOT)
import contract_runner as cr

rows = []
for contract in cr.contracts_in("/lakehouse/default/Files/contracts"):
    rows += cr.run_contract(spark, contract)
print(rows)

# --- Cell 4 ---
# notebookutils has no token audience for Azure Monitor, so this signs in as a
# service principal (see part 3b).
certificate = notebookutils.credentials.getSecret(KEY_VAULT_URL, CERTIFICATE_NAME)
credential = CertificateCredential(TENANT_ID, CLIENT_ID, certificate_data=base64.b64decode(certificate))
token = credential.get_token("https://monitor.azure.com/.default").token
print(cr.send(rows, ENDPOINT, DCR_IMMUTABLE_ID, token))  # expect 204
