--liquibase formatted sql

--changeset devarshi:30
--comment Delete field 1 order_id
DELETE FROM dataset_field WHERE field_id = 1;
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m@MacBook-Pro-185', 'Delete', 'applied', 1, 'schema_id=1 / name=order_id / data_type=BIGINT / nullable=no / description=Primary key', NULL, 'Deleted field order_id (#30).', 'field', NULL);
--rollback INSERT INTO dataset_field (field_id, schema_id, field_name, data_type, nullable_flag, description)
--rollback VALUES (1, 1, 'order_id', 'BIGINT', 'no', 'Primary key');
--rollback DELETE FROM data_action_log WHERE entity_kind = 'field' AND record_id = 1 AND button_selected = 'Delete' AND action_status = 'applied' AND detail = 'Deleted field order_id (#30).';
