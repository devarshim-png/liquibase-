--liquibase formatted sql

--changeset devarshi:39
--comment rejected Delete schema 1
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m', 'Delete', 'rejected', 1, NULL, NULL, 'Delete the fields on schema 1 before deleting the schema.', 'schema', NULL);
--rollback DELETE FROM data_action_log WHERE entity_kind = 'schema' AND record_id = 1 AND button_selected = 'Delete' AND action_status = 'rejected' AND detail = 'Delete the fields on schema 1 before deleting the schema.';
