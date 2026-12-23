variable "insecure" {
  type = bool
}

variable "b2_cnpg_mirror" {
  type = object({
    bucket = string
    key_id = string
    key    = string
  })
  sensitive = true
}
