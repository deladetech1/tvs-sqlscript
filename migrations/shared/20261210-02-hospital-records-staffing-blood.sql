-- CloudHams, from the design system's screens (cloudhams-one.vercel.app) that the product had no
-- home for yet:
--
--   Medical records (the Health Information Officer's work): possible duplicates found in the
--   register, with pairs marked "not the same person" so they stop coming back; record requests
--   (release of information: who asked, consent, released or refused); statutory returns (what is
--   due to the health authority, by period, and when it went in). Coding uses the diagnoses table
--   as it is: a diagnosis without an ICD-10 code is on the coding list until a code is set.
--   Nurse staffing: how many nurses each ward needs on a shift, so the duty roster shows the
--   shifts that are short.
--   Blood bank: the minimum stock the bank keeps of each group, so a low group is said plainly.
--
-- Idempotent; safe to re-run.

BEGIN;

-- Two patient records looked like the same person and someone checked: they are not. Kept as an
-- ordered pair (patient_a < patient_b), so the pair is never offered for merging again.
CREATE TABLE IF NOT EXISTS hospital.hospital_patient_distinct (
    bus_id      text NOT NULL,
    patient_a   text NOT NULL REFERENCES hospital.hospital_patients(id),
    patient_b   text NOT NULL REFERENCES hospital.hospital_patients(id),
    tenant_id   text NOT NULL,
    note        text CHECK (note IS NULL OR length(note) <= 300),
    decided_by  text,
    decided_at  timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (bus_id, patient_a, patient_b),
    CHECK (patient_a < patient_b)
);

-- Release of information: a copy of a patient's record asked for by the patient, a relative, an
-- insurer, another facility, an employer, a court or the police.
CREATE TABLE IF NOT EXISTS hospital.hospital_record_requests (
    id              text PRIMARY KEY DEFAULT gen_random_uuid()::text,
    tenant_id       text NOT NULL,
    bus_id          text NOT NULL,
    facility_id     text NOT NULL REFERENCES hospital.hospital_facilities(id),
    number          text NOT NULL,
    patient_id      text NOT NULL REFERENCES hospital.hospital_patients(id),
    requester_kind  text NOT NULL CHECK (requester_kind IN ('patient', 'relative', 'insurer', 'another_facility', 'employer', 'court', 'police', 'researcher', 'other')),
    requester_name  text NOT NULL CHECK (length(btrim(requester_name)) BETWEEN 1 AND 200),
    purpose         text CHECK (purpose IS NULL OR length(purpose) <= 500),
    scope           text NOT NULL CHECK (scope IN ('summary', 'full_record', 'results', 'imaging', 'specified_visits')),
    due_on          date,
    -- not_checked, given (the patient or their representative agreed), not_needed (the patient
    -- asked, or a court order), refused.
    consent         text NOT NULL DEFAULT 'not_checked' CHECK (consent IN ('not_checked', 'given', 'not_needed', 'refused')),
    consent_note    text CHECK (consent_note IS NULL OR length(consent_note) <= 500),
    status          text NOT NULL DEFAULT 'received' CHECK (status IN ('received', 'ready', 'released', 'refused')),
    release_method  text CHECK (release_method IS NULL OR release_method IN ('collected', 'email', 'post', 'portal', 'other')),
    released_at     timestamptz,
    released_by     text,
    note            text CHECK (note IS NULL OR length(note) <= 1000),
    created_by      text,
    cdatetime       timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz,
    CONSTRAINT hospital_record_requests_number_uq UNIQUE (bus_id, number)
);
CREATE INDEX IF NOT EXISTS hospital_record_requests_open_idx ON hospital.hospital_record_requests (facility_id, status, cdatetime DESC);

-- Statutory returns: the reports a facility owes the health authority (monthly attendance,
-- notifiable diseases, births and deaths...), one row per return and period.
CREATE TABLE IF NOT EXISTS hospital.hospital_returns (
    id            text PRIMARY KEY DEFAULT gen_random_uuid()::text,
    tenant_id     text NOT NULL,
    bus_id        text NOT NULL,
    facility_id   text NOT NULL REFERENCES hospital.hospital_facilities(id),
    name          text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 160),
    authority     text CHECK (authority IS NULL OR length(authority) <= 160),
    period        text NOT NULL CHECK (length(btrim(period)) BETWEEN 1 AND 40),
    due_on        date NOT NULL,
    status        text NOT NULL DEFAULT 'not_started' CHECK (status IN ('not_started', 'in_progress', 'submitted')),
    reference     text CHECK (reference IS NULL OR length(reference) <= 120),
    note          text CHECK (note IS NULL OR length(note) <= 1000),
    submitted_at  timestamptz,
    submitted_by  text,
    created_by    text,
    cdatetime     timestamptz NOT NULL DEFAULT now(),
    updated_at    timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS hospital_returns_period_uq ON hospital.hospital_returns (facility_id, lower(name), lower(period));

-- Nurses a ward needs on each shift (NULL: not set, so the roster says nothing about it).
ALTER TABLE hospital.hospital_wards ADD COLUMN IF NOT EXISTS nurses_per_shift integer;
DO $$ BEGIN
    ALTER TABLE hospital.hospital_wards ADD CONSTRAINT hospital_wards_nurses_per_shift_check CHECK (nurses_per_shift IS NULL OR nurses_per_shift BETWEEN 0 AND 100);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- The least the blood bank keeps of each group (available units), per facility.
CREATE TABLE IF NOT EXISTS hospital.hospital_blood_minimums (
    facility_id  text NOT NULL REFERENCES hospital.hospital_facilities(id),
    blood_group  text NOT NULL CHECK (blood_group IN ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-')),
    tenant_id    text NOT NULL,
    bus_id       text NOT NULL,
    min_units    integer NOT NULL CHECK (min_units BETWEEN 0 AND 1000),
    updated_by   text,
    updated_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (facility_id, blood_group)
);

COMMIT;
