--liquibase formatted sql

--changeset devarshi:19
--comment rejected Add user 2
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail)
VALUES (CURRENT_TIMESTAMP, 'Devarshi', 'Add', 'rejected', 2, NULL, NULL, 'Id 2 is already in the database. Select Update to change that person.');
--rollback DELETE FROM data_action_log WHERE button_selected = 'Add' AND action_status = 'rejected' AND detail = 'Id 2 is already in the database. Select Update to change that person.';
