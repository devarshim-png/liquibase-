--liquibase formatted sql

--changeset devarshi:24
--comment Add user 8 devarshi
INSERT INTO users (id, name, email, shipped_at) VALUES (8, 'devarshi', 'devarshimew@example.com', TIMESTAMP '2026-10-29 10:00:00');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail)
VALUES (CURRENT_TIMESTAMP, 'devarshi', 'Add', 'applied', 8, NULL, 'name=devarshi / email=devarshimew@example.com / shipped_at=2026-10-29 10:00:00', 'Added devarshi.');
--rollback DELETE FROM users WHERE id = 8;
--rollback DELETE FROM data_action_log WHERE record_id = 8 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added devarshi.';
