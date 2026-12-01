--liquibase formatted sql

--changeset devarshi:28
--comment Update field 1 order_id
UPDATE dataset_field
SET schema_id = 1, field_name = 'order_id', data_type = 'VARCHAR', nullable_flag = 'yes', description = 'Primary key'
WHERE field_id = 1;
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id)
VALUES (CURRENT_TIMESTAMP, 'devarshi.m@MacBook-Pro-185', 'Update', 'applied', 1, 'schema_id=1 / name=order_id / data_type=BIGINT / nullable=no / description=Primary key', 'schema_id=1 / name=order_id / data_type=VARCHAR / nullable=yes / description=Primary key', 'Updated field order_id (#28).', 'field', NULL);
--rollback UPDATE dataset_field
--rollback SET schema_id = 1, field_name = 'order_id', data_type = 'BIGINT', nullable_flag = 'no', description = 'Primary key'
--rollback WHERE field_id = 1;
--rollback DELETE FROM data_action_log WHERE entity_kind = 'field' AND record_id = 1 AND button_selected = 'Update' AND action_status = 'applied' AND detail = 'Updated field order_id (#28).';
