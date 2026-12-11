-- Removes everything created by demo_data.sql (and nothing else).
-- Deleting the demo farms cascades to their plots, crops, irrigation, harvests, inventory,
-- equipment, tasks, labour, resources, suppliers and worker assignments.
BEGIN;
DELETE FROM farms WHERE name LIKE '[Demo] %';
DELETE FROM users WHERE email LIKE 'demo.worker%@example.com';
COMMIT;
SELECT (SELECT count(*) FROM farms) AS farms_left, (SELECT count(*) FROM users) AS users_left;
