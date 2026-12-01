--liquibase formatted sql

--changeset devarshi:45
--comment Add dataset schema 2 billing
INSERT INTO dataset_schema (schema_id, name, description, owner_name) VALUES (2, 'billing', 'Billing facts', 'finance');
INSERT INTO data_action_log (executed_at, executed_by, button_selected, action_status, record_id, before_values, after_values, detail, entity_kind, reverts_action_id, actor_role)
VALUES (CURRENT_TIMESTAMP, 'You', 'Add', 'applied', 2, NULL, 'name=billing / description=Billing facts / owner=finance', 'Added schema billing (#45).', 'schema', NULL, 'poweruser');
--rollback DELETE FROM dataset_schema WHERE schema_id = 2;
--rollback DELETE FROM data_action_log WHERE entity_kind = 'schema' AND record_id = 2 AND button_selected = 'Add' AND action_status = 'applied' AND detail = 'Added schema billing (#45).';
