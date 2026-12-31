#!/usr/bin/env bash
# Connects the folder "fabric" of the container to a lakehouse, without a password or a key.
# Run it once, after contract-store/ is applied. You need to be admin of the Fabric workspace,
# and you must be allowed to assign roles on the storage account. The capacity must be running.
#
#   ./connect-fabric.sh <workspace-id> <lakehouse-id> <storage-account-resource-id>
set -euo pipefail
WORKSPACE=$1 LAKEHOUSE=$2 ACCOUNT_ID=$3
SERVER="https://${ACCOUNT_ID##*/}.dfs.core.windows.net"
API=https://api.fabric.microsoft.com
fabric() { az rest --resource "$API" --method "$1" --url "$API/v1/$2" "${@:3}"; }
principal() { fabric get "workspaces/$WORKSPACE" --query workspaceIdentity.servicePrincipalId -o tsv; }

# 1. The identity of the workspace. Fabric creates it in the background.
[ -n "$(principal)" ] || fabric post "workspaces/$WORKSPACE/provisionIdentity"
for _ in {1..12}; do ID=$(principal); [ -n "$ID" ] && break; sleep 10; done
[ -n "$ID" ] || { echo "The workspace identity is not ready, run the script again."; exit 1; }

# 2. Read the container, and ask the account for a short-lived key. The second role gives no
# access to data. Azure Databricks needs it. I did not test Fabric without it.
assign() { az role assignment create --assignee-object-id "$ID" --assignee-principal-type ServicePrincipal --role "$1" --scope "$2" -o none; }
assign "Storage Blob Data Reader" "$ACCOUNT_ID/blobServices/default/containers/contracts"
assign "Storage Blob Delegator" "$ACCOUNT_ID"

# 3. A connection that signs in with this identity. If it fails with a permission
#    error, the roles do not work yet: wait a few minutes and run the script again.
CONNECTION=$(fabric post connections --query id -o tsv --body "{
  \"displayName\": \"contracts-$WORKSPACE\", \"connectivityType\": \"ShareableCloud\", \"privacyLevel\": \"Organizational\",
  \"connectionDetails\": { \"type\": \"AzureDataLakeStorage\", \"creationMethod\": \"AzureDataLakeStorage\", \"parameters\": [
    { \"dataType\": \"Text\", \"name\": \"server\", \"value\": \"$SERVER\" },
    { \"dataType\": \"Text\", \"name\": \"path\", \"value\": \"contracts\" } ] },
  \"credentialDetails\": { \"singleSignOnType\": \"None\", \"connectionEncryption\": \"NotEncrypted\", \"skipTestConnection\": false,
    \"credentials\": { \"credentialType\": \"WorkspaceIdentity\" } }
}")

# 4. The shortcut: Files/contracts in the lakehouse shows the folder fabric of the container.
fabric post "workspaces/$WORKSPACE/items/$LAKEHOUSE/shortcuts" --body "{
  \"path\": \"Files\", \"name\": \"contracts\",
  \"target\": { \"adlsGen2\": { \"location\": \"$SERVER\", \"subpath\": \"/contracts/fabric\", \"connectionId\": \"$CONNECTION\" } }
}"
