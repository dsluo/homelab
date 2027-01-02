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
   lets the app's pods reach the relay. `APP` must be set under
   `postBuild.substitute`. Pods are matched by `app.kubernetes.io/name: ${APP}`.
   Set `SMTP_APP` to match another value, or `SMTP_LABEL` to match another
   label. Use `SMTP_LABEL: app.kubernetes.io/controller` when helper pods, such
   as a cache, share the name label.
2. Fill in the app's mail settings with these variables. They come from
   `cluster-global-config`, which the app's `ks.yaml` must list under
   `substituteFrom`.

   | Variable | Value | Use |
   |---|---|---|
   | `${SMTP_HOST}` | the relay's address | host |
   | `${SMTP_PORT}` | `2525` | port |
   | `${SMTP_TLS}` | `false` | TLS, for apps that take true or false |
   | `${SMTP_TLS_MODE}` | `none` | TLS, for apps that take a word |
   | `${SMTP_DOMAIN}` | `noreply.${DOMAIN}` | sender, as `${APP}@${SMTP_DOMAIN}` |

   Leave the username and password unset. The relay refuses every other sender
   domain.
3. If the app has its own egress policy, as hermes does, allow it to reach the
   `smtp-relay` pods in `network` on port 2525.

`${SMTP_PORT}` turns into a number and `${SMTP_TLS}` into a boolean even inside
quotes. For a field that only accepts text, set `quote: '"'` under
`postBuild.substitute` and write `${quote}${SMTP_PORT}${quote}`.

The relay's listener, Service and network policies have the port written out, so
change them along with `SMTP_PORT`.

## App notes

**Seerr** keeps its mail settings in its UI, under Settings > Notifications >
Email. Tick Enable Agent, then set the host and port from the table, Encryption
Method `None`, sender `seerr@noreply.${DOMAIN}`, and no username or password.

**Silo** copies its `SILO_SMTP_*` variables into its database at startup.

- A username saved there earlier stays, and sending then fails because the relay
  has no login. Clear it under Integrations > Email before adding the variables.
- Removing the variables leaves the values behind. Turn email off on the same
  page afterwards.

## Changing the login

The `onepassword` store caches values for 6 hours and the ExternalSecret
refreshes hourly, so the relay can keep using the old login for up to about 7
hours.

1. Create a second SMTP user in SMTP2GO and leave the old one active.
2. Update the 1Password item.
3. Wait until both relay pods have restarted, then send a test message.
4. Delete the old SMTP user.
