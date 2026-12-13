# KILN Backend

[![CI](https://github.com/Ars-programming/kiln-backend/actions/workflows/ci.yml/badge.svg)](https://github.com/Ars-programming/kiln-backend/actions/workflows/ci.yml)

JSON REST API for the KILN studio website. It stores contact-form inquiries in
PostgreSQL, emails the studio about each new inquiry, and gives authenticated
administrators an API to review and manage inquiries.

The website itself lives next to this folder in `../kiln-next` (Next.js 15).

**Live:** website https://kiln-digital-studio.vercel.app · API https://kiln-studio-api.onrender.com/up
(free Render plan with a Neon database; the API sleeps when idle and wakes in about a minute).

The admin panel of the KILN website, built on this API (sample data from `bin/rails demo:seed`):

| Overview (`GET /api/v1/admin/stats`) | Inbox (`GET /api/v1/admin/inquiries`) |
| --- | --- |
| ![Admin overview with inquiry statistics](docs/screenshots/admin-dashboard.png) | ![Admin inbox with search, status tabs and actions](docs/screenshots/admin-inbox.png) |

| Detail (`GET /api/v1/admin/inquiries/:id`) | Delete (`DELETE /api/v1/admin/inquiries/:id`) |
| --- | --- |
| ![One inquiry with contact details](docs/screenshots/admin-inquiry-detail.png) | ![Deleting asks for confirmation first](docs/screenshots/admin-delete-confirmation.png) |

### At a glance

- **Rails 8.1 API + PostgreSQL**, versioned REST endpoints under `/api/v1`, one JSON envelope for every response.
- **Contact inquiries** validated, spam-filtered (honeypot, timing, Cloudflare Turnstile) and rate limited.
- **Email notifications** sent by a background job; delivery problems never reach the visitor.
- **Admin API**: token login, list/search/filter/paginate, read/unread, archive/restore, delete, statistics.
- **183 automated tests**; RuboCop, Brakeman and bundler-audit run on every push (GitHub Actions).

```mermaid
flowchart LR
  visitor([Visitor]) -->|contact form| web[Next.js website]
  admin([Studio admin]) -->|admin pages| web
  web -->|POST /api/v1/inquiries| api[Rails API]
  web -->|Bearer token, server-side only| api
  api --> db[(PostgreSQL)]
  api -->|background job| mail[SMTP email to the studio]
  web -. token check .-> turnstile[Cloudflare Turnstile]
  api -. verifies token .-> turnstile
```

**Key decisions**

- **Tokens are never stored in plain text.** Admin logins return a random token; only its
  SHA-256 digest is saved, sessions expire, and every one can be revoked from the command line.
- **Bots learn nothing.** Honeypot hits, impossible timings and future timestamps get the same
  `201` as real visitors, but nothing is stored or emailed.
- **The visitor never waits for email.** Notifications go through Active Job with retries; a
  mail failure is logged, the inquiry is still saved.
- **Client IPs are only trusted from known proxies**, so rate limits cannot be dodged with a
  forged `X-Forwarded-For` or `Forwarded` header.
- **Configuration fails fast.** Production refuses to boot with a missing or insecure setting
  (hosts, CORS, Turnstile, email) and names the variable, never its value.
- **Archive is reversible, delete is permanent.** The admin website asks for confirmation before
  `DELETE`.

---

## Contents

1. [Architecture](#architecture)
2. [Requirements](#requirements)
3. [Setup on Windows (Git Bash)](#setup-on-windows-git-bash)
4. [PostgreSQL setup](#postgresql-setup)
5. [Environment variables](#environment-variables)
6. [Database setup and migrations](#database-setup-and-migrations)
7. [Creating an admin account](#creating-an-admin-account)
8. [Running the backend and the website together](#running-the-backend-and-the-website-together)
9. [API reference](#api-reference)
10. [Email notifications](#email-notifications)
11. [Security](#security)
12. [Testing and code checks](#testing-and-code-checks)
13. [Production deployment](#production-deployment)
14. [Troubleshooting](#troubleshooting)

---

## Architecture

```
Browser ──> kiln-next (Next.js, :3000) ──fetch──> kiln-backend (Rails API, :3001) ──> PostgreSQL (:5432)
                                                        │
                                                        └──> Action Mailer (tmp/mails in dev, SMTP in production)
```

- **Rails 8.1, API-only mode.** No views or sessions/cookies; every response is JSON.
- **PostgreSQL** for all data. Database settings come from environment variables.
- **Versioned REST API** under `/api/v1`.
- **Admin authentication** with bcrypt passwords and random Bearer tokens. Only a
  SHA-256 digest of each token is stored; tokens expire and can be revoked.
- **Rate limiting** with Rails 8's built-in `rate_limit`.
- **Email** with Action Mailer, sent in the background with Active Job
  (in-process `:async` in development, Solid Queue in production).
- **Strict CORS** with `rack-cors`: only the origins you configure may call `/api/*`.

Main folders:

| Path | Contents |
| --- | --- |
| `app/models` | `Inquiry`, `AdminUser`, `AdminSession` (validations, normalization, token handling) |
| `app/controllers/api/v1` | Public `InquiriesController` |
| `app/controllers/api/v1/admin` | `BaseController` (auth), `SessionsController`, `InquiriesController`, `StatsController` |
| `app/controllers/concerns` | `ApiResponses` (JSON envelope + error handling), `RateLimited` |
| `app/mailers`, `app/views/inquiry_mailer` | New-inquiry notification email (text + HTML); `SystemMailer` for `mail:test` |
| `app/jobs/notification_delivery_job.rb` | Background email delivery with retries and the local file fallback |
| `app/jobs/prune_admin_sessions_job.rb` | Deletes expired admin sessions (daily in production via `config/recurring.yml`) |
| `app/controllers/errors_controller.rb` | JSON 404 for unknown URLs (catch-all route) |
| `config/kiln_mail.rb` | SMTP settings read from environment variables |
| `config/kiln_hosts.rb` | API host names from `APP_HOST` (production Host header protection) |
| `config/initializers/cors.rb` | Strict CORS configuration |
| `db/migrate`, `db/schema.rb` | Database schema |
| `lib/tasks/admin.rake` | `admin:create`, `admin:reset_password`, `admin:revoke_sessions`, `admin:prune_sessions` |
| `lib/admin_maintenance.rb` | Hidden password prompt and session revocation used by the admin tasks |
| `lib/tasks/mail.rake` | `mail:check`, `mail:test` |
| `lib/tasks/demo.rake`, `lib/kiln_demo.rb` | `demo:seed`, `demo:clear`: fictional sample inquiries for demos (never in production) |
| `config/kiln_proxies.rb` | Trusted proxies (`TRUSTED_PROXIES`, `TRUST_CLOUDFLARE_PROXIES`) and the middleware that drops forged client-IP headers |
| `test/` | Model, mailer, job, task and API (integration) tests |

### Data model

| Table | Key columns | Notes |
| --- | --- | --- |
| `inquiries` | `name`, `email`, `phone`, `company`, `service`, `budget`, `message`, `status`, `ip_address`, `user_agent`, `read_at`, `archived_at` | `status` is `pending`, `read` or `archived` (database check constraint). Indexed on `status`, `created_at`, `email`. |
| `admin_users` | `email`, `password_digest`, `name`, `role` | Email unique regardless of case (index on `lower(email)`). `role` is `admin` or `owner`. |
| `admin_sessions` | `admin_user_id`, `token_digest`, `expires_at`, `last_used_at`, `ip_address`, `user_agent` | Belongs to an admin user (foreign key, `ON DELETE CASCADE`, deferrable). `token_digest` is unique. |

---

## Requirements

| Software | Version used | Notes |
| --- | --- | --- |
| Ruby | 4.0.x (see `.ruby-version`) | **Use 4.0.10 or later** for anything public (see [Security](#security)). On Windows use [RubyInstaller](https://rubyinstaller.org/) with the MSYS2 Devkit (needed to build native gems such as `bcrypt`). |
| Bundler | 4.x | Ships with Ruby. |
| PostgreSQL | 18 | The Windows installer from postgresql.org; adds the `postgresql-x64-18` service. |
| Git for Windows | any recent | Provides Git Bash, used for all commands below. |
| Node.js / npm | 24 / 12 | Only for the frontend (`../kiln-next`). |

Check what you have:

```bash
ruby -v
bundle -v
psql --version
node -v && npm -v
```

If `psql` is not found, add `C:\Program Files\PostgreSQL\18\bin` to your Windows `PATH`
and open a new Git Bash window.

---

## Setup on Windows (Git Bash)

```bash
cd ~/Desktop/AI_Web_Projects/Project_01/kiln-backend
bundle install
cp .env.example .env        # then edit .env (see "Environment variables")
```

`.env` is ignored by Git. Never commit it.

---

## PostgreSQL setup

1. Make sure the PostgreSQL service is running:

   ```bash
   sc query postgresql-x64-18        # STATE should be RUNNING
   pg_isready -h localhost -p 5432   # "accepting connections"
   ```

2. Create a dedicated database role for the app (once). Connect as the `postgres`
   superuser and create a role that can log in and create databases. Choose your own
   password; it is typed at the prompt, not on the command line:

   ```bash
   psql -U postgres -h localhost -c "CREATE ROLE kiln WITH LOGIN CREATEDB;"
   psql -U postgres -h localhost -c "\password kiln"
   ```

3. Check that the role can connect:

   ```bash
   psql -U kiln -h localhost -d postgres -c "SELECT 1;"
   ```

4. Put the same user name and password into `.env` (`DB_USERNAME`, `DB_PASSWORD`).

The app role does **not** need superuser rights. Keep `pg_hba.conf` on
`scram-sha-256`; never switch it to `trust`.

---

## Environment variables

Copy `.env.example` to `.env` and fill in your own values. `dotenv-rails` loads `.env`
in development and test only; in production set real environment variables.

> **Quoting:** if a value contains `#` or `$`, wrap it in single quotes,
> e.g. `DB_PASSWORD='...'`. An unquoted `#` starts a comment and silently cuts the value.

| Variable | Required | Default | Purpose |
| --- | --- | --- | --- |
| `DB_HOST` | no | `localhost` | PostgreSQL host |
| `DB_PORT` | no | `5432` | PostgreSQL port |
| `DB_USERNAME` | yes | `postgres` | Database role (e.g. `kiln`) |
| `DB_PASSWORD` | yes | (none) | Password of that role |
| `PORT` | no | `3001` | Port the API listens on |
| `CORS_ALLOWED_ORIGINS` | production: yes | `http://localhost:3000` in dev/test | Comma-separated list of website origins allowed to call the API. Each entry must be a bare origin (`scheme://host[:port]`, no path); an invalid entry stops the app from booting instead of being ignored. Production requires at least one entry and accepts only `https://`. In development the website is additionally accepted from any local port (`http://localhost:<port>`, `127.0.0.1`, `[::1]`). |
| `ADMIN_SESSION_TTL_HOURS` | no | `12` | How long an admin login token is valid |
| `ADMIN_NOTIFICATION_EMAIL` | production: yes | (none) | Where new-inquiry emails go (comma-separated for several). Empty in development/test = no emails. Production refuses to boot without a valid address. |
| `MAIL_FROM` | no | `KILN Website <SMTP_USERNAME>` if that is an email, else `KILN Website <no-reply@APP_HOST or localhost>` | Sender of notification emails. With Gmail it must be your Gmail address (or a verified alias). |
| `SMTP_ADDRESS` | production: yes | (none) | SMTP server, e.g. `smtp.gmail.com`. Empty in development = emails saved to `tmp/mails`. |
| `SMTP_PORT` | no | `587` | SMTP port |
| `SMTP_DOMAIN` | no | (none) | HELO domain, e.g. `gmail.com` |
| `SMTP_USERNAME` / `SMTP_PASSWORD` | usually | (none) | SMTP login. Gmail: your full Gmail address and a 16-character **app password** (no spaces). |
| `SMTP_AUTHENTICATION` | no | `plain` | `plain`, `login` or `cram_md5` (only used when a username is set) |
| `SMTP_ENABLE_STARTTLS` | no | `true` | Use STARTTLS |
| `MAIL_FILE_FALLBACK` | no | `true` in development, `false` elsewhere | Save emails that could not be delivered to `tmp/mails/undelivered` instead of failing the job |
| `APP_HOST` | production: yes | (none) | Public host name(s) of the API, comma-separated, e.g. `api.example.com`. Production accepts only these `Host` headers (others get 403; `/up` is exempt) and refuses to boot without it. A leading dot (`.example.com`) also allows subdomains. |
| `TRUSTED_PROXIES` | no | (none) | Extra proxy IPs/CIDR ranges (comma-separated) whose `X-Forwarded-For` Rails trusts, on top of loopback and private networks. The header is ignored from anyone else. Invalid entries stop the boot. |
| `TRUST_CLOUDFLARE_PROXIES` | behind Cloudflare: yes | (off) | `true` when the API is proxied by Cloudflare: trusts Cloudflare's published IP ranges (`config/kiln_proxies.rb`) so rate limits and stored IPs are per visitor, not per Cloudflare server. |
| `TURNSTILE_SECRET_KEY` | production: yes | (none) | Secret key of your Cloudflare Turnstile widget. When set, every contact form submission needs a valid Turnstile token. Production refuses to boot without it or with a Cloudflare test key. Server-only, never send it to the website. |
| `TURNSTILE_EXPECTED_HOSTNAMES` | no | hosts of `CORS_ALLOWED_ORIGINS` | Comma-separated website hostnames that Turnstile tokens may come from (others are rejected). For local tests with Cloudflare's test keys use `example.com`. |

Production also needs `RAILS_MASTER_KEY` (or `SECRET_KEY_BASE`) and
`KILN_BACKEND_DATABASE_PASSWORD` (see [Production deployment](#production-deployment)).

To check that Rails sees your database settings **without printing the password**:

```bash
bin/rails runner 'c = ActiveRecord::Base.connection_db_config.configuration_hash; puts c.except(:password).inspect; puts "password set: #{c[:password].present?}"'
```

---

## Database setup and migrations

```bash
bin/rails db:prepare        # creates kiln_backend_development + kiln_backend_test if needed, then migrates
bin/rails db:migrate        # apply new migrations
bin/rails db:migrate:status # list migrations and whether they ran
bin/rails db:test:prepare   # reload the test database schema
```

If `db:prepare` fails with "server closed the connection unexpectedly" on a brand-new
machine, create the databases explicitly first (see [Troubleshooting](#troubleshooting)):

```bash
bin/rails db:create
bin/rails db:prepare
```

### Sample data for demos

To show the admin panel with realistic content, add 14 fictional inquiries (every address
uses a reserved `.example` domain, so no real person is named or emailed):

```bash
bin/rails demo:seed   # adds the samples that are not there yet (safe to run twice)
bin/rails demo:clear  # removes only those samples; other inquiries are kept
```

Both tasks refuse to run in production. They add rows to your development database, so skip
them if you keep real test messages there that you do not want mixed with samples.

---

## Creating an admin account

There is no public registration. Create administrators from the command line. Pick your
own password (at least 12 characters) and keep the single quotes around it:

```bash
ADMIN_EMAIL=you@example.com ADMIN_NAME="Your Name" ADMIN_ROLE=owner ADMIN_PASSWORD='choose-a-long-password' bin/rails admin:create
```

The command prints only the email and role. Afterwards, clear the command from your shell
history, because it contained the password:

```bash
history -c && rm -f ~/.bash_history
```

### Resetting a password and logging an admin out

```bash
bin/rails "admin:reset_password[you@example.com]"
```

The command asks for the new password twice with typing hidden (it is never accepted
as an argument or environment variable, so it stays out of shell history). It must be at
least 12 characters. In one step it saves the password, logs that admin out on every
device and clears any failed-login lockout for the account. In Git Bash, typing can only
be hidden when the command runs in a real console. Run it through `winpty ruby` (winpty
needs the Ruby executable, not the `bin/rails` script), or run `ruby bin/rails ...` from
PowerShell. The command warns you if typing cannot be hidden.

```bash
winpty ruby bin/rails "admin:reset_password[you@example.com]"
```

To log an admin out everywhere without changing the password (for example after a lost
laptop), or to log out every admin:

```bash
bin/rails "admin:revoke_sessions[you@example.com]"
bin/rails "admin:revoke_sessions[all]"
```

Remove expired login sessions at any time (production also does this daily, see
[Production deployment](#production-deployment)):

```bash
bin/rails admin:prune_sessions
```

---

## Running the backend and the website together

Use two Git Bash windows.

**Window 1: backend (http://localhost:3001)**

```bash
cd ~/Desktop/AI_Web_Projects/Project_01/kiln-backend
bin/rails server
```

Check it: open http://localhost:3001/up (a green page means the app booted).

**Window 2: website (http://localhost:3000)**

```bash
cd ~/Desktop/AI_Web_Projects/Project_01/kiln-next
npm install                 # first time only
cp .env.example .env.local  # first time only (NEXT_PUBLIC_API_URL=http://localhost:3001)
npm run dev
```

Open http://localhost:3000 and use the contact form. Stop either server with `Ctrl+C`.

---

## API reference

Base URL (development): `http://localhost:3001/api/v1`. All requests and responses are JSON.

### Response format

Success:

```json
{ "data": { ... }, "meta": { ... } }
```

`meta` is present only on paginated lists.

Error:

```json
{ "error": { "code": "validation_failed", "message": "Some fields are invalid.", "details": { "email": ["Email is not a valid email address"] } } }
```

| HTTP | `code` | When |
| --- | --- | --- |
| 400 | `bad_request` | Malformed JSON or missing parameter |
| 401 | `unauthorized` | Missing, invalid or expired admin token |
| 401 | `invalid_credentials` | Wrong email or password at login (same answer for both) |
| 404 | `not_found` | Unknown record, or a URL / method the API does not have |
| 413 | `payload_too_large` | Request body over 64 KB |
| 422 | `validation_failed` | Invalid input; `details` lists messages per field |
| 429 | `rate_limited` | Too many requests; see the `Retry-After` header (seconds) |
| 500 | `internal_error` | Unexpected error (production hides the details) |

### Health check

`GET /up` returns 200 when the app boots.

### Public: submit an inquiry

`POST /api/v1/inquiries`

```json
{
  "name": "Jane Doe",
  "email": "jane@example.com",
  "company": "Acme",
  "service": "Website",
  "message": "We would like a new website for our studio.",
  "website": "",
  "started_at": 1765130000000
}
```

| Field | Rules |
| --- | --- |
| `name` | required, 2 to 100 characters |
| `email` | required, valid address, max 254 |
| `message` | required, 10 to 5000 characters, at most 3 links |
| `phone` | optional, digits, spaces and `+ - ( ) .`, 6 to 30 characters |
| `company` | optional, max 150 |
| `service` | optional, one of `Brand identity`, `Website`, `Product design`, `Something else` |
| `budget` | optional, max 50 |
| `website` | honeypot: must be empty (bots fill it in) |
| `started_at` | required for the inquiry to be stored: milliseconds since epoch when the form was shown. Missing or malformed values are treated as spam (silent `201`, nothing stored). |
| `turnstile_token` | Cloudflare Turnstile token from the website widget. Required whenever `TURNSTILE_SECRET_KEY` is set (always in production). |

The fields may also be nested under `"inquiry": { ... }`. Any other field (for example
`status`) is ignored.

Response `201 Created`:

```json
{ "data": { "status": "received", "created_at": "2026-12-07T19:35:59.736Z" } }
```

Submissions that fill the honeypot, have no valid `started_at`, have a `started_at` more
than 5 minutes in the future, or arrive less than 3 seconds after `started_at` get the
same `201` response but are not stored. Rate limits: 5 per 10 minutes and 20 per
day per IP address.

**Cloudflare Turnstile.** When `TURNSTILE_SECRET_KEY` is set, every submission must carry a
`turnstile_token`, which Rails verifies with Cloudflare's Siteverify API before saving.
Order of checks: rate limit → body size → honeypot/`started_at` (silent `201`) → field
validation (`422 validation_failed`, the token is not used up) → Turnstile → save and
notify. Turnstile errors:

| HTTP | `code` | When |
| --- | --- | --- |
| 422 | `verification_failed` | Token missing, invalid, expired, already used (by Cloudflare or this API), from another hostname, or for an action other than exactly `contact` (a missing action is also rejected) |
| 503 | `verification_unavailable` | Cloudflare could not be reached or answered with an error (timeout 5 s). The inquiry is **not** saved (fail closed). |

Every token must carry exactly the action `contact` (set by the website widget); a wrong or
missing action is rejected. The single exception: outside production, with one of Cloudflare's
test secrets explicitly configured (its answers never contain an action), a missing action is
accepted. Production refuses to boot with a test secret, so it is always strict.

The visitor only sees a generic message; Cloudflare's answer and the secret key are never
returned or logged (logs show only a reason code such as `timeout-or-duplicate`).

### Admin: log in

`POST /api/v1/admin/session`

Rate limits: 5 attempts per minute per IP, and per account: after 10 failed attempts for
the same email within 15 minutes, that email gets `429` (`Retry-After: 900`), even with
the right password, until the 15 minutes are over. A successful login resets the
account counter. Unknown emails are treated the same way, so the response reveals nothing.

```json
{ "email": "you@example.com", "password": "your-password" }
```

Response `201 Created`:

```json
{
  "data": {
    "token": "<random token, shown only once>",
    "expires_at": "2026-12-08T07:00:00.000Z",
    "admin": { "id": 1, "email": "you@example.com", "name": "Your Name", "role": "owner" }
  }
}
```

Send the token on every admin request:

```
Authorization: Bearer <token>
```

### Admin: check the current session

`GET /api/v1/admin/session` returns `200` with `{ "data": { "expires_at": "...", "admin": { ... } } }`.

### Admin: log out

`DELETE /api/v1/admin/session` returns `204 No Content`. The token stops working immediately.

### Admin: list inquiries

`GET /api/v1/admin/inquiries?q=acme&status=pending&page=1&per_page=20`

| Parameter | Meaning |
| --- | --- |
| `q` | Search in name, email, company and message (case-insensitive) |
| `status` | `pending`, `read`, `archived` or `all`. Without it, archived inquiries are hidden. |
| `page` | Page number, default 1 |
| `per_page` | Default 20, maximum 100 |

Response `200 OK` (newest first):

```json
{
  "data": [
    {
      "id": 1, "name": "Jane Doe", "email": "jane@example.com", "phone": null,
      "company": "Acme", "service": "Website", "budget": null,
      "message": "We would like a new website for our studio.",
      "status": "pending", "read_at": null, "archived_at": null,
      "created_at": "2026-12-07T19:35:59.736Z", "updated_at": "2026-12-07T19:35:59.736Z"
    }
  ],
  "meta": { "page": 1, "per_page": 20, "total_count": 1, "total_pages": 1 }
}
```

### Admin: view one inquiry

`GET /api/v1/admin/inquiries/:id` returns any inquiry, including archived ones.

Response `200 OK`:

```json
{
  "data": {
    "id": 1, "name": "Jane Doe", "email": "jane@example.com", "phone": null,
    "company": "Acme", "service": "Website", "budget": null,
    "message": "We would like a new website for our studio.",
    "status": "pending", "read_at": null, "archived_at": null,
    "created_at": "2026-12-07T19:35:59.736Z", "updated_at": "2026-12-07T19:35:59.736Z"
  }
}
```

Errors:

```json
{ "error": { "code": "unauthorized", "message": "Authentication required." } }
```
(`401`, missing, invalid or expired token)

```json
{ "error": { "code": "not_found", "message": "The requested resource was not found." } }
```
(`404`, unknown id)

Viewing an inquiry does not change its status; use `PATCH` below to mark it read.

### Admin: dashboard statistics

`GET /api/v1/admin/stats`

Response `200 OK`:

```json
{
  "data": {
    "total": 42, "pending": 5, "read": 30, "archived": 7,
    "today": 2, "last_7_days": 9,
    "latest": [
      {
        "id": 42, "name": "Jane Doe", "email": "jane@example.com", "phone": null,
        "company": "Acme", "service": "Website", "budget": null,
        "message": "We would like a new website for our studio.",
        "status": "pending", "read_at": null, "archived_at": null,
        "created_at": "2026-12-08T06:12:03.120Z", "updated_at": "2026-12-08T06:12:03.120Z"
      }
    ]
  }
}
```

| Field | Meaning |
| --- | --- |
| `total` | All inquiries, including archived |
| `pending`, `read`, `archived` | Count per status (`pending` = unread) |
| `today` | Received since midnight in `APP_TIME_ZONE` (default UTC), e.g. `Asia/Yerevan` |
| `last_7_days` | Received in the last 7 × 24 hours |
| `latest` | The 5 newest inquiries that are not archived, same shape as above |

Without a valid token it returns `401` with the `unauthorized` error shown above.

### Admin: change an inquiry's status

`PATCH /api/v1/admin/inquiries/:id`

```json
{ "status": "read" }
```

`read` sets `read_at`, `archived` sets `archived_at`, and `pending` clears both (mark as
unread). Returns `200` with the updated inquiry, `422` for an unknown status, `404` for an
unknown id.

### Admin: delete an inquiry

`DELETE /api/v1/admin/inquiries/:id`

Removes the inquiry permanently and returns `204 No Content` (`404` for an unknown id, `401`
without a valid token). Archiving is the reversible alternative. The server log records which
admin deleted which inquiry id, without personal data.

### Trying the admin API from Git Bash

Type your own credentials in your terminal. Don't paste tokens into chats or tickets.

```bash
curl -s -X POST http://localhost:3001/api/v1/admin/session \
  -H "Content-Type: application/json" \
  -d '{"email":"you@example.com","password":"your-password"}'

TOKEN=paste-the-token-here
curl -s http://localhost:3001/api/v1/admin/inquiries -H "Authorization: Bearer $TOKEN"
curl -s -X PATCH http://localhost:3001/api/v1/admin/inquiries/1 \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" -d '{"status":"archived"}'
curl -s -X DELETE http://localhost:3001/api/v1/admin/session -H "Authorization: Bearer $TOKEN"
```

---

## Email notifications

When a real inquiry is saved, the API queues an email to `ADMIN_NOTIFICATION_EMAIL`:

- Subject `New inquiry from <name>`, reply-to set to the visitor's address.
- Contains the submitted fields and the time received. HTML is escaped; the visitor's IP
  address and browser are never included.
- Spam drops and invalid submissions send nothing.
- If `ADMIN_NOTIFICATION_EMAIL` is empty (development/test only; production does not boot
  without it), the email is skipped and a warning is logged.
- Email problems never change the API response: the inquiry is saved and the visitor sees
  success either way.

| Environment | Delivery |
| --- | --- |
| development, `SMTP_ADDRESS` empty | Written as files to `tmp/mails/` (open them with any text editor or mail client) |
| development, `SMTP_*` set | Sent through your SMTP server (e.g. Gmail) |
| test | Captured in memory; no real email is ever sent |
| production | SMTP. Failed deliveries raise inside the background job, so Solid Queue keeps them visible. |

### Delivery, retries and the local fallback

Emails are sent in the background by `NotificationDeliveryJob` (`app/jobs/`):

- **Temporary problems** (timeouts, connection refused or reset, DNS errors, TLS errors,
  "server busy") are retried 3 more times, after about 3 s, 18 s and 83 s.
- **Permanent problems** (wrong app password, sender rejected...) are not retried.
- If the email still cannot be delivered and `MAIL_FILE_FALLBACK` is on (default in
  development), it is saved as an `.eml` file in `tmp/mails/undelivered/` and a warning
  is logged. Otherwise the job fails (production) and stays visible in Solid Queue.
- Log lines contain only the error class, the mailer, the inquiry id and the file name:
  never SMTP credentials, server replies or the message text.
- The inquiry is always saved first and always appears in the admin dashboard, whatever
  happens to the email.

### Sending real email with Gmail

Gmail needs an **app password**; your normal Google password will not work.

1. Turn on **2-Step Verification** for the Google account that will send the emails:
   Google Account → Security → 2-Step Verification (https://myaccount.google.com/security).
2. Create an app password: https://myaccount.google.com/apppasswords. Name it
   `KILN backend` and click **Create**. Google shows a 16-character password once.
3. Open `kiln-backend/.env` in a text editor (not in a chat or a shared screen) and set:

   ```dotenv
   ADMIN_NOTIFICATION_EMAIL=where-notifications-go@example.com
   MAIL_FROM="KILN Website <your.account@gmail.com>"
   SMTP_ADDRESS=smtp.gmail.com
   SMTP_PORT=587
   SMTP_DOMAIN=gmail.com
   SMTP_USERNAME=your.account@gmail.com
   SMTP_PASSWORD=the16characterapppassword
   SMTP_AUTHENTICATION=plain
   SMTP_ENABLE_STARTTLS=true
   ```

   Type the app password **without spaces**. `MAIL_FROM` must use the same Gmail address as
   `SMTP_USERNAME` (or an alias verified in Gmail's "Send mail as" settings); otherwise
   Gmail replaces the sender. Replies still go to the visitor, because every notification
   has `Reply-To` set to the visitor's address.
4. Restart the backend (`Ctrl+C`, then `bin/rails server`).
5. Check and test:

   ```bash
   bin/rails mail:check   # shows true/false for each setting, never the values
   bin/rails mail:test    # sends one test email to ADMIN_NOTIFICATION_EMAIL
   ```

   `mail:test` prints `Delivered` or the error type with a hint (for example
   "authentication failed": re-check the app password).

Gmail allows about 500 emails per day from a personal account, which is plenty for
contact-form notifications. To revoke access, delete the app password at
https://myaccount.google.com/apppasswords; nothing else in your account changes.

---

## Security

- **Ruby version: upgrade before production.** Ruby 4.0.0 through 4.0.9 are affected by
  memory-safety bugs in Regexp and String case conversion that can lead to remote code
  execution (tracked publicly as CVE-2026-132825 "Ruby2Shell"; the Ruby advisory lists
  them by GitHub advisory IDs such as GHSA-34m4-m9fh-gqp5). **Use Ruby 4.0.10 or later
  for any public deployment.** Official advisory:
  https://www.ruby-lang.org/en/news/2026/11/18/multiple-vulnerabilities-in-regexp-and-string/
  After upgrading, update `.ruby-version`, then run `bundle install` and the test suite.
- **Secrets** live only in environment variables (`.env` locally, the host's secret store
  in production). `.env`, `.env.*` (except `.env.example`) and `config/*.key` are ignored by Git.
- **Passwords** are hashed with bcrypt (`has_secure_password`), minimum 12 characters.
  Login uses `authenticate_by`, which takes the same time for unknown emails and wrong
  passwords, and both return the same error.
- **Admin tokens** are 32 random bytes from `SecureRandom`; only their SHA-256 digest is
  stored. They expire (`ADMIN_SESSION_TTL_HOURS`) and logout deletes them.
- **Rate limits:** inquiries 5 / 10 min and 20 / day per IP; login 5 / min per IP plus
  10 failures / 15 min per account (keyed by a SHA-256 of the email); admin
  API 300 / 5 min per token. Counters are kept in memory in development and in Solid
  Cache in production (shared between processes).
- **Spam protection:** Cloudflare Turnstile (verified server-side, fail closed, each token
  used once, hostname and action checked), honeypot field, minimum fill time, link limit.
- **Input handling:** strong parameters (allow-list), whitespace and control characters
  stripped, emails lowercased, length/format validation plus database constraints, LIKE
  wildcards escaped in search, bound SQL parameters.
- **Responses and logs** never contain password digests, token digests or user agents.
  Logs filter `password`, `token`, `authorization`, `email` and other sensitive keys.
  Production error responses hide internal details, and unexpected errors are logged
  only as exception class, request id and code location (never the message, which can
  contain user data).
- **CORS** allows only the origins in `CORS_ALLOWED_ORIGINS`, only for `/api/*`. Entries are
  validated at boot (`config/kiln_origins.rb`): https only in production, no wildcards.
  Development alone also accepts loopback origins on any port, so a second frontend preview
  (e.g. `:3002`) works without editing `.env`.
- **Host header protection** (production): only the hosts in `APP_HOST` are served;
  other `Host` values get 403. The `/up` health check is exempt and is not redirected
  to HTTPS, so load balancers can probe it by IP.
- Run `bin/brakeman` and `bin/bundler-audit` regularly.

---

## Testing and code checks

```bash
bin/rails test              # whole suite (models, mailers, API)
bin/rails test test/models  # one folder
bin/rails test test/integration/inquiries_api_test.rb
bin/rubocop                 # style (rubocop-rails-omakase)
bin/brakeman --no-pager     # security static analysis
bin/bundler-audit           # known-vulnerable gems
```

The tests use the `kiln_backend_test` database and never send real email.

---

## Production deployment

This repository includes the Rails-generated `Dockerfile`. The image listens on port **3001**
(`ENV PORT="3001"`, `EXPOSE 3001`), e.g. `docker run -p 80:3001 ...`; platforms that set
`PORT` themselves override it. A typical deployment:

1. **Ruby 4.0.10 or later** (see [Security](#security)).
2. **PostgreSQL**: one database. The Solid Cache and Solid Queue tables live in it too.
   Either set `DATABASE_URL` (hosted databases such as Neon), or use a role `kiln_backend`
   and a database `kiln_backend_production` (see `config/database.yml`).
3. **Environment variables** (set in your hosting provider, never in files in the repo):
   - `RAILS_ENV=production`
   - `SECRET_KEY_BASE` (generate with `bin/rails secret`) or `RAILS_MASTER_KEY` (content
     of `config/master.key`); keep either secret
   - `DATABASE_URL`, or `DB_HOST`, `DB_PORT`, `KILN_BACKEND_DATABASE_PASSWORD`
   - `CORS_ALLOWED_ORIGINS=https://your-website.example`
   - `TURNSTILE_SECRET_KEY` (secret key of your Turnstile widget; required, the app refuses
     to boot without it or with a Cloudflare test key). Optionally
     `TURNSTILE_EXPECTED_HOSTNAMES` if the website hostnames differ from `CORS_ALLOWED_ORIGINS`.
   - `APP_HOST=api.your-website.example` (required: the exact host name clients use;
     requests for other hosts are rejected with 403)
   - `ADMIN_NOTIFICATION_EMAIL`, `MAIL_FROM`, `SMTP_ADDRESS`, `SMTP_PORT`,
     `SMTP_USERNAME`, `SMTP_PASSWORD` (and the other `SMTP_*` settings if needed). The app
     refuses to boot without `ADMIN_NOTIFICATION_EMAIL` and `SMTP_ADDRESS`, or with only
     one of `SMTP_USERNAME` / `SMTP_PASSWORD`; the error names the missing settings. To run
     without email on purpose, set `MAIL_DELIVERY_DISABLED=true` (inquiries are still saved).
   - Behind Cloudflare: `TRUST_CLOUDFLARE_PROXIES=true` (and `TRUSTED_PROXIES` for any other
     proxy in front of the API, e.g. a load balancer with a public address).
   - optionally `ADMIN_SESSION_TTL_HOURS`, `RAILS_LOG_LEVEL`
4. **Prepare the databases** on each deploy: `bin/rails db:prepare`.
5. **Background jobs** (email): either run `bin/jobs` as a separate process, or set
   `SOLID_QUEUE_IN_PUMA=true` to run Solid Queue as threads inside the web server.
6. **HTTPS:** serve the API only over HTTPS behind your host's TLS proxy, and set the
   frontend's `NEXT_PUBLIC_API_URL` to the HTTPS address.
7. **Create the first admin** on the server with `bin/rails admin:create` (see above).
8. **Session cleanup** is automatic: `config/recurring.yml` runs `PruneAdminSessionsJob`
   every day at 03:30 (`APP_TIME_ZONE`) to delete expired admin sessions. Recurring tasks
   run only while Solid Queue runs (step 5); without it, run
   `bin/rails admin:prune_sessions` from your platform's scheduler instead. Expired
   sessions never authenticate either way; pruning only keeps the table small.

### Free hosting: Render + Neon

`render.yaml` describes the API as one free Render web service built from the `Dockerfile`,
with a free [Neon](https://neon.com) PostgreSQL database (`DATABASE_URL`, including
`sslmode=require`). Jobs run inside the web process (`SOLID_QUEUE_IN_PUMA=true`), and
`bin/docker-entrypoint` runs `db:prepare` on every start. Things to know about the free plan:

- The service sleeps after 15 minutes without requests; the next request takes about a minute.
- Outbound SMTP on ports 25, 465 and 587 is blocked: use a provider that accepts port 2525
  (e.g. Brevo, `SMTP_PORT=2525`), or set `MAIL_DELIVERY_DISABLED=true`.
- There is no shell. Create the first admin from your own computer against the hosted
  database: `DATABASE_URL='<Neon connection string>' bin/rails admin:create` (with the
  `ADMIN_*` variables from [Creating an admin account](#creating-an-admin-account)), then
  clear your shell history.

---

## Troubleshooting

**`PG::ConnectionBad: ... server closed the connection unexpectedly`**
On Windows the `pg` gem often shows this generic message instead of PostgreSQL's real
error. Look at the newest file in `C:\Program Files\PostgreSQL\18\data\log` for the real
reason. The usual causes are:
- `password authentication failed for user "kiln"`: the password in `.env` is wrong or
  is cut off by a `#` (wrap the value in single quotes).
- `database "kiln_backend_development" does not exist`: run `bin/rails db:create`, then
  `bin/rails db:prepare`.

**`Migrations are pending` when running tests**
Run `bin/rails db:test:prepare`.

**Fixtures fail with foreign-key errors**
The app role is not a superuser, so Rails cannot disable foreign-key checks while it
loads fixtures. The `admin_sessions` foreign key is `DEFERRABLE INITIALLY DEFERRED` and
`config/environments/test.rb` turns off Rails' superuser-only re-check, so this works
without extra rights. Keep both if you add new foreign keys (make them deferrable too).

**The website shows "We couldn't reach the server"**
The backend isn't running on port 3001, or `NEXT_PUBLIC_API_URL` in
`kiln-next/.env.local` points elsewhere. Restart `npm run dev` after changing `.env.local`.

**Browser console shows a CORS error**
In development any `http://localhost:<port>` / `http://127.0.0.1:<port>` origin is accepted;
check that the backend runs in development and was restarted after updating. In production
the website's exact origin (scheme, host and port, e.g. `https://www.example.com`) must be
listed in `CORS_ALLOWED_ORIGINS`.

**The form says "You have sent several messages in a short time"**
That's the rate limit (5 inquiries per 10 minutes per IP). Wait, or restart the backend
in development to reset the in-memory counters.

**Gmail: "authentication failed" from `bin/rails mail:test`**
Use an app password (not your Google password), typed without spaces, and make sure
2-Step Verification is on. `bin/rails mail:check` shows whether the password contains
spaces. After changing `.env`, restart the backend.

**Emails show up in `tmp/mails/undelivered`**
They could not be delivered (see the warning in `log/development.log` for the error type).
Fix the SMTP settings; the files can be opened with any mail client.

**No email file appears in `tmp/mails`**
Check that `ADMIN_NOTIFICATION_EMAIL` is set in `.env` and restart the backend. The log
(`log/development.log`) says when a notification is skipped.

**`bcrypt` or `pg` fails to install**
Install the MSYS2 Devkit (RubyInstaller "with Devkit") and run `ridk install`, then
`bundle install` again.

**Port already in use**
Another server is still running. Stop it with `Ctrl+C` in its window, or start this one
on another port with `PORT=3002 bin/rails server` (then also update the frontend's
`NEXT_PUBLIC_API_URL` accordingly).
