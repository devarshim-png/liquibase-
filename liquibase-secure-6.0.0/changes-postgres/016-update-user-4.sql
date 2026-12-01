--liquibase formatted sql

--changeset devarshi:16
--comment Update user 4: name email shipped_at
UPDATE users SET name = 'Neel',email = 'neelshah@example.com',shipped_at = TIMESTAMP '2026-11-16 09:00:00' WHERE id = 4;
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail)
VALUES (CURRENT_TIMESTAMP, 'Devarshi', 'Update', 'applied', 4, 'name=Neel / email=neel@example.com / shipped_at=2026-11-16 09:00:00', 'name=Neel / email=neelshah@example.com / shipped_at=2026-11-16 09:00:00', 'Updated Neel.');
--rollback UPDATE users SET name = 'Neel',email = 'neel@example.com',shipped_at = TIMESTAMP '2026-11-16 09:00:00' WHERE id = 4;
--rollback DELETE FROM data_action_log WHERE record_id = 4 AND button_selected = 'Update' AND action_status = 'applied' AND detail = 'Updated Neel.';
