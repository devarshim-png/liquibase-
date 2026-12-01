--liquibase formatted sql

--changeset devarshi:15
--comment Update user 1: name email shipped_at
UPDATE users SET name = 'Asha Rao',email = 'asharao@example.com',shipped_at = TIMESTAMP '2026-10-29 09:00:00' WHERE id = 1;
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail)
VALUES (CURRENT_TIMESTAMP, 'Devarshi', 'Update', 'applied', 1, 'name=Asha Rao / email=asharao@example.com / shipped_at=2026-10-29 09:00:00', 'name=Asha Rao / email=asharao@example.com / shipped_at=2026-10-29 09:00:00', 'Updated Asha Rao.');
--rollback UPDATE users SET name = 'Asha Rao',email = 'asharao@example.com',shipped_at = TIMESTAMP '2026-10-29 09:00:00' WHERE id = 1;
--rollback DELETE FROM data_action_log WHERE record_id = 1 AND button_selected = 'Update' AND action_status = 'applied' AND detail = 'Updated Asha Rao.';
