resource "routeros_system_certificate" "self_signed_root" {
  name        = "self-signed-root"
  common_name = "self-signed-root"

  key_size   = "prime256v1"
  key_usage  = ["key-cert-sign", "crl-sign"]
  days_valid = 3650

  trusted = true
  sign {}

  lifecycle {
    ignore_changes = [sign]
  }
}

resource "routeros_system_certificate" "webfig" {
  name        = "webfig"
  common_name = "sw-access-poe"

  key_size   = "prime256v1"
  key_usage  = ["key-cert-sign", "crl-sign", "digital-signature", "key-agreement", "tls-server"]
  days_valid = 3650

  trusted = true
  sign {
    ca = routeros_system_certificate.self_signed_root.name
  }

  lifecycle {
    ignore_changes = [sign]
  }
}

resource "routeros_ip_service" "www_ssl" {
  numbers     = "www-ssl"
  port        = 443
  certificate = routeros_system_certificate.webfig.name
  tls_version = "only-1.2"
  disabled    = false
}

resource "routeros_ip_service" "disabled" {
  for_each = { "api" = 8728, "ftp" = 21, "telnet" = 23, "www" = 80 }

  numbers  = each.key
  port     = each.value
  disabled = true
}
