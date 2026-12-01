--liquibase formatted sql

--changeset devarshi:21
--comment rejected Add user 7
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail)
VALUES (CURRENT_TIMESTAMP, 'devarshi', 'Add', 'rejected', 7, NULL, NULL, 'That email is already used.');
--rollback DELETE FROM data_action_log WHERE button_selected = 'Add' AND action_status = 'rejected' AND detail = 'That email is already used.';
