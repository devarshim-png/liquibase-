--liquibase formatted sql

--changeset devarshi:20
--comment Add user 6 York.IE
INSERT INTO users (id, name, email, shipped_at) VALUES (6, 'York.IE', 'yoekie@example.com', TIMESTAMP '2026-10-29 10:00:00');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail)
VALUES (CURRENT_TIMESTAMP, 'Devarshi', 'Add', 'applied', 6, NULL, 'name=York.IE / email=yoekie@example.com / shipped_at=2026-10-29 10:00:00', 'Added York.IE.');
--rollback DELETE FROM users WHERE id = 6;
--rollback DELETE FROM data_action_log WHERE record_id = 6 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added York.IE.';
