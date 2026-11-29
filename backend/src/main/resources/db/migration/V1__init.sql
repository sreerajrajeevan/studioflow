-- StudioFlow API schema v1.
--
-- Rules (see docs/BACKEND.md):
-- * Every business row carries studio_id; the API derives it from the
--   authenticated principal, never from the request body.
-- * Client-generated ids (the app's own ids: 'svc_haircut', 'emp_…',
--   bill draft ids) are kept as client_id, unique per studio, so the
--   offline app and the server agree on identity.
-- * change_seq is stamped by a trigger from one global sequence on every
--   insert/update of a synced table. Writes for a studio are serialized
--   with a transaction-scoped advisory lock, so within a studio change_seq
--   order equals commit order and "changes since cursor" never skips rows.

CREATE SEQUENCE change_seq;

CREATE FUNCTION stamp_change_seq() RETURNS trigger AS $$
BEGIN
    NEW.change_seq := nextval('change_seq');
    NEW.updated_at := now();
    RETURN NEW;
END
$$ LANGUAGE plpgsql;

CREATE TABLE studios (
    id              uuid PRIMARY KEY,
    name            text        NOT NULL CHECK (length(name) BETWEEN 1 AND 120),
    invoice_prefix  text        NOT NULL DEFAULT 'INV' CHECK (invoice_prefix ~ '^[A-Za-z0-9]{1,8}$'),
    profile         jsonb       NOT NULL DEFAULT '{}'::jsonb,
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),
    change_seq      bigint
);

CREATE TABLE users (
    id              uuid PRIMARY KEY,
    studio_id       uuid        NOT NULL REFERENCES studios (id),
    email           text        NOT NULL,
    password_hash   text        NOT NULL,
    name            text        NOT NULL,
    role            text        NOT NULL CHECK (role IN ('OWNER')),
    created_at      timestamptz NOT NULL DEFAULT now(),
    last_login_at   timestamptz
);
CREATE UNIQUE INDEX users_email_uq ON users (lower(email));

CREATE TABLE refresh_tokens (
    id              uuid PRIMARY KEY,
    user_id         uuid        NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    token_hash      text        NOT NULL UNIQUE,
    expires_at      timestamptz NOT NULL,
    revoked_at      timestamptz,
    created_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX refresh_tokens_user_idx ON refresh_tokens (user_id);

CREATE TABLE service_categories (
    id              uuid PRIMARY KEY,
    studio_id       uuid        NOT NULL REFERENCES studios (id),
    client_id       text        NOT NULL,
    name            text        NOT NULL CHECK (length(name) BETWEEN 1 AND 60),
    sort_order      int         NOT NULL DEFAULT 0,
    active          boolean     NOT NULL DEFAULT true,
    updated_at      timestamptz NOT NULL DEFAULT now(),
    change_seq      bigint,
    UNIQUE (studio_id, client_id)
);

CREATE TABLE services (
    id                  uuid PRIMARY KEY,
    studio_id           uuid        NOT NULL REFERENCES studios (id),
    client_id           text        NOT NULL,
    category_client_id  text        NOT NULL,
    name                text        NOT NULL CHECK (length(name) BETWEEN 1 AND 80),
    price_minor         bigint      NOT NULL CHECK (price_minor BETWEEN 0 AND 100000000),
    duration_minutes    int         NOT NULL DEFAULT 0 CHECK (duration_minutes BETWEEN 0 AND 1440),
    description         text,
    sort_order          int         NOT NULL DEFAULT 0,
    active              boolean     NOT NULL DEFAULT true,
    updated_at          timestamptz NOT NULL DEFAULT now(),
    change_seq          bigint,
    UNIQUE (studio_id, client_id)
);

CREATE TABLE employees (
    id                   uuid PRIMARY KEY,
    studio_id            uuid        NOT NULL REFERENCES studios (id),
    client_id            text        NOT NULL,
    name                 text        NOT NULL CHECK (length(name) BETWEEN 1 AND 80),
    role                 text        NOT NULL DEFAULT '',
    phone                text        NOT NULL DEFAULT '',
    salary_type          text        NOT NULL DEFAULT 'MONTHLY' CHECK (salary_type IN ('MONTHLY', 'DAILY')),
    salary_minor         bigint      NOT NULL DEFAULT 0 CHECK (salary_minor >= 0),
    active               boolean     NOT NULL DEFAULT true,
    joining_date         date,
    pin_hash             text,
    pin_failed_attempts  int         NOT NULL DEFAULT 0,
    pin_locked_until     timestamptz,
    updated_at           timestamptz NOT NULL DEFAULT now(),
    change_seq           bigint,
    UNIQUE (studio_id, client_id)
);

CREATE TABLE attendance (
    id                  uuid PRIMARY KEY,
    studio_id           uuid        NOT NULL REFERENCES studios (id),
    employee_client_id  text        NOT NULL,
    date_key            date        NOT NULL,
    status              text        NOT NULL CHECK (status IN ('PRESENT', 'ABSENT', 'HALF_DAY', 'LEAVE')),
    marked_by           text        NOT NULL,
    updated_at          timestamptz NOT NULL DEFAULT now(),
    change_seq          bigint,
    UNIQUE (studio_id, employee_client_id, date_key)
);

CREATE TABLE invoice_counters (
    studio_id   uuid NOT NULL REFERENCES studios (id),
    prefix      text NOT NULL,
    year        int  NOT NULL,
    last_value  int  NOT NULL,
    PRIMARY KEY (studio_id, prefix, year)
);

CREATE TABLE bills (
    id                          uuid PRIMARY KEY,
    studio_id                   uuid        NOT NULL REFERENCES studios (id),
    client_id                   text        NOT NULL,
    invoice_number              text        NOT NULL,
    currency                    text        NOT NULL DEFAULT 'INR',
    customer_name               text        NOT NULL DEFAULT '',
    customer_phone              text        NOT NULL DEFAULT '',
    customer_notes              text        NOT NULL DEFAULT '',
    billing_employee_client_id  text,
    billing_employee_name       text,
    studio_snapshot             jsonb       NOT NULL DEFAULT '{}'::jsonb,
    lines                       jsonb       NOT NULL,
    payments                    jsonb       NOT NULL DEFAULT '[]'::jsonb,
    subtotal_minor              bigint      NOT NULL,
    discount_percent            int         NOT NULL,
    flat_discount_minor         bigint      NOT NULL,
    discount_minor              bigint      NOT NULL,
    tax_basis_points            int         NOT NULL,
    tax_minor                   bigint      NOT NULL,
    total_minor                 bigint      NOT NULL CHECK (total_minor >= 0),
    status                      text        NOT NULL CHECK (status IN ('FINALIZED', 'VOIDED')),
    payment_status              text        NOT NULL CHECK (payment_status IN ('PENDING', 'CONFIRMED_MANUAL', 'VERIFIED_PROVIDER')),
    created_at                  timestamptz NOT NULL,
    finalized_at                timestamptz NOT NULL DEFAULT now(),
    voided_at                   timestamptz,
    void_reason                 text,
    voided_by                   text,
    updated_at                  timestamptz NOT NULL DEFAULT now(),
    change_seq                  bigint,
    UNIQUE (studio_id, client_id),
    UNIQUE (studio_id, invoice_number)
);
CREATE INDEX bills_studio_created_idx ON bills (studio_id, created_at DESC);

CREATE TRIGGER studios_seq BEFORE INSERT OR UPDATE ON studios
    FOR EACH ROW EXECUTE FUNCTION stamp_change_seq();
CREATE TRIGGER service_categories_seq BEFORE INSERT OR UPDATE ON service_categories
    FOR EACH ROW EXECUTE FUNCTION stamp_change_seq();
CREATE TRIGGER services_seq BEFORE INSERT OR UPDATE ON services
    FOR EACH ROW EXECUTE FUNCTION stamp_change_seq();
CREATE TRIGGER employees_seq BEFORE INSERT OR UPDATE ON employees
    FOR EACH ROW EXECUTE FUNCTION stamp_change_seq();
CREATE TRIGGER attendance_seq BEFORE INSERT OR UPDATE ON attendance
    FOR EACH ROW EXECUTE FUNCTION stamp_change_seq();
CREATE TRIGGER bills_seq BEFORE INSERT OR UPDATE ON bills
    FOR EACH ROW EXECUTE FUNCTION stamp_change_seq();

CREATE INDEX studios_seq_idx ON studios (change_seq);
CREATE INDEX service_categories_seq_idx ON service_categories (studio_id, change_seq);
CREATE INDEX services_seq_idx ON services (studio_id, change_seq);
CREATE INDEX employees_seq_idx ON employees (studio_id, change_seq);
CREATE INDEX attendance_seq_idx ON attendance (studio_id, change_seq);
CREATE INDEX bills_seq_idx ON bills (studio_id, change_seq);
