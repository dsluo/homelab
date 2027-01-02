# SMTP relay

Apps send mail to `smtp-relay.network.svc.cluster.local:2525` with no login and
no TLS. The relay (Maddy) passes it to SMTP2GO, and only the relay holds the
SMTP2GO login.

There is no queue. If SMTP2GO refuses a message or can't be reached, the app
gets the error and has to send again.

## Setup

1. In SMTP2GO, add `noreply.${DOMAIN}` as a sender domain. Publish the DNS
   records it gives you in Cloudflare as DNS only, and wait until it shows the
   domain as verified.
2. In SMTP2GO, create an SMTP user for the relay.
3. In 1Password, save that user as a Login item named
   `k8s-network-smtp-relay-secret`. The relay reads its `username` and
   `password` fields.
4. Send a test message from an app and check that it reaches an outside inbox.

## Adding an app

1. Add `../../../../components/smtp` to `components` in the app's `ks.yaml`. It
   lets the app's pods reach the relay. Set `SMTP_APP` under
   `postBuild.substitute` if their `app.kubernetes.io/name` label isn't `APP`.
2. Point the app at the address above and send as `<app>@noreply.${DOMAIN}`.
   The relay refuses every other sender domain.

## Changing the login

The `onepassword` store caches values for 6 hours and the ExternalSecret
refreshes hourly, so the relay can keep using the old login for up to about 7
hours.

1. Create a second SMTP user in SMTP2GO and leave the old one active.
2. Update the 1Password item.
3. Wait until both relay pods have restarted, then send a test message.
4. Delete the old SMTP user.
