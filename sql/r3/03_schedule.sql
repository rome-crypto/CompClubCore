BEGIN;
CREATE TABLE bookings (
    booking_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    computer_id bigint NOT NULL REFERENCES computers,
    client_id bigint NOT NULL REFERENCES clients,
    starts_at timestamptz NOT NULL,
    ends_at timestamptz NOT NULL,
    CHECK (ends_at > starts_at)
);
CREATE TABLE maintenance (
    maintenance_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    computer_id bigint NOT NULL REFERENCES computers,
    reason text NOT NULL,
    starts_at timestamptz NOT NULL,
    ends_at timestamptz NOT NULL,
    CHECK (ends_at > starts_at)
);
CREATE INDEX booking_pc ON bookings(computer_id, starts_at);
CREATE INDEX repair_pc ON maintenance(computer_id, starts_at);
CREATE INDEX visit_pc ON sessions(computer_id, started_at);

-- У открытого сеанса без планового окончания правая граница бесконечна.
ALTER TABLE sessions ADD COLUMN planned_end timestamptz CHECK (planned_end > started_at);
CREATE VIEW schedule AS
    SELECT 'sessions'::text AS source, session_id AS id, computer_id,
           tstzrange(started_at, coalesce(ended_at, planned_end), '[)') AS period FROM sessions
    UNION ALL
    SELECT 'bookings', booking_id, computer_id, tstzrange(starts_at, ends_at, '[)') FROM bookings
    UNION ALL
    SELECT 'maintenance', maintenance_id, computer_id, tstzrange(starts_at, ends_at, '[)') FROM maintenance;

-- Сначала блокируем ПК, затем отдельным запросом читаем актуальное расписание.
CREATE FUNCTION check_slot() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE slot tstzrange;
        own_id bigint;
BEGIN
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Для расписания требуется READ COMMITTED';
    END IF;
    PERFORM 1 FROM computers WHERE computer_id = NEW.computer_id FOR UPDATE;
    IF TG_TABLE_NAME = 'sessions' THEN
        own_id := NEW.session_id;
        slot := tstzrange(NEW.started_at, coalesce(NEW.ended_at, NEW.planned_end), '[)');
    ELSIF TG_TABLE_NAME = 'bookings' THEN
        own_id := NEW.booking_id;
        slot := tstzrange(NEW.starts_at, NEW.ends_at, '[)');
    ELSE
        own_id := NEW.maintenance_id;
        slot := tstzrange(NEW.starts_at, NEW.ends_at, '[)');
    END IF;
    IF EXISTS (SELECT FROM schedule
               WHERE computer_id = NEW.computer_id AND period && slot
                 AND NOT (source = TG_TABLE_NAME AND id = own_id)) THEN
        RAISE EXCEPTION 'ПК занят в этот период' USING ERRCODE = '23P01';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER check_visit BEFORE INSERT OR UPDATE ON sessions
    FOR EACH ROW EXECUTE FUNCTION check_slot();
CREATE TRIGGER check_booking BEFORE INSERT OR UPDATE ON bookings
    FOR EACH ROW EXECUTE FUNCTION check_slot();
CREATE TRIGGER check_repair BEFORE INSERT OR UPDATE ON maintenance
    FOR EACH ROW EXECUTE FUNCTION check_slot();

-- Переход от брони к игре одной операцией. При ошибке бронь остаётся.
CREATE FUNCTION check_in(reservation bigint, chosen_tariff bigint) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE b bookings%ROWTYPE;
        visit_id bigint;
BEGIN
    DELETE FROM bookings WHERE booking_id = reservation RETURNING * INTO STRICT b;
    INSERT INTO sessions(client_id, computer_id, started_at, planned_end, tariff_id)
    VALUES (b.client_id, b.computer_id, b.starts_at, b.ends_at, chosen_tariff)
    RETURNING session_id INTO visit_id;
    RETURN visit_id;
END $$;
COMMIT;
