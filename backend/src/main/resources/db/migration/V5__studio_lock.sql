-- The platform admin can lock a studio: every device of that studio stops
-- working ("Contact admin") until it is unlocked.
ALTER TABLE studios ADD COLUMN locked_at timestamptz;
ALTER TABLE studios ADD COLUMN lock_reason text;
