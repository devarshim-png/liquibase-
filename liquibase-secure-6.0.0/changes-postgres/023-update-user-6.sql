--liquibase formatted sql

--changeset devarshi:23
--comment Update user 6: name email shipped_at
UPDATE users SET name = 'York.ie',email = 'yoekie@example.com',shipped_at = TIMESTAMP '2026-10-29 10:00:00' WHERE id = 6;
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail)
VALUES (CURRENT_TIMESTAMP, 'devarshi', 'Update', 'applied', 6, 'name=York.IE / email=yoekie@example.com / shipped_at=2026-10-29 10:00:00', 'name=York.ie / email=yoekie@example.com / shipped_at=2026-10-29 10:00:00', 'Updated York.ie.');
--rollback UPDATE users SET name = 'York.IE',email = 'yoekie@example.com',shipped_at = TIMESTAMP '2026-10-29 10:00:00' WHERE id = 6;
--rollback DELETE FROM data_action_log WHERE record_id = 6 AND button_selected = 'Update' AND action_status = 'applied' AND detail = 'Updated York.ie.';
