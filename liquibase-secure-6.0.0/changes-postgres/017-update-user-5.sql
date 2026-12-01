--liquibase formatted sql

--changeset devarshi:17
--comment Update user 5: name email shipped_at
UPDATE users SET name = 'Riya',email = 'riya@example.com',shipped_at = TIMESTAMP '2026-10-29 10:00:00' WHERE id = 5;
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m', 'Update', 'applied', 5, 'name=Riya / email=devarshim@example.com / shipped_at=2026-10-29 10:00:00', 'name=Riya / email=riya@example.com / shipped_at=2026-10-29 10:00:00', 'Updated Riya.');
--rollback UPDATE users SET name = 'Riya',email = 'devarshim@example.com',shipped_at = TIMESTAMP '2026-10-29 10:00:00' WHERE id = 5;
--rollback DELETE FROM data_action_log WHERE record_id = 5 AND button_selected = 'Update' AND action_status = 'applied' AND detail = 'Updated Riya.';
