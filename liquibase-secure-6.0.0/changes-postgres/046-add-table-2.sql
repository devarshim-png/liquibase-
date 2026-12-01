--liquibase formatted sql

--changeset devarshi:46
--comment Add table 2 invoices
INSERT INTO dataset_table (table_id, schema_id, table_name, description) VALUES (2, 2, 'invoices', 'Invoices');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id, actor_role)
VALUES (CURRENT_TIMESTAMP, 'You', 'Add', 'applied', 2, NULL, 'schema_id=2 / name=invoices / description=Invoices', 'Added table invoices (#46).', 'table', NULL, 'poweruser');
--rollback DELETE FROM dataset_table WHERE table_id = 2;
--rollback DELETE FROM data_action_log WHERE entity_kind = 'table' AND record_id = 2 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added table invoices (#46).';
