# Clanker

A Hack Club YSWS: build anything for 4 hours, get a month of a $20 AI plan. Every plan costs 1 hour per $5.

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
# production only
r2:
  access_key_id: ...
  secret_access_key: ...
  endpoint: https://<account id>.r2.cloudflarestorage.com
  bucket: ...
```

Production won't boot if any of these or `DATABASE_URL` are missing, and says which. It also needs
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
Plans and their hours live in `app/models/plan.rb`. $20 plans cost 3 hours until December 23, 2026; projects
shipped before the change still need 3 (`projects.three_hour_deal`).

Time Hackatime files under "ai coding" counts for a third (`Clanker.counted_seconds`), because Hack Club allows no more.
Projects shipped before this rule get their plan by tracked hours (`projects.plan_by_tracked_hours`), but the hours
reported for them are still the counted ones.

## Shipping

To ship, a project needs its hours, a description, a link where anyone can try it and a screenshot. The
person's name, birthday, address and age check come from their Hack Club Auth account, never from a form
here; if something is missing, the ship page sends them to Hack Club Auth's portal and back. Birthday and
address are encrypted in the database.

Screenshots are stored on local disk in development and on Cloudflare R2 in production.

## Reviewing

`/admin` is the review queue, ported from [Taiyaki](https://github.com/hackclub/taiyaki) (MIT, Hack Club). Everyone
else gets a 404. Make the first admin from the command line after they've logged in once; admins make
other people reviewers or admins on `/admin/users`:

```sh
bin/rails "clanker:admin[someone@example.com]"
```

- **Reviewers** see projects, but not real names, emails, birthdays or addresses. **Admins** see everything,
  do the final check and download the CSVs. Nobody can review their own project (except in development).
- Every ship is a `Submission`: a snapshot of the project, with its own verdict and history.
- Opening a project claims it, so two people don't review it at once. A claim ends 90 seconds after the page closes.
- A reviewer **approves** (with hours and an analysis), **sends back** (the maker sees the message and can ship
  again), **rejects for good**, or sends it to **second review**, which only admins can decide.
- An approved project goes to Telescreen, where the Fraud Squad checks its hours. See Telescreen below.
- Then it waits for an admin's **final check**: confirm the hours and the justification, buy the plan,
  mark it as paid. The CSV has the Unified YSWS Database's column names.
- Hack Club's submission guidelines are enforced on approval: specific technical features, a reason whenever the hours
  aren't exactly the counted ones, and a reason if the repo was approved before or the maker is over 18 by now.
  They all end up in the justification, with the days Hackatime saw work on each project.

Commits and READMEs come from GitHub, which allows 60 requests an hour without a key. For more, plus line counts
on commits, add a [gh-proxy](https://gh-proxy.hackclub.com) key to credentials as `gh_proxy.api_key`.

New projects can't ship after `Clanker::DEADLINE`. Projects that were shipped before and sent back still can.

## Claude's reviews

Claude reviews waiting projects through an MCP server at `/mcp` (`app/services/review_tools.rb`). It can only write
drafts: a person still presses Approve or Send back.

| Tool | What it does |
|---|---|
| `list_waiting_projects` | Waiting projects Claude hasn't reviewed, oldest first |
| `get_project` | What's needed to judge one. Doesn't include who made it |
| `submit_review` | Hands in a review |

A review has an `outcome` and texts. `approved` needs `technical_features`, `analysis`, `reasoning` and `originality`.
`rejected` needs `feedback` (for the maker) and `reasoning`. `manual_review` needs `flag`, and goes to second review.
`reasoning`, `originality` and `flag` are only shown to reviewers. A draft never replaces what a reviewer wrote.

To connect Claude, add `https://clanker.hackclub.com/mcp` as a custom connector on claude.ai, or run

```
claude mcp add --transport http clanker https://clanker.hackclub.com/mcp
```

Then log in with Hack Club and press Allow. Only admins can, and only Claude can be connected
(`app/controllers/oauth_controller.rb`). Claude acts as whoever connected it, so it can't review their own projects.
It's cut off when they're logged out from the Users page or stop being an admin.

## Telescreen

Approved projects are sent to [Telescreen](https://telescreen.hackclub.com), where Hack Club's Fraud Squad checks the
hours and the Hackatime time (`app/services/telescreen.rb`). The web server syncs every 5 minutes, in production only,
and `bin/rails clanker:telescreen` does it right away. It works like [Taiyaki's](https://github.com/hackclub/taiyaki/blob/main/docs/review-gates.md).

- It gets the name, links, Hackatime projects, and the maker's Slack and Hackatime IDs. No emails or addresses.
- A project can't be marked as paid until there's a result. **Pass** goes to the final check, **pass with a deduction**
  too with those hours taken off, and **couldn't review** too with a warning. **Fraud** can't be paid.
- The maker sees nothing of this. Until it's paid or sent back, their project just says it's waiting for review.
- After the final check, Telescreen is told if it was approved or rejected.

To turn it on, Clanker needs an event in Telescreen with a **number** review field called `deflateHours`, for the hours to
take off. Add the event's API key to credentials as `telescreen.api_key` or to the host as `TELESCREEN_API_KEY`. Without
a key nothing is sent, and payments don't wait.

## Airtable

Every project that was ever shipped is mirrored to the Approved Projects table of the "YSWS - Clanker" Airtable base,
whatever its review came to (`app/services/airtable_mirror.rb`). The web server syncs it every 5 minutes, in production
only, and `bin/rails clanker:airtable` does it right away. It's one way: edits to mirrored columns in Airtable are
overwritten, other columns are left alone, and rows are never deleted.

The columns are the ones Taiyaki's Approved Projects table has, plus Project ID, which the sync finds rows by. That
includes names, emails, birthdays and addresses, so be careful who can open the base. Hours, justification, Approved At
and Reviewed By stay empty until the final check is done.

To turn it on, make a [personal access token](https://airtable.com/create/tokens) for that base with `data.records:read`
and `data.records:write`, and add it to credentials as `airtable.api_key` or to the host as `AIRTABLE_API_KEY`.
A new column has to be made in Airtable before it's added to `AirtableMirror::FIELDS`.

## Not built yet

- Sending approved projects to the Unified YSWS Database automatically (use the CSV), and emailing people.
