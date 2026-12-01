--liquibase formatted sql

--changeset devarshi:13
--comment rejected Update user 1
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail)
VALUES (CURRENT_TIMESTAMP, 'Devarshi', 'Update', 'rejected', 1, NULL, NULL, 'That email is already used.');
--rollback DELETE FROM data_action_log WHERE button_selected = 'Update' AND action_status = 'rejected' AND detail = 'That email is already used.';
