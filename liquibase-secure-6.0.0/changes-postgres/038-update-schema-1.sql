--liquibase formatted sql

--changeset devarshi:38
--comment Update dataset schema 1 orders
UPDATE dataset_schema SET name = 'orders', description = 'Customer orders', owner_name = 'analytics' WHERE schema_id = 1;
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m', 'Update', 'applied', 1, 'name=orders / description=Order facts / owner=analytics', 'name=orders / description=Customer orders / owner=analytics', 'Updated schema orders (#38).', 'schema', NULL);
--rollback UPDATE dataset_schema SET name = 'orders', description = 'Order facts', owner_name = 'analytics' WHERE schema_id = 1;
--rollback DELETE FROM data_action_log WHERE entity_kind = 'schema' AND record_id = 1 AND button_selected = 'Update' AND action_status = 'applied' AND detail = 'Updated schema orders (#38).';
