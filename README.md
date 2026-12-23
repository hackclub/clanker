# Clanker

A Hack Club YSWS: build anything for 3 hours, get a month of a $20 AI plan. Bigger plans cost 1 hour per $5.

## Run it

You need Postgres running on your machine.

```sh
bin/setup            # installs gems, prepares the database, starts the server
# or: bin/rails db:prepare && bin/rails server
```

In development, `/dev_login` logs you in without OAuth, and projects get a "Test ship" button that skips the hours.

## Credentials

Everything secret lives in Rails credentials (no `.env`), except the production database, which comes
from the `DATABASE_URL` environment variable the host sets. Run `bin/rails credentials:edit`:

```yaml
hack_club_auth:
  client_id: ...
  client_secret: ...
hackatime:
  client_id: ...
  client_secret: ...
# optional: sends ships to Ari for review
ari:
  program_id: ...
  signing_secret: ...   # signs what we send
  webhook_secret: ...   # signs what Ari sends back
# production only
r2:
  access_key_id: ...
  secret_access_key: ...
  endpoint: https://<account id>.r2.cloudflarestorage.com
  bucket: ...
```

Production won't boot if any of these (except `ari`) or `DATABASE_URL` are missing, and says which. It also needs
`RAILS_MASTER_KEY` (the contents of `config/master.key`) so it can read them.

| Service | Where to create the app | Redirect URI | Scopes |
|---|---|---|---|
| Hack Club Auth | https://auth.hackclub.com (Developer Apps, must be HQ official) | `<host>/auth/callback` | `openid email name slack_id verification_status basic_info address` |
| Hackatime | https://hackatime.hackclub.com/oauth/applications | `<host>/hackatime/callback` | `profile read`, confidential |

## Launch checklist

1. Add `r2` to credentials and set `DATABASE_URL` on the host.
2. Add `https://<domain>/auth/callback` and `https://<domain>/hackatime/callback` to the two OAuth apps.
   The Hack Club Auth one also makes the age and address portals return to the site.
3. Set `RAILS_MASTER_KEY` on the host and deploy the `Dockerfile`. The container runs `db:prepare` on start.
4. Make yourself an admin (see Reviewing).

## How hours are counted

A project is linked to one Hackatime project. Only time logged on or after the start date counts
(`Clanker::START_DATE` in `config/initializers/clanker.rb`, currently December 14, 2026).
Plans and their hours live in `app/models/plan.rb`.

## Shipping

To ship, a project needs its hours, a description, a link where anyone can try it and a screenshot. The
person's name, birthday, address and age check come from their Hack Club Auth account, never from a form
here; if something is missing, the ship page sends them to Hack Club Auth's portal and back. Birthday and
address are encrypted in the database.

Screenshots are stored on local disk in development and on Cloudflare R2 in production.

## Reviewing

`/admin` is the review queue, for admins only (everyone else gets a 404). Make someone an admin after
they've logged in once:

```sh
bin/rails "clanker:admin[someone@example.com]"
```

Each shipped project can be approved or sent back with a note. Sending back un-ships it, shows the note
to its owner, and lets them fix it and ship again. Approved projects get marked as paid once the plan is
bought. Each list downloads as a CSV with the Unified YSWS Database's column names.

### Ari

With `ari` in credentials, every ship is also sent to [Ari](https://ari.hackclub.com/docs/webhooks), and the
decision comes back to `/webhooks/ari`. In Ari's Settings → Webhooks, set the destination URL to
`https://<domain>/webhooks/ari` and copy the program ID and both secrets into credentials.

- Approved: moves to "Approved, not paid", with the hours Ari settled on.
- Changes, rejected or reverted: goes back to its owner with the reviewer's note, and they can ship again.
- Requeued: goes back to "Waiting".
- Corrections a reviewer makes to the name, description, links or Hackatime projects are copied here.

You can still decide in `/admin`; that takes the project off Ari first. If a ship couldn't be sent, `/admin`
says why and has a "Send to Ari" button. Only production sends ships, so test ships never reach reviewers.

## Not built yet

- Sending approved projects to the Unified YSWS Database automatically (use the CSV), and emailing people.
- Shipping isn't closed after the deadline (`Clanker::DEADLINE`); the date is only shown on the home page.
