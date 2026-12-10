# StudioFlow API (backend/)

Spring Boot 3.5 · Java 21 · PostgreSQL 16 · Flyway · JWT.

## What it does

- **Accounts**: a studio owner registers (creates the studio) and signs
  in with email + password. Access tokens are 15-minute HS256 JWTs;
  refresh tokens are opaque, stored as SHA-256 hashes, rotated on every
  use, and **re-using an old refresh token revokes every session of that
  account** (stolen-token detection). Failed sign-ins are throttled.
- **Staff**: team members get a 4–6 digit PIN (bcrypt) set by the owner.
  A signed-in studio device can open a 12-hour STAFF session with a PIN;
  5 wrong PINs lock that person out for 5 minutes. STAFF can bill, confirm
  payments and mark attendance; only OWNER can change prices, team,
  studio settings or void bills. Staff never receive salaries or phones.
- **Isolation**: every row has `studio_id`, always taken from the signed
  token — never from the request.
- **Bills**: `POST /api/v1/bills` is idempotent on the app's bill id;
  totals are re-derived with the same money engine as the app (integer
  minor units, same rounding) and a mismatch is refused; the server
  issues gap-free invoice numbers `PREFIX-YYYY-NNNNNN` per studio.
- **Sync**: `GET /api/v1/sync/changes?since=<cursor>&limit=` returns
  everything in the studio changed after the cursor, with paging. Writes
  within a studio are serialized (transaction advisory lock), so the
  cursor order equals commit order and nothing is ever skipped.

Google sign-in for owners and team members, invite codes and the
counter: see [SIGN_IN.md](SIGN_IN.md).

## Endpoints

| Method | Path | Who |
|---|---|---|
| POST | `/api/v1/auth/register` `login` `refresh` `logout` | public |
| POST | `/api/v1/auth/staff-session` `{employeeId, pin}` | signed-in device |
| GET / PUT | `/api/v1/studio` | all / owner |
| GET | `/api/v1/catalog` | all |
| PUT | `/api/v1/catalog/categories/{id}`, `/api/v1/catalog/services/{id}` | owner |
| GET | `/api/v1/employees` | all (staff: names/roles only) |
| PUT / DELETE | `/api/v1/employees/{id}`, `/api/v1/employees/{id}/pin` | owner |
| GET | `/api/v1/attendance?date=YYYY-MM-DD` | all |
| PUT | `/api/v1/attendance/{date}/{employeeId}` `{status}` | all |
| POST | `/api/v1/bills` | all |
| GET | `/api/v1/bills?from&to&q&limit`, `/api/v1/bills/{id}` | all |
| POST | `/api/v1/bills/{id}/payments/{paymentId}/confirm` | all |
| POST | `/api/v1/bills/{id}/void` `{reason}` | owner |
| GET | `/api/v1/advances?status&employeeId` | owner: all; staff: own |
| PUT | `/api/v1/advances/{id}` (create a request / record, approve, decline, reverse) | owner; staff: own requests only |
| PUT / DELETE | `/api/v1/devices/{deviceId}` `{fcmToken, notifyAdvances}`: owner phones that get notifications | owner |
| GET | `/api/v1/sync/changes?since&limit` | all (staff: own advances only) |
| GET | `/actuator/health`, `/actuator/health/liveness`, `/readiness` | public |

Errors are RFC 7807 problem documents (`detail` is safe to show).

## Run it

```
cd backend
cp .env.example .env        # set DATABASE_PASSWORD and STUDIOFLOW_JWT_SECRET
docker compose up -d --build
curl http://localhost:8080/actuator/health
```

Configuration (environment variables):

| Variable | Required | Notes |
|---|---|---|
| `STUDIOFLOW_JWT_SECRET` | yes | ≥ 32 chars: `openssl rand -base64 48`. The app refuses to start without it. Changing it signs everyone out. |
| `DATABASE_URL` | yes | `jdbc:postgresql://host:5432/studioflow` |
| `DATABASE_USERNAME` / `DATABASE_PASSWORD` | yes | |
| `PORT` | no | default 8080 |
| `STUDIOFLOW_FCM_CREDENTIALS` | no | Firebase service-account key (JSON or base64) for owner notifications ([NOTIFICATIONS.md](NOTIFICATIONS.md)). Empty = no notifications. A secret. |

## Production checklist

1. **HTTPS only.** Put the API behind a TLS-terminating proxy (Caddy,
   nginx, a cloud load balancer). The app sends passwords and tokens.
2. **Managed PostgreSQL** with automated daily backups and point-in-time
   recovery (or `pg_dump` on a schedule to off-site storage).
3. **Secrets** in the host's secret store, not in files in the repo.
4. One instance is enough for many studios. Before running several
   instances, move the login throttle (in-memory) to a shared store.
5. Point the app at it: build with
   `--dart-define=STUDIOFLOW_API_URL=https://api.yourdomain.com`
   (or type the address in Settings → Cloud account).

## Develop / test

```
cd backend
mvn verify      # unit + integration tests; needs Docker (Testcontainers)
```

Schema changes are new Flyway files in
`src/main/resources/db/migration` (`V2__…sql`); never edit V1.

## Not in this version

Payroll runs stay on the device (and in its backups); salary advances
sync (see `AdvanceController` for the rules: amounts never change, a
request is decided once and only by the owner, staff see only their own);
payment-provider webhooks (soundbox/PSP verification) are not wired yet —
payments are confirmed manually by staff.
