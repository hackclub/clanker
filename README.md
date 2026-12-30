# Clanker

A Hack Club YSWS: build anything for 4 hours, get a month of a $20 AI plan. Every plan costs 1 hour per $5.

## Run it

You need Postgres running on your machine.

```sh
bin/setup            # installs gems, prepares the database, starts the server
# or: bin/rails db:prepare && bin/rails server
```

In development, `/dev_login` logs you in without OAuth, and projects get a "Test ship" button that skips the hours.

## JavaScript

Standard Rails: import maps, Turbo and Stimulus, with no build step and no inline scripts. Controllers are in
`app/javascript/controllers`. Three things to keep in mind:

- Links and forms that end up on another site (logging in, linking Hackatime, shipping) need `data: { turbo: false }`.
- The review page skips Turbo Drive, so the browser can ask before losing typed text or a recording.
- Admin pages are never recorded by PostHog. The `session-recording` tag in the layout makes Turbo load the whole page
  again between admin and everything else, so keep it.

## PostHog

Only production sends anything to PostHog, even if `.env` has the key. People are identified there by their database ID,
so your local users would overwrite the real people with the same IDs.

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
# the bot that DMs makers their review; without it verdicts still work, and the email still goes out
slack:
  bot_token: xoxb-...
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
4. Make a Slack app with the bot scopes `chat:write`, `files:write` and `im:write`, install it in the Hack Club
   workspace and add its token to credentials as `slack.bot_token`.
5. Make yourself an admin (see Reviewing).

## The home page

People sign up with their email, right on the home page (`app/controllers/start_controller.rb`). Then a window says what
happens next (`app/views/pages/_leaving.html.erb`), and after 4 seconds it sends them to Hack Club Auth. The email goes along
as `login_hint`, so it's filled in there already. An email we know skips the window. They pick their AI when they name their
project, unless they already did in the plan table. People who are logged in see their next step instead (`app/models/nudge.rb`).

The email is also saved, encrypted, so we can remind people who stop halfway (the `emails` table, `app/models/email.rb`).
Emails are never deleted. Admins see the ones without an account on `/admin/users`. Nothing sends reminders yet. People have
to say they're 13 to 18 first, because US law is stricter about younger children.

Most visitors come from Instagram, whose built-in browser can lose logins: Hack Club Auth emails a code that only works in
the browser it was asked for in. We tried opening Safari from the button, but nothing happens in Instagram on iPhones, so the
login always starts right there. In Instagram, Facebook, Threads, Snapchat and TikTok the window says to come back with the
code (and stays 2 seconds longer), and someone who's back at the email box sees how to get to a real browser
(`app/views/start/_email.html.erb`).

PostHog sees that browser as a new person, so `user_logged_in` has `from_app` (say, "Instagram") and `left_app` (whether
they switched browsers). `login_started` is sent when someone leaves for Hack Club Auth, and `login_failed` when they come
back without being logged in, with a `reason`: `cancelled`, `lost_session` (their browser didn't keep our cookie),
`wrong_state`, `hack_club_error` or `too_many_tries`. Someone who starts and never shows up again was lost on Hack Club Auth.

## The first project

Until someone ships or makes a second project, `/projects` is a five-step guide (`app/models/onboarding.rb`, with a view
per step in `app/views/projects/steps`): name it, set up Hackatime, start coding, reach the hours, ship. Only the
current step is open. Naming comes first because it works on a phone. Setting up Hackatime doesn't: someone new to it
goes through its editor setup (`hackatime.hackclub.com/setup`) before it sends them back.

So on a phone, the steps that need a computer are replaced by one screen (`app/views/projects/_handoff.html.erb`) for
emailing themselves a link to `/continue` (see [Emails](#emails)), and for doing the age check and address. Visits to `/continue` in PostHog show how many
people make it to their computer. To see it on yours, use the phone view in your browser's developer tools and reload.

## The funnel

The server tells PostHog about each step, because ad blockers hide about a third of people's browsers from it:
`signup_email_entered`, `login_started`, `user_logged_in` (or `login_failed`, with a `reason`),
`project_created`, `computer_link_sent` (a phone emailed itself the link), `hackatime_linked`, `coding_started` (15 minutes tracked), `hours_reached`, `ship_page_opened` (with
what's still missing) and `project_shipped`. Each one says the `device` and, inside something like Instagram, the `app`.
`coding_started` and `hours_reached` are sent when someone opens a page here, so they can be late.
`hackatime_project_picked` is the first pick, when it wasn't made while creating the project.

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
here; if something is missing, the ship page saves what they've typed, then sends them to Hack Club Auth's portal and
back. The projects page also asks for the age check and address early, since the check can take a day. Birthday and
address are encrypted in the database.

People also pick what they made (`app/models/project_kind.rb`), and the form says what to link for it. The rules come from
Hack Club's [submission guidelines](https://hackclub.gitbook.io/ysws-project-submission-guidelines/BLBRN8LIfoCZhFV6oMNR/what-makes-a-project-shipped).
Only links that never count are refused, like a video of a website. Reviewers and Claude see the same rules and judge the rest.

Screenshots are stored on local disk in development and on Cloudflare R2 in production. The page checks their size and
type as soon as one is picked (`screenshot_controller.js`); the server checks again.

## Reviewing

`/admin` is the review queue, ported from [Taiyaki](https://github.com/hackclub/taiyaki) (MIT, Hack Club). Everyone
else gets a 404. Make the first admin from the command line after they've logged in once; admins make
other people reviewers or admins on `/admin/users`:

```sh
bin/rails "clanker:admin[someone@example.com]"
```

- **Reviewers** see projects, but not real names, emails, birthdays or addresses. **Admins** see everything,
  do the fraud check and fulfillment, and download the CSVs. Nobody can review their own project (except in development).
- Every ship is a `Submission`: a snapshot of the project, with its own verdict and history.
- Opening a project claims it, so two people don't review it at once. A claim ends 90 seconds after the page closes.
- A reviewer **approves** (with hours and an analysis), **sends back** (the maker sees the message and can ship
  again), **rejects for good**, or sends it to **second review**, which only admins can decide.
- Approve and Send back open a window with the exact Slack DM. Once confirmed, the maker gets it on Slack and
  [by email](#emails), and sees the message on their projects page. If one fails, the review says why and has a button to
  send it again. "Not told yet" in the queue means neither got through.
- A **screen recording** is optional: make one on the review page or upload it (MP4, WebM or MOV, up to 90 MB). It goes to the
  maker with the DM and on their projects page.
- This is only the ship review. Makers are told that a fraud review comes next and can take 3 to 5 working days. Their page
  says the same whatever that finds.
- An approved project goes to Telescreen, where the Fraud Squad checks its hours. See Telescreen below.
- It's also **pending fraud** and **pending fulfillment** here. An admin clears the fraud check first (or sends the
  project back), then does the **final check**: confirm the hours and the justification, buy the plan, mark it as paid.
  Paying needs both our own fraud check and Telescreen's result. The CSV has the Unified YSWS Database's column names.
- Hack Club's submission guidelines are enforced on approval: specific technical features, a reason whenever the hours
  aren't exactly the counted ones, and a reason if the repo was approved before or the maker is over 18 by now.
  They all end up in the justification, with the days Hackatime saw work on each project.

Commits and READMEs come from GitHub, which allows 60 requests an hour without a key. For more, plus line counts
on commits, add a [gh-proxy](https://gh-proxy.hackclub.com) key to credentials as `gh_proxy.api_key`.

New projects can't ship after `Clanker::DEADLINE`. Projects that were shipped before and sent back still can.

## Claude's reviews

`/admin/submissions/drafts` has Claude's drafts on one page, longest wait first. Each has the message, ready to edit, and
one button for what Claude suggested. Anything else happens on the full review page.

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

To turn it on, make a key with `openssl rand -hex 32` and add it to credentials as `review_api.key` or to the host as
`REVIEW_API_KEY`. Without a key it's a 404. Then connect Claude to `https://clanker.hackclub.com/mcp` with the header
`Authorization: Bearer <key>`: on claude.ai as a custom connector, or in Claude Code with

```
claude mcp add --transport http clanker https://clanker.hackclub.com/mcp --header "Authorization: Bearer <key>"
```

## Telescreen

Approved projects are sent to [Telescreen](https://telescreen.hackclub.com), where Hack Club's Fraud Squad checks the
hours and the Hackatime time (`app/services/telescreen.rb`). The web server syncs every 5 minutes, in production only,
and `bin/rails clanker:telescreen` does it right away. It works like [Taiyaki's](https://github.com/hackclub/taiyaki/blob/main/docs/review-gates.md).

- It gets the name, links, Hackatime projects, and the maker's Slack and Hackatime IDs. No emails or addresses.
- A project can't be marked as paid until there's a result. **Pass** goes to the final check, **pass with a deduction**
  too with those hours taken off, and **couldn't review** too with a warning. **Fraud** can't be paid.
- The maker never sees the result. Until it's paid or sent back, their project just says it's in fraud review.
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

## Emails

Emails go out through [Loops](https://loops.so) as transactional emails (`app/services/loops.rb`): one email to one person,
who isn't added to a mailing list. The wording lives in Loops, with links to the live site. These are the ones so far:

| Email | When | Variables | Credential |
|---|---|---|---|
| Computer link | Someone on a phone presses "Email me the link" | `projectName`, `planName` | `loops.computer_link_id` |
| Review result | A project is approved, sent back or rejected for good | `subject`, `opening`, `feedback` (a list, each line's words in `text`), `nextStep` | `loops.review_result_id` |

The review result's wording is in `ReviewEvent#wording`, so the email and the Slack DM always say the same.

To turn one on, make and publish the email in Loops with exactly those variables, then add its Transactional ID and an API
key to credentials (`loops.api_key`), or to the host as, say, `LOOPS_COMPUTER_LINK_ID` and `LOOPS_API_KEY`. Without the
computer link, the phone's share menu is the main button instead. Development sends real emails too once
they're set, except to `/dev_login`'s `@example.com` address, which Loops accepts but never delivers.

## Not built yet

- Sending approved projects to the Unified YSWS Database automatically (use the CSV), and reminder emails.
