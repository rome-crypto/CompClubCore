-- Отдельный пример для чистой итоговой базы. Идентификаторы начинаются с 1.
BEGIN;
INSERT INTO tariffs(hall_id,name,hourly_rate) VALUES (1,'День',100),(2,'VIP',200);
INSERT INTO sessions(client_id,computer_id,tariff_id,started_at,ended_at)
VALUES (1,1,1,'2026-12-10 10:00+05','2026-12-10 11:00+05');
INSERT INTO sessions(client_id,computer_id,tariff_id,started_at)
VALUES (2,1,1,'2026-12-10 15:00+05');
UPDATE tariffs SET hourly_rate=120 WHERE tariff_id=1;
UPDATE sessions SET ended_at='2026-12-10 16:30+05' WHERE session_id=2;
INSERT INTO payments(session_id,employee_id,amount,method,paid_at) VALUES
(1,1,100,'карта','2026-12-10 11:00+05'), (2,1,150,'карта','2026-12-10 16:30+05');
INSERT INTO maintenance(computer_id,reason,starts_at,ends_at)
VALUES (1,'SSD','2026-12-10 17:00+05','2026-12-10 18:00+05');
INSERT INTO bookings(computer_id,client_id,starts_at,ends_at)
VALUES (1,2,'2026-12-10 18:00+05','2026-12-10 19:00+05');
COMMIT;
