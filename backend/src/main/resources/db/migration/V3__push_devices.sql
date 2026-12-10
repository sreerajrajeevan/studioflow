-- StudioFlow API schema v3: phones that get the owner's notifications.
--
-- A device registers its Firebase Cloud Messaging token when the owner
-- turns on "Notify me on this phone". Counter tablets don't register, so
-- staff never see the owner's notifications.

CREATE TABLE push_devices (
    id                uuid PRIMARY KEY,
    studio_id         uuid        NOT NULL REFERENCES studios (id),
    device_id         text        NOT NULL,
    fcm_token         text        NOT NULL,
    platform          text        NOT NULL DEFAULT 'android',
    notify_advances   boolean     NOT NULL DEFAULT true,
    registered_by     text        NOT NULL,
    updated_at        timestamptz NOT NULL DEFAULT now(),
    UNIQUE (studio_id, device_id)
);

-- A token belongs to one phone; if it moves (re-install, another studio)
-- the old row goes.
CREATE UNIQUE INDEX push_devices_token_idx ON push_devices (fcm_token);
