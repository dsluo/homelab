variable "insecure" {
  type = bool
}

variable "b2_cnpg_mirror" {
  type = object({
    bucket = string
    key_id = string
  })
}

# Ephemeral keeps the key out of saved plan files.
variable "b2_cnpg_mirror_key" {
  type      = string
  sensitive = true
  ephemeral = true
}
