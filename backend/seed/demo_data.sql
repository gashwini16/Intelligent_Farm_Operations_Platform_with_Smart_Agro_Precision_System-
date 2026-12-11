-- =====================================================================================
-- DEMO / DUMMY DATA  (about 5,400 rows). NOT part of the Flyway migrations on purpose.
-- Everything it creates is tagged so it can be removed cleanly:
--   * farms are named "[Demo] ..."            * users are demo.workerN@example.com
-- Remove it again with:  backend/seed/remove_demo_data.sql
-- Rows are owned by your first FARM_OWNER account (or any user if there is none), so you
-- see them after logging in as that user. Demo users cannot log in (no real password).
-- Safe to re-run only after removing: it refuses to load twice.
-- =====================================================================================
BEGIN;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM farms WHERE name LIKE '[Demo] %') THEN
        RAISE EXCEPTION 'Demo data is already loaded. Run remove_demo_data.sql first.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM users) THEN
        RAISE EXCEPTION 'No users exist yet. Register an account in the app first, then run this script.';
    END IF;
END $$;

-- deterministic pseudo-random helper: h('seed text', n) -> 0..n-1
CREATE FUNCTION pg_temp.h(t text, n int) RETURNS int AS $$ SELECT abs(hashtext(t)) % n $$ LANGUAGE sql IMMUTABLE;

CREATE TEMP TABLE _owner ON COMMIT DROP AS
    SELECT id FROM users ORDER BY (role = 'FARM_OWNER') DESC, id LIMIT 1;

-- ------------------------------------------------------------------ demo users (20)
INSERT INTO users(full_name, email, password_hash, phone, role, active)
SELECT (ARRAY['Ravi Kumar','Suresh Reddy','Lakshmi Devi','Anil Naidu','Priya Sharma','Mohan Rao','Kavitha Reddy','Venkat Prasad',
              'Sunitha Rani','Ramesh Babu','Geetha Kumari','Naresh Yadav','Padma Latha','Srinivas Goud','Anitha Rao','Harish Chandra',
              'Meena Kumari','Kishore Varma','Swathi Reddy','Bhaskar Naik'])[n],
       'demo.worker' || n || '@example.com',
       '$2a$10$' || repeat('x', 53),
       '9' || lpad(((n * 48271137) % 1000000000)::text, 9, '0'),
       CASE WHEN n <= 2 THEN 'FARM_MANAGER' WHEN n <= 4 THEN 'AGRONOMIST' ELSE 'FIELD_WORKER' END,
       TRUE
FROM generate_series(1, 20) n;

-- ------------------------------------------------------------------ farms (8)
INSERT INTO farms(name, owner_id, village, district, state, latitude, longitude, total_area_acres)
SELECT '[Demo] ' || (ARRAY['Green Valley Farm','Sunrise Orchards','Riverbend Fields','Hill View Estate','Golden Harvest Farm',
                           'Lotus Pond Farm','Palm Grove Farm','Red Soil Acres'])[n],
       (SELECT id FROM _owner),
       (ARRAY['Annamayya','Chandragiri','Renigunta','Puttur','Srikalahasti','Nagari','Satyavedu','Madanapalle'])[n],
       (ARRAY['Tirupati','Tirupati','Tirupati','Chittoor','Tirupati','Chittoor','Tirupati','Annamayya'])[n],
       'Andhra Pradesh',
       (ARRAY[13.6288,13.5870,13.6330,13.4420,13.7490,13.3220,13.4500,13.5500])[n],
       (ARRAY[79.4192,79.3170,79.5100,79.5510,79.6990,79.5890,79.9070,78.5030])[n],
       60
FROM generate_series(1, 8) n;

CREATE TEMP TABLE _farms ON COMMIT DROP AS SELECT id, name FROM farms WHERE name LIKE '[Demo] %';

INSERT INTO farm_worker(farm_id, user_id)
SELECT f.id, u.id FROM _farms f JOIN users u ON u.email LIKE 'demo.worker%@example.com'
WHERE (u.id + f.id) % 4 = 0
ON CONFLICT DO NOTHING;

-- ------------------------------------------------------------------ plots (6 per farm = 48)
INSERT INTO plots(farm_id, name, area_acres, soil_type)
SELECT f.id,
       (ARRAY['North Field','South Field','East Block','West Block','River Patch','Orchard Row'])[k],
       4 + ((f.id + k) % 5),
       (ARRAY['Red loam','Black cotton','Alluvial','Sandy loam','Clay loam'])[1 + pg_temp.h(f.id || 'soil' || k, 5)]
FROM _farms f, generate_series(1, 6) k;

CREATE TEMP TABLE _plots ON COMMIT DROP AS
    SELECT p.id, p.farm_id, p.name, p.area_acres FROM plots p JOIN _farms f ON f.id = p.farm_id;

-- soil tests (4 per plot = 192)
INSERT INTO soil_tests(plot_id, test_date, ph, nitrogen, phosphorus, potassium, notes)
SELECT p.id, current_date - (k * 75),
       round((5.8 + pg_temp.h(p.id || 'ph' || k, 20) / 10.0)::numeric, 1),
       80 + pg_temp.h(p.id || 'n' || k, 120), 15 + pg_temp.h(p.id || 'p' || k, 60), 90 + pg_temp.h(p.id || 'k' || k, 160),
       (ARRAY['Slightly acidic, add lime if pH stays low','Good organic matter','Nitrogen on the lower side','Well balanced','Needs potash before next crop'])[1 + pg_temp.h(p.id || 'sn' || k, 5)]
FROM _plots p, generate_series(1, 4) k;

-- soil moisture readings (15 per plot = 720)
INSERT INTO soil_moisture_readings(plot_id, reading_date, moisture_percent, source, recorded_by)
SELECT p.id, current_date - (k * 2), 18 + pg_temp.h(p.id || 'm' || k, 450) / 10.0,
       (ARRAY['Sensor','Manual'])[1 + pg_temp.h(p.id || 'ms' || k, 2)], (SELECT id FROM _owner)
FROM _plots p, generate_series(1, 15) k;

-- ------------------------------------------------------------------ crops (3 per plot = 144; 2 active + 1 harvested)
INSERT INTO crops(farm_id, plot_id, name, variety, field_name, area_acres, planting_date, expected_harvest_date, growth_stage, status, notes)
SELECT p.farm_id, p.id,
       (ARRAY['Tomato','Rice','Groundnut','Cotton','Maize','Chilli','Banana','Sugarcane','Mango','Onion','Brinjal','Turmeric'])[1 + pg_temp.h(p.id || 'crop' || k, 12)],
       (ARRAY['Hybrid','Local','Improved','Organic'])[1 + pg_temp.h(p.id || 'var' || k, 4)],
       p.name,
       round(p.area_acres / 3.0, 2),
       d.planted,
       d.harvest,
       CASE WHEN k = 3 THEN 'Mature'
            WHEN current_date - d.planted < 20 THEN 'Seedling' WHEN current_date - d.planted < 45 THEN 'Vegetative'
            WHEN current_date - d.planted < 70 THEN 'Flowering' WHEN current_date - d.planted < 90 THEN 'Fruiting' ELSE 'Mature' END,
       CASE WHEN k = 3 THEN 'Harvested' ELSE 'Active' END,
       (ARRAY['Demo record','Irrigated with drip','Rain-fed this season','Intercropped with pulses','Certified seed used'])[1 + pg_temp.h(p.id || 'cn' || k, 5)]
FROM _plots p
CROSS JOIN generate_series(1, 3) k
CROSS JOIN LATERAL (
    SELECT CASE WHEN k = 3 THEN current_date - (150 + pg_temp.h(p.id || 'pl' || k, 100)) ELSE current_date - (10 + pg_temp.h(p.id || 'pl' || k, 90)) END AS planted,
           CASE WHEN k = 3 THEN current_date - (150 + pg_temp.h(p.id || 'pl' || k, 100)) + 110 + pg_temp.h(p.id || 'hv' || k, 20)
                ELSE current_date + (5 + pg_temp.h(p.id || 'hv' || k, 110)) END AS harvest
) d;

CREATE TEMP TABLE _crops ON COMMIT DROP AS
    SELECT c.id, c.farm_id, c.plot_id, c.name, c.status, c.planting_date, c.expected_harvest_date, c.area_acres
    FROM crops c JOIN _farms f ON f.id = c.farm_id;

-- harvest records (2 per harvested crop = 96)
INSERT INTO harvest_records(crop_id, crop_name, harvest_date, quantity_kg, quality, notes, farm_id)
SELECT c.id, c.name, c.expected_harvest_date + (k - 1) * 7,
       round((c.area_acres * (300 + pg_temp.h(c.id || 'q' || k, 900)))::numeric, 2),
       (ARRAY['Premium','A','B'])[1 + pg_temp.h(c.id || 'ql' || k, 3)],
       CASE k WHEN 1 THEN 'First picking' ELSE 'Second picking' END, c.farm_id
FROM _crops c, generate_series(1, 2) k WHERE c.status = 'Harvested';

-- irrigation (6 per crop = 864)
INSERT INTO irrigation_schedules(farm_id, plot_id, crop_id, scheduled_date, scheduled_time, water_liters, method, status, notes, completed_at)
SELECT c.farm_id, c.plot_id, c.id, d.dt, TIME '06:30' + (pg_temp.h(c.id || 't' || k, 4) * INTERVAL '30 minutes'),
       800 + pg_temp.h(c.id || 'w' || k, 4000),
       (ARRAY['Drip','Sprinkler','Flood','Manual'])[1 + pg_temp.h(c.id || 'im' || k, 4)],
       CASE WHEN d.dt >= current_date THEN 'Scheduled' WHEN pg_temp.h(c.id || 'sk' || k, 8) = 0 THEN 'Skipped' ELSE 'Completed' END,
       CASE WHEN d.dt >= current_date THEN NULL ELSE 'Demo record' END,
       CASE WHEN d.dt < current_date AND pg_temp.h(c.id || 'sk' || k, 8) <> 0 THEN d.dt::timestamp + TIME '07:00' END
FROM _crops c
CROSS JOIN generate_series(1, 6) k
CROSS JOIN LATERAL (SELECT CASE WHEN c.status = 'Active' THEN current_date + (k - 4) * 3
                                ELSE c.expected_harvest_date - k * 7 END AS dt) d;

-- crop health (3 per crop = 432)
INSERT INTO crop_health_records(crop_id, record_date, status, issue, notes, recorded_by)
SELECT c.id,
       CASE WHEN c.status = 'Active' THEN current_date - k * 9 ELSE c.expected_harvest_date - k * 15 END,
       s.status,
       CASE s.status WHEN 'HEALTHY' THEN NULL WHEN 'STRESSED' THEN 'Water stress in dry spell' WHEN 'PEST' THEN 'Aphid / whitefly infestation' ELSE 'Leaf spot disease' END,
       'Demo record', (SELECT id FROM _owner)
FROM _crops c CROSS JOIN generate_series(1, 3) k
CROSS JOIN LATERAL (SELECT CASE WHEN pg_temp.h(c.id || 'hs' || k, 10) < 6 THEN 'HEALTHY' WHEN pg_temp.h(c.id || 'hs' || k, 10) < 8 THEN 'STRESSED'
                                WHEN pg_temp.h(c.id || 'hs' || k, 10) = 8 THEN 'PEST' ELSE 'DISEASED' END AS status) s;

-- crop activities (3 per crop = 432)
INSERT INTO crop_activities(crop_id, activity_type, activity_date, product_name, quantity, unit, notes, recorded_by)
SELECT c.id, (ARRAY['FERTILIZER','PESTICIDE','OTHER'])[k],
       CASE WHEN c.status = 'Active' THEN current_date - k * 12 ELSE c.expected_harvest_date - k * 20 END,
       (ARRAY['Urea','Neem oil','Hand weeding'])[k],
       CASE k WHEN 3 THEN 0 ELSE 5 + pg_temp.h(c.id || 'aq' || k, 40) END,
       (ARRAY['kg','litre','hours'])[k], 'Demo record', (SELECT id FROM _owner)
FROM _crops c, generate_series(1, 3) k;

-- ------------------------------------------------------------------ suppliers (6 per farm = 48)
INSERT INTO suppliers(farm_id, name, contact_person, phone, email, address)
SELECT f.id, (ARRAY['Sri Balaji Agro Centre','Venkateswara Seeds','Kisan Fertilizers','Rayalaseema Agri Stores','Annapurna Pesticides','Tirumala Farm Supplies'])[k],
       (ARRAY['Mr. Rao','Mr. Naidu','Ms. Sharma','Mr. Reddy','Mr. Babu','Ms. Devi'])[k],
       '9' || lpad(((f.id * 7919 + k * 104729) % 1000000000)::text, 9, '0'),
       'sales' || k || '.farm' || f.id || '@example.com',
       'Main Road, ' || (ARRAY['Tirupati','Chandragiri','Renigunta','Puttur','Chittoor','Nagari'])[k] || ', Andhra Pradesh'
FROM _farms f, generate_series(1, 6) k;

-- ------------------------------------------------------------------ inventory (25 per farm = 200)
INSERT INTO inventory_items(farm_id, supplier_id, name, category, unit, quantity, reorder_level, unit_cost, expiry_date)
SELECT f.id,
       (SELECT s.id FROM suppliers s WHERE s.farm_id = f.id ORDER BY s.id OFFSET (k % 6) LIMIT 1),
       (ARRAY['Tomato hybrid seeds','Paddy seeds','Groundnut seeds','Maize seeds','Chilli seeds','Urea','DAP','Muriate of potash','NPK 19:19:19',
              'Vermicompost','Zinc sulphate','Neem oil','Imidacloprid','Mancozeb','Chlorpyrifos','Glyphosate','Drip tape','Mulching film',
              'Diesel','Gunny bags','Gloves','Sprayer nozzles','Plant twine','Growth regulator','Soil test kits'])[k],
       (ARRAY['SEED','SEED','SEED','SEED','SEED','FERTILIZER','FERTILIZER','FERTILIZER','FERTILIZER','FERTILIZER','FERTILIZER',
              'PESTICIDE','PESTICIDE','PESTICIDE','PESTICIDE','PESTICIDE','CONSUMABLE','CONSUMABLE','CONSUMABLE','CONSUMABLE',
              'CONSUMABLE','CONSUMABLE','CONSUMABLE','OTHER','OTHER'])[k],
       (ARRAY['kg','kg','kg','kg','kg','kg','kg','kg','kg','kg','kg','litre','litre','kg','litre','litre','metre','roll',
              'litre','piece','pair','piece','kg','litre','piece'])[k],
       q.qty, q.reorder, 40 + pg_temp.h(f.id || 'uc' || k, 900),
       CASE WHEN k <= 5 OR (k BETWEEN 12 AND 16) THEN
            CASE WHEN pg_temp.h(f.id || 'ex' || k, 17) = 0 THEN current_date - 15 ELSE current_date + 30 + pg_temp.h(f.id || 'ex' || k, 600) END END
FROM _farms f CROSS JOIN generate_series(1, 25) k
CROSS JOIN LATERAL (SELECT (20 + pg_temp.h(f.id || 'rl' || k, 80))::numeric AS reorder) r
CROSS JOIN LATERAL (SELECT round(r.reorder * (0.8 + pg_temp.h(f.id || 'qt' || k, 30) / 10.0), 2) AS qty, r.reorder) q;

CREATE TEMP TABLE _items ON COMMIT DROP AS
    SELECT i.id, i.farm_id FROM inventory_items i JOIN _farms f ON f.id = i.farm_id;

-- inventory transactions (3 per item = 600)
INSERT INTO inventory_transactions(inventory_item_id, transaction_type, quantity, notes, created_at, unit_cost, supplier_id, created_by)
SELECT i.id, (ARRAY['PURCHASE','CONSUMPTION','CONSUMPTION'])[k],
       CASE k WHEN 1 THEN 50 + pg_temp.h(i.id || 'tq1', 250) ELSE 5 + pg_temp.h(i.id || 'tq' || k, 40) END,
       CASE k WHEN 1 THEN 'Stock purchase' ELSE 'Used in field operations' END,
       now() - ((CASE k WHEN 1 THEN 80 WHEN 2 THEN 40 ELSE 10 END) + pg_temp.h(i.id || 'td' || k, 20)) * INTERVAL '1 day',
       CASE k WHEN 1 THEN 40 + pg_temp.h(i.id || 'tc', 900) END,
       CASE k WHEN 1 THEN (SELECT s.id FROM suppliers s WHERE s.farm_id = i.farm_id ORDER BY s.id OFFSET (i.id % 6) LIMIT 1) END,
       (SELECT id FROM _owner)
FROM _items i, generate_series(1, 3) k;

-- ------------------------------------------------------------------ equipment (10 per farm = 80)
INSERT INTO equipment(farm_id, name, category, identifier, status, purchase_date, purchase_cost, operating_hours, next_maintenance_date)
SELECT f.id,
       (ARRAY['Tractor 45HP','Rotavator','Power sprayer','Drip pump set','Seed drill','Combine harvester','Water tanker trailer','Cultivator','Mulch layer','Power weeder'])[k],
       (ARRAY['Tractor','Implement','Sprayer','Irrigation','Implement','Harvester','Trailer','Implement','Implement','Implement'])[k],
       'DEMO-' || f.id || '-' || lpad(k::text, 2, '0'),
       CASE WHEN k = 10 AND f.id % 2 = 0 THEN 'RETIRED' WHEN k = 6 THEN 'MAINTENANCE' WHEN k IN (1, 3) THEN 'IN_USE' ELSE 'AVAILABLE' END,
       current_date - (200 + pg_temp.h(f.id || 'pd' || k, 1400)),
       25000 + pg_temp.h(f.id || 'pc' || k, 900000),
       100 + pg_temp.h(f.id || 'oh' || k, 3000),
       current_date + (pg_temp.h(f.id || 'nm' || k, 100) - 10)
FROM _farms f, generate_series(1, 10) k;

CREATE TEMP TABLE _equip ON COMMIT DROP AS
    SELECT e.id FROM equipment e JOIN _farms f ON f.id = e.farm_id;

INSERT INTO equipment_maintenance(equipment_id, scheduled_date, completed_date, maintenance_type, cost, notes)
SELECT e.id,
       CASE k WHEN 1 THEN current_date - (60 + pg_temp.h(e.id || 'ms', 90)) ELSE current_date + pg_temp.h(e.id || 'mu', 60) END,
       CASE k WHEN 1 THEN current_date - (58 + pg_temp.h(e.id || 'ms', 90)) END,
       (ARRAY['SERVICE','REPAIR','INSPECTION'])[1 + pg_temp.h(e.id || 'mt' || k, 3)],
       500 + pg_temp.h(e.id || 'mc' || k, 8000), 'Demo record'
FROM _equip e, generate_series(1, 2) k;

INSERT INTO equipment_usage(equipment_id, usage_date, hours, notes, recorded_by)
SELECT e.id, current_date - k * 6, 1 + pg_temp.h(e.id || 'uh' || k, 7), 'Demo record', (SELECT id FROM _owner)
FROM _equip e, generate_series(1, 5) k;

-- ------------------------------------------------------------------ tasks (40 per farm = 320)
INSERT INTO tasks(farm_id, title, description, task_type, assigned_to, plot_id, crop_id, due_date, status, estimated_cost, actual_cost, created_by)
SELECT f.id,
       (ARRAY['Irrigate','Apply fertilizer','Spray pesticide','Weeding','Soil sampling','Harvest','Repair drip line','Service tractor','Sow seeds','Prune and stake'])[1 + (k % 10)]
         || ' - ' || p.name,
       'Demo task', (ARRAY['IRRIGATION','FERTILIZER','PEST_CONTROL','WEEDING','SOIL','HARVEST','MAINTENANCE','MAINTENANCE','SOWING','CROP_CARE'])[1 + (k % 10)],
       (SELECT fw.user_id FROM farm_worker fw WHERE fw.farm_id = f.id ORDER BY fw.user_id OFFSET (k % 5) LIMIT 1),
       p.id,
       (SELECT c.id FROM crops c WHERE c.plot_id = p.id ORDER BY c.id LIMIT 1),
       current_date + (k - 25),
       s.status, 500 + pg_temp.h(f.id || 'tc' || k, 8000),
       CASE s.status WHEN 'DONE' THEN 400 + pg_temp.h(f.id || 'ta' || k, 8000) END,
       (SELECT id FROM _owner)
FROM _farms f CROSS JOIN generate_series(1, 40) k
CROSS JOIN LATERAL (SELECT pl.id, pl.name FROM plots pl WHERE pl.farm_id = f.id ORDER BY pl.id OFFSET (k % 6) LIMIT 1) p
CROSS JOIN LATERAL (SELECT CASE WHEN pg_temp.h(f.id || 'ts' || k, 10) < 4 THEN 'DONE' WHEN pg_temp.h(f.id || 'ts' || k, 10) < 6 THEN 'IN_PROGRESS'
                                WHEN pg_temp.h(f.id || 'ts' || k, 10) < 9 THEN 'OPEN' ELSE 'CANCELLED' END AS status) s;

-- labour records (60 per farm = 480)
INSERT INTO labour_records(farm_id, user_id, work_date, hours, hourly_rate, notes)
SELECT f.id, (SELECT fw.user_id FROM farm_worker fw WHERE fw.farm_id = f.id ORDER BY fw.user_id OFFSET (k % 5) LIMIT 1),
       current_date - (k % 90), 4 + pg_temp.h(f.id || 'lh' || k, 6), 50 + pg_temp.h(f.id || 'lr' || k, 60), 'Demo record'
FROM _farms f, generate_series(1, 60) k;

-- resources (15 per farm = 120)
INSERT INTO resources(farm_id, name, category, unit, planned_quantity, consumed_quantity, cost, season)
SELECT f.id,
       (ARRAY['Seed stock','Basal fertilizer','Top dressing','Irrigation water','Diesel','Hired labour','Pesticide round 1','Pesticide round 2','Mulch film',
              'Packaging','Transport','Soil amendments','Drip maintenance','Harvest labour','Storage'])[k],
       (ARRAY['SEED','FERTILIZER','FERTILIZER','WATER','FUEL','LABOUR','OTHER','OTHER','OTHER','OTHER','FUEL','FERTILIZER','OTHER','LABOUR','OTHER'])[k],
       (ARRAY['kg','kg','kg','kilolitre','litre','days','litre','litre','roll','piece','trips','kg','hours','days','bags'])[k],
       q.planned, round(q.planned * pg_temp.h(f.id || 'rc' || k, 100) / 100.0, 2),
       1000 + pg_temp.h(f.id || 'rcost' || k, 60000),
       (ARRAY['Kharif 2026','Rabi 2026-27','Zaid 2026'])[1 + pg_temp.h(f.id || 'rs' || k, 3)]
FROM _farms f CROSS JOIN generate_series(1, 15) k
CROSS JOIN LATERAL (SELECT (50 + pg_temp.h(f.id || 'rp' || k, 950))::numeric AS planned) q;

COMMIT;

-- summary
SELECT 'farms' AS table_name, count(*) AS demo_rows FROM farms WHERE name LIKE '[Demo] %'
UNION ALL SELECT 'plots', count(*) FROM plots WHERE farm_id IN (SELECT id FROM farms WHERE name LIKE '[Demo] %')
UNION ALL SELECT 'crops', count(*) FROM crops WHERE farm_id IN (SELECT id FROM farms WHERE name LIKE '[Demo] %')
UNION ALL SELECT 'irrigation_schedules', count(*) FROM irrigation_schedules WHERE farm_id IN (SELECT id FROM farms WHERE name LIKE '[Demo] %')
UNION ALL SELECT 'inventory_items', count(*) FROM inventory_items WHERE farm_id IN (SELECT id FROM farms WHERE name LIKE '[Demo] %')
UNION ALL SELECT 'tasks', count(*) FROM tasks WHERE farm_id IN (SELECT id FROM farms WHERE name LIKE '[Demo] %')
UNION ALL SELECT 'equipment', count(*) FROM equipment WHERE farm_id IN (SELECT id FROM farms WHERE name LIKE '[Demo] %')
UNION ALL SELECT 'labour_records', count(*) FROM labour_records WHERE farm_id IN (SELECT id FROM farms WHERE name LIKE '[Demo] %');
