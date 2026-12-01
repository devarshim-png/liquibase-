--liquibase formatted sql

--changeset devarshi:49
--comment Add dataset schema 91 shipping
INSERT INTO dataset_schema (schema_id, name, description, owner_name) VALUES (91, 'shipping', 'Shipping facts', 'ops');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id, actor_role)
VALUES (CURRENT_TIMESTAMP, 'Your Name', 'Add', 'applied', 91, NULL, 'name=shipping / description=Shipping facts / owner=ops', 'Added schema shipping (#49).', 'schema', NULL, 'poweruser');
--rollback DELETE FROM dataset_schema WHERE schema_id = 91;
--rollback DELETE FROM data_action_log WHERE entity_kind = 'schema' AND record_id = 91 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added schema shipping (#49).';
