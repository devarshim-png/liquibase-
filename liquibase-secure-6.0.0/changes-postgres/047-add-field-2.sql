--liquibase formatted sql

--changeset devarshi:47
--comment Add field 2 amount on schema 2
INSERT INTO dataset_field (field_id, schema_id, field_name, data_type, nullable_flag, description)
VALUES (2, 2, 'amount', 'DECIMAL', 'no', 'Total counts');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id, actor_role)
VALUES (CURRENT_TIMESTAMP, 'You', 'Add', 'applied', 2, NULL, 'schema_id=2 / name=amount / data_type=DECIMAL / nullable=no / description=Total counts', 'Added field amount (#47).', 'field', NULL, 'poweruser');
--rollback DELETE FROM dataset_field WHERE field_id = 2;
--rollback DELETE FROM data_action_log WHERE entity_kind = 'field' AND record_id = 2 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added field amount (#47).';
