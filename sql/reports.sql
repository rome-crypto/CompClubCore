-- 1. Свободные ПК в зале № 1 на заданный интервал
SELECT c.number
FROM computers c WHERE c.hall_id = 1 AND NOT EXISTS (
    SELECT FROM schedule s WHERE s.computer_id = c.computer_id
    AND s.period && tstzrange('2026-12-10 18:00+05','2026-12-10 19:00+05','[)')
) ORDER BY c.number;

-- 2. Выручка за день по времени оплаты
SELECT coalesce(sum(amount), 0) AS revenue FROM payments
WHERE paid_at >= '2026-12-10 00:00+05' AND paid_at < '2026-12-11 00:00+05';

-- 3. Пять самых частых гостей за день
SELECT c.name, count(*) AS visits FROM clients c JOIN sessions s USING(client_id)
WHERE started_at >= '2026-12-10 00:00+05' AND started_at < '2026-12-11 00:00+05'
GROUP BY c.client_id ORDER BY visits DESC, c.client_id LIMIT 5;

-- 4. Загрузка ПК за всё время по завершённым сеансам
SELECT c.number, sum(ended_at - started_at) AS duration
FROM computers c JOIN sessions s USING(computer_id)
WHERE ended_at IS NOT NULL GROUP BY c.computer_id ORDER BY duration DESC, c.number;

-- 5. Средняя длительность завершённого сеанса в минутах
SELECT round(avg(extract(epoch FROM ended_at - started_at))/60, 2) AS minutes
FROM sessions WHERE ended_at IS NOT NULL;
