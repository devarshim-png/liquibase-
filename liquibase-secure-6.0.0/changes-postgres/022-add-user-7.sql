--liquibase formatted sql

--changeset devarshi:22
--comment Add user 7 Riya.p
INSERT INTO users (id, name, email, shipped_at) VALUES (7, 'Riya.p', 'riyap@example.com', TIMESTAMP '2026-10-29 10:00:00');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail)
VALUES (CURRENT_TIMESTAMP, 'devarshi', 'Add', 'applied', 7, NULL, 'name=Riya.p / email=riyap@example.com / shipped_at=2026-10-29 10:00:00', 'Added Riya.p.');
--rollback DELETE FROM users WHERE id = 7;
--rollback DELETE FROM data_action_log WHERE record_id = 7 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added Riya.p.';
