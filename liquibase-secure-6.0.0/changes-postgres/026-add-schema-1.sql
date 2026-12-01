--liquibase formatted sql

--changeset devarshi:26
--comment Add dataset schema 1 orders
INSERT INTO dataset_schema (schema_id, name, description, owner_name) VALUES (1, 'orders', 'Order facts', 'analytics');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m@MacBook-Pro-185', 'Add', 'applied', 1, NULL, 'name=orders / description=Order facts / owner=analytics', 'Added schema orders (#26).', 'schema', NULL);
--rollback DELETE FROM dataset_schema WHERE schema_id = 1;
--rollback DELETE FROM data_action_log WHERE entity_kind = 'schema' AND record_id = 1 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added schema orders (#26).';
