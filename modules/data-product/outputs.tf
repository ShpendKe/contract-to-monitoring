output "generated" {
  description = "What came out of the contract."
  value = {
    product          = local.name
    contract_version = local.contract.version
    owner            = local.owner
    signals          = { for s in local.result_signals : s.name => s.ids }
    ingestion        = local.ingestion
    serving          = local.serving
    depends_on       = local.depends
  }
}
