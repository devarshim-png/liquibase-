--liquibase formatted sql

--changeset devarshi:34
--comment Revert Delete on schema 1
INSERT INTO dataset_schema (schema_id, name, description, owner_name) VALUES (1, 'orders', 'Order facts', 'analytics');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m@MacBook-Pro-185', 'Revert', 'applied', 1, NULL, 'name=orders / description=Order facts / owner=analytics', 'Reverted Delete on schema 1 (#34).', 'schema', 24);
--rollback DELETE FROM dataset_schema WHERE schema_id = 1;
--rollback DELETE FROM data_action_log WHERE entity_kind = 'schema' AND record_id = 1 AND button_selected = 'Revert' AND reverts_action_id = 24 AND detail = 'Reverted Delete on schema 1 (#34).';
