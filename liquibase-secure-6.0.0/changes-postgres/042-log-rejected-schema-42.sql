--liquibase formatted sql

--changeset devarshi:42
--comment Rejected Add schema
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id, actor_role)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m@MacBook-Pro-185', 'Add', 'rejected', NULL, NULL, NULL, 'Developer cannot add-schema. Changeset 42.', 'schema', NULL, 'developer');
--rollback DELETE FROM data_action_log WHERE entity_kind = 'schema' AND record_id IS NULL AND button_selected = 'Add' AND action_status = 'rejected' AND detail = 'Developer cannot add-schema. Changeset 42.';
