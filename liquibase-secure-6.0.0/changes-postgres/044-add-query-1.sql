--liquibase formatted sql

--changeset devarshi:44
--comment Add query 1 open_orders
INSERT INTO dataset_query (query_id, query_name, sql_text, description) VALUES (1, 'open_orders', 'SELECT id FROM orders WHERE status = ''open''', 'Open orders');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id, actor_role)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m@MacBook-Pro-185', 'Add', 'applied', 1, NULL, 'name=open_orders / sql=SELECT id FROM orders WHERE status = ''open'' / description=Open orders', 'Added query open_orders (#44).', 'query', NULL, 'poweruser');
--rollback DELETE FROM dataset_query WHERE query_id = 1;
--rollback DELETE FROM data_action_log WHERE entity_kind = 'query' AND record_id = 1 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added query open_orders (#44).';
