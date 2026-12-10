-- StudioFlow API schema v2: salary advances.
--
-- Staff ask for an advance from "My pay" (PENDING) or, when the studio
-- allows it, take one within their limit (APPROVED straight away). The
-- owner approves or declines requests and records advances directly.
-- The ledger is immutable: amounts never change, a given advance is
-- corrected by a separate reversal row (reversal_of_client_id).

CREATE TABLE salary_advances (
    id                      uuid PRIMARY KEY,
    studio_id               uuid        NOT NULL REFERENCES studios (id),
    client_id               text        NOT NULL,
    employee_client_id      text        NOT NULL,
    amount_minor            bigint      NOT NULL CHECK (amount_minor > 0),
    business_date           date        NOT NULL,
    recorded_at             timestamptz NOT NULL,
    method                  text        NOT NULL CHECK (method IN ('CASH', 'UPI', 'OTHER')),
    notes                   text,
    recorded_by             text        NOT NULL,
    reversal_of_client_id   text,
    status                  text        NOT NULL CHECK (status IN ('PENDING', 'APPROVED', 'DECLINED')),
    decided_by              text,
    decided_at              timestamptz,
    decision_note           text,
    updated_at              timestamptz NOT NULL DEFAULT now(),
    change_seq              bigint,
    UNIQUE (studio_id, client_id),
    -- A given advance can be reversed once.
    UNIQUE (studio_id, reversal_of_client_id)
);

CREATE TRIGGER salary_advances_seq BEFORE INSERT OR UPDATE ON salary_advances
    FOR EACH ROW EXECUTE FUNCTION stamp_change_seq();

CREATE INDEX salary_advances_seq_idx ON salary_advances (studio_id, change_seq);
CREATE INDEX salary_advances_employee_idx ON salary_advances (studio_id, employee_client_id, business_date);
