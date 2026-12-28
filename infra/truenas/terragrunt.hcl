include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  extra_arguments "truenas_creds" {
    commands = get_terraform_commands_that_need_vars()
    env_vars = {
      TRUENAS_ENDPOINT = include.root.locals.secrets.truenas.endpoint
      TRUENAS_API_KEY  = include.root.locals.secrets.truenas.api_key
      TRUENAS_USERNAME = include.root.locals.secrets.truenas.username
    }
  }
}

# No mock outputs: a plan built on a mocked key would apply the mock. Apply
# ../backblaze first.
dependency "backblaze" {
  config_path = "../backblaze"
}

inputs = {
  insecure = include.root.locals.secrets.truenas.insecure
  b2_cnpg_mirror = {
    bucket = include.root.locals.secrets.backblaze.backup_bucket_name
    key_id = dependency.backblaze.outputs.cnpg_mirror_key.id
  }
  b2_cnpg_mirror_key = dependency.backblaze.outputs.cnpg_mirror_key.key
}
