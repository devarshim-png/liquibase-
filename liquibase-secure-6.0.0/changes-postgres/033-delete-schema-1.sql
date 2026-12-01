--liquibase formatted sql

--changeset devarshi:33
--comment Delete dataset schema 1 orders
DELETE FROM dataset_schema WHERE schema_id = 1;
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m@MacBook-Pro-185', 'Delete', 'applied', 1, 'name=orders / description=Order facts / owner=analytics', NULL, 'Deleted schema orders (#33).', 'schema', NULL);
--rollback INSERT INTO dataset_schema (schema_id, name, description, owner_name) VALUES (1, 'orders', 'Order facts', 'analytics');
--rollback DELETE FROM data_action_log WHERE entity_kind = 'schema' AND record_id = 1 AND button_selected = 'Delete' AND action_status = 'applied' AND detail = 'Deleted schema orders (#33).';
