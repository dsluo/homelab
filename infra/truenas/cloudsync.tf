# Second copy of the CNPG barman archive (base backups and WAL). The barman-cloud
# plugin writes to one object store per cluster, B2, so the NAS pulls from there.
#
# SYNC follows B2's retention deletes, which bounds the dataset. The warm
# snapshot task keeps whatever a bad sync removes for two weeks.

resource "truenas_dataset" "cnpg" {
  name = "${truenas_pool.warm.name}/backups/cnpg"

  lifecycle {
    prevent_destroy = true
  }
}

resource "truenas_cloudsync_credentials" "b2_cnpg_mirror" {
  name = "b2-cnpg-mirror"
  provider_config = jsonencode({
    type    = "B2"
    account = var.b2_cnpg_mirror.key_id
  })
  # Bump the version when the key in infra/backblaze is rotated.
  provider_secrets_wo         = jsonencode({ key = var.b2_cnpg_mirror.key })
  provider_secrets_wo_version = 1
}

resource "truenas_cloudsync_task" "cnpg_mirror" {
  description   = "Mirror the CNPG barman archive from B2"
  path          = truenas_dataset.cnpg.mountpoint
  credentials   = truenas_cloudsync_credentials.b2_cnpg_mirror.id
  direction     = "PULL"
  transfer_mode = "SYNC"
  enabled       = true

  attributes = jsonencode({
    bucket = var.b2_cnpg_mirror.bucket
    folder = "cnpg"
  })

  # Minute 15 so each hourly warm snapshot holds a finished sync.
  schedule = {
    minute = "15"
    hour   = "*"
    dom    = "*"
    month  = "*"
    dow    = "*"
  }
}
