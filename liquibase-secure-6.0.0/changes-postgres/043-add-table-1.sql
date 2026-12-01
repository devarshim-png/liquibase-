--liquibase formatted sql

--changeset devarshi:43
--comment Add table 1 orders
INSERT INTO dataset_table (table_id, schema_id, table_name, description) VALUES (1, 1, 'orders', 'Order facts');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id, actor_role)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m@MacBook-Pro-185', 'Add', 'applied', 1, NULL, 'schema_id=1 / name=orders / description=Order facts', 'Added table orders (#43).', 'table', NULL, 'poweruser');
--rollback DELETE FROM dataset_table WHERE table_id = 1;
--rollback DELETE FROM data_action_log WHERE entity_kind = 'table' AND record_id = 1 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added table orders (#43).';
