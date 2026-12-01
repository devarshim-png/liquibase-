--liquibase formatted sql

--changeset devarshi:48
--comment Delete field 2 amount
DELETE FROM dataset_field WHERE field_id = 2;
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id, actor_role)
VALUES (CURRENT_TIMESTAMP, 'You', 'Delete', 'applied', 2, 'schema_id=2 / name=amount / data_type=DECIMAL / nullable=no / description=Total counts', NULL, 'Deleted field amount (#48).', 'field', NULL, 'poweruser');
--rollback INSERT INTO dataset_field (field_id, schema_id, field_name, data_type, nullable_flag, description)
--rollback VALUES (2, 2, 'amount', 'DECIMAL', 'no', 'Total counts');
--rollback DELETE FROM data_action_log WHERE entity_kind = 'field' AND record_id = 2 AND button_selected = 'Delete' AND action_status = 'applied' AND detail = 'Deleted field amount (#48).';
