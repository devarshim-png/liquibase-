--liquibase formatted sql

--changeset devarshi:9
--comment Add user 4 Neel
INSERT INTO users (id, name, email, shipped_at) VALUES (4, 'Neel', 'neel@example.com', TIMESTAMP '2026-11-16 09:00:00');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m@MacBook-Pro-185', 'Add', 'applied', 4, NULL, 'name=Neel / email=neel@example.com / shipped_at=2026-11-16 09:00:00', 'Added Neel.');
--rollback DELETE FROM users WHERE id = 4;
--rollback DELETE FROM data_action_log WHERE record_id = 4 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added Neel.';
