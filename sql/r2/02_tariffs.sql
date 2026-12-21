BEGIN;
CREATE TABLE tariffs (
    tariff_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    hall_id bigint NOT NULL REFERENCES halls,
    name text NOT NULL,
    hourly_rate numeric(10,2) NOT NULL CHECK (hourly_rate > 0 AND hourly_rate <> 'NaN'),
    UNIQUE (hall_id, name)
);

-- Для старых сеансов не восстанавливаем неизвестную ставку.
ALTER TABLE sessions
    ADD COLUMN tariff_id bigint REFERENCES tariffs,
    ADD COLUMN rate_at_start numeric(10,2),
    ADD COLUMN cost numeric(12,2) GENERATED ALWAYS AS
        (round(rate_at_start * extract(epoch FROM ended_at - started_at) / 3600, 2)) STORED;

CREATE FUNCTION fix_rate() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        SELECT t.hourly_rate INTO NEW.rate_at_start
        FROM tariffs t JOIN computers c ON c.hall_id = t.hall_id
        WHERE c.computer_id = NEW.computer_id AND t.tariff_id = NEW.tariff_id
        FOR SHARE OF t;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Нет такого тарифа для зала этого ПК' USING ERRCODE = '23514';
        END IF;
    ELSIF (NEW.tariff_id, NEW.rate_at_start, NEW.computer_id, NEW.started_at, NEW.client_id)
       IS DISTINCT FROM (OLD.tariff_id, OLD.rate_at_start, OLD.computer_id, OLD.started_at, OLD.client_id)
       OR (OLD.ended_at IS NOT NULL AND NEW.ended_at IS DISTINCT FROM OLD.ended_at) THEN
        RAISE EXCEPTION 'Нельзя менять условия сеанса' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER session_rate BEFORE INSERT OR UPDATE ON sessions
    FOR EACH ROW EXECUTE FUNCTION fix_rate();

CREATE FUNCTION check_bill() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE visit sessions%ROWTYPE;
BEGIN
    SELECT * INTO visit FROM sessions WHERE session_id = NEW.session_id FOR SHARE;
    IF visit.tariff_id IS NOT NULL AND
       (visit.ended_at IS NULL OR NEW.amount <> visit.cost OR NEW.paid_at < visit.ended_at) THEN
        RAISE EXCEPTION 'Проверьте время и сумму оплаты' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER payment_check BEFORE INSERT OR UPDATE ON payments
    FOR EACH ROW EXECUTE FUNCTION check_bill();
COMMIT;
