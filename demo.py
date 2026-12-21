"""Демонстрация в отдельной временной схеме PostgreSQL."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from time import sleep, monotonic
from uuid import uuid4
import psycopg

root = Path(__file__).resolve().parent
schema = 'demo_' + uuid4().hex

def read(path):
    return (root / path).read_text(encoding='utf-8')

def connect():
    db = psycopg.connect(autocommit=True)
    db.execute(f'SET search_path TO {schema}')
    db.execute("SET TIME ZONE 'Asia/Yekaterinburg'")
    db.execute("SET lock_timeout = '8s'")
    db.execute("SET default_transaction_isolation = 'read committed'")
    return db

def check(label, actual, expected):
    if actual != expected:
        raise AssertionError(f'{label}: {actual} != {expected}')
    print(f'{label} | {expected} | {actual}')

def query(sql):
    return db.execute(sql).fetchall()

def reject(label, sql, code='23514'):
    try:
        db.execute(sql)
    except psycopg.Error as error:
        check(label, error.sqlstate, code)
    else:
        raise AssertionError(label)

def snapshot():
    return {name: query(f'SELECT * FROM {name} ORDER BY 1') for name, in query(
        "SELECT tablename FROM pg_tables WHERE schemaname = current_schema() ORDER BY 1")}

def migrate(path):
    old = snapshot()
    db.execute(read(path))
    new = snapshot()
    for name, rows in old.items():
        check('Перенос ' + name, [r[:len(r0)] for r, r0 in zip(new[name], rows, strict=True)] == rows, True)

def r1():
    db.execute(read('sql/r1/01_schema.sql'))
    db.execute(read('tests/seed.sql'))
    start = "INSERT INTO sessions(client_id,computer_id,started_at) VALUES (1,1,'2026-12-10 10:00')"
    db.execute(start)
    reject('R1 Второй сеанс', start, '23505')
    reject('R1 Нулевая длительность', 'UPDATE sessions SET ended_at=started_at')
    db.execute("UPDATE sessions SET ended_at='2026-12-10 11:00' WHERE session_id=1")
    pay = "INSERT INTO payments(session_id,employee_id,amount,method,paid_at) VALUES (1,1,100,'карта','2026-12-10 11:00')"
    reject('R1 Нулевая сумма', pay.replace(',100,', ',0,'))
    db.execute(pay)
    reject('R1 Повтор оплаты', pay, '23505')
    check('R1 Сеанс, ПК, платёж', query('SELECT session_id,number,amount FROM sessions JOIN computers USING(computer_id) JOIN payments USING(session_id)'), [(1,12,100)])

def r2():
    migrate('sql/r2/02_tariffs.sql')
    db.execute("INSERT INTO tariffs(hall_id,name,hourly_rate) VALUES (1,'День',100),(2,'VIP',200)")
    start = "INSERT INTO sessions(client_id,computer_id,started_at,tariff_id) VALUES (2,1,'2026-12-10 15:00',1)"
    db.execute(start)
    reject('R2 Тариф VIP в общем зале', "INSERT INTO sessions(client_id,computer_id,started_at,tariff_id) VALUES (2,2,'2026-12-10 15:00',2)")
    db.execute('UPDATE tariffs SET hourly_rate=120 WHERE tariff_id=1')
    reject('R2 Подмена ставки', 'UPDATE sessions SET rate_at_start=120 WHERE session_id=3')
    db.execute("UPDATE sessions SET ended_at='2026-12-10 16:30' WHERE session_id=3")
    check('R2 Сеанс, ставка, цена', query('SELECT session_id,rate_at_start,cost FROM sessions ORDER BY 1'), [(1,None,None),(3,100,150)])
    pay = "INSERT INTO payments(session_id,employee_id,amount,method,paid_at) VALUES (3,1,150,'карта','2026-12-10 16:30')"
    reject('R2 Переплата', pay.replace(',150,', ',180,'))
    db.execute(pay)

def book(client):
    return f"INSERT INTO bookings(computer_id,client_id,starts_at,ends_at) VALUES (1,{client},'2026-12-10 18:00','2026-12-10 19:00')"

def race(a, b, finish):
    db.execute('DELETE FROM bookings')
    with connect() as other, ThreadPoolExecutor(1) as pool:
        db.execute('BEGIN')
        try:
            db.execute(book(a))
            future = pool.submit(other.execute, book(b))
            deadline = monotonic() + 4
            while not db.execute('SELECT pg_backend_pid() = ANY(pg_blocking_pids(%s))',
                                 (other.info.backend_pid,)).fetchone()[0]:
                if monotonic() > deadline:
                    raise RuntimeError('Не обнаружено ожидание блокировки')
                sleep(.01)
            db.execute(finish)
        finally:
            if db.info.transaction_status != psycopg.pq.TransactionStatus.IDLE:
                db.execute('ROLLBACK')
        try:
            future.result()
            result = 'OK'
        except psycopg.Error as error:
            result = error.sqlstate
        check(f'R3 {a} → {b}, {finish}, ожидание подтверждено',
              (result, query('SELECT client_id FROM bookings')),
              ('23P01', [(a,)]) if finish == 'COMMIT' else ('OK', [(b,)]))

def r3():
    migrate('sql/r3/03_schedule.sql')
    repair = "INSERT INTO maintenance(computer_id,reason,starts_at,ends_at) VALUES (1,'SSD','2026-12-10 17:00','2026-12-10 18:00')"
    reject('R3 Ремонт во время игры', repair.replace('17:00','16:00'), '23P01')
    db.execute(repair)
    reject('R3 Бронь при ремонте', book(1).replace('18:00','17:30'), '23P01')
    reject('R3 Игра при ремонте', "INSERT INTO sessions(client_id,computer_id,started_at,tariff_id) VALUES (1,1,'2026-12-10 17:30',1)", '23P01')
    db.execute(book(1))
    reject('R3 Частичное пересечение', book(2).replace('18:00','18:30').replace('19:00','19:30'), '23P01')
    db.execute(book(2).replace('19:00','20:00').replace('18:00','19:00'))
    check('R3 Соседние интервалы', query('SELECT count(*) FROM bookings'), [(2,)])
    race(1,2,'COMMIT')
    race(1,2,'ROLLBACK')
    race(2,1,'COMMIT')
    reject('R3 Ремонт при брони', repair.replace('18:00','18:30'), '23P01')
    reject('R3 Перенос на ремонт', "UPDATE bookings SET starts_at='2026-12-10 17:59'", '23P01')
    reject('R3 Ошибка при выдаче', 'SELECT check_in(booking_id,2) FROM bookings')
    check('R3 Бронь после ошибки', query('SELECT client_id FROM bookings'), [(2,)])
    expected = [[(13,)],[(250,)], [('Анна',1),('Илья',1)], [(12,'2:30:00')],[(75,)]]
    for i, sql in enumerate(read('sql/reports.sql').strip().rstrip(';').split(';')):
        rows = query(sql)
        if i == 3:
            rows = [(n,str(t)) for n,t in rows]
        check('Отчёт ' + str(i+1), rows, expected[i])
    db.execute('SELECT check_in(booking_id,1) FROM bookings')
    check('R3 Бронь стала игрой', query("SELECT source,lower(period)::time::text,upper(period)::time::text FROM schedule WHERE period @> '2026-12-10 18:20'::timestamptz"), [('sessions','18:00:00','19:00:00')])

if __name__ == '__main__':
    with connect() as db:
        print('PostgreSQL', db.info.server_version)
        print('Проверка | Ожидание | Факт')
        db.execute(f'CREATE SCHEMA {schema}')
        try:
            r1()
            r2()
            r3()
        finally:
            if db.info.transaction_status:
                db.execute('ROLLBACK')
            db.execute(f'DROP SCHEMA {schema} CASCADE')
