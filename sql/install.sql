-- Для psql, только на пустой базе
\set ON_ERROR_STOP on
\ir r1/01_schema.sql
\ir r2/02_tariffs.sql
\ir r3/03_schedule.sql
