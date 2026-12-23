resource "b2_application_key" "cnpg" {
  key_name   = "cnpg"
  bucket_ids = [b2_bucket.homelab_backups.bucket_id]
  capabilities = [
    "listBuckets",
    "readBuckets",
    "listFiles",
    "readFiles",
    "writeFiles",
    "deleteFiles",
  ]
  name_prefix = "cnpg/"
}

resource "b2_application_key" "kopiur" {
  key_name   = "kopiur"
  bucket_ids = [b2_bucket.homelab_backups.bucket_id]
  capabilities = [
    "listBuckets",
    "readBuckets",
    "listFiles",
    "readFiles",
    "writeFiles",
    "deleteFiles",
  ]
  name_prefix = "kopia/"
}

# Read-only: the NAS pulls a mirror of cnpg/ with it (infra/truenas/cloudsync.tf).
# bucket_id, not bucket_ids: TrueNAS 25.10's rclone authorizes with B2 API v1,
# which rejects the multi-bucket keys that bucket_ids creates.
# No name_prefix: TrueNAS lists the bucket root to check the folder exists, and
# a key limited to cnpg/ sees nothing there.
resource "b2_application_key" "cnpg_mirror" {
  key_name  = "cnpg-mirror"
  bucket_id = b2_bucket.homelab_backups.bucket_id
  capabilities = [
    "listBuckets",
    "listFiles",
    "readFiles",
  ]
}

data "onepassword_vault" "vault" {
  name = var.onepassword.vault
}

resource "onepassword_item" "cnpg_key" {
  vault    = data.onepassword_vault.vault.uuid
  title    = "cnpg key"
  category = "login"

  username            = b2_application_key.cnpg.application_key_id
  password_wo         = b2_application_key.cnpg.application_key
  password_wo_version = 1
}

resource "onepassword_item" "kopiur_key" {
  vault    = data.onepassword_vault.vault.uuid
  title    = "kopiur key"
  category = "login"

  username            = b2_application_key.kopiur.application_key_id
  password_wo         = b2_application_key.kopiur.application_key
  password_wo_version = 2
}
