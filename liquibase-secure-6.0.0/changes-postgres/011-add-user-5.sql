--liquibase formatted sql

--changeset devarshi:11
--comment Add user 5 Riya
INSERT INTO users (id, name, email, shipped_at) VALUES (5, 'Riya', 'devarshim@example.com', TIMESTAMP '2026-10-29 10:00:00');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail)
VALUES (CURRENT_TIMESTAMP, 'Devarshi', 'Add', 'applied', 5, NULL, 'name=Riya / email=devarshim@example.com / shipped_at=2026-10-29 10:00:00', 'Added Riya.');
--rollback DELETE FROM users WHERE id = 5;
--rollback DELETE FROM data_action_log WHERE record_id = 5 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added Riya.';
