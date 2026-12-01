--liquibase formatted sql

--changeset devarshi:27
--comment Add field 1 order_id on schema 1
INSERT INTO dataset_field (field_id, schema_id, field_name, data_type, nullable_flag, description)
VALUES (1, 1, 'order_id', 'BIGINT', 'no', 'Primary key');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m@MacBook-Pro-185', 'Add', 'applied', 1, NULL, 'schema_id=1 / name=order_id / data_type=BIGINT / nullable=no / description=Primary key', 'Added field order_id (#27).', 'field', NULL);
--rollback DELETE FROM dataset_field WHERE field_id = 1;
--rollback DELETE FROM data_action_log WHERE entity_kind = 'field' AND record_id = 1 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added field order_id (#27).';
