-- CompClubCore, R1. Запускать один раз в пустой базе PostgreSQL.
BEGIN;

CREATE TABLE clients (
    client_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name text NOT NULL,
    phone text NOT NULL UNIQUE
);

CREATE TABLE halls (
    hall_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name text NOT NULL UNIQUE
);

CREATE TABLE computers (
    computer_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    hall_id bigint NOT NULL REFERENCES halls (hall_id),
    number integer NOT NULL UNIQUE
);

CREATE TABLE employees (
    employee_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name text NOT NULL
);

CREATE TABLE sessions (
    session_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    client_id bigint NOT NULL REFERENCES clients (client_id),
    computer_id bigint NOT NULL REFERENCES computers (computer_id),
    started_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    ended_at timestamptz,
    CONSTRAINT valid_session_time CHECK (ended_at IS NULL OR ended_at > started_at)
);

-- Закрытые сеансы остаются в истории и не мешают повторной выдаче компьютера.
CREATE UNIQUE INDEX one_open_session_per_computer
    ON sessions (computer_id)
    WHERE ended_at IS NULL;

CREATE TABLE payments (
    payment_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    session_id bigint NOT NULL UNIQUE REFERENCES sessions (session_id),
    employee_id bigint NOT NULL REFERENCES employees (employee_id),
    amount numeric(10,2) NOT NULL,
    method text NOT NULL,
    paid_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT positive_payment CHECK (amount > 0 AND amount <> 'NaN'::numeric)
);

COMMIT;
