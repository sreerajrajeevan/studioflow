-- Google sign-in for owners and team members, and invites that let a team
-- member link their own Google account (and phone) to their team record.

-- Google accounts have no password.
ALTER TABLE users ALTER COLUMN password_hash DROP NOT NULL;

-- Team members get accounts too (always tied to one team record).
ALTER TABLE users DROP CONSTRAINT IF EXISTS users_role_check;
ALTER TABLE users ADD CONSTRAINT users_role_check CHECK (role IN ('OWNER', 'STAFF'));
ALTER TABLE users ADD COLUMN google_uid text;
ALTER TABLE users ADD COLUMN employee_client_id text;
ALTER TABLE users ADD CONSTRAINT users_staff_has_employee
    CHECK (role <> 'STAFF' OR employee_client_id IS NOT NULL);
CREATE UNIQUE INDEX users_google_uid_uq ON users (google_uid) WHERE google_uid IS NOT NULL;
CREATE UNIQUE INDEX users_staff_employee_uq ON users (studio_id, employee_client_id)
    WHERE employee_client_id IS NOT NULL;

-- One-time join codes. Only a hash of the code is stored.
CREATE TABLE staff_invites (
    id                  uuid PRIMARY KEY,
    studio_id           uuid        NOT NULL REFERENCES studios (id),
    employee_client_id  text        NOT NULL,
    code_hash           text        NOT NULL UNIQUE,
    expires_at          timestamptz NOT NULL,
    used_at             timestamptz,
    created_at          timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX staff_invites_employee_idx ON staff_invites (studio_id, employee_client_id);
