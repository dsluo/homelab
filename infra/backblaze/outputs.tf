# Read by infra/truenas through a terragrunt dependency.
output "cnpg_mirror_key" {
  sensitive = true
  value = {
    id  = b2_application_key.cnpg_mirror.application_key_id
    key = b2_application_key.cnpg_mirror.application_key
  }
}
